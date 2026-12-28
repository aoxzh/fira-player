// 2026 平板与折叠屏铰链感知详情页双栏布局（Infuse / iPadOS 电影级体验）：
// - 左侧固定舞台（~40% 或垂直铰链左半屏）：剧照暗角背景 + 2:3 海报 + 标题元数据 + 规格徽章 + 主次播放操作与音轨/字幕/版本预选；
// - 右侧可滚动内容区（~60% 或垂直铰链右半屏）：简介、分季与单集列表/双列网格、演职员头像条、相似推荐与媒体轨道明细；
// - 通过 FiraTwoPane 自动规避垂直物理折痕，紧凑手机与非铰链中屏保持全幅纵向影院流。

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_media_extra_metadata.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../platform/fira_deep_link.dart';
import '../../theme/theme.dart';
import 'media_detail_hero.dart';
import 'media_detail_sections.dart';

/// 详情页 Hero 与左侧双栏舞台共享的数据与回调配置包。
@immutable
class MediaDetailHeroConfig {
  const MediaDetailHeroConfig({
    required this.detail,
    required this.primaryPlayItem,
    required this.isFavorite,
    required this.isWatched,
    required this.isSeries,
    required this.resolvingPlayback,
    required this.canRevealFile,
    required this.onBack,
    required this.onToggleFavorite,
    required this.onToggleWatched,
    required this.onPlayPrimary,
    this.onStartOver,
    required this.onAddToCollection,
    required this.onOfflineDownload,
    required this.onCast,
    required this.onOpenExternalPlayer,
    required this.onRevealFile,
    this.onEnrichTap,
    this.onFixMatch,
    this.onEditMetadata,
    this.onDownloadSeason,
    this.downloadingSeason = false,
    this.onShowMediaInfo,
    this.onShare,
    this.onWriteNfo,
    this.writingNfo = false,
    this.onConfigureSeriesSkip,
    this.selectedAudioIndex = 0,
    this.selectedSubtitleIndex = 0,
    this.onSelectAudioIndex,
    this.onSelectSubtitleIndex,
    this.versions = const [],
    this.selectedVersionIndex = 0,
    this.onPickVersion,
    this.heroTag,
    this.extraMetadata = FiraMediaExtraMetadata.empty,
  });

  final FiraMediaDetail detail;
  final FiraMediaItem primaryPlayItem;
  final bool isFavorite;
  final bool isWatched;
  final bool isSeries;
  final bool resolvingPlayback;
  final bool canRevealFile;
  final VoidCallback onBack;
  final VoidCallback onToggleFavorite;
  final VoidCallback onToggleWatched;
  final VoidCallback onPlayPrimary;
  final VoidCallback? onStartOver;
  final VoidCallback onAddToCollection;
  final VoidCallback onOfflineDownload;
  final VoidCallback onCast;
  final VoidCallback onOpenExternalPlayer;
  final VoidCallback onRevealFile;
  final VoidCallback? onEnrichTap;
  final VoidCallback? onFixMatch;
  final VoidCallback? onEditMetadata;
  final VoidCallback? onDownloadSeason;
  final bool downloadingSeason;
  final VoidCallback? onShowMediaInfo;
  final VoidCallback? onShare;
  final VoidCallback? onWriteNfo;
  final bool writingNfo;
  final VoidCallback? onConfigureSeriesSkip;
  final int selectedAudioIndex;
  final int selectedSubtitleIndex;
  final ValueChanged<int>? onSelectAudioIndex;
  final ValueChanged<int>? onSelectSubtitleIndex;
  final List<FiraMediaVersion> versions;
  final int selectedVersionIndex;
  final VoidCallback? onPickVersion;
  final Object? heroTag;
  final FiraMediaExtraMetadata extraMetadata;
}

