// GAP-01: Per-Series Intro/Outro Skip Settings sheet & shared persistence model.
//
// Reads & writes JSON at `FiraCoreService` setting key `series_skip.<seriesId>`:
//   {"introSec": 90, "outroSec": 90, "autoSkip": true}
// Exact shared contract consumed by the player runtime (`player-plezy-fntv`).

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

/// Shared setting key for per-series intro/outro skip configuration.
String seriesSkipSettingKey(int seriesId) => 'series_skip.$seriesId';

/// Maximum configurable intro/outro skip durations in seconds.
const int kMaxIntroSkipSec = 180;
const int kMaxOutroSkipSec = 240;

/// Per-series custom intro/outro skip configuration (`GAP-01`).
@immutable
class SeriesSkipConfig {
  const SeriesSkipConfig({
    this.introSec = 0,
    this.outroSec = 0,
    this.autoSkip = true,
  });

  final int introSec;
  final int outroSec;
  final bool autoSkip;

  bool get isConfigured => introSec > 0 || outroSec > 0;

  SeriesSkipConfig copyWith({
    int? introSec,
    int? outroSec,
    bool? autoSkip,
  }) => SeriesSkipConfig(
    introSec: (introSec ?? this.introSec).clamp(0, kMaxIntroSkipSec),
    outroSec: (outroSec ?? this.outroSec).clamp(0, kMaxOutroSkipSec),
    autoSkip: autoSkip ?? this.autoSkip,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'introSec': introSec.clamp(0, kMaxIntroSkipSec),
    'outroSec': outroSec.clamp(0, kMaxOutroSkipSec),
    'autoSkip': autoSkip,
  };

  String toJsonString() => jsonEncode(toJson());

  static SeriesSkipConfig fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const SeriesSkipConfig();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const SeriesSkipConfig();
      final intro = (decoded['introSec'] is num)
          ? (decoded['introSec'] as num).round().clamp(0, kMaxIntroSkipSec)
          : 0;
      final outro = (decoded['outroSec'] is num)
          ? (decoded['outroSec'] as num).round().clamp(0, kMaxOutroSkipSec)
          : 0;
      final auto = decoded['autoSkip'] is bool
          ? decoded['autoSkip'] as bool
          : true;
      return SeriesSkipConfig(
        introSec: intro,
        outroSec: outro,
        autoSkip: auto,
      );
    } catch (_) {
      return const SeriesSkipConfig();
    }
  }
}

/// Formats seconds into a clean badge label (e.g. `Off`, `1m 30s`, `45s`).
String formatSkipSeconds(int sec, Locale locale) {
  if (sec <= 0) {
    return _pick4Locale(
      locale,
      en: 'Off',
      zhHans: '关闭',
      zhHant: '關閉',
      ja: 'オフ',
    );
  }
  final m = sec ~/ 60;
  final s = sec % 60;
  if (m == 0) return '${s}s';
  if (s == 0) return '${m}m';
  return '${m}m ${s}s';
}

