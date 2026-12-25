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
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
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
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final result = await showDialog<String?>(
      context: context,
      builder: (_) => _SingleSecretDialog(
        title: title,
        hint: hint,
        hasExisting: hasExisting,
        zh: zh,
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
                ? (zh ? '已清除凭据' : 'Credential cleared')
                : (zh ? '已安全保存到系统钥匙串' : 'Saved securely to keychain'),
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
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final result = await showDialog<(String, String)?>(
      context: context,
      builder: (_) => _DandanplayCredentialsDialog(
        hasExisting: hasExisting,
        zh: zh,
      ),
    );
    if (result == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final clear = result.$1.isEmpty && result.$2.isEmpty;
    if (!clear && (result.$1.isEmpty || result.$2.isEmpty)) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            zh
                ? '请同时填写 App ID 和 App Secret'
                : 'Both App ID and App Secret are required',
          ),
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
                ? (zh ? '已清除弹弹Play凭据' : 'DanDanPlay credentials cleared')
                : (zh ? '已安全保存到系统钥匙串' : 'Saved securely to keychain'),
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      messenger?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final status = ref.watch(mediaIntegrationsProvider);
    final notifier = ref.read(mediaIntegrationsProvider.notifier);

    return SettingsCardSurface(
      key: const Key('media_integrations_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.subtitles_outlined,
            tint: colors.cinemaCyan,
            title: zh
                ? '字幕、弹幕与 AI 翻译钥匙串凭据'
                : 'Subtitles, Danmaku & AI Translator Keys',
            subtitle: zh
                ? '按需配置 OpenSubtitles、弹弹Play 与 AI 双语字幕翻译密钥，均存入系统加密钥匙串。'
                : 'Optional OS-keychain credentials for OpenSubtitles search, DanDanPlay hash matching, and AI bilingual subtitle translation.',
          ),
          const SizedBox(height: FiraSpacing.md),
          SettingsGroupContainer(
            children: [
              SettingsInteractiveRow(
                key: const Key('settings_opensubtitles_tile'),
                icon: Icons.closed_caption_outlined,
                tint: colors.accent,
                title: 'OpenSubtitles API Key',
                subtitle: zh
                    ? '在线匹配下载多语言外挂字幕（ENR-05）'
                    : 'Online 64-bit hash & title subtitle search (ENR-05)',
                badge: status.hasOpensubtitlesKey
                    ? TechBadge(
                        label: zh ? '已配置' : 'CONFIGURED',
                        tone: TechBadgeTone.gold,
                      )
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
                  child: Text(zh ? '配置' : 'Configure'),
                ),
              ),
              SettingsInteractiveRow(
                key: const Key('settings_dandanplay_tile'),
                icon: Icons.chat_bubble_outline_rounded,
                tint: colors.flameGold,
                title: zh ? '弹弹Play (DanDanPlay)' : 'DanDanPlay Credentials',
                subtitle: zh
                    ? '视频哈希自动匹配番剧弹幕（ENR-07）'
                    : 'Hash-based danmaku auto-matching (ENR-07)',
                badge: status.hasDandanplayCredentials
                    ? TechBadge(
                        label: zh ? '已配置' : 'CONFIGURED',
                        tone: TechBadgeTone.gold,
                      )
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
                  child: Text(zh ? '配置' : 'Configure'),
                ),
              ),
              SettingsInteractiveRow(
                key: const Key('settings_ai_translator_tile'),
                icon: Icons.translate_rounded,
                tint: colors.cinemaCyan,
                title: zh ? 'AI 双语字幕翻译密钥' : 'AI Translator API Key',
                subtitle: zh
                    ? '支持 ASS/SRT/VTT 远端与本地双语字幕实时缓存翻译（ENR-06）'
                    : 'Bilingual ASS/SRT/VTT translation with SQLite cache (ENR-06)',
                badge: status.hasAiTranslatorKey
                    ? TechBadge(
                        label: zh ? '已配置' : 'CONFIGURED',
                        tone: TechBadgeTone.gold,
                      )
                    : null,
                trailing: OutlinedButton(
                  key: const Key('settings_ai_translator_btn'),
                  onPressed: () => _showSingleSecretDialog(
                    context,
                    title: zh ? 'AI 双语字幕翻译 API Key' : 'AI Translator API Key',
                    hint: 'OpenAI-compatible / DeepL / Gemini API Key',
                    hasExisting: status.hasAiTranslatorKey,
                    onSave: notifier.setAiTranslatorApiKey,
                  ),
                  child: Text(zh ? '配置' : 'Configure'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SingleSecretDialog extends StatefulWidget {
  const _SingleSecretDialog({
    required this.title,
    required this.hint,
    required this.hasExisting,
    required this.zh,
  });

  final String title;
  final String hint;
  final bool hasExisting;
  final bool zh;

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
    final zh = widget.zh;
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            zh
                ? '密钥仅加密写入本机系统钥匙串，永不明文落盘。'
                : 'Stored encrypted in the OS keychain and never persisted in plaintext.',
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
            child: Text(zh ? '清除' : 'Clear'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton(
          key: const Key('integration_secret_save_btn'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text(zh ? '保存' : 'Save'),
        ),
      ],
    );
  }
}

class _DandanplayCredentialsDialog extends StatefulWidget {
  const _DandanplayCredentialsDialog({
    required this.hasExisting,
    required this.zh,
  });

  final bool hasExisting;
  final bool zh;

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

  void _submit() {
    final id = _appIdCtrl.text.trim();
    final secret = _appSecretCtrl.text.trim();
    if (id.isEmpty != secret.isEmpty) {
      setState(() {
        _validationError = widget.zh
            ? '请同时填写 App ID 和 App Secret，或全部留空后清除。'
            : 'Please provide both App ID and App Secret, or use Clear to remove.';
      });
      return;
    }
    if (id.isEmpty && secret.isEmpty) {
      setState(() {
        _validationError = widget.zh
            ? '请输入 App ID 和 App Secret。'
            : 'Enter both App ID and App Secret.';
      });
      return;
    }
    Navigator.of(context).pop((id, secret));
  }

  @override
  Widget build(BuildContext context) {
    final zh = widget.zh;
    final colors = context.firaColors;
    return AlertDialog(
      title: Text(zh ? '弹弹Play (DanDanPlay) 凭据' : 'DanDanPlay Credentials'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            zh
                ? '用于基于视频哈希自动精准匹配弹幕（凭据仅写入系统钥匙串）。'
                : 'Enables hash-based danmaku auto-matching (stored in OS keychain).',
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
            child: Text(zh ? '清除' : 'Clear'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton(
          key: const Key('dandanplay_save_btn'),
          onPressed: _submit,
          child: Text(zh ? '保存' : 'Save'),
        ),
      ],
    );
  }
}