/// 详情页右侧/下方子分区（简介、分季剧集、演职员、相似推荐）共享配置包。
@immutable
class MediaDetailSectionsConfig {
  const MediaDetailSectionsConfig({
    required this.overviewExpanded,
    required this.onToggleOverview,
    required this.credits,
    required this.onPersonTap,
    required this.seasonKeys,
    required this.groupedSeasons,
    required this.activeSeason,
    required this.activeSeasonEpisodes,
    required this.onSelectSeason,
    required this.onPlayEpisode,
    required this.onToggleEpisodeWatched,
    required this.onEpisodeSecondaryTapUp,
    required this.onEpisodeLongPress,
    this.onDownloadSeason,
    this.onMarkSeasonWatched,
    this.onMarkSeasonUnwatched,
    this.onPreloadNextUnwatched,
    this.preloadingEpisodes = false,
    this.extras = const [],
    this.onPlayExtra,
    this.bookmarksSection,
    required this.similarItems,
    required this.onTapSimilarItem,
    this.extraMetadata = FiraMediaExtraMetadata.empty,
  });

  final bool overviewExpanded;
  final VoidCallback onToggleOverview;
  final List<MediaCreditPerson> credits;
  final ValueChanged<MediaCreditPerson> onPersonTap;
  final List<int> seasonKeys;
  final Map<int, List<FiraMediaItem>> groupedSeasons;
  final int? activeSeason;
  final List<FiraMediaItem> activeSeasonEpisodes;
  final ValueChanged<int> onSelectSeason;
  final void Function(FiraMediaItem episode, List<FiraMediaItem> seasonEpisodes)
  onPlayEpisode;
  final ValueChanged<FiraMediaItem> onToggleEpisodeWatched;
  final void Function(FiraMediaItem episode, Offset globalPosition)
  onEpisodeSecondaryTapUp;
  final ValueChanged<FiraMediaItem> onEpisodeLongPress;
  final VoidCallback? onDownloadSeason;
  final VoidCallback? onMarkSeasonWatched;
  final VoidCallback? onMarkSeasonUnwatched;
  final VoidCallback? onPreloadNextUnwatched;
  final bool preloadingEpisodes;
  final List<FiraMediaItem> extras;
  final ValueChanged<FiraMediaItem>? onPlayExtra;
  final Widget? bookmarksSection;
  final List<FiraMediaItem> similarItems;
  final ValueChanged<FiraMediaItem> onTapSimilarItem;
  final FiraMediaExtraMetadata extraMetadata;
}

/// 详情页铰链感知双栏容器（用于 expanded+ 平板、桌面、Book 与 SpannedVertical 折叠屏）。
class MediaDetailSplitLayout extends StatelessWidget {
  const MediaDetailSplitLayout({
    super.key,
    required this.heroConfig,
    required this.sections,
  });

  final MediaDetailHeroConfig heroConfig;
  final MediaDetailSectionsConfig sections;

  @override
  Widget build(BuildContext context) {
    final adaptive = FiraAdaptiveInfo.of(context);
    final colors = context.firaColors;

    return FiraTwoPane(
      key: const Key('media_detail_split_layout'),
      proportion: 0.40,
      minTwoPaneWidth: 840.0,
      forceTwoPaneOnVerticalHinge: true,
      paneGap: adaptive.hasVerticalHinge ? 16.0 : 12.0,
      divider: adaptive.hasVerticalHinge
          ? null
          : Center(
              child: Container(
                width: 1,
                margin: const EdgeInsets.symmetric(vertical: FiraSpacing.xl),
                color: colors.hairlineBorder.withValues(alpha: 0.55),
              ),
            ),
      startPane: _StickyHeroLeftPane(
        key: const Key('media_detail_left_pane'),
        config: heroConfig,
      ),
      endPane: _ScrollableDetailRightPane(
        key: const Key('media_detail_right_pane'),
        heroConfig: heroConfig,
        sections: sections,
      ),
    );
  }
}

class _StickyHeroLeftPane extends StatelessWidget {
  const _StickyHeroLeftPane({super.key, required this.config});

