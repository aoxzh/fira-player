// Keychain credential configuration card for Online Subtitles (ENR-05),
// AI Bilingual Subtitle Translator (ENR-06), and DanDanPlay Danmaku (ENR-07).
//
// Security invariant: secrets are sent strictly to Rust OS keychain FRB APIs
// (`setOpensubtitlesApiKey`, `setDandanplayCredentials`, `setAiTranslatorApiKey`).
// Only non-sensitive boolean presence flags are mirrored to the SQLite settings table.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'auto_sync_controller.dart';
import 'scrobbler_settings_card.dart';
import 'settings_card_primitives.dart';

/// Non-sensitive boolean presence state for media integration keychain secrets.
@immutable
class MediaIntegrationsStatus {
  const MediaIntegrationsStatus({
    this.hasOpensubtitlesKey = false,
    this.hasDandanplayCredentials = false,
    this.hasAiTranslatorKey = false,
  });

  final bool hasOpensubtitlesKey;
  final bool hasDandanplayCredentials;
  final bool hasAiTranslatorKey;

  MediaIntegrationsStatus copyWith({
    bool? hasOpensubtitlesKey,
    bool? hasDandanplayCredentials,
    bool? hasAiTranslatorKey,
  }) => MediaIntegrationsStatus(
    hasOpensubtitlesKey: hasOpensubtitlesKey ?? this.hasOpensubtitlesKey,
    hasDandanplayCredentials:
        hasDandanplayCredentials ?? this.hasDandanplayCredentials,
    hasAiTranslatorKey: hasAiTranslatorKey ?? this.hasAiTranslatorKey,
  );
}

final mediaIntegrationsProvider =
    NotifierProvider<MediaIntegrationsNotifier, MediaIntegrationsStatus>(
      MediaIntegrationsNotifier.new,
    );

class MediaIntegrationsNotifier extends Notifier<MediaIntegrationsStatus> {
  static const _kOpensubtitles = 'integrations.opensubtitles.configured';
  static const _kDandanplay = 'integrations.dandanplay.configured';
  static const _kAiTranslator = 'integrations.ai_translator.configured';
  bool _hydrated = false;

  @override
  MediaIntegrationsStatus build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(_hydrate());
    }
    return const MediaIntegrationsStatus();
  }

  Future<void> _hydrate() async {
    try {
      final core = ref.read(firaCoreProvider);
      final os = await core.getSetting(_kOpensubtitles);
      final dd = await core.getSetting(_kDandanplay);
      final ai = await core.getSetting(_kAiTranslator);
      state = MediaIntegrationsStatus(
        hasOpensubtitlesKey: os == 'true' || os == '1',
        hasDandanplayCredentials: dd == 'true' || dd == '1',
        hasAiTranslatorKey: ai == 'true' || ai == '1',
      );
    } catch (_) {}
  }

  Future<void> setOpensubtitlesApiKey(String? apiKey) async {
    final normalized = apiKey?.trim();
    final hasKey = normalized != null && normalized.isNotEmpty;
    final core = ref.read(firaCoreProvider);
    await core.setOpensubtitlesApiKey(hasKey ? normalized : null);
    try {
      await core.setSetting(_kOpensubtitles, hasKey ? 'true' : 'false');
    } catch (_) {}
    state = state.copyWith(hasOpensubtitlesKey: hasKey);
  }

  Future<void> setDandanplayCredentials({
    String? appId,
    String? appSecret,
  }) async {
    final normId = appId?.trim() ?? '';
    final normSecret = appSecret?.trim() ?? '';
    final hasId = normId.isNotEmpty;
    final hasSecret = normSecret.isNotEmpty;
    if (hasId != hasSecret) {
      throw ArgumentError(
        'Both DanDanPlay App ID and App Secret are required together.',
      );
    }
    final hasCreds = hasId && hasSecret;
    final core = ref.read(firaCoreProvider);
    await core.setDandanplayCredentials(
      appId: hasCreds ? normId : null,
      appSecret: hasCreds ? normSecret : null,
    );
    try {
      await core.setSetting(_kDandanplay, hasCreds ? 'true' : 'false');
    } catch (_) {}
    state = state.copyWith(hasDandanplayCredentials: hasCreds);
  }

  Future<void> setAiTranslatorApiKey(String? apiKey) async {
    final normalized = apiKey?.trim();
    final hasKey = normalized != null && normalized.isNotEmpty;
    final core = ref.read(firaCoreProvider);
    await core.setAiTranslatorApiKey(hasKey ? normalized : null);
    try {
      await core.setSetting(_kAiTranslator, hasKey ? 'true' : 'false');
    } catch (_) {}
    state = state.copyWith(hasAiTranslatorKey: hasKey);
  }
}

