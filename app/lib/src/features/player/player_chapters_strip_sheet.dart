// Infuse 8 style visual chapter thumbnail strip / responsive 16:9 card grid.
//
// Features:
// - Bounded lazy fetch coordinator (max 2 concurrent requests) with in-memory
//   `Map<int, TrickplayPreviewFrame>` cache keyed by chapter index.
// - Safe cancellation/ignore after dispose (`!mounted`) and zero uncaught errors.
// - Cross-platform fallback waterfall: preview frame (bytes/sprite/network) ->
//   `fallbackArtworkPath` -> themed gradient + chapter number placeholder.
// - Preserves `Key(isActive ? 'chapter_tile_active_$i' : 'chapter_tile_$i')`.
// - 4-locale copy via `FiraLocaleText` and tokens via `FiraColors`.

import 'dart:collection';
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import 'player_cinema_drawers.dart';
import 'player_engine.dart';
import 'player_track_selection.dart';
import 'video_player_hud.dart';

/// Bounded lazy thumbnail fetcher (max [maxConcurrent] in-flight requests) with
/// in-memory cache keyed by chapter index.
class ChapterThumbnailFetchCoordinator {
  ChapterThumbnailFetchCoordinator({
    required this.loader,
    this.maxConcurrent = 2,
    this.onFrameUpdated,
  });

  final TrickplayFrameLoader loader;
  final int maxConcurrent;
  final VoidCallback? onFrameUpdated;

  final Map<int, TrickplayPreviewFrame> _cache = <int, TrickplayPreviewFrame>{};
  final Set<int> _attempted = <int>{};
  final Set<int> _queuedOrActive = <int>{};
  final Queue<MapEntry<int, Duration>> _queue =
      Queue<MapEntry<int, Duration>>();

  int _inFlight = 0;
  bool _disposed = false;

  /// Read-only view of cached frames keyed by chapter index.
  Map<int, TrickplayPreviewFrame> get cache => Map.unmodifiable(_cache);

  /// Current number of active in-flight requests (exposed for unit tests).
  int get inFlightCount => _inFlight;

  /// Returns the cached frame for [chapterIndex], or `null` if unavailable.
  TrickplayPreviewFrame? frameFor(int chapterIndex) => _cache[chapterIndex];

  /// Returns true when [chapterIndex] is already cached, attempted, queued,
  /// or currently in-flight (avoids redundant post-frame callbacks on rebuild).
  bool isPendingOrAttempted(int chapterIndex) =>
      _cache.containsKey(chapterIndex) ||
      _attempted.contains(chapterIndex) ||
      _queuedOrActive.contains(chapterIndex);

  /// Schedules a lazy fetch for [chapterIndex] at [position] if not already
  /// cached, attempted, queued, or disposed.
  void request(int chapterIndex, Duration position) {
    if (_disposed ||
        _attempted.contains(chapterIndex) ||
        _queuedOrActive.contains(chapterIndex)) {
      return;
    }
    _queuedOrActive.add(chapterIndex);
    _queue.add(MapEntry(chapterIndex, position));
    _pump();
  }

  void _pump() {
    while (!_disposed && _inFlight < maxConcurrent && _queue.isNotEmpty) {
      final entry = _queue.removeFirst();
      _inFlight++;
      _runOne(entry.key, entry.value);
    }
  }

  Future<void> _runOne(int chapterIndex, Duration position) async {
    try {
      final frame = await loader(position);
      if (_disposed) return;
      _attempted.add(chapterIndex);
      if (frame != null && frame.hasArtwork) {
        _cache[chapterIndex] = frame;
        onFrameUpdated?.call();
      }
    } catch (_) {
      if (!_disposed) {
        _attempted.add(chapterIndex);
      }
    } finally {
      _queuedOrActive.remove(chapterIndex);
      _inFlight = (_inFlight - 1).clamp(0, maxConcurrent);
      if (!_disposed) {
        _pump();
      }
    }
  }

  void dispose() {
    _disposed = true;
    _queue.clear();
  }
}

Color _readableOnBadgeColor(Color background) {
  double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final lighter = la > lb ? la : lb;
    final darker = la > lb ? lb : la;
    return (lighter + 0.05) / (darker + 0.05);
  }

  return contrast(FiraPalette.darkOnSurface, background) >=
          contrast(FiraPalette.lightOnSurface, background)
      ? FiraPalette.darkOnSurface
      : FiraPalette.lightOnSurface;
}