  final MediaDetailHeroConfig config;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final summary = config.detail.summary;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final backdropKey =
        summary.backdropPath ?? summary.posterPath ?? summary.title;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Atmospheric fanart backdrop with cinema vignette melting into canvas
        AnimatedSwitcher(
          duration: disableAnimations ? Duration.zero : FiraDurations.slow,
          switchInCurve: FiraSprings.fastEffectsCurve,
          child: SizedBox.expand(
            key: ValueKey('split_backdrop_$backdropKey'),
            child: MediaDetailArtwork(
              path: summary.backdropPath ?? summary.posterPath,
              seed: summary.title,
              isBackdrop: true,
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0.0, 0.38, 0.78, 1.0],
              colors: isDark
                  ? [
                      FiraPalette.darkBackground.withValues(alpha: 0.50),
                      FiraPalette.darkBackground.withValues(alpha: 0.74),
                      FiraPalette.darkBackground.withValues(alpha: 0.94),
                      scaffoldBg,
                    ]
                  : [
                      scaffoldBg.withValues(alpha: 0.44),
                      scaffoldBg.withValues(alpha: 0.80),
                      scaffoldBg.withValues(alpha: 0.96),
                      scaffoldBg,
                    ],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              stops: const [0.0, 0.82, 1.0],
              colors: [
                Colors.transparent,
                scaffoldBg.withValues(alpha: 0.25),
                scaffoldBg.withValues(alpha: 0.92),
              ],
            ),
          ),
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final tightWidth = constraints.maxWidth < 380;
            final tightHeight = constraints.maxHeight < 620;
            final needsScroll =
                constraints.maxHeight < 560 ||
                (tightWidth && constraints.maxHeight < 780);
            final posterW = tightWidth
                ? 86.0
                : (tightHeight ? 112.0 : 132.0);
            final posterH = posterW * 1.5;
            final hPad = tightWidth ? FiraSpacing.md + 2 : FiraSpacing.xl;

            final bodyColumn = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: needsScroll ? MainAxisSize.min : MainAxisSize.max,
              children: [
                Row(
                  children: [
                    MediaDetailCircleGlassButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: l10n.playerBack,
                      onPressed: config.onBack,
                    ),
                  ],
                ),
                SizedBox(
                  height: tightHeight ? FiraSpacing.md : FiraSpacing.lg,
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    MediaDetailPosterBox(
                      item: summary,
                      width: posterW,
                      height: posterH,
                      heroTag: config.heroTag,
                    ),
                    SizedBox(
                      width: tightWidth ? FiraSpacing.md : FiraSpacing.lg,
                    ),
                    Expanded(
                      child: MediaDetailHeaderMeta(
                        detail: config.detail,
                        isSeries: config.isSeries,
                        compactTitle: tightWidth || tightHeight,
                        extraMetadata: config.extraMetadata,
                      ),
                    ),
                  ],
                ),
                SizedBox(
                  height: tightHeight ? FiraSpacing.sm + 2 : FiraSpacing.md,
                ),
                MediaDetailTechBadges(
                  detail: config.detail,
                  versions: config.versions,
                ),
                SizedBox(
                  height: tightHeight ? FiraSpacing.md : FiraSpacing.lg,
                ),
                MediaDetailActionBar(config: config),
              ],
            );

            final padded = Padding(
              padding: EdgeInsets.fromLTRB(
                hPad,
                topPad + FiraSpacing.sm,
                hPad,
                bottomPad + FiraSpacing.lg,
              ),
              child: bodyColumn,
            );

            // 常规平板与折叠屏高度（>=560dp）保持真正固定不滚动的左侧舞台，
            // 仅在极矮横屏窗口下自动降级为可滚动以防溢出。
            if (needsScroll) {
              return SingleChildScrollView(child: padded);
            }
            return padded;
          },
        ),
      ],
    );
  }
}

