// Trakt.tv & Bangumi.tv Watch Sync Settings Card (`SCB-01` client UI).
//
// Security invariant: Tokens & Client IDs are stored EXCLUSIVELY in the Rust OS
// keychain via FRB (`setBangumiScrobblerToken` / `setTraktCredentials`) and are
// NEVER persisted to plaintext JSON or logged. When `fira_bridge` is unavailable
// (pure-Dart widget tests), secrets stay in-memory only.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../rust/api.dart' as rust_api;
import '../../rust/frb_generated.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'settings_card_primitives.dart';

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
///
/// Uses Rust FRB OS keychain APIs when `fira_bridge` is initialized; falls back
/// to non-sensitive JSON + in-memory secret flags in pure-Dart tests.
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

  /// Stores or clears Bangumi PAT strictly in the OS keychain (never plaintext JSON).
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

  /// Stores or clears Trakt Client ID strictly in the OS keychain (never plaintext JSON).
  Future<void> setTraktClientId(String? clientId) =>
      setTraktCredentials(clientId: clientId);

  /// Stores or clears Trakt Client ID & Client Secret strictly in the OS keychain.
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

  /// Stores or clears Simkl credentials strictly in the OS keychain (never plaintext JSON).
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
  @override
  ScrobblerSettings build() {
    unawaited(_hydrate());
    return const ScrobblerSettings();
  }

  Future<void> _hydrate() async {
    state = await ref.read(scrobblerSettingsStoreProvider).load();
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

/// Settings card for Trakt.tv & Bangumi.tv watch progress scrobbling.
class ScrobblerSettingsCard extends ConsumerStatefulWidget {
  const ScrobblerSettingsCard({super.key});

  @override
  ConsumerState<ScrobblerSettingsCard> createState() =>
      _ScrobblerSettingsCardState();
}

class _ScrobblerSettingsCardState extends ConsumerState<ScrobblerSettingsCard> {
  late final TextEditingController _bgmUserCtrl;
  late final TextEditingController _bgmTokenCtrl;
  late final TextEditingController _traktIdCtrl;
  late final TextEditingController _traktSecretCtrl;
  late final TextEditingController _simklIdCtrl;
  late final TextEditingController _simklTokenCtrl;
  bool _obscureTokens = true;
  bool _bgmUserEdited = false;
  String _lastSyncedBgmUser = '';
  bool _requestingDeviceCode = false;
  bool _pollingDeviceToken = false;
  bool _syncingTraktHistory = false;
  FiraTraktDeviceCode? _activeDeviceCode;
  String? _deviceAuthStatus;

  @override
  void initState() {
    super.initState();
    final initial = ref.read(scrobblerSettingsProvider);
    _lastSyncedBgmUser = initial.bangumiUsername;
    _bgmUserCtrl = TextEditingController(text: initial.bangumiUsername);
    _bgmTokenCtrl = TextEditingController();
    _traktIdCtrl = TextEditingController();
    _traktSecretCtrl = TextEditingController();
    _simklIdCtrl = TextEditingController();
    _simklTokenCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _bgmUserCtrl.dispose();
    _bgmTokenCtrl.dispose();
    _traktIdCtrl.dispose();
    _traktSecretCtrl.dispose();
    _simklIdCtrl.dispose();
    _simklTokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _flushPendingTraktInputs() async {
    if (_traktIdCtrl.text.trim().isEmpty &&
        _traktSecretCtrl.text.trim().isEmpty) {
      return;
    }
    await ref
        .read(scrobblerSettingsProvider.notifier)
        .saveCredentials(
          bangumiUsername: _bgmUserCtrl.text,
          traktClientId: _traktIdCtrl.text,
          traktClientSecret: _traktSecretCtrl.text,
        );
    _traktIdCtrl.clear();
    _traktSecretCtrl.clear();
  }

  Future<void> _save() async {
    await ref
        .read(scrobblerSettingsProvider.notifier)
        .saveCredentials(
          bangumiUsername: _bgmUserCtrl.text,
          bangumiToken: _bgmTokenCtrl.text,
          traktClientId: _traktIdCtrl.text,
          traktClientSecret: _traktSecretCtrl.text,
          simklClientId: _simklIdCtrl.text,
          simklAccessToken: _simklTokenCtrl.text,
        );
    _bgmUserEdited = false;
    _lastSyncedBgmUser = _bgmUserCtrl.text.trim();
    _bgmTokenCtrl.clear();
    _traktIdCtrl.clear();
    _traktSecretCtrl.clear();
    _simklIdCtrl.clear();
    _simklTokenCtrl.clear();
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(l10n.scrobblerSaved)));
  }

  Future<void> _startTraktDeviceAuth() async {
    if (_requestingDeviceCode) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _requestingDeviceCode = true;
      _deviceAuthStatus = null;
    });
    try {
      await _flushPendingTraktInputs();
      final code = await ref.read(firaCoreProvider).traktRequestDeviceCode();
      if (!mounted) return;
      setState(() {
        _activeDeviceCode = code;
        _deviceAuthStatus = l10n.scrobblerTraktDeviceHint;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _deviceAuthStatus = '$e');
    } finally {
      if (mounted) setState(() => _requestingDeviceCode = false);
    }
  }

  Future<void> _pollTraktDeviceToken() async {
    final code = _activeDeviceCode;
    if (code == null || _pollingDeviceToken) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _pollingDeviceToken = true);
    try {
      await _flushPendingTraktInputs();
      final poll = await ref
          .read(firaCoreProvider)
          .traktPollDeviceToken(code.deviceCode);
      if (!mounted) return;
      if (poll.authorized || poll.status == 'authorized') {
        await ref
            .read(scrobblerSettingsProvider.notifier)
            .markTraktAuthorized();
        if (!mounted) return;
        setState(() {
          _activeDeviceCode = null;
          _deviceAuthStatus = l10n.scrobblerTraktAuthSuccessDetail;
        });
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(l10n.scrobblerTraktAuthSuccessSnack),
          ),
        );
      } else if (poll.status == 'expired' || poll.status == 'denied') {
        setState(() {
          _activeDeviceCode = null;
          _deviceAuthStatus = l10n.scrobblerTraktAuthFailed(poll.status);
        });
      } else {
        setState(() {
          _deviceAuthStatus = l10n.scrobblerTraktAuthWaiting(poll.status);
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _deviceAuthStatus = '$e');
    } finally {
      if (mounted) setState(() => _pollingDeviceToken = false);
    }
  }

  Future<void> _syncTraktWatchedHistory() async {
    if (_syncingTraktHistory) return;
    setState(() => _syncingTraktHistory = true);
    try {
      final report = await ref.read(firaCoreProvider).traktSyncWatchedHistory();
      if (report.updated > 0) {
        ref.read(libraryRefreshTickProvider.notifier).bump();
      }
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final msg = l10n.scrobblerTraktSyncSummary(
        report.pulled,
        report.matched,
        report.updated,
      );
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(msg)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('$e')),
      );
    } finally {
      if (mounted) setState(() => _syncingTraktHistory = false);
    }
  }

  static String? _maskedHint(bool configured, String mask) =>
      configured ? (mask.isNotEmpty ? mask : '••••••••') : null;

  Widget _responsivePair(Widget first, Widget second) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth < 520
        ? Column(
            children: [first, const SizedBox(height: FiraSpacing.sm), second],
          )
        : Row(
            children: [
              Expanded(child: first),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(child: second),
            ],
          ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final settings = ref.watch(scrobblerSettingsProvider);
    if (!_bgmUserEdited && settings.bangumiUsername != _lastSyncedBgmUser) {
      _lastSyncedBgmUser = settings.bangumiUsername;
      _bgmUserCtrl.text = settings.bangumiUsername;
    }

    return SettingsCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.sync_alt_rounded,
            tint: colors.flameGold,
            title: l10n.scrobblerTitle,
            subtitle: l10n.scrobblerSubtitle,
            trailing: Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                if (settings.hasTraktAccessToken)
                  TechBadge(
                    label: l10n.scrobblerOauthLinkedBadge,
                    tone: TechBadgeTone.gold,
                  ),
                if (settings.isAnyConfigured)
                  TechBadge(
                    label: l10n.scrobblerConfiguredBadge,
                    tone: TechBadgeTone.gold,
                  ),
              ],
            ),
          ),

            SwitchListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.scrobblerAutoToggle),
              subtitle: Text(l10n.scrobblerThresholdNote),
              value: settings.autoScrobble,
              onChanged: (v) => ref
                  .read(scrobblerSettingsProvider.notifier)
                  .updateConfig(autoScrobble: v),
            ),
            const Divider(height: FiraSpacing.sm),

            Text(
              l10n.scrobblerBangumiSection,
              style: textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.accent,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            _responsivePair(
              TextField(
                key: const Key('scrobbler_bgm_username'),
                controller: _bgmUserCtrl,
                onChanged: (_) => _bgmUserEdited = true,
                decoration: InputDecoration(
                  labelText: l10n.scrobblerBangumiUsername,
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
              TextField(
                key: const Key('scrobbler_bgm_token'),
                controller: _bgmTokenCtrl,
                obscureText: _obscureTokens,
                decoration: InputDecoration(
                  labelText: l10n.scrobblerBangumiToken,
                  hintText: _maskedHint(
                    settings.hasBangumi,
                    settings.bangumiTokenMask,
                  ),
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        onPressed: () =>
                            setState(() => _obscureTokens = !_obscureTokens),
                        icon: Icon(
                          _obscureTokens
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 18,
                        ),
                      ),
                      if (settings.hasBangumi)
                        IconButton(
                          onPressed: () => ref
                              .read(scrobblerSettingsProvider.notifier)
                              .clearBangumiToken(),
                          icon: const Icon(Icons.clear_rounded, size: 18),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),

            Text(
              l10n.scrobblerTraktSection,
              style: textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.cinemaCyan,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            _responsivePair(
              TextField(
                key: const Key('scrobbler_trakt_client_id'),
                controller: _traktIdCtrl,
                obscureText: _obscureTokens,
                decoration: InputDecoration(
                  labelText: l10n.scrobblerTraktClientId,
                  hintText: _maskedHint(
                    settings.hasTraktClientId,
                    settings.traktClientIdMask,
                  ),
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
              TextField(
                key: const Key('scrobbler_trakt_client_secret'),
                controller: _traktSecretCtrl,
                obscureText: _obscureTokens,
                decoration: InputDecoration(
                  labelText: l10n.scrobblerTraktClientSecret,
                  hintText: _maskedHint(
                    settings.hasTraktClientSecret,
                    settings.traktClientSecretMask,
                  ),
                  isDense: true,
                  border: const OutlineInputBorder(),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: const Key('scrobbler_trakt_secret_toggle_btn'),
                        onPressed: () =>
                            setState(() => _obscureTokens = !_obscureTokens),
                        icon: Icon(
                          _obscureTokens
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 18,
                        ),
                      ),
                      if (settings.hasTrakt)
                        IconButton(
                          onPressed: () => ref
                              .read(scrobblerSettingsProvider.notifier)
                              .clearTraktClientId(),
                          icon: const Icon(Icons.clear_rounded, size: 18),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (_activeDeviceCode != null) ...[
              const SizedBox(height: FiraSpacing.sm),
              Container(
                key: const Key('scrobbler_trakt_device_box'),
                padding: const EdgeInsets.all(FiraSpacing.md),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant,
                  borderRadius: BorderRadius.circular(FiraRadius.md),
                  border: Border.all(color: colors.hairlineBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        SelectableText(
                          _activeDeviceCode!.userCode,
                          key: const Key('scrobbler_trakt_user_code'),
                          style: textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: 2,
                            color: colors.cinemaCyan,
                          ),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        IconButton(
                          tooltip: l10n.scrobblerCopyDeviceCodeTooltip,
                          onPressed: () {
                            Clipboard.setData(
                              ClipboardData(text: _activeDeviceCode!.userCode),
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 18),
                        ),
                      ],
                    ),
                    SelectableText(
                      _activeDeviceCode!.verificationUrl,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    Wrap(
                      spacing: FiraSpacing.sm,
                      children: [
                        FilledButton.tonalIcon(
                          key: const Key('scrobbler_trakt_poll_btn'),
                          onPressed: _pollingDeviceToken
                              ? null
                              : _pollTraktDeviceToken,
                          icon: _pollingDeviceToken
                              ? const SizedBox.square(
                                  dimension: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.verified_rounded, size: 17),
                          label: Text(l10n.scrobblerVerifyAuthBtn),
                        ),
                        TextButton(
                          key: const Key('scrobbler_trakt_cancel_auth_btn'),
                          onPressed: () => setState(() {
                            _activeDeviceCode = null;
                            _deviceAuthStatus = null;
                          }),
                          child: Text(l10n.serverCancel),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            if (_deviceAuthStatus != null) ...[
              const SizedBox(height: FiraSpacing.xs),
              Text(
                _deviceAuthStatus!,
                key: const Key('scrobbler_trakt_auth_status'),
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: FiraSpacing.sm),

            Row(
              children: [
                Text(
                  'Simkl',
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.flameGold,
                  ),
                ),
                const Spacer(),
                if (settings.hasSimkl)
                  TextButton(
                    key: const Key('scrobbler_simkl_clear_btn'),
                    onPressed: () => ref
                        .read(scrobblerSettingsProvider.notifier)
                        .clearSimklCredentials(),
                    child: Text(l10n.scrobblerClearSimklBtn),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            _responsivePair(
              TextField(
                key: const Key('scrobbler_simkl_client_id'),
                controller: _simklIdCtrl,
                obscureText: _obscureTokens,
                decoration: InputDecoration(
                  labelText: l10n.scrobblerSimklClientId,
                  hintText: _maskedHint(
                    settings.hasSimklClientId,
                    settings.simklClientIdMask,
                  ),
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
              TextField(
                key: const Key('scrobbler_simkl_token'),
                controller: _simklTokenCtrl,
                obscureText: _obscureTokens,
                decoration: InputDecoration(
                  labelText: l10n.scrobblerSimklAccessToken,
                  hintText: _maskedHint(
                    settings.hasSimklAccessToken,
                    settings.simklTokenMask,
                  ),
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),

            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  key: const Key('scrobbler_trakt_device_auth_btn'),
                  onPressed: _requestingDeviceCode
                      ? null
                      : _startTraktDeviceAuth,
                  icon: _requestingDeviceCode
                      ? const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.phonelink_lock_rounded, size: 17),
                  label: Text(l10n.scrobblerTraktDeviceAuthBtn),
                ),
                OutlinedButton.icon(
                  key: const Key('scrobbler_trakt_sync_history_btn'),
                  onPressed: _syncingTraktHistory
                      ? null
                      : _syncTraktWatchedHistory,
                  icon: _syncingTraktHistory
                      ? const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.history_rounded, size: 17),
                  label: Text(l10n.scrobblerTraktSyncHistoryBtn),
                ),
                FilledButton.icon(
                  key: const Key('scrobbler_save_btn'),
                  onPressed: _save,
                  icon: const Icon(Icons.save_rounded, size: 18),
                  label: Text(l10n.serverSave),
                ),
              ],
            ),
          ],
        ),
      );
  }
}
