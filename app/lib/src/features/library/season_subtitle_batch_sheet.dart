// 整季在线字幕批量下载配置与实时进度抽屉（FNTV P1 #6）。
//
// 严格遵循 design/UI_DESIGN_SPEC.md：
// - 全部配色使用 `context.firaColors` 与 `Theme.of(context)`，零硬编码十六进制色值；
// - 4 语种本地化（en / zh-Hans / zh-Hant / ja），零 `zh ?` 三元；
// - TV 10-foot 遥控器 DPAD 完整可聚焦，等宽数字（tabularFigures）平滑刷新进度。

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'season_subtitle_batch_service.dart';

String _subBatchLoc4(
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
            locale.countryCode == 'HK' ||
            locale.countryCode == 'MO')
        ? zhHant
        : zhHans,
  _ => en,
};

const List<FontFeature> _kBatchTabularFigures = [FontFeature.tabularFigures()];

/// 通过 `InheritedWidget` 将详情页的「整季字幕」打开回调与运行态透传到分季剧集头，
/// 无需层层侵入中间布局容器。
class SeasonSubtitleBatchScope extends InheritedWidget {
  const SeasonSubtitleBatchScope({
    super.key,
    required this.onOpenBatchSubtitles,
    this.running = false,
    this.progressLabel,
    required super.child,
  });

  final VoidCallback? onOpenBatchSubtitles;
  final bool running;
  final String? progressLabel;

  static SeasonSubtitleBatchScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SeasonSubtitleBatchScope>();

  @override
  bool updateShouldNotify(SeasonSubtitleBatchScope oldWidget) =>
      oldWidget.onOpenBatchSubtitles != onOpenBatchSubtitles ||
      oldWidget.running != running ||
      oldWidget.progressLabel != progressLabel;
}

/// 弹出整季批量在线字幕下载抽屉。
Future<void> showSeasonSubtitleBatchSheet(
  BuildContext context, {
  required int seriesId,
  required String seriesTitle,
  required int seasonNo,
  required List<FiraMediaItem> episodes,
  Directory? cacheDirOverride,
  int maxConcurrency = 2,
}) {
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: SeasonSubtitleBatchSheet(
        seriesId: seriesId,
        seriesTitle: seriesTitle,
        seasonNo: seasonNo,
        episodes: episodes,
        cacheDirOverride: cacheDirOverride,
        maxConcurrency: maxConcurrency,
      ),
    ),
  );
}

/// 整季批量在线字幕配置、实时进度与取消面板。
class SeasonSubtitleBatchSheet extends ConsumerStatefulWidget {
  const SeasonSubtitleBatchSheet({
    super.key,
    required this.seriesId,
    required this.seriesTitle,
    required this.seasonNo,
    required this.episodes,
    this.cacheDirOverride,
    this.maxConcurrency = 2,
    this.taskAutoHideAfter,
  });

  final int seriesId;
  final String seriesTitle;
  final int seasonNo;
  final List<FiraMediaItem> episodes;
  final Directory? cacheDirOverride;
  final int maxConcurrency;
  final Duration? taskAutoHideAfter;

  @override
  ConsumerState<SeasonSubtitleBatchSheet> createState() =>
      _SeasonSubtitleBatchSheetState();
}