Widget _buildEpisodesBlock(
  AppLocalizations l10n,
  MediaDetailHeroConfig heroConfig,
  MediaDetailSectionsConfig s,
) => MediaDetailEpisodesBlock(
  downloadSeasonLabel: l10n.mediaActionDownloadSeason,
  downloadingSeason: heroConfig.downloadingSeason,
  seasonKeys: s.seasonKeys,
  groupedSeasons: s.groupedSeasons,
  activeSeason: s.activeSeason,
  activeSeasonEpisodes: s.activeSeasonEpisodes,
  seriesBackdropPath:
      heroConfig.detail.summary.backdropPath ??
      heroConfig.detail.summary.posterPath,
  onSelectSeason: s.onSelectSeason,
  onPlayEpisode: s.onPlayEpisode,
  onToggleEpisodeWatched: s.onToggleEpisodeWatched,
  onEpisodeSecondaryTapUp: s.onEpisodeSecondaryTapUp,
  onEpisodeLongPress: s.onEpisodeLongPress,
  onDownloadSeason: s.onDownloadSeason,
  onMarkSeasonWatched: s.onMarkSeasonWatched,
  onMarkSeasonUnwatched: s.onMarkSeasonUnwatched,
  onPreloadNextUnwatched: s.onPreloadNextUnwatched,
  preloadingEpisodes: s.preloadingEpisodes,
  extraMetadata: s.extraMetadata,
);

class _ScrollableDetailRightPane extends StatelessWidget {
  const _ScrollableDetailRightPane({
    super.key,
    required this.heroConfig,
    required this.sections,
  });

  final MediaDetailHeroConfig heroConfig;
  final MediaDetailSectionsConfig sections;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final detail = heroConfig.detail;
    final summary = detail.summary;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return LayoutBuilder(
      builder: (context, constraints) {
        final hPad = constraints.maxWidth >= 600
            ? FiraSpacing.xl + 4
            : FiraSpacing.lg;

        SliverToBoxAdapter section(
          Widget child, {
          double top = FiraSpacing.lg,
          double bottom = FiraSpacing.sm,
        }) => SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(hPad, top, hPad, bottom),
            child: child,
          ),
        );

        return CustomScrollView(
          scrollCacheExtent: const ScrollCacheExtent.pixels(640),
          slivers: [
            SliverToBoxAdapter(child: SizedBox(height: topPad + FiraSpacing.sm)),
            if (summary.overview != null && summary.overview!.trim().isNotEmpty)
              section(
                MediaDetailOverviewSection(
                  overview: summary.overview!.trim(),
                  expanded: sections.overviewExpanded,
                  onToggle: sections.onToggleOverview,
                ),
                top: FiraSpacing.md,
              ),
            if (heroConfig.isSeries)
              section(_buildEpisodesBlock(l10n, heroConfig, sections)),
            if (sections.extras.isNotEmpty && sections.onPlayExtra != null)
              section(
                MediaDetailExtrasSection(
                  extras: sections.extras,
                  parentBackdropPath:
                      summary.backdropPath ?? summary.posterPath,
                  onPlayExtra: sections.onPlayExtra!,
                ),
              ),
            if (sections.bookmarksSection != null)
              section(sections.bookmarksSection!),
            if (sections.credits.isNotEmpty)
              section(
                MediaDetailCastSection(
                  credits: sections.credits,
                  onPersonTap: sections.onPersonTap,
                ),
              ),
            if (sections.similarItems.isNotEmpty)
              section(
                MediaDetailSimilarSection(
                  items: sections.similarItems,
                  onTapItem: sections.onTapSimilarItem,
                ),
              ),
            if (detail.streams.isNotEmpty ||
                detail.container.isNotEmpty ||
                detail.fileSize > 0)
              section(
                MediaDetailStreamsSection(detail: detail),
                bottom: FiraSpacing.xxxl + bottomPad,
              )
            else
              SliverToBoxAdapter(
                child: SizedBox(height: FiraSpacing.xxxl + bottomPad),
              ),
          ],
        );
      },
    );
  }
}

