// Trakt.tv & Bangumi.tv Watch Sync Settings Card (`SCB-01` client UI).
//
// Security invariant: Tokens & Client IDs are stored EXCLUSIVELY in the Rust OS
// keychain via FRB (`setBangumiScrobblerToken` / `setTraktCredentials`) and are
// NEVER persisted to plaintext JSON or logged. When `fira_bridge` is unavailable
// (pure-Dart widget tests), secrets stay in-memory only.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../rust/api.dart' as rust_api;
import '../../rust/frb_generated.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

/// Masks sensitive tokens for safe UI rendering (never reveals full secret).
String maskScrobblerSecret(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.length <= 4) return '••••';
  return '••••••••${trimmed.substring(trimmed.length - 4)}';
}

/// Non-sensitive Bangumi / Trakt scrobbler preferences + boolean keychain status.
@immutable
class ScrobblerSettings {
  const ScrobblerSettings({
    this.autoScrobble = true,
    this.bangumiUsername = '',
    this.hasBangumiToken = false,
    this.hasTraktClientId = false,
    this.bangumiTokenMask = '',
    this.traktClientIdMask = '',
  });

  /// Automatically mark episode/movie watched once playback crosses 85%.
  final bool autoScrobble;
  final String bangumiUsername;

  /// Boolean credential presence flags (mirrors `ScrobblerCredentialStatusDto`).
  final bool hasBangumiToken;
  final bool hasTraktClientId;

  /// Optional in-memory masked hint (e.g. `••••••••1234`); never written to disk.
  final String bangumiTokenMask;
  final String traktClientIdMask;

  bool get hasBangumi => hasBangumiToken;
  bool get hasTrakt => hasTraktClientId;
  bool get isAnyConfigured => hasBangumiToken || hasTraktClientId;

  ScrobblerSettings copyWith({
    bool? autoScrobble,
    String? bangumiUsername,
    bool? hasBangumiToken,
    bool? hasTraktClientId,
    String? bangumiTokenMask,
    String? traktClientIdMask,
  }) => ScrobblerSettings(
    autoScrobble: autoScrobble ?? this.autoScrobble,
    bangumiUsername: bangumiUsername ?? this.bangumiUsername,
    hasBangumiToken: hasBangumiToken ?? this.hasBangumiToken,
    hasTraktClientId: hasTraktClientId ?? this.hasTraktClientId,
    bangumiTokenMask: bangumiTokenMask ?? this.bangumiTokenMask,
    traktClientIdMask: traktClientIdMask ?? this.traktClientIdMask,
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
      'hasTraktClientId: $hasTraktClientId)';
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
  });

  final Future<Directory> Function()? directoryProvider;
  final bool memoryOnly;
  final bool useNativeKeychain;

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
            traktEnabled: settings.hasTraktClientId && settings.autoScrobble,
            bangumiEnabled: settings.hasBangumiToken && settings.autoScrobble,
            simklEnabled: false,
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
  Future<void> setTraktClientId(String? clientId) async {
    final normalized = clientId?.trim();
    if (_canUseRust) {
      try {
        await rust_api.setTraktCredentials(
          clientId: (normalized == null || normalized.isEmpty)
              ? null
              : normalized,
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
  }) async {
    final store = ref.read(scrobblerSettingsStoreProvider);
    var next = state.copyWith(bangumiUsername: bangumiUsername.trim());

    if (bangumiToken != null && bangumiToken.trim().isNotEmpty) {
      await store.setBangumiToken(bangumiToken.trim());
      next = next.copyWith(
        hasBangumiToken: true,
        bangumiTokenMask: maskScrobblerSecret(bangumiToken),
      );
    }
    if (traktClientId != null && traktClientId.trim().isNotEmpty) {
      await store.setTraktClientId(traktClientId.trim());
      next = next.copyWith(
        hasTraktClientId: true,
        traktClientIdMask: maskScrobblerSecret(traktClientId),
      );
    }
    state = next;
    await store.saveConfig(next);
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
    await store.setTraktClientId(null);
    final next = state.copyWith(hasTraktClientId: false, traktClientIdMask: '');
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
  bool _obscureTokens = true;

  @override
  void initState() {
    super.initState();
    final initial = ref.read(scrobblerSettingsProvider);
    _bgmUserCtrl = TextEditingController(text: initial.bangumiUsername);
    _bgmTokenCtrl = TextEditingController();
    _traktIdCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _bgmUserCtrl.dispose();
    _bgmTokenCtrl.dispose();
    _traktIdCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await ref
        .read(scrobblerSettingsProvider.notifier)
        .saveCredentials(
          bangumiUsername: _bgmUserCtrl.text,
          bangumiToken: _bgmTokenCtrl.text,
          traktClientId: _traktIdCtrl.text,
        );
    _bgmTokenCtrl.clear();
    _traktIdCtrl.clear();
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(l10n.scrobblerSaved)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final settings = ref.watch(scrobblerSettingsProvider);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(FiraSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.sync_alt_rounded, color: colors.flameGold),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    l10n.scrobblerTitle,
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (settings.isAnyConfigured)
                  TechBadge(
                    label: l10n.scrobblerConfiguredBadge,
                    tone: TechBadgeTone.gold,
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              l10n.scrobblerSubtitle,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),

            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.scrobblerAutoToggle),
              subtitle: Text(l10n.scrobblerThresholdNote),
              value: settings.autoScrobble,
              onChanged: (v) => ref
                  .read(scrobblerSettingsProvider.notifier)
                  .updateConfig(autoScrobble: v),
            ),
            const Divider(height: FiraSpacing.lg),

            Text(
              l10n.scrobblerBangumiSection,
              style: textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.accent,
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              key: const Key('scrobbler_bgm_username'),
              controller: _bgmUserCtrl,
              decoration: InputDecoration(
                labelText: l10n.scrobblerBangumiUsername,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              key: const Key('scrobbler_bgm_token'),
              controller: _bgmTokenCtrl,
              obscureText: _obscureTokens,
              decoration: InputDecoration(
                labelText: l10n.scrobblerBangumiToken,
                hintText: settings.hasBangumi
                    ? (settings.bangumiTokenMask.isNotEmpty
                        ? settings.bangumiTokenMask
                        : '••••••••')
                    : null,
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
            const SizedBox(height: FiraSpacing.md),

            Text(
              l10n.scrobblerTraktSection,
              style: textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.cinemaCyan,
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              key: const Key('scrobbler_trakt_client_id'),
              controller: _traktIdCtrl,
              obscureText: _obscureTokens,
              decoration: InputDecoration(
                labelText: l10n.scrobblerTraktClientId,
                hintText: settings.hasTrakt
                    ? (settings.traktClientIdMask.isNotEmpty
                        ? settings.traktClientIdMask
                        : '••••••••')
                    : null,
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: settings.hasTrakt
                    ? IconButton(
                        onPressed: () => ref
                            .read(scrobblerSettingsProvider.notifier)
                            .clearTraktClientId(),
                        icon: const Icon(Icons.clear_rounded, size: 18),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: FiraSpacing.md),

            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                key: const Key('scrobbler_save_btn'),
                onPressed: _save,
                icon: const Icon(Icons.save_rounded, size: 18),
                label: Text(l10n.serverSave),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
