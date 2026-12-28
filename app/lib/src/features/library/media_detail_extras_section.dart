// 影视详情页「特典与花絮 / Extras & Specials」横向剧照卡片货架（同时支持电影与剧集）。
// 严格遵循 design/UI_DESIGN_SPEC.md：零硬编码 Color(0x...)、零 zh? 三元、16:9 剧照 + 分类标签 + 一键播放。

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_media_extra_metadata.dart';
import '../../theme/theme.dart';
import 'media_detail_episodes_section.dart';
import 'media_detail_hero.dart';

/// 判断子条目是否为 Jellyfin / 动漫二级目录附属特典（与常规剧集单集 `episode` 区分）。
bool isExtraMediaItem(FiraMediaItem item) =>
    item.kind.toLowerCase() == 'other' || item.uid.startsWith('extra:');

/// 将 `detail.episodes` 拆分为常规剧集分集与附属特典两个列表。
({List<FiraMediaItem> episodes, List<FiraMediaItem> extras})
splitRegularEpisodesAndExtras(List<FiraMediaItem> children) {
  final episodes = <FiraMediaItem>[];
  final extras = <FiraMediaItem>[];
  for (final child in children) {
    if (isExtraMediaItem(child)) {
      extras.add(child);
    } else {
      episodes.add(child);
    }
  }
  return (episodes: episodes, extras: extras);
}

/// 从附属特典条目的 `uid`（`extra:<kind>:<hash>`）或标题启发式提取规范分类键。
String extractExtraKind(FiraMediaItem item) {
  final uid = item.uid.trim();
  if (uid.startsWith('extra:')) {
    final parts = uid.split(':');
    if (parts.length >= 2 && parts[1].trim().isNotEmpty) {
      return parts[1].trim().toLowerCase();
    }
  }
  final orig = item.originalTitle?.trim().toLowerCase() ?? '';
  if (_knownExtraKinds.contains(orig)) {
    return orig;
  }
  final lowerTitle = item.title.toLowerCase();
  if (lowerTitle.contains('ncop') || lowerTitle.contains('nced')) {
    return 'ncop_nced';
  }
  if (lowerTitle.contains('trailer') ||
      lowerTitle.contains('teaser') ||
      lowerTitle.contains('pv') ||
      lowerTitle.contains('cm') ||
      lowerTitle.contains('预告') ||
      lowerTitle.contains('預告')) {
    return 'trailer';
  }
  if (lowerTitle.contains('behind') ||
      lowerTitle.contains('making') ||
      lowerTitle.contains('幕后') ||
      lowerTitle.contains('幕後') ||
      lowerTitle.contains('花絮')) {
    return 'behind_the_scenes';
  }
  if (lowerTitle.contains('deleted') ||
      lowerTitle.contains('删减') ||
      lowerTitle.contains('刪減')) {
    return 'deleted_scene';
  }
  if (lowerTitle.contains('featurette') || lowerTitle.contains('片花')) {
    return 'featurette';
  }
  if (lowerTitle.contains('interview') ||
      lowerTitle.contains('访谈') ||
      lowerTitle.contains('訪談')) {
    return 'interview';
  }
  if (lowerTitle.contains('menu') ||
      lowerTitle.contains('菜单') ||
      lowerTitle.contains('選單')) {
    return 'menu';
  }
  if (lowerTitle.contains('short')) {
    return 'short';
  }
  if (lowerTitle.contains('ova') ||
      lowerTitle.contains('oad') ||
      lowerTitle.contains('special') ||
      lowerTitle.contains('番外')) {
    return 'special';
  }
  return 'bonus';
}

const Set<String> _knownExtraKinds = {
  'trailer',
  'behind_the_scenes',
  'deleted_scene',
  'featurette',
  'interview',
  'scene',
  'short',
  'ncop_nced',
  'menu',
  'special',
  'sample',
  'bonus',
  'other',
};

String _pickLocaleCopy(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) {
  switch (locale.languageCode.toLowerCase()) {
    case 'ja':
      return ja;
    case 'zh':
      final isHant =
          locale.scriptCode == 'Hant' ||
          locale.countryCode == 'TW' ||
          locale.countryCode == 'HK' ||
          locale.countryCode == 'MO';
      return isHant ? zhHant : zhHans;
    default:
      return en;
  }
}