/// 详情页自适应正文壳：在 `expanded+` / Book / SpannedVertical 下启用 `MediaDetailSplitLayout`，
/// 在紧凑手机与非铰链中屏下保持经典全幅纵向影院滚动流。
class MediaDetailAdaptiveBody extends StatelessWidget {
  const MediaDetailAdaptiveBody({
    super.key,
    required this.heroConfig,
    required this.sections,
  });

  final MediaDetailHeroConfig heroConfig;
  final MediaDetailSectionsConfig sections;

  @override
  Widget build(BuildContext context) {
    final adaptive = FiraAdaptiveInfo.of(context);
    if (adaptive.shouldUseTwoPane) {
      return MediaDetailSplitLayout(
        heroConfig: heroConfig,
        sections: sections,
      );
    }

    final l10n = AppLocalizations.of(context);
    final detail = heroConfig.detail;
    final summary = detail.summary;
    final gutter = adaptive.horizontalGutter;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final bottomClearance = FiraSpacing.xxxl + bottomPad;

    SliverToBoxAdapter section(Widget child, {double bottom = FiraSpacing.sm}) =>
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.xl, gutter, bottom),
            child: child,
          ),
        );

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: MediaDetailHeroBanner(config: heroConfig, gutter: gutter),
        ),
        if (summary.overview != null && summary.overview!.trim().isNotEmpty)
          section(
            MediaDetailOverviewSection(
              overview: summary.overview!.trim(),
              expanded: sections.overviewExpanded,
              onToggle: sections.onToggleOverview,
            ),
          ),
        if (sections.bookmarksSection != null)
          section(sections.bookmarksSection!),
        if (sections.credits.isNotEmpty)
          section(
            MediaDetailCastSection(
              credits: sections.credits,
              onPersonTap: sections.onPersonTap,
            ),
          ),
        if (heroConfig.isSeries)
          section(_buildEpisodesBlock(l10n, heroConfig, sections)),
        if (sections.extras.isNotEmpty && sections.onPlayExtra != null)
          section(
            MediaDetailExtrasSection(
              extras: sections.extras,
              parentBackdropPath: summary.backdropPath ?? summary.posterPath,
              onPlayExtra: sections.onPlayExtra!,
            ),
          ),
        if (sections.similarItems.isNotEmpty)
          section(
            MediaDetailSimilarSection(
              items: sections.similarItems,
              onTapItem: sections.onTapSimilarItem,
            ),
          ),
        if (detail.streams.isNotEmpty ||
            detail.container.isNotEmpty ||
            detail.fileSize > 0)
          section(
            MediaDetailStreamsSection(detail: detail),
            bottom: FiraSpacing.md,
          ),
        SliverToBoxAdapter(
          key: const Key('media_detail_bottom_clearance'),
          child: SizedBox(height: bottomClearance),
        ),
      ],
    );
  }
}

/// 详情页主次操作栏与开播前音轨/字幕/版本预选条。
class MediaDetailActionBar extends StatelessWidget {
  const MediaDetailActionBar({super.key, required this.config});