String _pick4Locale(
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

/// Opens the Per-Series Intro/Outro Skip configuration adaptive sheet.
Future<SeriesSkipConfig?> showSeriesSkipConfigSheet(
  BuildContext context, {
  required WidgetRef ref,
  required int seriesId,
  required String seriesTitle,
}) async {
  final locale = Localizations.localeOf(context);
  final core = ref.read(firaCoreProvider);
  final key = seriesSkipSettingKey(seriesId);
  SeriesSkipConfig initial = const SeriesSkipConfig();
  try {
    final raw = await core.getSetting(key);
    initial = SeriesSkipConfig.fromJsonString(raw);
  } catch (_) {}

  if (!context.mounted) return null;
  final saved = await showFiraAdaptiveSheet<SeriesSkipConfig>(
    context: context,
    title: _pick4Locale(
      locale,
      en: 'Intro & Outro Skip',
      zhHans: '跳过片头与片尾设置',
      zhHant: '跳過片頭與片尾設定',
      ja: 'オープニング・エンディングスキップ設定',
    ),
    maxDialogWidth: 500,
    builder: (ctx) => _SeriesSkipSheetBody(
      seriesTitle: seriesTitle,
      initial: initial,
    ),
  );
  if (saved == null) return null;
  await core.setSetting(key, saved.toJsonString());
  return saved;
}

class _SeriesSkipSheetBody extends StatefulWidget {
  const _SeriesSkipSheetBody({
    required this.seriesTitle,
    required this.initial,
  });

  final String seriesTitle;
  final SeriesSkipConfig initial;

  @override
  State<_SeriesSkipSheetBody> createState() => _SeriesSkipSheetBodyState();
}

class _SeriesSkipSheetBodyState extends State<_SeriesSkipSheetBody> {
  late int _introSec;
  late int _outroSec;
  late bool _autoSkip;

  @override
  void initState() {
    super.initState();
    _introSec = widget.initial.introSec;
    _outroSec = widget.initial.outroSec;
    _autoSkip = widget.initial.autoSkip;
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      type: MaterialType.transparency,
      child: SingleChildScrollView(
        key: const Key('series_skip_config_sheet'),
        padding: const EdgeInsets.only(bottom: FiraSpacing.md),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.seriesTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: FiraSpacing.md),

          // Intro skip duration
          Row(
            children: [
              Expanded(
                child: Text(
                  _pick4Locale(
                    locale,
                    en: 'Skip Intro Duration',
                    zhHans: '片头跳过时长',
                    zhHant: '片頭跳過時長',
                    ja: 'オープニングスキップ時間',
                  ),
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              FiraMetaTag(
                key: const Key('series_skip_intro_value'),
                label: formatSkipSeconds(_introSec, locale),
                tone: _introSec > 0
                    ? FiraMetaTagTone.accent
                    : FiraMetaTagTone.neutral,
              ),
            ],
          ),
          FiraSlider(
            sliderKey: const Key('series_skip_intro_slider'),
            min: 0,
            max: kMaxIntroSkipSec.toDouble(),
            divisions: kMaxIntroSkipSec ~/ 5,
            value: _introSec.toDouble(),
            onChanged: (v) => setState(() => _introSec = v.round()),
          ),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final preset in const [0, 85, 90, 120])
                ChoiceChip(
                  key: Key('series_skip_intro_preset_$preset'),
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    preset == 0 ? formatSkipSeconds(0, locale) : '${preset}s',
                  ),
                  selected: _introSec == preset,
                  onSelected: (_) => setState(() => _introSec = preset),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.lg),

          // Outro skip duration
          Row(
            children: [
              Expanded(
                child: Text(
                  _pick4Locale(
                    locale,
                    en: 'Skip Outro Duration',
                    zhHans: '片尾跳过时长',
                    zhHant: '片尾跳過時長',
                    ja: 'エンディングスキップ時間',
                  ),
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              FiraMetaTag(
                key: const Key('series_skip_outro_value'),
                label: formatSkipSeconds(_outroSec, locale),
                tone: _outroSec > 0
                    ? FiraMetaTagTone.accent
                    : FiraMetaTagTone.neutral,
              ),
            ],
          ),
          FiraSlider(
            sliderKey: const Key('series_skip_outro_slider'),
            min: 0,
            max: kMaxOutroSkipSec.toDouble(),
            divisions: kMaxOutroSkipSec ~/ 5,
            value: _outroSec.toDouble(),
            onChanged: (v) => setState(() => _outroSec = v.round()),
          ),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final preset in const [0, 60, 90, 120])
                ChoiceChip(
                  key: Key('series_skip_outro_preset_$preset'),
                  visualDensity: VisualDensity.compact,
                  label: Text(
                    preset == 0 ? formatSkipSeconds(0, locale) : '${preset}s',
                  ),
                  selected: _outroSec == preset,
                  onSelected: (_) => setState(() => _outroSec = preset),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),

          SwitchListTile(
            key: const Key('series_skip_auto_switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(
              _pick4Locale(
                locale,
                en: 'Auto-Skip Automatically',
                zhHans: '到达区间自动跳过',
                zhHant: '到達區間自動跳過',
                ja: '自動でスキップする',
              ),
            ),
            subtitle: Text(
              _pick4Locale(
                locale,
                en: 'Skip automatically after a brief prompt instead of requiring a click.',
                zhHans: '进入片头/片尾区间时自动跳过，无需手动点击。',
                zhHant: '進入片頭/片尾區間時自動跳過，無需手動點擊。',
                ja: '手動操作なしで自動的にスキップします。',
              ),
            ),
            value: _autoSkip,
            onChanged: (v) => setState(() => _autoSkip = v),
          ),
          const SizedBox(height: FiraSpacing.md),

          Row(
            children: [
              TextButton(
                key: const Key('series_skip_reset_btn'),
                onPressed: () => setState(() {
                  _introSec = 0;
                  _outroSec = 0;
                  _autoSkip = true;
                }),
                child: Text(
                  _pick4Locale(
                    locale,
                    en: 'Reset',
                    zhHans: '重置',
                    zhHant: '重設',
                    ja: 'リセット',
                  ),
                ),
              ),
              const Spacer(),
              FilledButton(
                key: const Key('series_skip_save_btn'),
                onPressed: () => Navigator.of(context).pop(
                  SeriesSkipConfig(
                    introSec: _introSec,
                    outroSec: _outroSec,
                    autoSkip: _autoSkip,
                  ),
                ),
                child: Text(
                  _pick4Locale(
                    locale,
                    en: 'Save',
                    zhHans: '保存',
                    zhHant: '儲存',
                    ja: '保存',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
      ),
    );
  }
}
