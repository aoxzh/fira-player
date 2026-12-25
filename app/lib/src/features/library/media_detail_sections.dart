// 影视详情页子分区：剧情简介、演职员头像条（LIB-08）、分季单集网格与媒体轨道明细。

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'media_detail_hero.dart';
import 'person_detail_page.dart';
import 'poster_card.dart';

/// 将核心库演职员角色字符串映射为 [PersonRole]。
PersonRole parsePersonRole(String raw) => switch (raw.trim().toLowerCase()) {
  'director' => PersonRole.director,
  'writer' || 'screenplay' || 'author' => PersonRole.writer,
  'producer' || 'executive producer' => PersonRole.producer,
  'actor' || 'actress' || 'cast' || 'voice' => PersonRole.actor,
  _ => PersonRole.crew,
};

/// 详情页演职员简要条目（用于点击跳转 [PersonDetailPage]）。
@immutable
class MediaCreditPerson {
  const MediaCreditPerson({
    this.personId,
    required this.name,
    this.originalName,
    this.role = PersonRole.actor,
    this.character,
    this.avatarPath,
    this.biography,
  });

  final int? personId;
  final String name;
  final String? originalName;
  final PersonRole role;
  final String? character;
  final String? avatarPath;
  final String? biography;

  factory MediaCreditPerson.fromCore(FiraItemCredit c) => MediaCreditPerson(
    personId: c.personId,
    name: c.name,
    originalName: c.originalName,
    role: parsePersonRole(c.role),
    character: c.characterName,
    avatarPath: c.profileImagePath,
  );
}

/// 剧情简介折叠块。
class MediaDetailOverviewSection extends StatelessWidget {
  const MediaDetailOverviewSection({
    super.key,
    required this.overview,
    required this.expanded,
    required this.onToggle,
  });

  final String overview;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;
    final colors = context.firaColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final canExpand = overview.length > 120 || overview.contains('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FiraSectionHeader(title: l10n.mediaDetailOverview),
        const SizedBox(height: FiraSpacing.sm),
        AnimatedSize(
          duration: disableAnimations ? Duration.zero : FiraDurations.fast,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: Text(
            overview,
            maxLines: expanded ? null : 3,
            overflow: expanded ? TextOverflow.visible : TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.6,
            ),
          ),
        ),
        if (canExpand)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xs),
                minimumSize: const Size(0, 32),
              ),
              onPressed: onToggle,
              child: Text(
                expanded
                    ? l10n.mediaDetailShowLess
                    : l10n.mediaDetailShowMore,
              ),
            ),
          ),
      ],
    );
  }
}

/// 演职员横向芯片列表（LIB-08），点击打开 [PersonDetailPage]。
class MediaDetailCastSection extends StatelessWidget {
  const MediaDetailCastSection({
    super.key,
    required this.credits,
    required this.onPersonTap,
  });

  final List<MediaCreditPerson> credits;
  final ValueChanged<MediaCreditPerson> onPersonTap;

