// 影视详情页（影院横幅海报、技术规格徽章、主次操作栏、剧集分季与 16:9 分集列表、媒体轨道与字幕明细）。

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../platform/reveal_file.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../cast/cast_device_sheet.dart';
import 'collection_picker_sheet.dart';
import '../player/video_player_page.dart';

class MediaDetailPage extends ConsumerStatefulWidget {
  const MediaDetailPage({
    super.key,
    required this.initialItem,
    this.initialDetail,
    this.onEnrichTap,
  });

  final FiraMediaItem initialItem;

  /// 可选预加载详情（用于离线兜底与 Widget 测试直接注入）。
  final FiraMediaDetail? initialDetail;

  /// 可选元数据重新刮削回调（由上层接入 TMDB / Bangumi 刮削流程）。
  final VoidCallback? onEnrichTap;

  @override
  ConsumerState<MediaDetailPage> createState() => _MediaDetailPageState();
}

class _MediaDetailPageState extends ConsumerState<MediaDetailPage> {
  bool? _favoriteOverride;
  bool? _watchedOverride;
  bool _overviewExpanded = false;
  int? _selectedSeason;
  bool _resolvingPlayback = false;

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  Future<void> _toggleFavorite(FiraMediaItem summary, bool current) async {
    final next = !current;
    setState(() => _favoriteOverride = next);
    try {
      await ref.read(firaCoreProvider).setFavorite(summary.id, next);
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } catch (_) {
      if (mounted) setState(() => _favoriteOverride = current);
    }
  }

  Future<void> _toggleWatched(FiraMediaItem summary, bool current) async {
    final next = !current;
    setState(() => _watchedOverride = next);
    final durMs = summary.durationMs > 0 ? summary.durationMs : 1000;
    try {
      await ref.read(firaCoreProvider).saveWatchProgress(
        itemUid: summary.uid, positionMs: next ? durMs : 0, durationMs: durMs,
      );
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } catch (_) {
      if (mounted) setState(() => _watchedOverride = current);
    }
  }