  final MediaDetailHeroConfig config;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final detail = config.detail;
    final primaryPlayItem = config.primaryPlayItem;
    final summary = detail.summary;
    final effectiveWatched = primaryPlayItem.id == summary.id
        ? config.isWatched
        : primaryPlayItem.isWatched;
    final canResume = primaryPlayItem.positionMs > 0 && !effectiveWatched;
    final epTag = config.isSeries && primaryPlayItem.id != summary.id
        ? 'S${(primaryPlayItem.seasonNo ?? 1).toString().padLeft(2, '0')}E${(primaryPlayItem.episodeNo ?? 1).toString().padLeft(2, '0')}'
        : null;
    final ts = formatMediaTimestamp(
      Duration(milliseconds: primaryPlayItem.positionMs),
    );
    final playLabel = canResume
        ? (epTag != null
              ? '${l10n.actionResume} · $epTag ($ts)'
              : '${l10n.actionResume} · $ts')
        : (epTag != null ? '${l10n.actionPlay} · $epTag' : l10n.actionPlay);

    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(FiraRadius.control),
    );
    final secondarySurface = isDark
        ? colors.glassSurface
        : colors.surfaceElevated.withValues(alpha: 0.90);

    Widget secondaryBtn(
      IconData icon,
      Color iconColor,
      String label,
      VoidCallback onPressed, {
      Key? buttonKey,
    }) => OutlinedButton.icon(
      key: buttonKey,
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.onSurface,
        backgroundColor: secondarySurface,
        side: BorderSide(color: colors.hairlineBorder),
        shape: buttonShape,
        minimumSize: const Size(0, FiraSizes.buttonHeight),
        maximumSize: const Size(double.infinity, FiraSizes.buttonHeight),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md + 2),
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 17, color: iconColor),
      label: Text(label),
    );

    final locale = Localizations.localeOf(context);
    final seriesSkipLabel = switch (locale.languageCode.toLowerCase()) {
      'ja' => 'OP/ED スキップ設定',
      'zh' =>
        (locale.scriptCode == 'Hant' ||
                locale.countryCode == 'TW' ||
                locale.countryCode == 'HK')
            ? '片頭 / 片尾跳過設定'
            : '片头 / 片尾跳过设置',
      _ => 'Intro & Outro Skip',
    };

    final audioTracks = detail.streams
        .where((s) => s.kind.toLowerCase() == 'audio')
        .toList(growable: false);
    final subTracks = detail.streams
        .where((s) => s.kind.toLowerCase() == 'subtitle')
        .toList(growable: false);

    PopupMenuItem<String> menuItem(
      Key key,
      String value,
      IconData icon,
      String label, {
      bool enabled = true,
    }) => PopupMenuItem<String>(
      key: key,
      enabled: enabled,
      value: value,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: FiraSpacing.sm),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );

    final moreEntries = <PopupMenuEntry<String>>[
      if (canResume && config.onStartOver != null)
        menuItem(
          const Key('detail_start_over_btn'),
          'start_over',
          Icons.replay_rounded,
          l10n.mediaActionStartOver,
        ),
      if (config.isSeries && config.onConfigureSeriesSkip != null)
        menuItem(
          const Key('detail_menu_series_skip'),
          'series_skip',
          Icons.fast_forward_rounded,
          seriesSkipLabel,
        ),
      if (primaryPlayItem.id > 0)
        menuItem(
          const Key('detail_menu_external_player'),
          'external_player',
          Icons.open_in_new_rounded,
          l10n.externalPlayerOpenWith,
        ),
      if (summary.id > 0)
        menuItem(
          const Key('detail_menu_add_collection'),
          'collection',
          Icons.playlist_add_rounded,
          l10n.collectionsAddToList,
        ),
      if (primaryPlayItem.id > 0)
        menuItem(
          const Key('detail_menu_offline'),
          'offline',
          Icons.download_for_offline_outlined,
          l10n.offlineDownload,
        ),
      if (config.isSeries && config.onDownloadSeason != null)
        menuItem(
          const Key('detail_menu_download_season'),
          'download_season',
          Icons.downloading_rounded,
          l10n.mediaActionDownloadSeason,
          enabled: !config.downloadingSeason,
        ),
      if (primaryPlayItem.id > 0)
        menuItem(
          const Key('detail_menu_cast'),
          'cast',
          Icons.cast_rounded,
          l10n.castActionLabel,
        ),
      if (config.canRevealFile && primaryPlayItem.id > 0)
        menuItem(
          const Key('detail_menu_reveal_file'),
          'reveal',
          Icons.folder_open_rounded,
          l10n.revealInFolder,
        ),
      if (config.onEnrichTap != null)
        menuItem(
          const Key('detail_menu_enrich'),
          'enrich',
          Icons.auto_awesome_rounded,
          l10n.mediaActionRefreshMetadata,
        ),
      if (config.onFixMatch != null)
        menuItem(
          const Key('detail_fix_match_btn'),
          'fix_match',
          Icons.auto_fix_high_rounded,
          l10n.mediaActionFixMatch,
        ),
      if (summary.id > 0 && config.onEditMetadata != null)
        menuItem(
          const Key('detail_edit_metadata_btn'),
          'edit_metadata',
          Icons.edit_note_rounded,
          l10n.mediaActionEditMetadata,
        ),
      if (config.onShowMediaInfo != null)
        menuItem(
          const Key('detail_media_info_btn'),
          'media_info',
          Icons.info_outline_rounded,
          l10n.mediaActionMediaInfo,
        ),
      if (config.onShare != null)
        menuItem(
          const Key('detail_menu_share'),
          'share',
          Icons.qr_code_2_rounded,
          deepLinkLocalized(
            locale,
            en: 'Share & QR Link',
            zhHans: '分享与二维码链接',
            zhHant: '分享與二維碼連結',
            ja: '共有と QR リンク',
          ),
        ),
      if (summary.id > 0 && config.onWriteNfo != null)
        menuItem(
          const Key('detail_write_nfo_btn'),
          'write_nfo',
          Icons.description_outlined,
          l10n.mediaActionWriteNfo,
          enabled: !config.writingNfo,
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const Key('detail_primary_play_cta'),
              style: FilledButton.styleFrom(
                backgroundColor: colors.cinemaWhiteButton,
                foregroundColor: colors.cinemaWhiteInk,
                shape: buttonShape,
                minimumSize: const Size(0, FiraSizes.buttonHeight),
                maximumSize: const Size(double.infinity, FiraSizes.buttonHeight),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.xl),
              ),
              onPressed: config.resolvingPlayback ? null : config.onPlayPrimary,
              icon: config.resolvingPlayback
                  ? SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.cinemaWhiteInk,
                      ),
                    )
                  : Icon(
                      opticalDiscBadgeLabel(detail, config.versions) != null
                          ? Icons.album_rounded
                          : Icons.play_arrow_rounded,
                      size: 20,
                    ),
              label: Text(
                playLabel,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            secondaryBtn(
              config.isFavorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              config.isFavorite ? colors.danger : colors.onSurface,
              config.isFavorite
                  ? l10n.mediaActionFavorited
                  : l10n.mediaActionFavorite,
              config.onToggleFavorite,
              buttonKey: const Key('detail_favorite_btn'),
            ),
            secondaryBtn(
              config.isWatched
                  ? Icons.check_circle_rounded
                  : Icons.check_circle_outline_rounded,
              config.isWatched ? colors.flameGold : colors.onSurface,
              config.isWatched
                  ? l10n.personWatchedBadge
                  : l10n.mediaActionMarkWatched,
              config.onToggleWatched,
              buttonKey: const Key('detail_watched_btn'),
            ),
            if (moreEntries.isNotEmpty)
              PopupMenuButton<String>(
                key: const Key('detail_more_actions_btn'),
                tooltip: l10n.mediaActionMore,
                onSelected: (value) {
                  switch (value) {
                    case 'start_over':
                      config.onStartOver?.call();
                    case 'series_skip':
                      config.onConfigureSeriesSkip?.call();
                    case 'external_player':
                      config.onOpenExternalPlayer();
                    case 'collection':
                      config.onAddToCollection();
                    case 'offline':
                      config.onOfflineDownload();
                    case 'download_season':
                      config.onDownloadSeason?.call();
                    case 'cast':
                      config.onCast();
                    case 'reveal':
                      config.onRevealFile();
                    case 'enrich':
                      config.onEnrichTap?.call();
                    case 'fix_match':
                      config.onFixMatch?.call();
                    case 'edit_metadata':
                      config.onEditMetadata?.call();
                    case 'media_info':
                      config.onShowMediaInfo?.call();
                    case 'share':
                      config.onShare?.call();
                    case 'write_nfo':
                      config.onWriteNfo?.call();
                  }
                },
                itemBuilder: (_) => moreEntries,
                child: Container(
                  width: FiraSizes.buttonHeight,
                  height: FiraSizes.buttonHeight,
                  decoration: BoxDecoration(
                    color: secondarySurface,
                    borderRadius: BorderRadius.circular(FiraRadius.control),
                    border: Border.all(color: colors.hairlineBorder),
                  ),
                  alignment: Alignment.center,
                  child: config.writingNfo || config.downloadingSeason
                      ? SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onSurface,
                          ),
                        )
                      : Icon(
                          Icons.more_horiz_rounded,
                          size: 20,
                          color: colors.onSurface,
                        ),
                ),
              ),
          ],
        ),
        if ((config.versions.length > 1 && config.onPickVersion != null) ||
            (audioTracks.isNotEmpty && config.onSelectAudioIndex != null) ||
            (subTracks.isNotEmpty && config.onSelectSubtitleIndex != null)) ...[
          const SizedBox(height: FiraSpacing.md),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                if (config.versions.length > 1 && config.onPickVersion != null) ...[
                  ActionChip(
                    key: const Key('preplay_version_chip'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    avatar: const Icon(Icons.layers_rounded, size: 15),
                    label: Text(
                      l10n.mediaDetailVersionChip(
                        config.versions[config.selectedVersionIndex
                                .clamp(0, config.versions.length - 1)]
                            .versionLabel,
                      ),
                    ),
                    onPressed: config.onPickVersion,
                  ),
                  const SizedBox(width: FiraSpacing.xs + 2),
                ],
                if (audioTracks.isNotEmpty && config.onSelectAudioIndex != null) ...[
                  ActionChip(
                    key: const Key('preplay_audio_chip'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    avatar: const Icon(Icons.audiotrack_rounded, size: 15),
                    label: Text(
                      l10n.mediaDetailAudioChip(
                        audioTracks[config.selectedAudioIndex
                                .clamp(0, audioTracks.length - 1)]
                            .language
                            ?.toUpperCase() ??
                            audioTracks[config.selectedAudioIndex
                                    .clamp(0, audioTracks.length - 1)]
                                .codec
                                .toUpperCase(),
                      ),
                    ),
                    onPressed: () => config.onSelectAudioIndex!(
                      (config.selectedAudioIndex + 1) % audioTracks.length,
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.xs + 2),
                ],
                if (subTracks.isNotEmpty && config.onSelectSubtitleIndex != null)
                  ActionChip(
                    key: const Key('preplay_sub_chip'),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    avatar: Icon(
                      config.selectedSubtitleIndex < 0
                          ? Icons.subtitles_off_rounded
                          : Icons.subtitles_rounded,
                      size: 15,
                    ),
                    label: Text(
                      l10n.mediaDetailSubChip(
                        config.selectedSubtitleIndex < 0
                            ? l10n.playerNoSubtitles
                            : (subTracks[config.selectedSubtitleIndex
                                      .clamp(0, subTracks.length - 1)]
                                  .language
                                  ?.toUpperCase() ??
                                  subTracks[config.selectedSubtitleIndex
                                          .clamp(0, subTracks.length - 1)]
                                      .codec
                                      .toUpperCase()),
                      ),
                    ),
                    onPressed: () {
                      final next = config.selectedSubtitleIndex < 0
                          ? 0
                          : (config.selectedSubtitleIndex + 1 < subTracks.length
                                ? config.selectedSubtitleIndex + 1
                                : -1);
                      config.onSelectSubtitleIndex!(next);
                    },
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