/// Visual chapter picker rendered as either a horizontal 16:9 strip (compact /
/// bottom sheet) or a responsive 2-column 16:9 card grid (wide side sheet).
class PlayerChaptersStripSheet extends StatefulWidget {
  const PlayerChaptersStripSheet({
    super.key,
    required this.chapters,
    required this.onSeek,
    this.currentPosition,
    this.onRequestThumbnail,
    this.fallbackArtworkPath,
    this.onClose,
  });

  final List<FiraPlayerChapter> chapters;
  final ValueChanged<Duration> onSeek;
  final Duration? currentPosition;
  final TrickplayFrameLoader? onRequestThumbnail;
  final String? fallbackArtworkPath;
  final VoidCallback? onClose;

  @override
  State<PlayerChaptersStripSheet> createState() =>
      _PlayerChaptersStripSheetState();
}

class _PlayerChaptersStripSheetState extends State<PlayerChaptersStripSheet> {
  ChapterThumbnailFetchCoordinator? _coordinator;
  final ScrollController _stripScrollController = ScrollController();
  bool? _preferGridOverride;

  int get _activeIndex =>
      resolveActiveChapterIndex(widget.chapters, widget.currentPosition);

  @override
  void initState() {
    super.initState();
    _rebuildCoordinator();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollActiveIntoView());
  }

  @override
  void didUpdateWidget(covariant PlayerChaptersStripSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onRequestThumbnail != widget.onRequestThumbnail ||
        oldWidget.chapters != widget.chapters) {
      _rebuildCoordinator();
    }
  }

  void _rebuildCoordinator() {
    _coordinator?.dispose();
    final loader = widget.onRequestThumbnail;
    if (loader == null) {
      _coordinator = null;
      return;
    }
    _coordinator = ChapterThumbnailFetchCoordinator(
      loader: loader,
      maxConcurrent: 2,
      onFrameUpdated: () {
        if (mounted) setState(() {});
      },
    );
  }

  void _scrollActiveIntoView() {
    if (!mounted || !_stripScrollController.hasClients) return;
    final activeIdx = _activeIndex;
    if (activeIdx <= 0) return;
    final targetOffset = (activeIdx * 208.0 - 24.0).clamp(
      0.0,
      _stripScrollController.position.maxScrollExtent,
    );
    _stripScrollController.jumpTo(targetOffset);
  }

  void _scheduleThumbnailRequest(int index, Duration start) {
    final coordinator = _coordinator;
    if (coordinator == null) return;
    if (coordinator.isPendingOrAttempted(index)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      coordinator.request(index, start);
    });
  }

  @override
  void dispose() {
    _coordinator?.dispose();
    _stripScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final activeIndex = _activeIndex;
    final chapters = widget.chapters;

    final title = FiraLocaleText.of(
      context,
      en: 'Chapters',
      zhHans: '章节导航',
      zhHant: '章節導航',
      ja: 'チャプター',
    );
    final emptyLabel = FiraLocaleText.of(
      context,
      en: 'No chapters available',
      zhHans: '暂无章节信息',
      zhHant: '暫無章節資訊',
      ja: 'チャプターはありません',
    );
    final playingLabel = FiraLocaleText.of(
      context,
      en: 'Playing',
      zhHans: '播放中',
      zhHant: '播放中',
      ja: '再生中',
    );

    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: LayoutBuilder(
          builder: (ctx, constraints) {
            final defaultGrid =
                constraints.maxHeight.isFinite &&
                constraints.maxHeight >= 460 &&
                constraints.maxWidth >= 340;
            final showGrid = _preferGridOverride ?? defaultGrid;
            final toggleTooltip = showGrid
                ? FiraLocaleText.of(
                    context,
                    en: 'Switch to strip view',
                    zhHans: '切换为横向条带视图',
                    zhHant: '切換為橫向條帶檢視',
                    ja: 'ストリップ表示に切り替え',
                  )
                : FiraLocaleText.of(
                    context,
                    en: 'Switch to grid view',
                    zhHans: '切换为网格视图',
                    zhHant: '切換為網格檢視',
                    ja: 'グリッド表示に切り替え',
                  );

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: PlayerDrawerHeader(
                        icon: Icons.bookmarks_outlined,
                        title: title,
                        accentColor: colors.cinemaCyan,
                        badgeLabel: '${chapters.length}',
                        onClose: chapters.length > 2 ? null : widget.onClose,
                      ),
                    ),
                    if (chapters.length > 2) ...[
                      IconButton(
                        key: const Key('chapters_layout_toggle_btn'),
                        tooltip: toggleTooltip,
                        onPressed: () =>
                            setState(() => _preferGridOverride = !showGrid),
                        icon: Icon(
                          showGrid
                              ? Icons.view_carousel_outlined
                              : Icons.grid_view_rounded,
                          size: 19,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      if (widget.onClose != null)
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: widget.onClose,
                          icon: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(width: FiraSpacing.xs),
                    ],
                  ],
                ),
                const Divider(height: 1),
                if (chapters.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(FiraSpacing.xl),
                    child: Center(
                      child: Text(
                        emptyLabel,
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                    ),
                  )
                else if (showGrid)
                  Flexible(
                    child: GridView.builder(
                      key: const Key('chapters_grid_view'),
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(FiraSpacing.md),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: constraints.maxWidth >= 560 ? 3 : 2,
                        crossAxisSpacing: FiraSpacing.sm,
                        mainAxisSpacing: FiraSpacing.sm,
                        childAspectRatio: 16 / 15.2,
                      ),
                      itemCount: chapters.length,
                      itemBuilder: (_, i) => _buildCard(
                        ctx,
                        index: i,
                        chapter: chapters[i],
                        isActive: i == activeIndex,
                        playingLabel: playingLabel,
                        colors: colors,
                      ),
                    ),
                  )
                else
                  SizedBox(
                    height: 194,
                    child: ListView.separated(
                      key: const Key('chapters_strip_view'),
                      controller: _stripScrollController,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.md,
                        vertical: FiraSpacing.md,
                      ),
                      itemCount: chapters.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(width: FiraSpacing.sm),
                      itemBuilder: (_, i) => SizedBox(
                        width: 196,
                        child: _buildCard(
                          ctx,
                          index: i,
                          chapter: chapters[i],
                          isActive: i == activeIndex,
                          playingLabel: playingLabel,
                          colors: colors,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCard(
    BuildContext sheetContext, {
    required int index,
    required FiraPlayerChapter chapter,
    required bool isActive,
    required String playingLabel,
    required FiraColors colors,
  }) {
    _scheduleThumbnailRequest(index, chapter.start);
    final frame = _coordinator?.frameFor(index);
    final displayTitle = chapter.title.trim().isNotEmpty
        ? chapter.title.trim()
        : '${FiraLocaleText.of(context, en: 'Chapter', zhHans: '章节', zhHant: '章節', ja: 'チャプター')} ${index + 1}';

    return _ChapterThumbnailCard(
      cardKey: Key(isActive ? 'chapter_tile_active_$index' : 'chapter_tile_$index'),
      chapterNumber: index + 1,
      title: displayTitle,
      timestampLabel: formatPlayerDuration(chapter.start),
      isActive: isActive,
      playingLabel: playingLabel,
      frame: frame,
      fallbackArtworkPath: widget.fallbackArtworkPath,
      colors: colors,
      onTap: () {
        widget.onSeek(chapter.start);
        Navigator.of(sheetContext).pop();
      },
    );
  }
}

class _ChapterThumbnailCard extends StatelessWidget {
  const _ChapterThumbnailCard({
    required this.cardKey,
    required this.chapterNumber,
    required this.title,
    required this.timestampLabel,
    required this.isActive,
    required this.playingLabel,
    required this.frame,
    required this.fallbackArtworkPath,
    required this.colors,
    required this.onTap,
  });

  final Key cardKey;
  final int chapterNumber;
  final String title;
  final String timestampLabel;
  final bool isActive;
  final String playingLabel;
  final TrickplayPreviewFrame? frame;
  final String? fallbackArtworkPath;
  final FiraColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final badgeFg = _readableOnBadgeColor(colors.cinemaCyan);
    final borderColor = isActive ? colors.cinemaCyan : colors.outline;

    return Semantics(
      button: true,
      selected: isActive,
      label: '$title, $timestampLabel',
      child: Material(
        color: isActive
            ? colors.cinemaCyan.withValues(alpha: 0.12)
            : colors.surfaceVariant.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: cardKey,
          borderRadius: BorderRadius.circular(FiraRadius.md),
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(FiraRadius.md),
              border: Border.all(
                color: borderColor,
                width: isActive ? 1.8 : 0.8,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _ChapterPreviewArtwork(
                        chapterNumber: chapterNumber,
                        frame: frame,
                        fallbackArtworkPath: fallbackArtworkPath,
                        colors: colors,
                      ),
                      Positioned(
                        top: 6,
                        left: 6,
                        child: isActive
                            ? Container(
                                key: Key('chapter_active_pill_${chapterNumber - 1}'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.cinemaCyan,
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.pill,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.play_arrow_rounded,
                                      size: 12,
                                      color: badgeFg,
                                    ),
                                    const SizedBox(width: 2),
                                    Text(
                                      playingLabel,
                                      style: TextStyle(
                                        color: badgeFg,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: FiraPalette.oledBackground.withValues(
                                    alpha: 0.78,
                                  ),
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.xs,
                                  ),
                                ),
                                child: Text(
                                  '#$chapterNumber',
                                  style: const TextStyle(
                                    color: FiraPalette.darkOnSurface,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                      ),
                      Positioned(
                        right: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: FiraPalette.oledBackground.withValues(
                              alpha: 0.84,
                            ),
                            borderRadius: BorderRadius.circular(FiraRadius.xs),
                          ),
                          child: Text(
                            timestampLabel,
                            style: const TextStyle(
                              color: FiraPalette.darkOnSurface,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.sm,
                    vertical: 7,
                  ),
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isActive ? colors.cinemaCyan : colors.onSurface,
                      fontSize: 12.5,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ChapterPreviewArtwork extends StatelessWidget {
  const _ChapterPreviewArtwork({
    required this.chapterNumber,
    required this.frame,
    required this.fallbackArtworkPath,
    required this.colors,
  });

  final int chapterNumber;
  final TrickplayPreviewFrame? frame;
  final String? fallbackArtworkPath;
  final FiraColors colors;

  Widget _buildFallback() {
    final path = fallbackArtworkPath?.trim();
    if (path != null &&
        (path.startsWith('http://') || path.startsWith('https://'))) {
      return Image.network(
        path,
        fit: BoxFit.cover,
        cacheWidth: 352,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _ChapterGradientPlaceholder(
          chapterNumber: chapterNumber,
          colors: colors,
        ),
      );
    }
    if (path != null && !kIsWeb && path.isNotEmpty) {
      return Image.file(
        File(path),
        fit: BoxFit.cover,
        cacheWidth: 352,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _ChapterGradientPlaceholder(
          chapterNumber: chapterNumber,
          colors: colors,
        ),
      );
    }
    return _ChapterGradientPlaceholder(
      chapterNumber: chapterNumber,
      colors: colors,
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = frame;
    if (f?.imageBytes != null && f!.imageBytes!.isNotEmpty) {
      return Image.memory(
        f.imageBytes!,
        fit: BoxFit.cover,
        cacheWidth: 352,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _buildFallback(),
      );
    }
    if (f?.imageUrl != null && f!.imageUrl!.isNotEmpty && f.hasSpriteCrop) {
      return _ChapterSpriteCrop(
        frame: f,
        fallback: _buildFallback(),
      );
    }
    if (f?.imageUrl != null && f!.imageUrl!.isNotEmpty) {
      return Image.network(
        f.imageUrl!,
        headers: f.httpHeaders,
        fit: BoxFit.cover,
        cacheWidth: 352,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _buildFallback(),
      );
    }
    return _buildFallback();
  }
}

class _ChapterSpriteCrop extends StatelessWidget {
  const _ChapterSpriteCrop({
    required this.frame,
    required this.fallback,
  });

  final TrickplayPreviewFrame frame;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, constraints) {
        final w = frame.spriteW;
        final h = frame.spriteH;
        final scaleX = w > 0 ? constraints.maxWidth / w : 1.0;
        final scaleY = h > 0 ? constraints.maxHeight / h : 1.0;
        final scale = scaleX > scaleY ? scaleX : scaleY;
        return ClipRect(
          child: Transform.translate(
            offset: Offset(-frame.spriteX * scale, -frame.spriteY * scale),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.topLeft,
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: 0,
                minHeight: 0,
                maxWidth: double.infinity,
                maxHeight: double.infinity,
                child: Image.network(
                  frame.imageUrl!,
                  headers: frame.httpHeaders,
                  cacheWidth: 1280,
                  filterQuality: FilterQuality.low,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => fallback,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ChapterGradientPlaceholder extends StatelessWidget {
  const _ChapterGradientPlaceholder({
    required this.chapterNumber,
    required this.colors,
  });

  final int chapterNumber;
  final FiraColors colors;

  @override
  Widget build(BuildContext context) {
    final numLabel = chapterNumber.toString().padLeft(2, '0');
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.surfaceVariant,
            colors.surfaceElevated,
          ],
        ),
      ),
      child: Center(
        child: Text(
          numLabel,
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