/// Settings card managing OpenSubtitles, DanDanPlay, and AI Translator keys.
class MediaIntegrationsCard extends ConsumerWidget {
  const MediaIntegrationsCard({super.key});

  Future<void> _showSingleSecretDialog(
    BuildContext context, {
    required String title,
    required String hint,
    required bool hasExisting,
    required Future<void> Function(String? secret) onSave,
  }) async {
    final l10n = AppLocalizations.of(context);
    final result = await showDialog<String?>(
      context: context,
      builder: (_) => _SingleSecretDialog(
        title: title,
        hint: hint,
        hasExisting: hasExisting,
      ),
    );
    if (result == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await onSave(result.isEmpty ? null : result);
      if (!context.mounted) return;
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            result.isEmpty
                ? l10n.integrationsCredentialCleared
                : l10n.integrationsSavedToKeychain,
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      messenger?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _showDandanplayDialog(
    BuildContext context, {
    required bool hasExisting,
    required Future<void> Function(String? appId, String? appSecret) onSave,
  }) async {
    final l10n = AppLocalizations.of(context);
    final result = await showDialog<(String, String)?>(
      context: context,
      builder: (_) => _DandanplayCredentialsDialog(
        hasExisting: hasExisting,
      ),
    );
    if (result == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final clear = result.$1.isEmpty && result.$2.isEmpty;
    if (!clear && (result.$1.isEmpty || result.$2.isEmpty)) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(l10n.integrationsDandanplayBothRequired),
        ),
      );
      return;
    }
    try {
      await onSave(clear ? null : result.$1, clear ? null : result.$2);
      if (!context.mounted) return;
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            clear
                ? l10n.integrationsDandanplayCleared
                : l10n.integrationsSavedToKeychain,
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      messenger?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _syncTraktPlaybackProgress(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final locale = Localizations.localeOf(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final report = await ref
          .read(autoSyncControllerProvider.notifier)
          .syncTraktPlaybackNow();
      if (!context.mounted) return;
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            _integrationsLocaleText(
              locale,
              en: 'Trakt playback synced: ${report.pulled} pulled, ${report.matched} matched, ${report.updated} updated',
              zhHans:
                  'Trakt 续播进度已同步：拉取 ${report.pulled} 条，匹配 ${report.matched} 条，更新 ${report.updated} 条',
              zhHant:
                  'Trakt 續播進度已同步：拉取 ${report.pulled} 筆，比對 ${report.matched} 筆，更新 ${report.updated} 筆',
              ja: 'Trakt 再生進捗を同期しました：取得 ${report.pulled} 件、一致 ${report.matched} 件、更新 ${report.updated} 件',
            ),
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      messenger?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  String _formatTraktPlaybackSubtitle(
    Locale locale,
    AutoSyncState autoSync,
    bool linked,
  ) {
    if (autoSync.syncingTraktPlayback) {
      return _integrationsLocaleText(
        locale,
        en: 'Syncing Trakt /sync/playback resume points…',
        zhHans: '正在同步 Trakt 续播断点…',
        zhHant: '正在同步 Trakt 續播斷點…',
        ja: 'Trakt の再生進捗を同期中…',
      );
    }
    if (autoSync.lastTraktError != null &&
        autoSync.lastTraktError!.isNotEmpty) {
      return _integrationsLocaleText(
        locale,
        en: 'Last sync failed: ${autoSync.lastTraktError}',
        zhHans: '上次同步失败：${autoSync.lastTraktError}',
        zhHant: '上次同步失敗：${autoSync.lastTraktError}',
        ja: '前回の同期エラー：${autoSync.lastTraktError}',
      );
    }
    final report = autoSync.lastTraktPlaybackReport;
    if (report != null) {
      return _integrationsLocaleText(
        locale,
        en: 'Last sync: ${report.pulled} pulled · ${report.matched} matched · ${report.updated} updated',
        zhHans:
            '上次同步：拉取 ${report.pulled} · 匹配 ${report.matched} · 更新 ${report.updated}',
        zhHant:
            '上次同步：拉取 ${report.pulled} · 比對 ${report.matched} · 更新 ${report.updated}',
        ja: '前回同期：取得 ${report.pulled} ・ 一致 ${report.matched} ・ 更新 ${report.updated}',
      );
    }
    if (linked) {
      return _integrationsLocaleText(
        locale,
        en: 'Two-way /sync/playback resume progress sync (also runs automatically on startup & resume).',
        zhHans: '双向同步 Trakt /sync/playback 续播断点（启动与恢复前台时也会自动同步）。',
        zhHant: '雙向同步 Trakt /sync/playback 續播斷點（啟動與返回前景時也會自動同步）。',
        ja: 'Trakt /sync/playback 再生進捗を双方向同期（起動・復帰時にも自動実行）。',
      );
    }
    return _integrationsLocaleText(
      locale,
      en: 'Link Trakt.tv in Watch Sync below to sync in-progress resume timestamps across devices.',
      zhHans: '在下方「观影记录同步」授权 Trakt.tv 后，即可跨设备同步未看完续播进度。',
      zhHant: '在下方「觀影紀錄同步」授權 Trakt.tv 後，即可跨裝置同步未看完續播進度。',
      ja: '下の視聴記録同期で Trakt.tv を連携すると、途中再生位置をデバイス間で同期できます。',
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final status = ref.watch(mediaIntegrationsProvider);
    final notifier = ref.read(mediaIntegrationsProvider.notifier);
    final scrobbler = ref.watch(scrobblerSettingsProvider);
    final autoSync = ref.watch(autoSyncControllerProvider);

    return SettingsCardSurface(
      key: const Key('media_integrations_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.subtitles_outlined,
            title: l10n.integrationsCardTitle,
            subtitle: l10n.integrationsCardSubtitle,
          ),
          const SizedBox(height: FiraSpacing.md),
          SettingsGroupContainer(
            children: [
              SettingsInteractiveRow(
                key: const Key('settings_opensubtitles_tile'),
                icon: Icons.closed_caption_outlined,
                title: 'OpenSubtitles API Key',
                subtitle: l10n.integrationsOpensubtitlesSubtitle,
                badge: status.hasOpensubtitlesKey
                    ? FiraMetaTag(label: l10n.scrobblerConfiguredBadge)
                    : null,
                trailing: OutlinedButton(
                  key: const Key('settings_opensubtitles_btn'),
                  onPressed: () => _showSingleSecretDialog(
                    context,
                    title: 'OpenSubtitles API Key',
                    hint: 'OpenSubtitles REST v1 API Key',
                    hasExisting: status.hasOpensubtitlesKey,
                    onSave: notifier.setOpensubtitlesApiKey,
                  ),
                  child: Text(l10n.integrationsConfigureBtn),
                ),
              ),
              SettingsInteractiveRow(
                key: const Key('settings_dandanplay_tile'),
                icon: Icons.chat_bubble_outline_rounded,
                title: l10n.integrationsDandanplayTitle,
                subtitle: l10n.integrationsDandanplaySubtitle,
                badge: status.hasDandanplayCredentials
                    ? FiraMetaTag(label: l10n.scrobblerConfiguredBadge)
                    : null,
                trailing: OutlinedButton(
                  key: const Key('settings_dandanplay_btn'),
                  onPressed: () => _showDandanplayDialog(
                    context,
                    hasExisting: status.hasDandanplayCredentials,
                    onSave: (id, secret) => notifier.setDandanplayCredentials(
                      appId: id,
                      appSecret: secret,
                    ),
                  ),
                  child: Text(l10n.integrationsConfigureBtn),
                ),
              ),
              SettingsInteractiveRow(
                key: const Key('settings_ai_translator_tile'),
                icon: Icons.translate_rounded,
                title: l10n.integrationsAiTranslatorTitle,
                subtitle: l10n.integrationsAiTranslatorSubtitle,
                badge: status.hasAiTranslatorKey
                    ? FiraMetaTag(label: l10n.scrobblerConfiguredBadge)
                    : null,
                trailing: OutlinedButton(
                  key: const Key('settings_ai_translator_btn'),
                  onPressed: () => _showSingleSecretDialog(
                    context,
                    title: l10n.integrationsAiTranslatorDialogTitle,
                    hint: 'OpenAI-compatible / DeepL / Gemini API Key',
                    hasExisting: status.hasAiTranslatorKey,
                    onSave: notifier.setAiTranslatorApiKey,
                  ),
                  child: Text(l10n.integrationsConfigureBtn),
                ),
              ),
              Padding(
                key: const Key('settings_trakt_playback_sync_tile'),
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.sm + 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SettingsIconBadge(
                          icon: Icons.sync_rounded,
                          iconSize: 20,
                        ),
                        const SizedBox(width: FiraSpacing.sm + 2),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: FiraSpacing.xs,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    _integrationsLocaleText(
                                      locale,
                                      en: 'Trakt Playback Progress',
                                      zhHans: 'Trakt 续播进度同步',
                                      zhHant: 'Trakt 續播進度同步',
                                      ja: 'Trakt 再生進捗同期',
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                  if (scrobbler.hasTraktAccessToken)
                                    FiraMetaTag(
                                      label: l10n.scrobblerOauthLinkedBadge,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                _formatTraktPlaybackSubtitle(
                                  locale,
                                  autoSync,
                                  scrobbler.hasTraktAccessToken,
                                ),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color:
                                          context.firaColors.onSurfaceVariant,
                                      height: 1.35,
                                    ),
                              ),
                              const SizedBox(height: FiraSpacing.sm),
                              OutlinedButton.icon(
                                key: const Key(
                                  'settings_trakt_sync_playback_btn',
                                ),
                                onPressed: autoSync.syncingTraktPlayback
                                    ? null
                                    : () => _syncTraktPlaybackProgress(
                                        context,
                                        ref,
                                      ),
                                icon: autoSync.syncingTraktPlayback
                                    ? const SizedBox.square(
                                        dimension: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.sync_rounded, size: 16),
                                label: Text(
                                  _integrationsLocaleText(
                                    locale,
                                    en: 'Sync Playback Progress',
                                    zhHans: '同步续播进度',
                                    zhHant: '同步續播進度',
                                    ja: '再生進捗を同期',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _integrationsLocaleText(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => switch (locale.languageCode.toLowerCase()) {
  'ja' => ja,
  'zh' =>
    (locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK')
        ? zhHant
        : zhHans,
  _ => en,
};

class _SingleSecretDialog extends StatefulWidget {
  const _SingleSecretDialog({
    required this.title,
    required this.hint,
    required this.hasExisting,
  });

  final String title;
  final String hint;
  final bool hasExisting;

  @override
  State<_SingleSecretDialog> createState() => _SingleSecretDialogState();
}

class _SingleSecretDialogState extends State<_SingleSecretDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.integrationsKeychainNote,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: FiraSpacing.md),
          TextField(
            key: const Key('integration_secret_input'),
            controller: _ctrl,
            obscureText: true,
            decoration: InputDecoration(
              hintText: widget.hint,
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        if (widget.hasExisting)
          TextButton(
            key: const Key('integration_secret_clear_btn'),
            onPressed: () => Navigator.of(context).pop(''),
            child: Text(l10n.commonClear),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.serverCancel),
        ),
        FilledButton(
          key: const Key('integration_secret_save_btn'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}

class _DandanplayCredentialsDialog extends StatefulWidget {
  const _DandanplayCredentialsDialog({
    required this.hasExisting,
  });

  final bool hasExisting;

  @override
  State<_DandanplayCredentialsDialog> createState() =>
      _DandanplayCredentialsDialogState();
}

class _DandanplayCredentialsDialogState
    extends State<_DandanplayCredentialsDialog> {
  final TextEditingController _appIdCtrl = TextEditingController();
  final TextEditingController _appSecretCtrl = TextEditingController();
  String? _validationError;

  @override
  void dispose() {
    _appIdCtrl.dispose();
    _appSecretCtrl.dispose();
    super.dispose();
  }

  void _submit(AppLocalizations l10n) {
    final id = _appIdCtrl.text.trim();
    final secret = _appSecretCtrl.text.trim();
    if (id.isEmpty != secret.isEmpty) {
      setState(() {
        _validationError = l10n.integrationsDandanplayPartialError;
      });
      return;
    }
    if (id.isEmpty && secret.isEmpty) {
      setState(() {
        _validationError = l10n.integrationsDandanplayEmptyError;
      });
      return;
    }
    Navigator.of(context).pop((id, secret));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    return AlertDialog(
      title: Text(l10n.integrationsDandanplayDialogTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.integrationsDandanplayDialogNote,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: FiraSpacing.md),
          TextField(
            key: const Key('dandanplay_appid_input'),
            controller: _appIdCtrl,
            onChanged: (_) {
              if (_validationError != null) {
                setState(() => _validationError = null);
              }
            },
            decoration: const InputDecoration(
              labelText: 'App ID',
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          TextField(
            key: const Key('dandanplay_secret_input'),
            controller: _appSecretCtrl,
            obscureText: true,
            onChanged: (_) {
              if (_validationError != null) {
                setState(() => _validationError = null);
              }
            },
            decoration: const InputDecoration(
              labelText: 'App Secret',
              isDense: true,
              border: OutlineInputBorder(),
            ),
          ),
          if (_validationError != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Text(
              _validationError!,
              key: const Key('dandanplay_validation_error'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.danger,
              ),
            ),
          ],
        ],
      ),
      actions: [
        if (widget.hasExisting)
          TextButton(
            key: const Key('dandanplay_clear_btn'),
            onPressed: () => Navigator.of(context).pop(('', '')),
            child: Text(l10n.commonClear),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.serverCancel),
        ),
        FilledButton(
          key: const Key('dandanplay_save_btn'),
          onPressed: () => _submit(l10n),
          child: Text(l10n.commonSave),
        ),
      ],
    );
  }
}