  String _initials(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    }
    return (trimmed.length >= 2 ? trimmed.substring(0, 2) : trimmed)
        .toUpperCase();
  }

  String _roleText(AppLocalizations l10n, PersonRole role) => switch (role) {
    PersonRole.actor => l10n.personRoleActor,
    PersonRole.director => l10n.personRoleDirector,
    PersonRole.writer => l10n.personRoleWriter,
    PersonRole.producer => l10n.personRoleProducer,
    PersonRole.crew => l10n.personRoleCrew,
  };

  @override
  Widget build(BuildContext context) {
    if (credits.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FiraSectionHeader(title: l10n.personTitle),
        const SizedBox(height: FiraSpacing.md),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (var i = 0; i < credits.length; i++) ...[
                if (i > 0) const SizedBox(width: FiraSpacing.sm),
                InkWell(
                  onTap: () => onPersonTap(credits[i]),
                  borderRadius: BorderRadius.circular(FiraRadius.pill),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(
                      FiraSpacing.xs + 2,
                      FiraSpacing.xs + 2,
                      FiraSpacing.md,
                      FiraSpacing.xs + 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceElevated,
                      borderRadius: BorderRadius.circular(FiraRadius.pill),
                      border: Border.all(color: colors.hairlineBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _CreditAvatar(
                          name: credits[i].name,
                          avatarPath: credits[i].avatarPath,
                          initials: _initials(credits[i].name),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              credits[i].name,
                              style: textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              credits[i].character?.trim().isNotEmpty == true
                                  ? l10n.personAsCharacter(
                                      credits[i].character!.trim(),
                                    )
                                  : _roleText(l10n, credits[i].role),
                              style: textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 分季切换与单集剧照列表。
class MediaDetailEpisodesSection extends StatelessWidget {
  const MediaDetailEpisodesSection({
    super.key,
    required this.seasonKeys,
    required this.groupedSeasons,
    required this.activeSeason,
    required this.onSelectSeason,
    required this.onPlayEpisode,
    this.seriesBackdropPath,
    this.onMarkSeasonWatched,
    this.onMarkSeasonUnwatched,
    this.onToggleEpisodeWatched,
    this.onEpisodeSecondaryTapUp,
    this.onEpisodeLongPress,
    this.onPreloadNextUnwatched,
    this.preloadingEpisodes = false,
  });

  final List<int> seasonKeys;
  final Map<int, List<FiraMediaItem>> groupedSeasons;
  final int? activeSeason;
  final ValueChanged<int> onSelectSeason;
  final void Function(FiraMediaItem episode, List<FiraMediaItem> seasonEpisodes)
  onPlayEpisode;
  final String? seriesBackdropPath;
  final VoidCallback? onMarkSeasonWatched;
  final VoidCallback? onMarkSeasonUnwatched;
  final ValueChanged<FiraMediaItem>? onToggleEpisodeWatched;
  final void Function(FiraMediaItem episode, Offset globalPosition)?
  onEpisodeSecondaryTapUp;
  final ValueChanged<FiraMediaItem>? onEpisodeLongPress;
  final VoidCallback? onPreloadNextUnwatched;
  final bool preloadingEpisodes;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final textTheme = Theme.of(context).textTheme;
    final colors = context.firaColors;
    final episodes = activeSeason != null
        ? (groupedSeasons[activeSeason] ?? const <FiraMediaItem>[])
        : const <FiraMediaItem>[];
    String seasonLabel(int s) =>
        s == 0 ? l10n.mediaDetailSpecials : l10n.mediaDetailSeasonNumber(s);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.mediaDetailEpisodesHeading,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                Text(
                  '(${episodes.length})',
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                if (onPreloadNextUnwatched != null && episodes.isNotEmpty)
                  OutlinedButton.icon(
                    key: const Key('preload_next_episodes_btn'),
                    onPressed: preloadingEpisodes
                        ? null
                        : onPreloadNextUnwatched,
                    icon: preloadingEpisodes
                        ? const SizedBox.square(
                            dimension: 15,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(
                            Icons.download_for_offline_outlined,
                            size: 17,
                          ),
                    label: Text(l10n.mediaDetailPreloadNext3),
                  ),
                if (onMarkSeasonWatched != null && episodes.isNotEmpty)
                  TextButton.icon(
                    key: const Key('mark_season_watched_btn'),
                    onPressed: onMarkSeasonWatched,
                    icon: const Icon(Icons.done_all_rounded, size: 17),
                    label: Text(l10n.mediaDetailMarkSeasonWatched),
                  ),
                if (onMarkSeasonUnwatched != null &&
                    episodes.any((e) => e.isWatched))
                  TextButton.icon(
                    key: const Key('mark_season_unwatched_btn'),
                    onPressed: onMarkSeasonUnwatched,
                    icon: const Icon(Icons.remove_done_rounded, size: 17),
                    label: Text(l10n.mediaDetailMarkSeasonUnwatched),
                  ),
              ],
            ),
          ],
        ),
        if (seasonKeys.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.md),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < seasonKeys.length; i++) ...[
                  if (i > 0) const SizedBox(width: FiraSpacing.sm),
                  ChoiceChip(
                    label: Text(seasonLabel(seasonKeys[i])),
                    selected: seasonKeys[i] == activeSeason,
                    onSelected: (_) => onSelectSeason(seasonKeys[i]),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: FiraSpacing.lg),
        AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : FiraDurations.fast,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: episodes.isEmpty
              ? Align(
                  key: ValueKey('season_empty_$activeSeason'),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    l10n.mediaDetailNoEpisodes,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              : LayoutBuilder(
                  key: ValueKey('season_grid_${activeSeason}_${episodes.length}'),
                  builder: (context, constraints) {
                    const spacing = FiraSpacing.lg;
                    final cols = constraints.maxWidth >= 1080
                        ? 3
                        : (constraints.maxWidth >= 600 ? 2 : 1);
                    final cardWidth =
                        (constraints.maxWidth - spacing * (cols - 1)) / cols;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: [
                        for (var i = 0; i < episodes.length; i++)
                          SizedBox(
                            width: cardWidth,
                            child: MediaDetailEpisodeCard(
                              episode: episodes[i],
                              fallbackIndex: i + 1,
                              zh: zh,
                              seriesBackdropPath: seriesBackdropPath,
                              onTap: () => onPlayEpisode(episodes[i], episodes),
                              onToggleWatched: onToggleEpisodeWatched != null
                                  ? () => onToggleEpisodeWatched!(episodes[i])
                                  : null,
                              onSecondaryTapUp: onEpisodeSecondaryTapUp != null
                                  ? (pos) => onEpisodeSecondaryTapUp!(
                                      episodes[i],
                                      pos,
                                    )
                                  : null,
                              onLongPress: onEpisodeLongPress != null
                                  ? () => onEpisodeLongPress!(episodes[i])
                                  : null,
                            ),
                          ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// 「相似推荐 / More Like This」2:3 电影海报横排（Jellyfin / Infuse 体验对等）。
class MediaDetailSimilarSection extends StatelessWidget {
  const MediaDetailSimilarSection({
    super.key,
    required this.items,
    required this.onTapItem,
  });

  final List<FiraMediaItem> items;
  final ValueChanged<FiraMediaItem> onTapItem;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FiraSectionHeader(title: l10n.mediaDetailMoreLikeThis),
        const SizedBox(height: FiraSpacing.md),
        SizedBox(
          height: 274,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) =>
                const SizedBox(width: FiraSpacing.md + 2),
            itemBuilder: (_, idx) => SizedBox(
              width: 146,
              child: PosterCard(
                item: items[idx],
                onTap: () => onTapItem(items[idx]),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 媒体视频/音频/字幕轨道明细。
class MediaDetailStreamsSection extends StatelessWidget {
  const MediaDetailStreamsSection({super.key, required this.detail});

  final FiraMediaDetail detail;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final videos = detail.streams
        .where((s) => s.kind.toLowerCase() == 'video')
        .toList();
    final audios = detail.streams
        .where((s) => s.kind.toLowerCase() == 'audio')
        .toList();
    final subs = detail.streams
        .where((s) => s.kind.toLowerCase() == 'subtitle')
        .toList();

    Widget group(IconData icon, String heading, List<FiraMediaStream> items) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 17, color: colors.onSurfaceVariant),
                const SizedBox(width: FiraSpacing.sm),
                Text(
                  heading,
                  style: textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(height: FiraSpacing.sm),
              _buildStreamRow(textTheme, colors, items[i]),
            ],
          ],
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (detail.summary.id > 0)
          MediaDetailNsfwMetadataSection(
            itemId: detail.summary.id,
            bottomSpacing: FiraSpacing.lg,
          ),
        FiraSectionHeader(title: l10n.mediaDetailStreamsHeading),
        const SizedBox(height: FiraSpacing.md),
        FiraSurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (videos.isNotEmpty)
                group(
                  Icons.videocam_rounded,
                  l10n.mediaDetailVideoStreams,
                  videos,
                ),
              if (audios.isNotEmpty) ...[
                if (videos.isNotEmpty)
                  Divider(
                    height: FiraSpacing.xl,
                    color: colors.hairlineBorder,
                  ),
                group(
                  Icons.audiotrack_rounded,
                  l10n.mediaDetailAudioStreams,
                  audios,
                ),
              ],
              if (subs.isNotEmpty) ...[
                if (videos.isNotEmpty || audios.isNotEmpty)
                  Divider(
                    height: FiraSpacing.xl,
                    color: colors.hairlineBorder,
                  ),
                group(
                  Icons.subtitles_rounded,
                  l10n.playerSubtitles,
                  subs,
                ),
              ],
              if (videos.isEmpty && audios.isEmpty && subs.isEmpty)
                Text(
                  l10n.mediaDetailContainerSize(
                    detail.container.toUpperCase(),
                    formatMediaFileSize(detail.fileSize),
                  ),
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStreamRow(
    TextTheme textTheme,
    FiraColors colors,
    FiraMediaStream s,
  ) {
    final details = <String>[
      if (s.width != null && s.height != null) '${s.width}×${s.height}',
      if (s.channels != null && s.channels! > 0)
        formatMediaChannels(s.channels!),
      if (s.title != null && s.title!.trim().isNotEmpty) s.title!.trim(),
    ];
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FiraMetaTag(label: s.codec.isEmpty ? 'UNKNOWN' : s.codec.toUpperCase()),
        if (s.language != null && s.language!.trim().isNotEmpty)
          FiraMetaTag(label: s.language!.trim().toUpperCase()),
        if (details.isNotEmpty)
          Text(
            details.join(' · '),
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        if (s.isDefault) const FiraMetaTag(label: 'DEFAULT'),
        if (s.isForced) const FiraMetaTag(label: 'FORCED'),
        if (s.isExternal) const FiraMetaTag(label: 'EXT'),
      ],
    );
  }
}

class _CreditAvatar extends StatelessWidget {
  const _CreditAvatar({
    required this.name,
    required this.avatarPath,
    required this.initials,
  });

  final String name;
  final String? avatarPath;
  final String initials;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final trimmed = avatarPath?.trim() ?? '';

    Widget fallback() => CircleAvatar(
      radius: 17,
      backgroundColor: colors.surfaceVariant,
      child: Text(
        initials,
        style: textTheme.labelSmall?.copyWith(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    if (trimmed.isEmpty) return fallback();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return ClipOval(
        child: Image.network(
          trimmed,
          width: 34,
          height: 34,
          fit: BoxFit.cover,
          cacheWidth: 96,
          errorBuilder: (_, _, _) => fallback(),
        ),
      );
    }
    return ClipOval(
      child: Image.file(
        File(trimmed),
        width: 34,
        height: 34,
        fit: BoxFit.cover,
        cacheWidth: 96,
        errorBuilder: (_, _, _) => fallback(),
      ),
    );
  }
}

/// Applies optimistic local watched overrides to [episodes].
List<FiraMediaItem> applyEpisodeWatchedOverrides(
  List<FiraMediaItem> episodes,
  Map<int, bool> overrides,
) {
  if (overrides.isEmpty) return episodes;
  return [
    for (final ep in episodes)
      if (overrides.containsKey(ep.id) && overrides[ep.id] != ep.isWatched)
        FiraMediaItem(
          id: ep.id,
          uid: ep.uid,
          kind: ep.kind,
          parentId: ep.parentId,
          title: ep.title,
          originalTitle: ep.originalTitle,
          year: ep.year,
          overview: ep.overview,
          rating: ep.rating,
          seasonNo: ep.seasonNo,
          episodeNo: ep.episodeNo,
          posterPath: ep.posterPath,
          backdropPath: ep.backdropPath,
          resolutionBadge: ep.resolutionBadge,
          hdrBadge: ep.hdrBadge,
          videoCodec: ep.videoCodec,
          durationMs: ep.durationMs,
          positionMs: overrides[ep.id]!
              ? (ep.durationMs > 0 ? ep.durationMs : 1000)
              : 0,
          isWatched: overrides[ep.id]!,
          isFavorite: ep.isFavorite,
          childCount: ep.childCount,
        )
      else
        ep,
  ];
}

/// Groups episodes by season number and sorts each season by episode number.
Map<int, List<FiraMediaItem>> groupEpisodesBySeason(
  List<FiraMediaItem> episodes,
) {
  final map = <int, List<FiraMediaItem>>{};
  for (final ep in episodes) {
    map.putIfAbsent(ep.seasonNo ?? 1, () => []).add(ep);
  }
  for (final list in map.values) {
    list.sort((a, b) {
      final cmp = (a.episodeNo ?? 0).compareTo(b.episodeNo ?? 0);
      return cmp != 0 ? cmp : a.title.compareTo(b.title);
    });
  }
  return map;
}

/// 正片季（1, 2, ...）排前，第 0 季（特别篇 / Specials）排后。
List<int> sortedSeasonKeys(Iterable<int> keys) => keys.toList()
  ..sort(
    (a, b) => a == 0 && b != 0
        ? 1
        : (b == 0 && a != 0 ? -1 : a.compareTo(b)),
  );

/// Picks the next episode to resume or watch (or falls back to series summary).
FiraMediaItem resolvePrimaryPlayItem(
  FiraMediaItem summary,
  Map<int, List<FiraMediaItem>> groupedSeasons,
  List<int> sortedSeasons,
) {
  final ordered = [for (final s in sortedSeasons) ...?groupedSeasons[s]];
  if (ordered.isEmpty) return summary;
  for (final ep in ordered) {
    if (!ep.isWatched && ep.positionMs > 0) return ep;
  }
  for (final ep in ordered) {
    if (!ep.isWatched) return ep;
  }
  return ordered.first;
}

/// Reads per-item local NFO / NSFW metadata (returns `null` when plugin is OFF
/// or the item has no extended release metadata).
final nsfwItemMetadataProvider =
    FutureProvider.family<FiraNsfwItemMetadata?, int>((ref, itemId) async {
      if (itemId <= 0) return null;
      ref.watch(libraryRefreshTickProvider);
      final core = ref.watch(firaCoreProvider);
      try {
        return await core.getNsfwItemMetadata(itemId);
      } catch (_) {
        return null;
      }
    });

/// Returns `true` when [meta] carries any release/catalog metadata worth
/// displaying in [MediaDetailNsfwMetadataSection].
bool hasNsfwMetadataStripContent(FiraNsfwItemMetadata? meta) {
  if (meta == null) return false;
  return meta.isNsfw ||
      (meta.releaseCode?.trim().isNotEmpty ?? false) ||
      (meta.studioName?.trim().isNotEmpty ?? false) ||
      (meta.maker?.trim().isNotEmpty ?? false) ||
      (meta.seriesName?.trim().isNotEmpty ?? false) ||
      (meta.label?.trim().isNotEmpty ?? false) ||
      meta.subtitledC ||
      meta.uncensoredU ||
      meta.vr ||
      meta.fourK ||
      meta.leak ||
      meta.subkind.toLowerCase() == 'ova';
}

/// Calm Obsidian Cinema metadata strip for local NFO / NSFW catalog attributes
/// (`releaseCode`, `-C`, `-U`, Studio, Maker, Series) plus a one-click 2:3
/// landscape cover cropper calling `cropNsfwPosterFromFanart`.
class MediaDetailNsfwMetadataSection extends ConsumerStatefulWidget {
  const MediaDetailNsfwMetadataSection({
    super.key,
    required this.itemId,
    this.initialMetadata,
    this.bottomSpacing = 0,
    this.onCoverCropped,
  });

  final int itemId;
  final FiraNsfwItemMetadata? initialMetadata;
  final double bottomSpacing;
  final VoidCallback? onCoverCropped;

  @override
  ConsumerState<MediaDetailNsfwMetadataSection> createState() =>
      _MediaDetailNsfwMetadataSectionState();
}

class _MediaDetailNsfwMetadataSectionState
    extends ConsumerState<MediaDetailNsfwMetadataSection> {
  bool _cropping = false;

  Future<void> _cropCover() async {
    if (_cropping || widget.itemId <= 0) return;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() => _cropping = true);
    try {
      await ref
          .read(firaCoreProvider)
          .cropNsfwPosterFromFanart(widget.itemId);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(mediaDetailProvider(widget.itemId));
      widget.onCoverCropped?.call();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            zh ? '封面已裁剪为 2:3 竖版海报。' : 'Cover cropped to 2:3 portrait.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      messenger?.hideCurrentSnackBar();
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            zh ? '裁剪封面失败：$e' : 'Failed to crop cover: $e',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _cropping = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final meta =
        widget.initialMetadata ??
        ref.watch(nsfwItemMetadataProvider(widget.itemId)).asData?.value;
    if (!hasNsfwMetadataStripContent(meta)) {
      return const SizedBox.shrink();
    }
    final data = meta!;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    final releaseCode = data.releaseCode?.trim();
    final studio = data.studioName?.trim();
    final maker = data.maker?.trim();
    final series = data.seriesName?.trim();
    final label = data.label?.trim();

    final tags = <Widget>[
      if (releaseCode != null && releaseCode.isNotEmpty)
        FiraMetaTag(label: releaseCode, icon: Icons.tag_rounded),
      if (data.subtitledC)
        FiraMetaTag(label: zh ? '-C 中字' : '-C Subtitled'),
      if (data.uncensoredU)
        FiraMetaTag(label: zh ? '-U 无码' : '-U Uncensored'),
      if (data.subkind.toLowerCase() == 'ova') const FiraMetaTag(label: 'OVA'),
      if (data.vr) const FiraMetaTag(label: 'VR'),
      if (data.fourK) const FiraMetaTag(label: '4K'),
      if (studio != null && studio.isNotEmpty)
        FiraMetaTag(
          label: zh ? '片商 · $studio' : 'Studio · $studio',
          icon: Icons.business_outlined,
        ),
      if (maker != null && maker.isNotEmpty && maker != studio)
        FiraMetaTag(
          label: zh ? '厂牌 · $maker' : 'Maker · $maker',
          icon: Icons.factory_outlined,
        ),
      if (series != null && series.isNotEmpty)
        FiraMetaTag(
          label: zh ? '系列 · $series' : 'Series · $series',
          icon: Icons.collections_bookmark_outlined,
        ),
      if (label != null && label.isNotEmpty)
        FiraMetaTag(label: label),
    ];

    return Padding(
      padding: EdgeInsets.only(bottom: widget.bottomSpacing),
      child: FiraSurfaceCard(
        key: const Key('detail_nsfw_metadata_card'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.local_offer_outlined,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: FiraSpacing.xs + 2),
                    Text(
                      zh ? '发行与封面信息' : 'Catalog & Cover',
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                OutlinedButton.icon(
                  key: const Key('detail_crop_cover_btn'),
                  onPressed: _cropping ? null : _cropCover,
                  icon: _cropping
                      ? const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.crop_portrait_rounded, size: 16),
                  label: Text(
                    zh ? '裁剪封面 (2:3)' : 'Crop Landscape Cover (2:3)',
                  ),
                ),
              ],
            ),
            if (tags.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.md),
              Wrap(
                spacing: FiraSpacing.xs + 2,
                runSpacing: FiraSpacing.xs + 2,
                children: tags,
              ),
            ],
            if (data.actors.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                '${zh ? '演员' : 'Performers'}: ${data.actors.join(' · ')}',
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
