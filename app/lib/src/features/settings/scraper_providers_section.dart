// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Optional BYOK metadata scraper provider keys (Fanart.tv v3, TheTVDB v4, OMDb).
// Plaintext keys are never displayed after saving and are explicitly excluded
// from plaintext settings backup exports.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'settings_card_primitives.dart';

/// Persisted SQLite setting keys for optional BYOK metadata scraper providers.
abstract final class ScraperProviderSettingKeys {
  static const String fanartApiKey = 'enrich.fanart_api_key';
  static const String tvdbApiKey = 'enrich.tvdb_api_key';
  static const String tvdbPin = 'enrich.tvdb_pin';
  static const String omdbApiKey = 'enrich.omdb_api_key';

  /// All BYOK scraper secret keys (strictly excluded from plaintext backups).
  static const Set<String> allSecretKeys = <String>{
    fanartApiKey,
    tvdbApiKey,
    tvdbPin,
    omdbApiKey,
  };
}

/// Non-sensitive boolean presence state for optional BYOK scraper providers.
@immutable
class ScraperProvidersConfigStatus {
  const ScraperProvidersConfigStatus({
    this.hasFanartApiKey = false,
    this.hasTvdbApiKey = false,
    this.hasTvdbPin = false,
    this.hasOmdbApiKey = false,
  });

  final bool hasFanartApiKey;
  final bool hasTvdbApiKey;
  final bool hasTvdbPin;
  final bool hasOmdbApiKey;

  ScraperProvidersConfigStatus copyWith({
    bool? hasFanartApiKey,
    bool? hasTvdbApiKey,
    bool? hasTvdbPin,
    bool? hasOmdbApiKey,
  }) => ScraperProvidersConfigStatus(
    hasFanartApiKey: hasFanartApiKey ?? this.hasFanartApiKey,
    hasTvdbApiKey: hasTvdbApiKey ?? this.hasTvdbApiKey,
    hasTvdbPin: hasTvdbPin ?? this.hasTvdbPin,
    hasOmdbApiKey: hasOmdbApiKey ?? this.hasOmdbApiKey,
  );
}

/// Loads boolean presence state for optional BYOK scraper provider keys.
final scraperProvidersStatusProvider =
    FutureProvider<ScraperProvidersConfigStatus>((ref) async {
      final core = ref.watch(firaCoreProvider);
      Future<bool> hasValue(String key) async {
        try {
          final raw = await core.getSetting(key);
          return raw != null && raw.trim().isNotEmpty;
        } catch (_) {
          return false;
        }
      }

      final results = await Future.wait<bool>(<Future<bool>>[
        hasValue(ScraperProviderSettingKeys.fanartApiKey),
        hasValue(ScraperProviderSettingKeys.tvdbApiKey),
        hasValue(ScraperProviderSettingKeys.tvdbPin),
        hasValue(ScraperProviderSettingKeys.omdbApiKey),
      ]);
      return ScraperProvidersConfigStatus(
        hasFanartApiKey: results[0],
        hasTvdbApiKey: results[1],
        hasTvdbPin: results[2],
        hasOmdbApiKey: results[3],
      );
    });

/// Compact BYOK Scraper Providers configuration block rendered inside the
/// Metadata settings card (below TMDB & Bangumi keys).
class ScraperProvidersSection extends ConsumerWidget {
  const ScraperProvidersSection({super.key});