class _SeasonSubtitleBatchSheetState
    extends ConsumerState<SeasonSubtitleBatchSheet> {
  final Set<SeasonSubtitleLanguageOption> _selectedLangs = {};
  bool _langsInitialized = false;
  bool _skipExisting = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_langsInitialized) {
      _langsInitialized = true;
      final locale = Localizations.localeOf(context);
      _selectedLangs.addAll(
        defaultSeasonSubtitleLanguages(
          locale.languageCode,
          scriptCode: locale.scriptCode,
          countryCode: locale.countryCode,
        ),
      );
    }
  }

  String _langOptionLabel(Locale locale, SeasonSubtitleLanguageOption opt) =>
      switch (opt) {
        SeasonSubtitleLanguageOption.zhHans => _subBatchLoc4(
          locale,
          en: 'Simplified Chinese',
          zhHans: '简体中文',
          zhHant: '簡體中文',
          ja: '簡体字中国語',
        ),
        SeasonSubtitleLanguageOption.zhHant => _subBatchLoc4(
          locale,
          en: 'Traditional Chinese',
          zhHans: '繁体中文',
          zhHant: '繁體中文',
          ja: '繁体字中国語',
        ),
        SeasonSubtitleLanguageOption.english => 'English',
        SeasonSubtitleLanguageOption.dualZhEn => _subBatchLoc4(
          locale,
          en: 'Dual (ZH+EN)',
          zhHans: '中英双语',
          zhHant: '中英雙語',
          ja: '中英バイリンガル',
        ),
        SeasonSubtitleLanguageOption.japanese => _subBatchLoc4(
          locale,
          en: 'Japanese',
          zhHans: '日语',
          zhHant: '日語',
          ja: '日本語',
        ),
      };

  void _toggleLanguage(SeasonSubtitleLanguageOption opt) {
    setState(() {
      if (_selectedLangs.contains(opt)) {
        if (_selectedLangs.length > 1) {
          _selectedLangs.remove(opt);
        }
      } else {
        _selectedLangs.add(opt);
      }
    });
  }

  void _startDownload() {
    final req = SeasonSubtitleBatchRequest(
      seriesId: widget.seriesId,
      seriesTitle: widget.seriesTitle,
      seasonNo: widget.seasonNo,
      episodes: widget.episodes,
      languages: Set<SeasonSubtitleLanguageOption>.of(_selectedLangs),
      skipExisting: _skipExisting,
      maxConcurrency: widget.maxConcurrency,
      cacheDirOverride: widget.cacheDirOverride,
    );
    final controller = ref.read(seasonSubtitleBatchProvider.notifier);
    if (widget.taskAutoHideAfter != null) {
      unawaited(
        controller.startBatch(req, taskAutoHideAfter: widget.taskAutoHideAfter),
      );
    } else {
      unawaited(controller.startBatch(req));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final isTv = context.uiProfile.isTv;
    final snapshot = ref.watch(seasonSubtitleBatchProvider);
    final isThisSeason = snapshot.matchesSeason(
      widget.seriesId,
      widget.seasonNo,
    );
    final isRunningHere = isThisSeason && snapshot.running;
    final isRunningElsewhere = !isThisSeason && snapshot.running;
    final showProgress = isThisSeason && snapshot.hasRun;

    final seasonLabel = widget.seasonNo == 0
        ? l10n.mediaDetailSpecials
        : l10n.mediaDetailSeasonNumber(widget.seasonNo);
    final episodeCountLabel = _subBatchLoc4(
      locale,
      en: '${widget.episodes.length} episodes',
      zhHans: '共 ${widget.episodes.length} 集',
      zhHant: '共 ${widget.episodes.length} 集',
      ja: '全 ${widget.episodes.length} 話',
    );
    final headerSubtitle = [
      if (widget.seriesTitle.trim().isNotEmpty) widget.seriesTitle.trim(),
      seasonLabel,
      episodeCountLabel,
    ].join(' · ');

    return SafeArea(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FiraSheetHeader(
              title: _subBatchLoc4(
                locale,
                en: 'Batch Season Subtitles',
                zhHans: '整季批量下载字幕',
                zhHant: '整季批次下載字幕',
                ja: 'シーズン字幕一括ダウンロード',
              ),
              subtitle: headerSubtitle,
              leading: Container(
                padding: const EdgeInsets.all(FiraSpacing.sm),
                decoration: BoxDecoration(
                  color: colors.cinemaCyan.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(FiraRadius.sm),
                ),
                child: Icon(
                  Icons.subtitles_outlined,
                  size: 18,
                  color: colors.cinemaCyan,
                ),
              ),
              onClose: () => Navigator.of(context).maybePop(),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.lg,
                  FiraSpacing.md,
                  FiraSpacing.lg,
                  FiraSpacing.md,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _subBatchLoc4(
                        locale,
                        en: 'Preferred Languages',
                        zhHans: '首选字幕语言',
                        zhHant: '首選字幕語言',
                        ja: '優先字幕言語',
                      ),
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    Wrap(
                      key: const Key('batch_sub_lang_wrap'),
                      spacing: FiraSpacing.xs + 2,
                      runSpacing: FiraSpacing.xs + 2,
                      children: [
                        for (final opt in SeasonSubtitleLanguageOption.values)
                          FilterChip(
                            key: Key('batch_sub_lang_${opt.name}'),
                            label: Text(_langOptionLabel(locale, opt)),
                            selected: _selectedLangs.contains(opt),
                            onSelected: isRunningHere
                                ? null
                                : (_) => _toggleLanguage(opt),
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.md),
                    FiraSurfaceCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.md,
                        vertical: FiraSpacing.xs,
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: SwitchListTile.adaptive(
                          key: const Key('batch_sub_skip_existing_switch'),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          value: _skipExisting,
                          onChanged: isRunningHere
                              ? null
                              : (v) => setState(() => _skipExisting = v),
                          title: Text(
                            _subBatchLoc4(
                              locale,
                              en: 'Skip episodes with existing subtitles',
                              zhHans: '跳过已有本地或已下载字幕的分集',
                              zhHant: '跳過已有本機或已下載字幕的分集',
                              ja: '既存・取得済み字幕がある話をスキップ',
                            ),
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            _subBatchLoc4(
                              locale,
                              en: 'Checks saved online subtitles and local sidecar files.',
                              zhHans: '自动检测已下载记录、缓存目录与本地同目录外挂字幕。',
                              zhHant: '自動偵測已下載紀錄、快取目錄與本機同目錄外掛字幕。',
                              ja: 'ダウンロード履歴とローカル外部字幕を自動検出します。',
                            ),
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (isRunningElsewhere) ...[
                      const SizedBox(height: FiraSpacing.md),
                      FiraSurfaceCard(
                        padding: const EdgeInsets.all(FiraSpacing.md),
                        child: Row(
                          children: [
                            SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colors.accent,
                              ),
                            ),
                            const SizedBox(width: FiraSpacing.sm),
                            Expanded(
                              child: Text(
                                _subBatchLoc4(
                                  locale,
                                  en: 'Another season batch is running (${snapshot.completed}/${snapshot.total}). Starting here will cancel it.',
                                  zhHans:
                                      '当前有另一季字幕任务正在运行（${snapshot.completed}/${snapshot.total}），开始新任务将自动取消原任务。',
                                  zhHant:
                                      '目前有另一季字幕任務正在執行（${snapshot.completed}/${snapshot.total}），開始新任務將自動取消原任務。',
                                  ja: '別シーズンの一括取得が実行中です（${snapshot.completed}/${snapshot.total}）。開始するとキャンセルされます。',
                                ),
                                style: textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (showProgress) ...[
                      const SizedBox(height: FiraSpacing.md),
                      _BatchProgressSection(
                        snapshot: snapshot,
                        locale: locale,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: colors.hairlineBorder),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.lg,
                FiraSpacing.md,
                FiraSpacing.lg,
                FiraSpacing.md,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (isRunningHere) ...[
                    TextButton(
                      key: const Key('batch_sub_hide_btn'),
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: Text(
                        _subBatchLoc4(
                          locale,
                          en: 'Run in Background',
                          zhHans: '后台继续',
                          zhHant: '背景繼續',
                          ja: 'バックグラウンドで続行',
                        ),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    OutlinedButton.icon(
                      key: const Key('batch_sub_cancel_btn'),
                      autofocus: isTv,
                      onPressed: () => ref
                          .read(seasonSubtitleBatchProvider.notifier)
                          .cancelActive(),
                      icon: Icon(
                        Icons.cancel_outlined,
                        size: 18,
                        color: colors.danger,
                      ),
                      label: Text(
                        _subBatchLoc4(
                          locale,
                          en: 'Cancel',
                          zhHans: '取消下载',
                          zhHant: '取消下載',
                          ja: 'キャンセル',
                        ),
                        style: TextStyle(color: colors.danger),
                      ),
                    ),
                  ] else ...[
                    TextButton(
                      key: const Key('batch_sub_close_btn'),
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: Text(
                        _subBatchLoc4(
                          locale,
                          en: 'Close',
                          zhHans: '关闭',
                          zhHant: '關閉',
                          ja: '閉じる',
                        ),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    FilledButton.icon(
                      key: const Key('batch_sub_start_btn'),
                      autofocus: isTv,
                      onPressed: widget.episodes.isEmpty
                          ? null
                          : _startDownload,
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text(
                        showProgress
                            ? _subBatchLoc4(
                                locale,
                                en: 'Run Again',
                                zhHans: '重新匹配下载',
                                zhHant: '重新配對下載',
                                ja: '再実行',
                              )
                            : _subBatchLoc4(
                                locale,
                                en: 'Start Batch Download',
                                zhHans: '开始整季下载',
                                zhHant: '開始整季下載',
                                ja: '一括ダウンロード開始',
                              ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BatchProgressSection extends StatelessWidget {
  const _BatchProgressSection({
    required this.snapshot,
    required this.locale,
  });

  final SeasonSubtitleBatchSnapshot snapshot;
  final Locale locale;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final barColor = snapshot.cancelled
        ? colors.warning
        : snapshot.running
        ? colors.accent
        : (snapshot.matched > 0 || snapshot.skipped > 0
              ? colors.success
              : colors.warning);

    final statusTitle = snapshot.running
        ? _subBatchLoc4(
            locale,
            en: 'Downloading season subtitles…',
            zhHans: '正在批量匹配并下载字幕…',
            zhHant: '正在批次配對並下載字幕…',
            ja: 'シーズン字幕を一括取得中…',
          )
        : snapshot.cancelled
        ? _subBatchLoc4(
            locale,
            en: 'Batch download cancelled',
            zhHans: '批量字幕任务已取消',
            zhHant: '批次字幕任務已取消',
            ja: '一括ダウンロードをキャンセルしました',
          )
        : _subBatchLoc4(
            locale,
            en: 'Batch subtitle download finished',
            zhHans: '整季字幕批量下载完成',
            zhHant: '整季字幕批次下載完成',
            ja: 'シーズン字幕の一括取得が完了しました',
          );

    return FiraSurfaceCard(
      key: const Key('batch_sub_progress_card'),
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  statusTitle,
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                '${snapshot.completed} / ${snapshot.total} (${snapshot.percent}%)',
                key: const Key('batch_sub_progress_counter'),
                style: textTheme.labelMedium?.copyWith(
                  color: barColor,
                  fontWeight: FontWeight.w700,
                  fontFeatures: _kBatchTabularFigures,
                ),
              ),
            ],
          ),
          if (snapshot.running &&
              snapshot.currentEpisodeLabel.trim().isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.xs),
            Text(
              snapshot.currentEpisodeLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(FiraRadius.pill),
            child: LinearProgressIndicator(
              key: const Key('batch_sub_progress_bar'),
              value: snapshot.fraction,
              minHeight: 6,
              color: barColor,
              backgroundColor: colors.surfaceVariant,
            ),
          ),
          const SizedBox(height: FiraSpacing.sm + 2),
          Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs,
            children: [
              FiraMetaTag(
                key: const Key('batch_sub_stat_matched'),
                label: _subBatchLoc4(
                  locale,
                  en: 'Matched ${snapshot.matched}',
                  zhHans: '已匹配 ${snapshot.matched}',
                  zhHant: '已配對 ${snapshot.matched}',
                  ja: '取得 ${snapshot.matched}',
                ),
                tone: FiraMetaTagTone.success,
              ),
              FiraMetaTag(
                key: const Key('batch_sub_stat_skipped'),
                label: _subBatchLoc4(
                  locale,
                  en: 'Skipped ${snapshot.skipped}',
                  zhHans: '已跳过 ${snapshot.skipped}',
                  zhHant: '已跳過 ${snapshot.skipped}',
                  ja: 'スキップ ${snapshot.skipped}',
                ),
                tone: FiraMetaTagTone.neutral,
              ),
              FiraMetaTag(
                key: const Key('batch_sub_stat_failed'),
                label: _subBatchLoc4(
                  locale,
                  en: 'Failed ${snapshot.failed}',
                  zhHans: '未命中/失败 ${snapshot.failed}',
                  zhHant: '未命中/失敗 ${snapshot.failed}',
                  ja: '未検出/失敗 ${snapshot.failed}',
                ),
                tone: snapshot.failed > 0
                    ? FiraMetaTagTone.danger
                    : FiraMetaTagTone.neutral,
              ),
            ],
          ),
          if (snapshot.outcomes.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.md),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView.separated(
                key: const Key('batch_sub_episode_list'),
                shrinkWrap: true,
                itemCount: snapshot.outcomes.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: colors.hairlineBorder.withValues(alpha: 0.6),
                ),
                itemBuilder: (context, index) => _EpisodeBatchRow(
                  outcome: snapshot.outcomes[index],
                  fallbackIndex: index + 1,
                  locale: locale,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _EpisodeBatchRow extends StatelessWidget {
  const _EpisodeBatchRow({
    required this.outcome,
    required this.fallbackIndex,
    required this.locale,
  });

  final EpisodeSubtitleBatchOutcome outcome;
  final int fallbackIndex;
  final Locale locale;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final label = formatBatchEpisodeLabel(outcome.episode, fallbackIndex);

    Widget leading;
    String detailText;
    Color detailColor = colors.onSurfaceVariant;

    switch (outcome.status) {
      case EpisodeSubtitleBatchStatus.pending:
        leading = Icon(
          Icons.schedule_rounded,
          size: 16,
          color: colors.onSurfaceVariant,
        );
        detailText = _subBatchLoc4(
          locale,
          en: 'Queued',
          zhHans: '等待中',
          zhHant: '等待中',
          ja: '待機中',
        );
      case EpisodeSubtitleBatchStatus.running:
        leading = SizedBox.square(
          dimension: 15,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: colors.accent,
          ),
        );
        detailText = _subBatchLoc4(
          locale,
          en: 'Searching & downloading…',
          zhHans: '正在检索并下载…',
          zhHant: '正在檢索並下載…',
          ja: '検索・ダウンロード中…',
        );
        detailColor = colors.accent;
      case EpisodeSubtitleBatchStatus.matched:
        leading = Icon(
          Icons.check_circle_rounded,
          size: 16,
          color: colors.success,
        );
        final parts = <String>[
          if (outcome.subtitleTitle != null &&
              outcome.subtitleTitle!.trim().isNotEmpty)
            outcome.subtitleTitle!.trim(),
          if (outcome.provider != null && outcome.provider!.trim().isNotEmpty)
            outcome.provider!.toUpperCase(),
        ];
        detailText = parts.isEmpty
            ? _subBatchLoc4(
                locale,
                en: 'Saved',
                zhHans: '已保存',
                zhHant: '已儲存',
                ja: '保存済み',
              )
            : parts.join(' · ');
        detailColor = colors.success;
      case EpisodeSubtitleBatchStatus.skipped:
        leading = Icon(
          Icons.fast_forward_rounded,
          size: 16,
          color: colors.onSurfaceVariant,
        );
        detailText = _subBatchLoc4(
          locale,
          en: 'Skipped (subtitle exists)',
          zhHans: '已跳过（已有字幕）',
          zhHant: '已跳過（已有字幕）',
          ja: 'スキップ（字幕あり）',
        );
      case EpisodeSubtitleBatchStatus.notFound:
        leading = Icon(
          Icons.search_off_rounded,
          size: 16,
          color: colors.warning,
        );
        detailText = _subBatchLoc4(
          locale,
          en: 'No matching subtitle found',
          zhHans: '未找到匹配字幕',
          zhHant: '找不到符合的字幕',
          ja: '一致する字幕が見つかりません',
        );
        detailColor = colors.warning;
      case EpisodeSubtitleBatchStatus.failed:
        leading = Icon(
          Icons.error_outline_rounded,
          size: 16,
          color: colors.danger,
        );
        detailText = outcome.message?.trim().isNotEmpty == true
            ? outcome.message!.trim()
            : _subBatchLoc4(
                locale,
                en: 'Download failed',
                zhHans: '下载失败',
                zhHant: '下載失敗',
                ja: 'ダウンロード失敗',
              );
        detailColor = colors.danger;
      case EpisodeSubtitleBatchStatus.cancelled:
        leading = Icon(
          Icons.cancel_outlined,
          size: 16,
          color: colors.onSurfaceVariant,
        );
        detailText = _subBatchLoc4(
          locale,
          en: 'Cancelled',
          zhHans: '已取消',
          zhHant: '已取消',
          ja: 'キャンセル済み',
        );
    }

    return Padding(
      key: Key('batch_sub_ep_row_${outcome.episode.id}'),
      padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xs + 2),
      child: Row(
        children: [
          leading,
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  detailText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(color: detailColor),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
