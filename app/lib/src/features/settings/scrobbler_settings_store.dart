// Keychain-backed store, immutable model, and Riverpod controller extracted
// from scrobbler_settings_card.dart for modular maintainability.
//
// Security invariant: Tokens & Client IDs are stored EXCLUSIVELY in the Rust OS
// keychain via FRB (`setBangumiScrobblerToken` / `setTraktCredentials` /
// `setSimklCredentials`) and are NEVER persisted to plaintext JSON or logged.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../rust/api.dart' as rust_api;
import '../../rust/frb_generated.dart';

/// Masks sensitive tokens for safe UI rendering (never reveals full secret).
String maskScrobblerSecret(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.length <= 4) return '••••';
  return '••••••••${trimmed.substring(trimmed.length - 4)}';
}

/// Non-sensitive Bangumi / Trakt / Simkl scrobbler preferences + boolean keychain status.
@immutable
class ScrobblerSettings {
  const ScrobblerSettings({
    this.autoScrobble = true,
    this.bangumiUsername = '',
    this.hasBangumiToken = false,
    this.hasTraktClientId = false,
    this.hasTraktClientSecret = false,
    this.hasTraktAccessToken = false,
    this.hasSimklClientId = false,
    this.hasSimklAccessToken = false,
    this.bangumiTokenMask = '',
    this.traktClientIdMask = '',
    this.traktClientSecretMask = '',
    this.simklClientIdMask = '',
    this.simklTokenMask = '',
  });

  /// Automatically mark episode/movie watched once playback crosses 85%.
  final bool autoScrobble;
  final String bangumiUsername;

  /// Boolean credential presence flags (mirrors `ScrobblerCredentialStatusDto`).
  final bool hasBangumiToken;
  final bool hasTraktClientId;
  final bool hasTraktClientSecret;
  final bool hasTraktAccessToken;
  final bool hasSimklClientId;
  final bool hasSimklAccessToken;

  /// Optional in-memory masked hint (e.g. `••••••••1234`); never written to disk.
  final String bangumiTokenMask;
  final String traktClientIdMask;
  final String traktClientSecretMask;
  final String simklClientIdMask;
  final String simklTokenMask;

  bool get hasBangumi => hasBangumiToken;
  bool get hasTrakt =>
      hasTraktClientId || hasTraktClientSecret || hasTraktAccessToken;
  bool get hasSimkl => hasSimklClientId || hasSimklAccessToken;
  bool get isAnyConfigured =>
      hasBangumiToken ||
      hasTraktClientId ||
      hasTraktClientSecret ||
      hasTraktAccessToken ||
      hasSimklClientId ||
      hasSimklAccessToken;

  ScrobblerSettings copyWith({
    bool? autoScrobble,
    String? bangumiUsername,
    bool? hasBangumiToken,
    bool? hasTraktClientId,
    bool? hasTraktClientSecret,
    bool? hasTraktAccessToken,
    bool? hasSimklClientId,
    bool? hasSimklAccessToken,
    String? bangumiTokenMask,
    String? traktClientIdMask,
    String? traktClientSecretMask,
    String? simklClientIdMask,
    String? simklTokenMask,
  }) => ScrobblerSettings(
    autoScrobble: autoScrobble ?? this.autoScrobble,
    bangumiUsername: bangumiUsername ?? this.bangumiUsername,
    hasBangumiToken: hasBangumiToken ?? this.hasBangumiToken,
    hasTraktClientId: hasTraktClientId ?? this.hasTraktClientId,
    hasTraktClientSecret: hasTraktClientSecret ?? this.hasTraktClientSecret,
    hasTraktAccessToken: hasTraktAccessToken ?? this.hasTraktAccessToken,
    hasSimklClientId: hasSimklClientId ?? this.hasSimklClientId,
    hasSimklAccessToken: hasSimklAccessToken ?? this.hasSimklAccessToken,
    bangumiTokenMask: bangumiTokenMask ?? this.bangumiTokenMask,
    traktClientIdMask: traktClientIdMask ?? this.traktClientIdMask,
    traktClientSecretMask: traktClientSecretMask ?? this.traktClientSecretMask,
    simklClientIdMask: simklClientIdMask ?? this.simklClientIdMask,
    simklTokenMask: simklTokenMask ?? this.simklTokenMask,
  );