/// 4 语种「特典与花絮」分区标题。
String extrasSectionTitle(Locale locale) => _pickLocaleCopy(
  locale,
  en: 'Extras & Specials',
  zhHans: '特典与花絮',
  zhHant: '特典與花絮',
  ja: '特典・映像特典',
);

/// 4 语种特典分类徽章文案。
String extraKindBadgeLabel(Locale locale, String kind) => switch (kind) {
  'trailer' => _pickLocaleCopy(
    locale,
    en: 'Trailer',
    zhHans: '预告片',
    zhHant: '預告片',
    ja: '予告編',
  ),
  'behind_the_scenes' => _pickLocaleCopy(
    locale,
    en: 'Behind the Scenes',
    zhHans: '幕后花絮',
    zhHant: '幕後花絮',
    ja: 'メイキング',
  ),
  'deleted_scene' => _pickLocaleCopy(
    locale,
    en: 'Deleted Scene',
    zhHans: '删减片段',
    zhHant: '刪減片段',
    ja: '未公開シーン',
  ),
  'featurette' => _pickLocaleCopy(
    locale,
    en: 'Featurette',
    zhHans: '花絮短片',
    zhHant: '花絮短片',
    ja: '特別映像',
  ),
  'interview' => _pickLocaleCopy(
    locale,
    en: 'Interview',
    zhHans: '访谈',
    zhHant: '訪談',
    ja: 'インタビュー',
  ),
  'scene' => _pickLocaleCopy(
    locale,
    en: 'Scene',
    zhHans: '片段',
    zhHant: '片段',
    ja: 'シーン',
  ),
  'short' => _pickLocaleCopy(
    locale,
    en: 'Short',
    zhHans: '短片',
    zhHant: '短片',
    ja: 'ショート',
  ),
  'ncop_nced' => 'NCOP / NCED',
  'menu' => _pickLocaleCopy(
    locale,
    en: 'Menu',
    zhHans: '菜单',
    zhHant: '選單',
    ja: 'メニュー',
  ),
  'special' => _pickLocaleCopy(
    locale,
    en: 'Special',
    zhHans: '特别篇',
    zhHant: '特別篇',
    ja: 'スペシャル',
  ),
  'sample' => _pickLocaleCopy(
    locale,
    en: 'Sample',
    zhHans: '样片',
    zhHant: '樣片',
    ja: 'サンプル',
  ),
  _ => _pickLocaleCopy(
    locale,
    en: 'Bonus',
    zhHans: '特典',
    zhHant: '特典',
    ja: '特典',
  ),
};

String _formatExtraDuration(Locale locale, int durationMs) {
  if (durationMs <= 0) return '';
  final totalSeconds = (durationMs / 1000).round();
  if (totalSeconds < 60) {
    return _pickLocaleCopy(
      locale,
      en: '${totalSeconds}s',
      zhHans: '$totalSeconds秒',
      zhHant: '$totalSeconds秒',
      ja: '$totalSeconds秒',
    );
  }
  final totalMinutes = totalSeconds ~/ 60;
  final hours = totalMinutes ~/ 60;
  final mins = totalMinutes % 60;
  if (hours > 0) {
    return _pickLocaleCopy(
      locale,
      en: mins > 0 ? '${hours}h ${mins}m' : '${hours}h',
      zhHans: mins > 0 ? '$hours小时$mins分' : '$hours小时',
      zhHant: mins > 0 ? '$hours小時$mins分' : '$hours小時',
      ja: mins > 0 ? '$hours時間$mins分' : '$hours時間',
    );
  }
  return _pickLocaleCopy(
    locale,
    en: '${totalMinutes}m',
    zhHans: '$totalMinutes分钟',
    zhHant: '$totalMinutes分鐘',
    ja: '$totalMinutes分',
  );
}

/// 电影与剧集详情页共享的「特典与花絮 / Extras & Specials」水平滚动卡片货架。
class MediaDetailExtrasSection extends StatelessWidget {
  const MediaDetailExtrasSection({
    super.key,
    required this.extras,
    required this.onPlayExtra,
    this.parentBackdropPath,
  });

  final List<FiraMediaItem> extras;
  final ValueChanged<FiraMediaItem> onPlayExtra;
  final String? parentBackdropPath;

