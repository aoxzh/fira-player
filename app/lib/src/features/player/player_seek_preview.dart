// Infuse 8 style interactive seek-bar chapter notch ticks and floating
// Trickplay / BIF scrub preview bubble with safe viewport edge clamping.
//
// All colors strictly originate from `tokens.dart` (zero hardcoded hex colors).
// Zero infinite animations; respects `MediaQuery.disableAnimationsOf(context)`.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_player_bridge_ext.dart';
import '../../theme/theme.dart';
import 'player_engine.dart';
import 'video_player_hud.dart';

/// Default preview bubble width in logical pixels.
const double kSeekPreviewBubbleWidth = 176.0;

/// Preview frame returned by Trickplay / `.bif` / live frame lookup for seekbar
/// hover and scrub previews.
@immutable
class TrickplayPreviewFrame {
  const TrickplayPreviewFrame({
    required this.position,
    this.imageBytes,
    this.imageUrl,
    this.httpHeaders,
    this.chapterTitle,
    this.spriteX = 0,
    this.spriteY = 0,
    this.spriteW = 0,
    this.spriteH = 0,
  });

  final Duration position;
  final Uint8List? imageBytes;
  final String? imageUrl;
  final Map<String, String>? httpHeaders;
  final String? chapterTitle;
  final int spriteX;
  final int spriteY;
  final int spriteW;
  final int spriteH;

  bool get hasSpriteCrop => spriteW > 0 && spriteH > 0;

  bool get hasArtwork =>
      (imageBytes != null && imageBytes!.isNotEmpty) ||
      (imageUrl != null && imageUrl!.isNotEmpty);
}

typedef TrickplayFrameLoader =
    Future<TrickplayPreviewFrame?> Function(Duration position);

/// Computed visual notch position for a single chapter boundary on the seek bar.
@immutable
class ChapterTickMark {
  const ChapterTickMark({
    required this.chapterIndex,
    required this.title,
    required this.start,
    required this.fraction,
    required this.x,
    required this.isPassed,
  });

  final int chapterIndex;
  final String title;
  final Duration start;
  final double fraction;
  final double x;
  final bool isPassed;
}