  Future<void> _promptKeyDialog(
    BuildContext context,
    WidgetRef ref, {
    required String settingKey,
    required String title,
    required String hint,
    required bool hasExisting,
  }) async {
    final locale = Localizations.localeOf(context);
    final controller = TextEditingController();
    final result = await showFiraAdaptiveDialog<String?>(
      context: context,
      builder: (ctx) {
        final dialogLocale = Localizations.localeOf(ctx);
        return FiraAdaptiveDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _scraperLocaleText(
                  dialogLocale,
                  en: 'Optional personal key. Stored locally and excluded from plaintext backups.',
                  zhHans: '可选的个人密钥。仅本地保存，不会包含在明文备份导出中。',
                  zhHant: '可選的個人金鑰。僅本機儲存，不會包含在明文備份匯出中。',
                  ja: '任意の個人キーです。ローカルに保存され、平文バックアップには含まれません。',
                ),
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: FiraSpacing.md),
              TextField(
                key: Key('scraper_key_field_$settingKey'),
                controller: controller,
                obscureText: true,
                decoration: InputDecoration(
                  hintText: hint,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            if (hasExisting)
              TextButton(
                key: Key('scraper_key_clear_$settingKey'),
                onPressed: () => Navigator.of(ctx).pop(''),
                child: Text(
                  _scraperLocaleText(
                    dialogLocale,
                    en: 'Clear',
                    zhHans: '清除',
                    zhHant: '清除',
                    ja: 'クリア',
                  ),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(
                _scraperLocaleText(
                  dialogLocale,
                  en: 'Cancel',
                  zhHans: '取消',
                  zhHant: '取消',
                  ja: 'キャンセル',
                ),
              ),
            ),
            FilledButton(
              key: Key('scraper_key_save_$settingKey'),
              onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
              child: Text(
                _scraperLocaleText(
                  dialogLocale,
                  en: 'Save',
                  zhHans: '保存',
                  zhHant: '儲存',
                  ja: '保存',
                ),
              ),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (result == null) return;
    final core = ref.read(firaCoreProvider);
    await core.setSetting(settingKey, result);
    ref.invalidate(scraperProvidersStatusProvider);
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            result.isEmpty
                ? _scraperLocaleText(
                    locale,
                    en: 'Credential cleared',
                    zhHans: '密钥已清除',
                    zhHant: '金鑰已清除',
                    ja: 'キーを削除しました',
                  )
                : _scraperLocaleText(
                    locale,
                    en: 'Credential saved',
                    zhHans: '密钥已保存',
                    zhHant: '金鑰已儲存',
                    ja: 'キーを保存しました',
                  ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final status =
        ref.watch(scraperProvidersStatusProvider).asData?.value ??
        const ScraperProvidersConfigStatus();
    final configuredLabel = _scraperLocaleText(
      locale,
      en: 'Configured',
      zhHans: '已配置',
      zhHant: '已設定',
      ja: '設定済み',
    );
    final configureLabel = _scraperLocaleText(
      locale,
      en: 'Configure',
      zhHans: '配置',
      zhHant: '設定',
      ja: '設定',
    );

    return Column(
      key: const Key('scraper_providers_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: FiraSpacing.md),
        Text(
          _scraperLocaleText(
            locale,
            en: 'Additional Scraper Providers (Optional BYOK)',
            zhHans: '扩展刮削数据源（可选自有密钥）',
            zhHant: '擴充刮削資料來源（可選自有金鑰）',
            ja: '追加スクレイパー（任意・BYOK）',
          ),
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: colors.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: FiraSpacing.xs),
        SettingsGroupContainer(
          children: [
            SettingsInteractiveRow(
              key: const Key('settings_fanart_key_tile'),
              icon: Icons.palette_outlined,
              title: 'Fanart.tv API Key',
              subtitle: _scraperLocaleText(
                locale,
                en: 'Optional v3 key for clearlogo, HD posters, and artwork.',
                zhHans: '可选 v3 API Key，用于获取 ClearLogo、高清海报与艺术图。',
                zhHant: '可選 v3 API Key，用於取得 ClearLogo、高畫質海報與藝術圖。',
                ja: 'ClearLogo・HD ポスター・アートワーク取得用の任意 v3 キー。',
              ),
              badge: status.hasFanartApiKey
                  ? FiraMetaTag(
                      label: configuredLabel,
                      tone: FiraMetaTagTone.success,
                    )
                  : null,
              trailing: OutlinedButton(
                key: const Key('settings_fanart_key_btn'),
                onPressed: () => unawaited(
                  _promptKeyDialog(
                    context,
                    ref,
                    settingKey: ScraperProviderSettingKeys.fanartApiKey,
                    title: 'Fanart.tv v3 API Key',
                    hint: 'Fanart.tv API Key',
                    hasExisting: status.hasFanartApiKey,
                  ),
                ),
                child: Text(configureLabel),
              ),
            ),
            SettingsInteractiveRow(
              key: const Key('settings_tvdb_key_tile'),
              icon: Icons.tv_rounded,
              title: 'TheTVDB v4 API Key',
              subtitle: _scraperLocaleText(
                locale,
                en: 'Optional v4 key for series metadata and artwork.',
                zhHans: '可选 v4 API Key，用于剧集元数据与封面补充。',
                zhHant: '可選 v4 API Key，用於劇集詮釋資料與封面補充。',
                ja: 'シリーズ情報・アートワーク補完用の任意 v4 キー。',
              ),
              badge: status.hasTvdbApiKey
                  ? FiraMetaTag(
                      label: configuredLabel,
                      tone: FiraMetaTagTone.success,
                    )
                  : null,
              trailing: OutlinedButton(
                key: const Key('settings_tvdb_key_btn'),
                onPressed: () => unawaited(
                  _promptKeyDialog(
                    context,
                    ref,
                    settingKey: ScraperProviderSettingKeys.tvdbApiKey,
                    title: 'TheTVDB v4 API Key',
                    hint: 'TheTVDB v4 API Key',
                    hasExisting: status.hasTvdbApiKey,
                  ),
                ),
                child: Text(configureLabel),
              ),
            ),
            SettingsInteractiveRow(
              key: const Key('settings_tvdb_pin_tile'),
              icon: Icons.pin_outlined,
              title: _scraperLocaleText(
                locale,
                en: 'TheTVDB v4 Subscriber PIN',
                zhHans: 'TheTVDB v4 订阅 PIN',
                zhHant: 'TheTVDB v4 訂閱 PIN',
                ja: 'TheTVDB v4 購読者 PIN',
              ),
              subtitle: _scraperLocaleText(
                locale,
                en: 'Optional subscriber PIN required by personal TVDB v4 plans.',
                zhHans: '若使用个人订阅计划，可在此填入对应的 PIN。',
                zhHant: '若使用個人訂閱方案，可在此填入對應的 PIN。',
                ja: '個人サブスクリプションプランで必要な場合の任意 PIN。',
              ),
              badge: status.hasTvdbPin
                  ? FiraMetaTag(
                      label: configuredLabel,
                      tone: FiraMetaTagTone.success,
                    )
                  : null,
              trailing: OutlinedButton(
                key: const Key('settings_tvdb_pin_btn'),
                onPressed: () => unawaited(
                  _promptKeyDialog(
                    context,
                    ref,
                    settingKey: ScraperProviderSettingKeys.tvdbPin,
                    title: 'TheTVDB v4 Subscriber PIN',
                    hint: 'Subscriber PIN',
                    hasExisting: status.hasTvdbPin,
                  ),
                ),
                child: Text(configureLabel),
              ),
            ),
            SettingsInteractiveRow(
              key: const Key('settings_omdb_key_tile'),
              icon: Icons.star_outline_rounded,
              title: 'OMDb API Key',
              subtitle: _scraperLocaleText(
                locale,
                en: 'Optional key for IMDb/Rotten Tomatoes ratings and fallback info.',
                zhHans: '可选 API Key，用于补充 IMDb/烂番茄评分与回退元数据。',
                zhHant: '可選 API Key，用於補充 IMDb/爛番茄評分與回退詮釋資料。',
                ja: 'IMDb / Rotten Tomatoes 評価と補助情報用の任意キー。',
              ),
              badge: status.hasOmdbApiKey
                  ? FiraMetaTag(
                      label: configuredLabel,
                      tone: FiraMetaTagTone.success,
                    )
                  : null,
              trailing: OutlinedButton(
                key: const Key('settings_omdb_key_btn'),
                onPressed: () => unawaited(
                  _promptKeyDialog(
                    context,
                    ref,
                    settingKey: ScraperProviderSettingKeys.omdbApiKey,
                    title: 'OMDb API Key',
                    hint: 'OMDb API Key',
                    hasExisting: status.hasOmdbApiKey,
                  ),
                ),
                child: Text(configureLabel),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

String _scraperLocaleText(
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