  @override
  Widget build(BuildContext context) {
    if (extras.isEmpty) return const SizedBox.shrink();
    final locale = Localizations.localeOf(context);
    return Column(
      key: const Key('media_detail_extras_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FiraSectionHeader(
          title: extrasSectionTitle(locale),
          count: extras.length,
        ),
        const SizedBox(height: FiraSpacing.md),
        SizedBox(
          height: 214,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: extras.length,
            separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.md),
            itemBuilder: (_, idx) => SizedBox(
              width: 248,
              child: _ExtraCard(
                extra: extras[idx],
                parentBackdropPath: parentBackdropPath,
                onTap: () => onPlayExtra(extras[idx]),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ExtraCard extends StatefulWidget {
  const _ExtraCard({
    required this.extra,
    required this.onTap,
    this.parentBackdropPath,
  });

  final FiraMediaItem extra;
  final VoidCallback onTap;
  final String? parentBackdropPath;

  @override
  State<_ExtraCard> createState() => _ExtraCardState();
}

class _ExtraCardState extends State<_ExtraCard> {
  bool _hovered = false;
  bool _focused = false;
  bool _pressed = false;

  void _setPressed(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final extra = widget.extra;
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final animDuration = disableAnimations ? Duration.zero : FiraDurations.fast;
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final highlighted = (!isMobile && _hovered) || _focused;

    final kindKey = extractExtraKind(extra);
    final categoryLabel = extraKindBadgeLabel(locale, kindKey);
    final durationLabel = _formatExtraDuration(locale, extra.durationMs);
    final stillPath = extra.backdropPath ?? extra.posterPath;
    final hasDedicatedStill = stillPath != null && stillPath.trim().isNotEmpty;
    final resolvedArtwork = hasDedicatedStill
        ? stillPath
        : widget.parentBackdropPath;
    final progress = extra.progressFraction.clamp(0.0, 1.0);
    final targetScale = _pressed ? 0.985 : (highlighted ? 1.015 : 1.0);

    final metaParts = <String>[
      if (durationLabel.isNotEmpty) durationLabel,
      if (extra.resolutionBadge != null && extra.resolutionBadge!.isNotEmpty)
        extra.resolutionBadge!,
    ];

    final card = AnimatedScale(
      scale: disableAnimations ? 1.0 : targetScale,
      duration: animDuration,
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: animDuration,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: BorderRadius.circular(FiraRadius.stillCard),
          border: Border.all(
            color: _focused
                ? colors.accent
                : highlighted
                ? colors.accent.withValues(alpha: 0.5)
                : colors.hairlineBorder,
            width: _focused ? 1.6 : (highlighted ? 1.1 : 0.75),
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(FiraRadius.stillCard),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: Key('extra_card_${extra.id}'),
            onFocusChange: (hasFocus) {
              if (_focused != hasFocus) setState(() => _focused = hasFocus);
              if (hasFocus) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted || Scrollable.maybeOf(context) == null) return;
                  Scrollable.ensureVisible(
                    context,
                    alignment: 0.5,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : FiraDurations.normal,
                    curve: Curves.easeOutCubic,
                  );
                });
              }
            },
            onHighlightChanged: _setPressed,
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(FiraRadius.stillCard),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      MediaDetailArtwork(
                        key: ValueKey('extra_still_${extra.id}'),
                        path: resolvedArtwork,
                        seed: '${extra.title}_$kindKey',
                        isBackdrop: true,
                        showFilmPlaceholderIcon: !hasDedicatedStill,
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              FiraPalette.oledBackground.withValues(
                                alpha: 0.14,
                              ),
                              FiraPalette.oledBackground.withValues(
                                alpha: 0.62,
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        top: FiraSpacing.sm,
                        left: FiraSpacing.sm,
                        child: Container(
                          key: Key('extra_category_pill_${extra.id}'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: FiraSpacing.sm,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: FiraPalette.darkBackground.withValues(
                              alpha: 0.84,
                            ),
                            borderRadius: BorderRadius.circular(
                              FiraRadius.pill,
                            ),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.22),
                            ),
                          ),
                          child: Text(
                            categoryLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: FiraPalette.cinemaWhiteButton,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ),
                      ),
                      if (durationLabel.isNotEmpty)
                        Positioned(
                          right: FiraSpacing.sm,
                          bottom: FiraSpacing.sm,
                          child: Container(
                            key: Key('extra_duration_${extra.id}'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.xs + 2,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: FiraPalette.oledBackground.withValues(
                                alpha: 0.82,
                              ),
                              borderRadius: BorderRadius.circular(
                                FiraRadius.xs,
                              ),
                            ),
                            child: Text(
                              durationLabel,
                              style: const TextStyle(
                                color: FiraPalette.cinemaWhiteButton,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      Center(
                        child: AnimatedOpacity(
                          opacity: isMobile
                              ? 0.92
                              : (highlighted ? 1.0 : 0.76),
                          duration: animDuration,
                          curve: Curves.easeOutCubic,
                          child: AnimatedContainer(
                            duration: animDuration,
                            curve: Curves.easeOutCubic,
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: highlighted
                                  ? FiraPalette.cinemaWhiteButton
                                  : FiraPalette.oledBackground.withValues(
                                      alpha: 0.62,
                                    ),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(
                                  alpha: highlighted ? 0.9 : 0.28,
                                ),
                              ),
                            ),
                            child: Icon(
                              Icons.play_arrow_rounded,
                              color: highlighted
                                  ? FiraPalette.cinemaWhiteInk
                                  : FiraPalette.cinemaWhiteButton,
                              size: 23,
                            ),
                          ),
                        ),
                      ),
                      if (progress > 0 && !extra.isWatched)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 3.5,
                            backgroundColor: FiraPalette.oledBackground
                                .withValues(alpha: 0.55),
                            valueColor: AlwaysStoppedAnimation(colors.accent),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.md,
                      vertical: FiraSpacing.sm,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          extra.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (metaParts.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            metaParts.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return RepaintBoundary(
      child: isMobile
          ? card
          : MouseRegion(
              onEnter: (_) => setState(() => _hovered = true),
              onExit: (_) => setState(() {
                _hovered = false;
                _pressed = false;
              }),
              cursor: SystemMouseCursors.click,
              child: card,
            ),
    );
  }
}

/// 分季单集区块包装器（含整季下载按钮与 `MediaDetailEpisodesSection`），供单栏/双栏详情页复用。
class MediaDetailEpisodesBlock extends StatelessWidget {
  const MediaDetailEpisodesBlock({
    super.key,
    required this.downloadSeasonLabel,
    required this.downloadingSeason,
    required this.seasonKeys,
    required this.groupedSeasons,
    required this.activeSeason,
    required this.activeSeasonEpisodes,
    required this.seriesBackdropPath,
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
    this.extraMetadata = FiraMediaExtraMetadata.empty,
  });

  final String downloadSeasonLabel;
  final bool downloadingSeason;
  final List<int> seasonKeys;
  final Map<int, List<FiraMediaItem>> groupedSeasons;
  final int? activeSeason;
  final List<FiraMediaItem> activeSeasonEpisodes;
  final String? seriesBackdropPath;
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
  final FiraMediaExtraMetadata extraMetadata;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (activeSeason != null &&
            activeSeasonEpisodes.isNotEmpty &&
            onDownloadSeason != null)
          Padding(
            padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
            child: OutlinedButton.icon(
              key: const Key('download_entire_season_btn'),
              onPressed: downloadingSeason ? null : onDownloadSeason,
              icon: downloadingSeason
                  ? const SizedBox.square(
                      dimension: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.downloading_rounded, size: 17),
              label: Text(downloadSeasonLabel),
            ),
          ),
        MediaDetailEpisodesSection(
          seasonKeys: seasonKeys,
          groupedSeasons: groupedSeasons,
          activeSeason: activeSeason,
          seriesBackdropPath: seriesBackdropPath,
          onSelectSeason: onSelectSeason,
          onPlayEpisode: onPlayEpisode,
          onToggleEpisodeWatched: onToggleEpisodeWatched,
          onEpisodeSecondaryTapUp: onEpisodeSecondaryTapUp,
          onEpisodeLongPress: onEpisodeLongPress,
          onMarkSeasonWatched: onMarkSeasonWatched,
          onMarkSeasonUnwatched: onMarkSeasonUnwatched,
          onPreloadNextUnwatched: onPreloadNextUnwatched,
          preloadingEpisodes: preloadingEpisodes,
          extraMetadata: extraMetadata,
        ),
      ],
    );
  }
}