  /// Serializes ONLY non-sensitive fields (zero tokens or client IDs!).
  Map<String, dynamic> toJson() => {
    'autoScrobble': autoScrobble,
    'bangumiUsername': bangumiUsername,
  };

  factory ScrobblerSettings.fromJson(Map<String, dynamic> json) =>
      ScrobblerSettings(
        autoScrobble: json['autoScrobble'] != false,
        bangumiUsername: (json['bangumiUsername'] ?? '').toString(),
      );

  /// Redacting `toString` guaranteed to never leak secrets.
  @override
  String toString() =>
      'ScrobblerSettings(autoScrobble: $autoScrobble, '
      'bangumiUser: $bangumiUsername, '
      'hasBangumiToken: $hasBangumiToken, '
      'hasTraktClientId: $hasTraktClientId, '
      'hasTraktClientSecret: $hasTraktClientSecret, '
      'hasTraktAccessToken: $hasTraktAccessToken, '
      'hasSimklClientId: $hasSimklClientId, '
      'hasSimklAccessToken: $hasSimklAccessToken)';
}

/// Keychain-backed store for scrobbler config & secrets.
class ScrobblerSettingsStore {
  const ScrobblerSettingsStore({
    this.directoryProvider,
    this.memoryOnly = false,
    this.useNativeKeychain = true,
    this.onSetTraktCredentials,
  });

  final Future<Directory> Function()? directoryProvider;
  final bool memoryOnly;
  final bool useNativeKeychain;
  final Future<void> Function({String? clientId, String? clientSecret})?
  onSetTraktCredentials;

  bool get _canUseRust => useNativeKeychain && RustLib.instance.initialized;