/// Formats seek-preview timestamp as `HH:MM:SS` (e.g. `01:12:34`) when >= 1h,
/// or `MM:SS` (e.g. `03:15`) when < 1h.
String formatSeekPreviewTimestamp(Duration position) {
  final totalSec = position.inSeconds.clamp(0, 86400 * 10);
  final h = totalSec ~/ 3600;
  final m = (totalSec % 3600) ~/ 60;
  final s = totalSec % 60;
  if (h > 0) {
    return '${h.toString().padLeft(2, '0')}:'
        '${m.toString().padLeft(2, '0')}:'
        '${s.toString().padLeft(2, '0')}';
  }
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// Returns the active chapter containing [position], or `null` if none applies.
/// Handles both sorted and unsorted chapter lists safely.
FiraPlayerChapter? findActiveChapterForPosition(
  List<FiraPlayerChapter> chapters,
  Duration position,
) {
  if (chapters.isEmpty) return null;
  FiraPlayerChapter? match;
  for (final ch in chapters) {
    if (ch.start <= position) {
      if (match == null || ch.start >= match.start) {
        match = ch;
      }
    }
  }
  return match;
}

/// Computes subtle vertical chapter notch mark coordinates along a horizontal
/// seek track (`[trackStartX, trackStartX + trackWidth]`).
///
/// Omits boundaries at `<= 0` or `>= maxMs` (track endpoints) and clamps each
/// fraction safely inside `(0.0, 1.0)`.
List<ChapterTickMark> computeChapterTickMarks({
  required List<FiraPlayerChapter> chapters,
  required double maxMs,
  required double trackStartX,
  required double trackWidth,
  double? currentMs,
}) {
  if (chapters.isEmpty || maxMs <= 0 || trackWidth <= 0) {
    return const [];
  }
  final out = <ChapterTickMark>[];
  for (final ch in chapters) {
    final ms = ch.start.inMilliseconds;
    if (ms <= 0 || ms >= maxMs) continue;
    final fraction = (ms / maxMs).clamp(0.0, 1.0);
    final x = trackStartX + trackWidth * fraction;
    out.add(
      ChapterTickMark(
        chapterIndex: ch.index,
        title: ch.title,
        start: ch.start,
        fraction: fraction,
        x: x,
        isPassed: currentMs != null && currentMs >= ms,
      ),
    );
  }
  return out;
}

/// Clamps the floating preview bubble's left X offset safely inside the
/// available horizontal bounds so it never clips off the left or right edge.
double computeClampedPreviewBubbleLeft({
  required double thumbCenterX,
  required double bubbleWidth,
  required double availableWidth,
  double edgePadding = 4.0,
}) {
  if (availableWidth <= 0) return 0.0;
  if (availableWidth <= bubbleWidth + edgePadding * 2) {
    return ((availableWidth - bubbleWidth) / 2).clamp(0.0, double.infinity);
  }
  final rawLeft = thumbCenterX - bubbleWidth / 2;
  final maxLeft = availableWidth - bubbleWidth - edgePadding;
  return rawLeft.clamp(edgePadding, maxLeft);
}

/// Subtle cinema vertical chapter notch ticks painted directly along the
/// seekbar timeline track.
class ChapterNotchTicksPainter extends CustomPainter {
  const ChapterNotchTicksPainter({
    required this.chapters,
    required this.maxMs,
    required this.tickColor,
    this.currentMs,
    this.activeChapterStartMs,
    this.horizontalInset = 24.0,
  });

  final List<FiraPlayerChapter> chapters;
  final double maxMs;
  final Color tickColor;
  final double? currentMs;
  final int? activeChapterStartMs;
  final double horizontalInset;

  @override
  void paint(Canvas canvas, Size size) {
    final trackWidth = size.width - horizontalInset * 2;
    final ticks = computeChapterTickMarks(
      chapters: chapters,
      maxMs: maxMs,
      trackStartX: horizontalInset,
      trackWidth: trackWidth,
      currentMs: currentMs,
    );
    if (ticks.isEmpty) return;

    final centerY = size.height / 2;
    final cutoutPaint = Paint()
      ..color = FiraPalette.oledBackground.withValues(alpha: 0.72)
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.butt;
    final subtleTickPaint = Paint()
      ..color = FiraPalette.darkOnSurface.withValues(alpha: 0.62)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    final passedTickPaint = Paint()
      ..color = tickColor.withValues(alpha: 0.92)
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round;
    final activeTickPaint = Paint()
      ..color = FiraPalette.darkFlameGold
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    for (final tick in ticks) {
      final isActive =
          activeChapterStartMs != null &&
          tick.start.inMilliseconds == activeChapterStartMs;
      // Subtle dark notch separator across the 3px track for crisp chapter cuts.
      canvas.drawLine(
        Offset(tick.x, centerY - 2.0),
        Offset(tick.x, centerY + 2.0),
        cutoutPaint,
      );
      final halfHeight = isActive ? 5.5 : 4.0;
      canvas.drawLine(
        Offset(tick.x, centerY - halfHeight),
        Offset(tick.x, centerY + halfHeight),
        isActive
            ? activeTickPaint
            : (tick.isPassed ? passedTickPaint : subtleTickPaint),
      );
    }
  }

  @override
  bool shouldRepaint(covariant ChapterNotchTicksPainter oldDelegate) =>
      oldDelegate.chapters != chapters ||
      oldDelegate.maxMs != maxMs ||
      oldDelegate.tickColor != tickColor ||
      oldDelegate.currentMs != currentMs ||
      oldDelegate.activeChapterStartMs != activeChapterStartMs ||
      oldDelegate.horizontalInset != horizontalInset;
}

/// Sleek Infuse 8 floating 16:9 Trickplay / `.bif` preview bubble displaying
/// target timestamp (`01:12:34`), active chapter title, and live preview frame.
class PlayerSeekPreviewBubble extends StatelessWidget {
  const PlayerSeekPreviewBubble({
    super.key,
    required this.position,
    this.chapterTitle,
    this.frame,
    this.width = kSeekPreviewBubbleWidth,
    this.bubbleKey = const Key('seekbar_thumbnail_bubble'),
  });

  final Duration position;
  final String? chapterTitle;
  final TrickplayPreviewFrame? frame;
  final double width;
  final Key? bubbleKey;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final effectiveChapter =
        (frame?.chapterTitle != null && frame!.chapterTitle!.isNotEmpty)
        ? frame!.chapterTitle
        : chapterTitle;

    return Container(
      key: bubbleKey,
      width: width,
      decoration: BoxDecoration(
        color: FiraPalette.oledBackground.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(
          color: FiraPalette.darkOnSurface.withValues(alpha: 0.16),
        ),
        boxShadow: [
          BoxShadow(
            color: FiraPalette.oledBackground.withValues(alpha: 0.7),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (frame?.imageBytes != null && frame!.imageBytes!.isNotEmpty)
                  Image.memory(
                    frame!.imageBytes!,
                    key: const Key('seek_preview_bif_image'),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: 352,
                    errorBuilder: (_, _, _) =>
                        _PreviewFallbackBackdrop(colors: colors),
                  )
                else if (frame?.imageUrl != null &&
                    frame!.imageUrl!.isNotEmpty &&
                    frame!.hasSpriteCrop)
                  _PreviewSpriteTileCrop(
                    imageUrl: frame!.imageUrl!,
                    httpHeaders: frame!.httpHeaders,
                    x: frame!.spriteX,
                    y: frame!.spriteY,
                    w: frame!.spriteW,
                    h: frame!.spriteH,
                    colors: colors,
                  )
                else if (frame?.imageUrl != null &&
                    frame!.imageUrl!.isNotEmpty)
                  Image.network(
                    frame!.imageUrl!,
                    key: const Key('seek_preview_network_image'),
                    headers: frame!.httpHeaders,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: 352,
                    errorBuilder: (_, _, _) =>
                        _PreviewFallbackBackdrop(colors: colors),
                  )
                else
                  _PreviewFallbackBackdrop(colors: colors),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.sm,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          FiraPalette.oledBackground.withValues(alpha: 0.92),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: Text(
                      formatSeekPreviewTimestamp(position),
                      key: const Key('seek_preview_timestamp'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: FiraPalette.darkOnSurface,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (effectiveChapter != null && effectiveChapter.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.sm,
                vertical: 5,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.bookmark_rounded,
                    size: 11,
                    color: FiraPalette.darkFlameGold,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      effectiveChapter,
                      key: const Key('seek_preview_chapter_title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: FiraPalette.darkOnSurfaceVariant,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PreviewSpriteTileCrop extends StatelessWidget {
  const _PreviewSpriteTileCrop({
    required this.imageUrl,
    this.httpHeaders,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.colors,
  });

  final String imageUrl;
  final Map<String, String>? httpHeaders;
  final int x;
  final int y;
  final int w;
  final int h;
  final FiraColors colors;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, constraints) {
        final scaleX = w > 0 ? constraints.maxWidth / w : 1.0;
        final scaleY = h > 0 ? constraints.maxHeight / h : 1.0;
        final scale = scaleX > scaleY ? scaleX : scaleY;
        return ClipRect(
          child: Transform.translate(
            offset: Offset(-x * scale, -y * scale),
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
                  imageUrl,
                  headers: httpHeaders,
                  cacheWidth: 1280,
                  filterQuality: FilterQuality.low,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) =>
                      _PreviewFallbackBackdrop(colors: colors),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Creates a [TrickplayFrameLoader] for Direct-Mode server items (`itemId == 0`)
/// backed by Rust `__fira_query__:trickplay:direct:<json>`.
TrickplayFrameLoader createDirectTrickplayLoader({
  required FiraCoreService core,
  required int sourceId,
  required String remoteId,
}) => (Duration position) async {
  if (sourceId <= 0 || remoteId.trim().isEmpty) return null;
  final frame = await core.getDirectTrickplayFrame(
    sourceId: sourceId,
    remoteId: remoteId,
    positionMs: position.inMilliseconds,
  );
  if (frame == null) return null;
  return TrickplayPreviewFrame(
    position: position,
    imageBytes: frame.imageBytes,
    imageUrl: frame.imageUrl,
    httpHeaders: frame.httpHeaders,
    spriteX: frame.x,
    spriteY: frame.y,
    spriteW: frame.width,
    spriteH: frame.height,
  );
};

/// Live mobile horizontal swipe-to-seek preview host that loads Trickplay / BIF
/// or live thumbnail frames while dragging and retains the last valid frame to
/// avoid flickering between scrub updates.
class SwipeSeekPreviewHost extends StatefulWidget {
  const SwipeSeekPreviewHost({
    super.key,
    required this.seekOrigin,
    this.scrubPreviewPos,
    this.scrubPreviewPosListenable,
    this.chapters = const [],
    required this.onRequestTrickplayFrame,
  });

  final Duration seekOrigin;
  final Duration? scrubPreviewPos;
  final ValueListenable<Duration?>? scrubPreviewPosListenable;
  final List<FiraPlayerChapter> chapters;
  final TrickplayFrameLoader onRequestTrickplayFrame;

  @override
  State<SwipeSeekPreviewHost> createState() => _SwipeSeekPreviewHostState();
}

class _SwipeSeekPreviewHostState extends State<SwipeSeekPreviewHost> {
  TrickplayPreviewFrame? _frame;
  int _requestGen = 0;
  int? _lastRequestedBucketSec;

  Duration? get _currentPos =>
      widget.scrubPreviewPosListenable?.value ?? widget.scrubPreviewPos;

  @override
  void initState() {
    super.initState();
    widget.scrubPreviewPosListenable?.addListener(_onScrubPosChanged);
    _scheduleFrameFor(_currentPos);
  }

  @override
  void didUpdateWidget(covariant SwipeSeekPreviewHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scrubPreviewPosListenable !=
        widget.scrubPreviewPosListenable) {
      oldWidget.scrubPreviewPosListenable?.removeListener(_onScrubPosChanged);
      widget.scrubPreviewPosListenable?.addListener(_onScrubPosChanged);
    }
    if (oldWidget.scrubPreviewPos != widget.scrubPreviewPos ||
        oldWidget.onRequestTrickplayFrame != widget.onRequestTrickplayFrame) {
      _scheduleFrameFor(_currentPos);
    }
  }

  @override
  void dispose() {
    widget.scrubPreviewPosListenable?.removeListener(_onScrubPosChanged);
    _requestGen++;
    super.dispose();
  }

  void _onScrubPosChanged() {
    _scheduleFrameFor(_currentPos);
  }

  void _scheduleFrameFor(Duration? pos) {
    if (pos == null) {
      _lastRequestedBucketSec = null;
      return;
    }
    final bucket = pos.inSeconds.clamp(0, 1 << 30);
    if (_lastRequestedBucketSec == bucket) return;
    _lastRequestedBucketSec = bucket;
    final gen = ++_requestGen;
    unawaited(
      widget.onRequestTrickplayFrame(pos).then((loaded) {
        if (!mounted || gen != _requestGen) return;
        if (loaded != null && loaded.hasArtwork) {
          setState(() => _frame = loaded);
        }
      }).catchError((_) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pos = _currentPos;
    if (pos == null) return const SizedBox.shrink();
    final chapterTitle = findActiveChapterForPosition(
      widget.chapters,
      pos,
    )?.title;
    return buildPlayerCenterFeedbackPill(
          dragMode: FiraDragGestureMode.seek,
          brightness: 1.0,
          volume: 100.0,
          seekOrigin: widget.seekOrigin,
          scrubPreviewPos: pos,
          seekPreviewFrame: _frame,
          seekPreviewChapterTitle: chapterTitle,
        ) ??
        const SizedBox.shrink();
  }
}

class _PreviewFallbackBackdrop extends StatelessWidget {
  const _PreviewFallbackBackdrop({required this.colors});

  final FiraColors colors;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: const Key('seek_preview_fallback_backdrop'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.surfaceElevated, FiraPalette.oledBackground],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.movie_creation_outlined,
          size: 24,
          color: FiraPalette.darkOnSurface.withValues(alpha: 0.35),
        ),
      ),
    );
  }
}