  Future<void> _playItem(FiraMediaItem item) async {
    if (_resolvingPlayback) return;
    setState(() => _resolvingPlayback = true);
    try {
      final target = await ref.read(firaCoreProvider).resolvePlayback(item.id);
      if (!mounted) return;
      if (target == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_isZh(context)
              ? '当前未检测到可用播放源（离线/预览模式）'
              : 'Playback source unavailable in offline preview'),
        ));
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => VideoPlayerPage(target: target)),
      );
    } finally {
      if (mounted) setState(() => _resolvingPlayback = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final zh = _isZh(context);
    final detail =
        ref.watch(mediaDetailProvider(widget.initialItem.id)).asData?.value ??
        widget.initialDetail ??
        FiraMediaDetail(summary: widget.initialItem);
    final summary = detail.summary;

    final isFavorite = _favoriteOverride ?? summary.isFavorite;
    final isWatched = _watchedOverride ?? summary.isWatched;
    final isSeries = summary.kind == 'series' || detail.episodes.isNotEmpty;
    final groupedSeasons = _groupSeasons(detail.episodes);
    final seasonKeys = _sortedSeasonKeys(groupedSeasons.keys);
    final activeSeason =
        _selectedSeason != null && groupedSeasons.containsKey(_selectedSeason)
        ? _selectedSeason
        : (seasonKeys.isNotEmpty ? seasonKeys.first : null);
    final primaryPlayItem = _resolvePrimaryPlayItem(summary, groupedSeasons, seasonKeys);
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: _buildHeroBanner(
              context, detail, isFavorite, isWatched, isSeries, primaryPlayItem, gutter, l10n, zh,
            ),
          ),
          if (summary.overview != null && summary.overview!.trim().isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.xl, gutter, FiraSpacing.sm),
                child: _buildOverview(context, summary.overview!.trim(), zh),
              ),
            ),
          if (isSeries)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.xl, gutter, FiraSpacing.sm),
                child: _buildEpisodesSection(context, seasonKeys, groupedSeasons, activeSeason, zh),
              ),
            ),
          if (detail.streams.isNotEmpty || detail.container.isNotEmpty || detail.fileSize > 0)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.xl, gutter, FiraSpacing.xxxl),
                child: _buildStreamsSection(context, detail, zh, colors),
              ),
            )
          else
            const SliverToBoxAdapter(child: SizedBox(height: FiraSpacing.xxxl)),
        ],
      ),
    );
  }

  Widget _buildHeroBanner(
    BuildContext context, FiraMediaDetail detail, bool isFavorite, bool isWatched,
    bool isSeries, FiraMediaItem primaryPlayItem, double gutter, AppLocalizations l10n, bool zh,
  ) {
    final colors = context.firaColors;
    final scaffoldBg = Theme.of(context).scaffoldBackgroundColor;
    final summary = detail.summary;
    final wide = context.widthClass >= WindowWidthClass.medium;
    final topPad = MediaQuery.paddingOf(context).top;

    final headerMeta = _buildHeaderMeta(context, detail, isSeries, zh);
    final techBadges = _buildTechBadges(detail);
    final actionBar = _buildActionBar(
      detail, primaryPlayItem, isFavorite, isWatched, isSeries, l10n, colors, zh,
    );

    return Stack(
      children: [
        Positioned.fill(
          child: Stack(
            fit: StackFit.expand,
            children: [
              _CinemaArtwork(path: summary.backdropPath ?? summary.posterPath, seed: summary.title, isBackdrop: true),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.42, 0.82, 1.0],
                    colors: [const Color(0x990A080C), const Color(0xB80A080C), const Color(0xEB0A080C), scaffoldBg],
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, topPad + FiraSpacing.sm, gutter, FiraSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _circleHeroBtn(Icons.arrow_back_rounded, l10n.playerBack, () => Navigator.of(context).maybePop()),
                  const Spacer(),
                  _circleHeroBtn(
                    isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    zh ? (isFavorite ? '取消收藏' : '收藏') : (isFavorite ? 'Unfavorite' : 'Favorite'),
                    () => _toggleFavorite(summary, isFavorite),
                    color: isFavorite ? colors.danger : Colors.white,
                  ),
                ],
              ),
              SizedBox(height: wide ? FiraSpacing.xl : FiraSpacing.md),
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _posterBox(summary, 172, 258),
                    const SizedBox(width: FiraSpacing.xl),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          headerMeta,
                          const SizedBox(height: FiraSpacing.md),
                          techBadges,
                          const SizedBox(height: FiraSpacing.lg),
                          actionBar,
                        ],
                      ),
                    ),
                  ],
                )
              else ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    _posterBox(summary, 108, 162),
                    const SizedBox(width: FiraSpacing.lg),
                    Expanded(child: headerMeta),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
                techBadges,
                const SizedBox(height: FiraSpacing.lg),
                actionBar,
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _circleHeroBtn(IconData icon, String tooltip, VoidCallback onPressed, {Color color = Colors.white}) =>
      Material(
        color: const Color(0x880A080C),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: IconButton(tooltip: tooltip, onPressed: onPressed, icon: Icon(icon, color: color)),
      );

  Widget _posterBox(FiraMediaItem item, double width, double height) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
      boxShadow: const [BoxShadow(color: Color(0x88000000), blurRadius: 20, offset: Offset(0, 10))],
    ),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
      child: _CinemaArtwork(path: item.posterPath ?? item.backdropPath, seed: item.title, isBackdrop: false),
    ),
  );

  Widget _buildHeaderMeta(BuildContext context, FiraMediaDetail detail, bool isSeries, bool zh) {
    final summary = detail.summary;
    final textTheme = Theme.of(context).textTheme;
    const metaStyle = TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w500);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          summary.title,
          style: textTheme.headlineMedium?.copyWith(color: Colors.white, fontWeight: FontWeight.w800, height: 1.18),
        ),
        if (summary.originalTitle != null &&
            summary.originalTitle!.trim().isNotEmpty &&
            summary.originalTitle != summary.title) ...[
          const SizedBox(height: FiraSpacing.xs),
          Text(
            summary.originalTitle!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(color: Colors.white70),
          ),
        ],
        const SizedBox(height: FiraSpacing.md),
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (summary.rating != null && summary.rating! > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.sm, vertical: 3),
                decoration: BoxDecoration(
                  color: FiraPalette.darkFlameGold.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(FiraRadius.pill),
                  border: Border.all(color: FiraPalette.darkFlameGold.withValues(alpha: 0.65)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.star_rounded, size: 14, color: FiraPalette.darkFlameGold),
                    const SizedBox(width: 4),
                    Text(
                      summary.rating!.toStringAsFixed(1),
                      style: const TextStyle(color: FiraPalette.darkFlameGold, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            if (summary.year != null) Text('${summary.year}', style: metaStyle),
            if (summary.durationMs > 0) Text(_formatRuntime(summary.durationMs, zh: zh), style: metaStyle),
            if (isSeries && detail.episodes.isNotEmpty)
              Text(zh ? '共 ${detail.episodes.length} 集' : '${detail.episodes.length} Episodes', style: metaStyle),
          ],
        ),
      ],
    );
  }

  Widget _buildTechBadges(FiraMediaDetail detail) {
    final s = detail.summary;
    final container = detail.container.trim().toUpperCase();
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs + 2,
      children: [
        if (s.resolutionBadge != null && s.resolutionBadge!.isNotEmpty)
          TechBadge(label: s.resolutionBadge!, tone: TechBadgeTone.cyan),
        if (s.hdrBadge != null && s.hdrBadge!.isNotEmpty)
          TechBadge(label: s.hdrBadge!, tone: TechBadgeTone.gold),
        if (s.videoCodec != null && s.videoCodec!.isNotEmpty)
          TechBadge(label: s.videoCodec!.toUpperCase(), tone: TechBadgeTone.flame),
        if (container.isNotEmpty) TechBadge(label: container),
        if (detail.fileSize > 0) TechBadge(label: _formatFileSize(detail.fileSize)),
      ],
    );
  }

  Widget _buildActionBar(
    FiraMediaDetail detail, FiraMediaItem primaryPlayItem, bool isFavorite,
    bool isWatched, bool isSeries, AppLocalizations l10n, FiraColors colors, bool zh,
  ) {
    final summary = detail.summary;
    final effectiveWatched = primaryPlayItem.id == summary.id ? isWatched : primaryPlayItem.isWatched;
    final canResume = primaryPlayItem.positionMs > 0 && !effectiveWatched;
    final epTag = isSeries && primaryPlayItem.id != summary.id
        ? 'S${(primaryPlayItem.seasonNo ?? 1).toString().padLeft(2, '0')}E${(primaryPlayItem.episodeNo ?? 1).toString().padLeft(2, '0')}'
        : null;
    final ts = _formatTimestamp(Duration(milliseconds: primaryPlayItem.positionMs));
    final playLabel = canResume
        ? (epTag != null ? '${l10n.actionResume} · $epTag ($ts)' : '${l10n.actionResume} · $ts')
        : (epTag != null ? '${l10n.actionPlay} · $epTag' : l10n.actionPlay);

    Widget secondaryBtn(IconData icon, Color iconColor, String label, VoidCallback onPressed) =>
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: const Color(0x7A17131B),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
            padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg, vertical: FiraSpacing.sm),
          ),
          onPressed: onPressed,
          icon: Icon(icon, size: 18, color: iconColor),
          label: Text(label),
        );

    return Wrap(
      spacing: FiraSpacing.sm,
      runSpacing: FiraSpacing.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: FiraPalette.darkAccent,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.xl, vertical: FiraSpacing.md),
          ),
          onPressed: _resolvingPlayback ? null : () => _playItem(primaryPlayItem),
          icon: _resolvingPlayback
              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.play_arrow_rounded, size: 22),
          label: Text(playLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
        secondaryBtn(
          isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          isFavorite ? colors.danger : Colors.white,
          zh ? (isFavorite ? '已收藏' : '收藏') : (isFavorite ? 'Favorited' : 'Favorite'),
          () => _toggleFavorite(summary, isFavorite),
        ),
        secondaryBtn(
          isWatched ? Icons.check_circle_rounded : Icons.check_circle_outline_rounded,
          isWatched ? FiraPalette.darkFlameGold : Colors.white,
          zh ? (isWatched ? '已观看' : '标记已看') : (isWatched ? 'Watched' : 'Mark Watched'),
          () => _toggleWatched(summary, isWatched),
        ),
        if (summary.id > 0)
          secondaryBtn(
            Icons.playlist_add_rounded,
            Colors.white,
            l10n.collectionsAddToList,
            () => showCollectionPickerSheet(context, itemId: summary.id),
          ),
        if (primaryPlayItem.id > 0)
          secondaryBtn(
            Icons.download_for_offline_outlined,
            FiraPalette.darkFlameGold,
            l10n.offlineDownload,
            () async {
              try {
                await ref
                    .read(firaCoreProvider)
                    .offlineEnqueue(primaryPlayItem.id);
                ref.read(libraryRefreshTickProvider.notifier).bump();
                if (mounted) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(content: Text(l10n.offlineDownloading)),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(content: Text('$e')),
                  );
                }
              }
            },
          ),
        if (primaryPlayItem.id > 0)
          secondaryBtn(
            Icons.cast_rounded,
            FiraPalette.darkCinemaCyan,
            l10n.castActionLabel,
            () => showCastDeviceSheet(
              context,
              itemId: primaryPlayItem.id,
              positionMs: primaryPlayItem.positionMs,
            ),
          ),
        if (canRevealFiles && primaryPlayItem.id > 0)
          secondaryBtn(
            Icons.folder_open_rounded,
            Colors.white,
            l10n.revealInFolder,
            () async {
              final target = await ref
                  .read(firaCoreProvider)
                  .resolvePlayback(primaryPlayItem.id);
              if (target != null && !target.viaProxy) {
                await revealFile(target.uri);
              }
            },
          ),
        if (widget.onEnrichTap != null)
          secondaryBtn(Icons.auto_awesome_rounded, FiraPalette.darkCinemaCyan, zh ? '重新刮削' : 'Enrich', widget.onEnrichTap!),
      ],
    );
  }

  Widget _buildOverview(BuildContext context, String overview, bool zh) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.firaColors;
    final canExpand = overview.length > 120 || overview.contains('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(zh ? '剧情简介' : 'Overview', style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: FiraSpacing.sm),
        Text(
          overview,
          maxLines: _overviewExpanded ? null : 3,
          overflow: _overviewExpanded ? TextOverflow.visible : TextOverflow.ellipsis,
          style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant, height: 1.6),
        ),
        if (canExpand)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xs), minimumSize: const Size(0, 32)),
              onPressed: () => setState(() => _overviewExpanded = !_overviewExpanded),
              child: Text(_overviewExpanded ? (zh ? '收起简介' : 'Show less') : (zh ? '展开全部' : 'Show more')),
            ),
          ),
      ],
    );
  }

  Widget _buildEpisodesSection(
    BuildContext context, List<int> seasonKeys, Map<int, List<FiraMediaItem>> groupedSeasons, int? activeSeason, bool zh,
  ) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.firaColors;
    final episodes = activeSeason != null ? (groupedSeasons[activeSeason] ?? const <FiraMediaItem>[]) : const <FiraMediaItem>[];
    String seasonLabel(int s) => s == 0 ? (zh ? '特别篇' : 'Specials') : (zh ? '第 $s 季' : 'Season $s');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(zh ? '分集列表' : 'Episodes', style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(width: FiraSpacing.sm),
            Text('(${episodes.length})', style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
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
                    selectedColor: colors.accent.withValues(alpha: 0.22),
                    side: BorderSide(color: seasonKeys[i] == activeSeason ? colors.accent : colors.outline),
                    onSelected: (_) => setState(() => _selectedSeason = seasonKeys[i]),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: FiraSpacing.lg),
        if (episodes.isEmpty)
          Text(zh ? '暂未扫描到分集文件' : 'No episodes found yet', style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant))
        else
          LayoutBuilder(
            builder: (context, constraints) {
              const spacing = FiraSpacing.lg;
              final cols = constraints.maxWidth >= 1080 ? 3 : (constraints.maxWidth >= 600 ? 2 : 1);
              final cardWidth = (constraints.maxWidth - spacing * (cols - 1)) / cols;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: [
                  for (var i = 0; i < episodes.length; i++)
                    SizedBox(
                      width: cardWidth,
                      child: _EpisodeStillCard(episode: episodes[i], fallbackIndex: i + 1, zh: zh, onTap: () => _playItem(episodes[i])),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }

  Widget _buildStreamsSection(BuildContext context, FiraMediaDetail detail, bool zh, FiraColors colors) {
    final textTheme = Theme.of(context).textTheme;
    final videos = detail.streams.where((s) => s.kind.toLowerCase() == 'video').toList();
    final audios = detail.streams.where((s) => s.kind.toLowerCase() == 'audio').toList();
    final subs = detail.streams.where((s) => s.kind.toLowerCase() == 'subtitle').toList();

    Widget group(IconData icon, String heading, List<FiraMediaStream> items) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 17, color: colors.accent),
            const SizedBox(width: FiraSpacing.sm),
            Text(heading, style: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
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
        Text(zh ? '媒体轨道与字幕' : 'Media Streams & Subtitles', style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: FiraSpacing.md),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceElevated,
            borderRadius: BorderRadius.circular(FiraRadius.lg),
            border: Border.all(color: colors.outline.withValues(alpha: 0.7)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (videos.isNotEmpty) group(Icons.videocam_rounded, zh ? '视频轨' : 'Video', videos),
                if (audios.isNotEmpty) ...[
                  if (videos.isNotEmpty) Divider(height: FiraSpacing.xl, color: colors.outline),
                  group(Icons.audiotrack_rounded, zh ? '音轨' : 'Audio', audios),
                ],
                if (subs.isNotEmpty) ...[
                  if (videos.isNotEmpty || audios.isNotEmpty) Divider(height: FiraSpacing.xl, color: colors.outline),
                  group(Icons.subtitles_rounded, zh ? '字幕轨' : 'Subtitles', subs),
                ],
                if (videos.isEmpty && audios.isEmpty && subs.isEmpty)
                  Text(
                    zh
                        ? '容器：${detail.container.toUpperCase()} · ${_formatFileSize(detail.fileSize)}'
                        : 'Container: ${detail.container.toUpperCase()} · ${_formatFileSize(detail.fileSize)}',
                    style: textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStreamRow(TextTheme textTheme, FiraColors colors, FiraMediaStream s) {
    final details = <String>[
      if (s.width != null && s.height != null) '${s.width}×${s.height}',
      if (s.channels != null && s.channels! > 0) _formatChannels(s.channels!),
      if (s.title != null && s.title!.trim().isNotEmpty) s.title!.trim(),
    ];
    final tone = switch (s.kind.toLowerCase()) {
      'video' => TechBadgeTone.cyan,
      'audio' => TechBadgeTone.flame,
      _ => TechBadgeTone.neutral,
    };
    return Wrap(
      spacing: FiraSpacing.xs + 2,
      runSpacing: FiraSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TechBadge(label: s.codec.isEmpty ? 'UNKNOWN' : s.codec.toUpperCase(), tone: tone),
        if (s.language != null && s.language!.trim().isNotEmpty) TechBadge(label: s.language!.trim().toUpperCase()),
        if (details.isNotEmpty) Text(details.join(' · '), style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
        if (s.isDefault) const TechBadge(label: 'DEFAULT', tone: TechBadgeTone.cyan),
        if (s.isForced) const TechBadge(label: 'FORCED', tone: TechBadgeTone.gold),
        if (s.isExternal) const TechBadge(label: 'EXT', tone: TechBadgeTone.gold),
      ],
    );
  }

  Map<int, List<FiraMediaItem>> _groupSeasons(List<FiraMediaItem> episodes) {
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
  List<int> _sortedSeasonKeys(Iterable<int> keys) => keys.toList()
    ..sort((a, b) => a == 0 && b != 0 ? 1 : (b == 0 && a != 0 ? -1 : a.compareTo(b)));

  FiraMediaItem _resolvePrimaryPlayItem(
    FiraMediaItem summary, Map<int, List<FiraMediaItem>> groupedSeasons, List<int> sortedSeasons,
  ) {
    final ordered = [for (final s in sortedSeasons) ...?groupedSeasons[s]];
    if (ordered.isEmpty) return summary;
    for (final ep in ordered) { if (!ep.isWatched && ep.positionMs > 0) return ep; }
    for (final ep in ordered) { if (!ep.isWatched) return ep; }
    return ordered.first;
  }
}

class _EpisodeStillCard extends StatelessWidget {
  const _EpisodeStillCard({required this.episode, required this.fallbackIndex, required this.zh, required this.onTap});

  final FiraMediaItem episode;
  final int fallbackIndex;
  final bool zh;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final epBadge = 'E${(episode.episodeNo ?? fallbackIndex).toString().padLeft(2, '0')}';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(FiraRadius.stillCard),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceElevated,
          borderRadius: BorderRadius.circular(FiraRadius.stillCard),
          border: Border.all(color: colors.outline.withValues(alpha: 0.7)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(FiraRadius.stillCard)),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _CinemaArtwork(path: episode.backdropPath ?? episode.posterPath, seed: '${episode.title}_$epBadge', isBackdrop: true),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x40000000), Color(0x99000000)]),
                      ),
                    ),
                    Positioned(
                      top: FiraSpacing.sm,
                      left: FiraSpacing.sm,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.sm, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xCC0A080C),
                          borderRadius: BorderRadius.circular(FiraRadius.xs),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                        ),
                        child: Text(epBadge, style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.4)),
                      ),
                    ),
                    if (episode.isWatched)
                      Positioned(
                        top: FiraSpacing.sm,
                        right: FiraSpacing.sm,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: const BoxDecoration(color: Color(0xCC0A080C), shape: BoxShape.circle),
                          child: const Icon(Icons.check_circle_rounded, size: 18, color: FiraPalette.darkFlameGold),
                        ),
                      ),
                    Center(
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(color: colors.accent.withValues(alpha: 0.88), shape: BoxShape.circle),
                        child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 24),
                      ),
                    ),
                    if (episode.progressFraction > 0 && !episode.isWatched)
                      Positioned(
                        left: 0, right: 0, bottom: 0,
                        child: LinearProgressIndicator(
                          value: episode.progressFraction, minHeight: 3.5,
                          backgroundColor: Colors.white24, valueColor: AlwaysStoppedAnimation(colors.accent),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(FiraSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(episode.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                      ),
                      if (episode.durationMs > 0) ...[
                        const SizedBox(width: FiraSpacing.sm),
                        Text(_formatRuntime(episode.durationMs, zh: zh), style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
                      ],
                    ],
                  ),
                  if (episode.resolutionBadge != null || episode.hdrBadge != null || episode.videoCodec != null) ...[
                    const SizedBox(height: FiraSpacing.sm),
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xs,
                      children: [
                        if (episode.resolutionBadge != null) TechBadge(label: episode.resolutionBadge!, tone: TechBadgeTone.cyan),
                        if (episode.hdrBadge != null) TechBadge(label: episode.hdrBadge!, tone: TechBadgeTone.gold),
                        if (episode.videoCodec != null && episode.videoCodec!.isNotEmpty) TechBadge(label: episode.videoCodec!.toUpperCase()),
                      ],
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

class _CinemaArtwork extends StatelessWidget {
  const _CinemaArtwork({required this.path, required this.seed, required this.isBackdrop});

  final String? path;
  final String seed;
  final bool isBackdrop;

  @override
  Widget build(BuildContext context) {
    if (path != null && path!.isNotEmpty && File(path!).existsSync()) {
      return Image.file(File(path!), fit: BoxFit.cover, cacheWidth: isBackdrop ? 1280 : 480);
    }
    final hueShift = (seed.hashCode.abs() % 40) - 20;
    final top = HSLColor.fromAHSL(1, (252 + hueShift) % 360, 0.36, isBackdrop ? 0.13 : 0.16).toColor();
    final bottom = HSLColor.fromAHSL(1, (18 + (hueShift ~/ 2)) % 360, 0.66, isBackdrop ? 0.20 : 0.24).toColor();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [top, bottom]),
      ),
      child: isBackdrop
          ? const SizedBox.expand()
          : Center(child: Icon(Icons.local_fire_department_rounded, size: 36, color: Colors.white.withValues(alpha: 0.55))),
    );
  }
}

String _formatChannels(int ch) => switch (ch) { 1 => '1.0', 2 => '2.0', 6 => '5.1', 8 => '7.1', _ => '${ch}ch' };

String _formatFileSize(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '$bytes B';
}

String _formatRuntime(int durationMs, {required bool zh}) {
  final mins = (durationMs / 60000).round();
  if (mins <= 0) return zh ? '< 1 分钟' : '< 1m';
  final h = mins ~/ 60;
  final m = mins % 60;
  if (h > 0 && m > 0) return zh ? '$h 小时 $m 分钟' : '${h}h ${m}m';
  if (h > 0) return zh ? '$h 小时' : '${h}h';
  return zh ? '$m 分钟' : '${m}m';
}

String _formatTimestamp(Duration d) {
  final sec = d.inSeconds.clamp(0, 86400 * 10);
  final h = sec ~/ 3600;
  final m = (sec % 3600) ~/ 60;
  final s = sec % 60;
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}