  Future<File> _file() async {
    final dir = directoryProvider != null
        ? await directoryProvider!()
        : await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}scrobbler_settings.json');
  }

  Future<ScrobblerSettings> load() async {
    if (_canUseRust) {
      try {
        final cfg = await rust_api.getScrobblerConfig();
        final status = await rust_api.scrobblerCredentialStatus();
        return ScrobblerSettings(
          autoScrobble:
              cfg.traktEnabled || cfg.bangumiEnabled || cfg.simklEnabled,
          bangumiUsername: cfg.bangumiUsername ?? '',
          hasBangumiToken: status.hasBangumiAccessToken,
          hasTraktClientId: status.hasTraktClientId,
          hasTraktClientSecret: status.hasTraktClientSecret,
          hasTraktAccessToken: status.hasTraktAccessToken,
          hasSimklClientId: status.hasSimklClientId,
          hasSimklAccessToken: status.hasSimklAccessToken,
        );
      } catch (_) {}
    }
    if (memoryOnly) return const ScrobblerSettings();
    try {
      final f = await _file();
      if (!await f.exists()) return const ScrobblerSettings();
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is Map<String, dynamic>) {
        return ScrobblerSettings.fromJson(decoded);
      }
    } catch (_) {}
    return const ScrobblerSettings();
  }

  /// Saves ONLY non-sensitive config (`autoScrobble`, `bangumiUsername`).
  Future<void> saveConfig(ScrobblerSettings settings) async {
    if (_canUseRust) {
      try {
        await rust_api.saveScrobblerConfig(
          config: rust_api.ScrobblerConfigDto(
            traktEnabled: settings.hasTrakt && settings.autoScrobble,
            bangumiEnabled: settings.hasBangumiToken && settings.autoScrobble,
            simklEnabled: settings.hasSimkl && settings.autoScrobble,
            bangumiUsername: settings.bangumiUsername.trim().isEmpty
                ? null
                : settings.bangumiUsername.trim(),
            autoScrobbleThresholdPercent: 85.0,
          ),
        );
        return;
      } catch (_) {}
    }
    if (memoryOnly) return;
    try {
      final f = await _file();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(settings.toJson()), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  Future<void> setBangumiToken(String? token) async {
    final normalized = token?.trim();
    if (_canUseRust) {
      try {
        await rust_api.setBangumiScrobblerToken(
          accessToken: (normalized == null || normalized.isEmpty)
              ? null
              : normalized,
        );
      } catch (_) {}
    }
  }

  Future<void> setTraktClientId(String? clientId) =>
      setTraktCredentials(clientId: clientId);

  Future<void> setTraktCredentials({
    String? clientId,
    String? clientSecret,
  }) async {
    final normId = clientId?.trim();
    final normSecret = clientSecret?.trim();
    final effId = (normId == null || normId.isEmpty) ? null : normId;
    final effSecret =
        (normSecret == null || normSecret.isEmpty) ? null : normSecret;
    if (onSetTraktCredentials != null) {
      await onSetTraktCredentials!(clientId: effId, clientSecret: effSecret);
    }
    if (_canUseRust) {
      try {
        await rust_api.setTraktCredentials(
          clientId: effId,
          clientSecret: effSecret,
        );
      } catch (_) {}
    }
  }

  Future<void> setSimklCredentials({
    String? clientId,
    String? accessToken,
  }) async {
    final normId = clientId?.trim();
    final normToken = accessToken?.trim();
    if (_canUseRust) {
      try {
        await rust_api.setSimklCredentials(
          clientId: (normId == null || normId.isEmpty) ? null : normId,
          accessToken: (normToken == null || normToken.isEmpty)
              ? null
              : normToken,
        );
      } catch (_) {}
    }
  }
}

final scrobblerSettingsStoreProvider = Provider<ScrobblerSettingsStore>(
  (ref) => const ScrobblerSettingsStore(),
);

final scrobblerSettingsProvider =
    NotifierProvider<ScrobblerSettingsNotifier, ScrobblerSettings>(
      ScrobblerSettingsNotifier.new,
    );

class ScrobblerSettingsNotifier extends Notifier<ScrobblerSettings> {
  Future<void>? _hydrateFuture;
  bool _hydrated = false;

  @override
  ScrobblerSettings build() {
    _hydrated = false;
    _hydrateFuture = _hydrate();
    return const ScrobblerSettings();
  }

  Future<void> ensureHydrated() async {
    if (_hydrated) return;
    final pending = _hydrateFuture;
    if (pending != null) {
      await pending;
    }
  }

  Future<void> _hydrate() async {
    try {
      final loaded = await ref.read(scrobblerSettingsStoreProvider).load();
      if (!ref.mounted) return;
      state = loaded;
    } finally {
      _hydrated = true;
    }
  }

  Future<void> updateConfig({
    bool? autoScrobble,
    String? bangumiUsername,
  }) async {
    final next = state.copyWith(
      autoScrobble: autoScrobble,
      bangumiUsername: bangumiUsername,
    );
    state = next;
    await ref.read(scrobblerSettingsStoreProvider).saveConfig(next);
  }

  Future<void> saveCredentials({
    required String bangumiUsername,
    String? bangumiToken,
    String? traktClientId,
    String? traktClientSecret,
    String? simklClientId,
    String? simklAccessToken,
  }) async {
    final store = ref.read(scrobblerSettingsStoreProvider);
    final core = ref.read(firaCoreProvider);
    var next = state.copyWith(bangumiUsername: bangumiUsername.trim());

    if (bangumiToken != null && bangumiToken.trim().isNotEmpty) {
      await store.setBangumiToken(bangumiToken.trim());
      next = next.copyWith(
        hasBangumiToken: true,
        bangumiTokenMask: maskScrobblerSecret(bangumiToken),
      );
    }
    final hasNewTraktId =
        traktClientId != null && traktClientId.trim().isNotEmpty;
    final hasNewTraktSecret =
        traktClientSecret != null && traktClientSecret.trim().isNotEmpty;
    if (hasNewTraktId || hasNewTraktSecret) {
      await store.setTraktCredentials(
        clientId: hasNewTraktId ? traktClientId.trim() : null,
        clientSecret: hasNewTraktSecret ? traktClientSecret.trim() : null,
      );
      next = next.copyWith(
        hasTraktClientId: hasNewTraktId ? true : null,
        traktClientIdMask: hasNewTraktId
            ? maskScrobblerSecret(traktClientId)
            : null,
        hasTraktClientSecret: hasNewTraktSecret ? true : null,
        traktClientSecretMask: hasNewTraktSecret
            ? maskScrobblerSecret(traktClientSecret)
            : null,
      );
    }
    final hasNewSimklId =
        simklClientId != null && simklClientId.trim().isNotEmpty;
    final hasNewSimklToken =
        simklAccessToken != null && simklAccessToken.trim().isNotEmpty;
    if (hasNewSimklId || hasNewSimklToken) {
      if (core is FiraLibraryBridgeHooks ||
          (store.useNativeKeychain && RustLib.instance.initialized)) {
        try {
          await core.setSimklCredentials(
            clientId: hasNewSimklId ? simklClientId.trim() : null,
            accessToken: hasNewSimklToken ? simklAccessToken.trim() : null,
          );
        } catch (_) {}
      } else {
        await store.setSimklCredentials(
          clientId: hasNewSimklId ? simklClientId.trim() : null,
          accessToken: hasNewSimklToken ? simklAccessToken.trim() : null,
        );
      }
      next = next.copyWith(
        hasSimklClientId: hasNewSimklId ? true : null,
        simklClientIdMask: hasNewSimklId
            ? maskScrobblerSecret(simklClientId)
            : null,
        hasSimklAccessToken: hasNewSimklToken ? true : null,
        simklTokenMask: hasNewSimklToken
            ? maskScrobblerSecret(simklAccessToken)
            : null,
      );
    }
    state = next;
    await store.saveConfig(next);
  }

  Future<void> markTraktAuthorized() async {
    final next = state.copyWith(hasTraktAccessToken: true);
    state = next;
    await ref.read(scrobblerSettingsStoreProvider).saveConfig(next);
  }

  Future<void> clearBangumiToken() async {
    final store = ref.read(scrobblerSettingsStoreProvider);
    await store.setBangumiToken(null);
    final next = state.copyWith(hasBangumiToken: false, bangumiTokenMask: '');
    state = next;
    await store.saveConfig(next);
  }

  Future<void> clearTraktClientId() async {
    final store = ref.read(scrobblerSettingsStoreProvider);
    await store.setTraktCredentials(clientId: null, clientSecret: null);
    final next = state.copyWith(
      hasTraktClientId: false,
      hasTraktClientSecret: false,
      hasTraktAccessToken: false,
      traktClientIdMask: '',
      traktClientSecretMask: '',
    );
    state = next;
    await store.saveConfig(next);
  }

  Future<void> clearSimklCredentials() async {
    final store = ref.read(scrobblerSettingsStoreProvider);
    final core = ref.read(firaCoreProvider);
    if (core is FiraLibraryBridgeHooks ||
        (store.useNativeKeychain && RustLib.instance.initialized)) {
      try {
        await core.setSimklCredentials(clientId: null, accessToken: null);
      } catch (_) {}
    } else {
      await store.setSimklCredentials(clientId: null, accessToken: null);
    }
    final next = state.copyWith(
      hasSimklClientId: false,
      hasSimklAccessToken: false,
      simklClientIdMask: '',
      simklTokenMask: '',
    );
    state = next;
    await store.saveConfig(next);
  }
}
