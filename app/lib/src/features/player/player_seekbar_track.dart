// Minimalist 2026 Cinema seekbar track with chapter tick markers (PLY-09) and
// floating 16:9 Trickplay / BIF thumbnail preview bubble on hover & scrub.

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'player_engine.dart';
import 'video_player_hud.dart';

/// Preview frame returned by Trickplay / BIF lookup for seekbar hover & scrub.
@immutable
class TrickplayPreviewFrame {
  const TrickplayPreviewFrame({
    required this.position,
    this.imageBytes,
    this.imageUrl,
    this.chapterTitle,
    this.spriteX = 0,
    this.spriteY = 0,
    this.spriteW = 0,
    this.spriteH = 0,
  });

  final Duration position;
  final Uint8List? imageBytes;
  final String? imageUrl;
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

/// Sleek floating 16:9 thumbnail preview card positioned above the seekbar thumb.
class SeekbarThumbnailBubble extends StatelessWidget {
  const SeekbarThumbnailBubble({
    super.key,
    required this.position,
    this.chapterTitle,
    this.frame,
  });

  final Duration position;
  final String? chapterTitle;
  final TrickplayPreviewFrame? frame;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final effectiveChapter =
        (frame?.chapterTitle != null && frame!.chapterTitle!.isNotEmpty)
        ? frame!.chapterTitle
        : chapterTitle;

    return Container(
      key: const Key('seekbar_thumbnail_bubble'),
      width: 176,
      decoration: BoxDecoration(
        color: FiraPalette.oledBackground.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.6),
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
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: 352,
                  )
                else if (frame?.imageUrl != null &&
                    frame!.imageUrl!.isNotEmpty &&
                    frame!.hasSpriteCrop)
                  _SpriteTileCrop(
                    imageUrl: frame!.imageUrl!,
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
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: 352,
                    errorBuilder: (_, _, _) =>
                        _FallbackPreviewBackdrop(colors: colors),
                  )
                else
                  _FallbackPreviewBackdrop(colors: colors),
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
                          FiraPalette.oledBackground.withValues(alpha: 0.9),
                          Colors.transparent,
                        ],
                      ),
                    ),
                    child: Text(
                      formatPlayerDuration(position),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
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
              child: Text(
                effectiveChapter,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SpriteTileCrop extends StatelessWidget {
  const _SpriteTileCrop({
    required this.imageUrl,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.colors,
  });

  final String imageUrl;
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
                  cacheWidth: 1280,
                  filterQuality: FilterQuality.low,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) =>
                      _FallbackPreviewBackdrop(colors: colors),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _FallbackPreviewBackdrop extends StatelessWidget {
  const _FallbackPreviewBackdrop({required this.colors});

  final FiraColors colors;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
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
          color: Colors.white.withValues(alpha: 0.35),
        ),
      ),
    );
  }
}

/// 带章节刻度点（PLY-09）与悬浮/拖动 16:9 缩略图气泡的极简影院进度滑块。
class ChapterSeekbarTrack extends StatefulWidget {
  const ChapterSeekbarTrack({
    super.key,
    required this.valueMs,
    required this.bufferMs,
    required this.maxMs,
    required this.chapters,
    required this.activeColor,
    this.isScrubbing = false,
    this.onRequestTrickplayFrame,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final double valueMs;
  final double bufferMs;
  final double maxMs;
  final List<FiraPlayerChapter> chapters;
  final Color activeColor;
  final bool isScrubbing;
  final TrickplayFrameLoader? onRequestTrickplayFrame;
  final VoidCallback onChangeStart;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  State<ChapterSeekbarTrack> createState() => _ChapterSeekbarTrackState();
}

class _ChapterSeekbarTrackState extends State<ChapterSeekbarTrack> {
  final ValueNotifier<double?> _hoverFractionVN = ValueNotifier<double?>(null);
  final ValueNotifier<TrickplayPreviewFrame?> _cachedFrameVN =
      ValueNotifier<TrickplayPreviewFrame?>(null);
  int _lastRequestedBucket = -1;
  DateTime _lastHoverAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void didUpdateWidget(covariant ChapterSeekbarTrack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onRequestTrickplayFrame != widget.onRequestTrickplayFrame) {
      _cachedFrameVN.value = null;
      _lastRequestedBucket = -1;
    }
  }

  @override
  void dispose() {
    _hoverFractionVN.dispose();
    _cachedFrameVN.dispose();
    super.dispose();
  }

  String? _chapterTitleFor(Duration pos) {
    FiraPlayerChapter? match;
    for (final ch in widget.chapters) {
      if (ch.start <= pos) match = ch;
    }
    return match?.title;
  }

  void _maybeFetchFrame(Duration pos) {
    final loader = widget.onRequestTrickplayFrame;
    if (loader == null) return;
    final bucket = pos.inSeconds ~/ 2;
    if (bucket == _lastRequestedBucket) return;
    _lastRequestedBucket = bucket;
    unawaited(
      loader(pos).then((frame) {
        // Always paint valid decoded preview frames while mounted & active —
        // never drop a freshly decoded thumbnail just because the cursor moved.
        if (mounted && frame != null && frame.hasArtwork) {
          _cachedFrameVN.value = frame;
        }
      }).catchError((_) {}),
    );
  }

  void _handleHover(double frac) {
    final now = DateTime.now();
    final prev = _hoverFractionVN.value;
    // Throttle 125–1000Hz Windows mouse move events: ignore tiny <0.2% jitters within 16ms.
    if (prev != null &&
        (frac - prev).abs() < 0.002 &&
        now.difference(_lastHoverAt) < const Duration(milliseconds: 16)) {
      return;
    }
    _lastHoverAt = now;
    _hoverFractionVN.value = frac;
    if (widget.maxMs > 0) {
      _maybeFetchFrame(Duration(milliseconds: (frac * widget.maxMs).round()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scrubFraction = widget.isScrubbing && widget.maxMs > 0
        ? (widget.valueMs / widget.maxMs).clamp(0.0, 1.0)
        : null;
    if (scrubFraction != null) {
      _maybeFetchFrame(
        Duration(milliseconds: (scrubFraction * widget.maxMs).round()),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        const inset = 24.0;
        final trackW = (width - inset * 2).clamp(1.0, double.infinity);

        return MouseRegion(
          onHover: (ev) {
            final frac = ((ev.localPosition.dx - inset) / trackW).clamp(
              0.0,
              1.0,
            );
            _handleHover(frac);
          },
          onExit: (_) {
            _hoverFractionVN.value = null;
            _lastRequestedBucket = -1;
          },
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              // Scoped preview bubble listener: hovering NEVER rebuilds Slider or CustomPaint!
              AnimatedBuilder(
                animation: Listenable.merge([_hoverFractionVN, _cachedFrameVN]),
                builder: (_, _) {
                  final activeFraction = scrubFraction ?? _hoverFractionVN.value;
                  if (activeFraction == null || widget.maxMs <= 0) {
                    return const SizedBox.shrink();
                  }
                  final previewPos = Duration(
                    milliseconds: (activeFraction * widget.maxMs).round(),
                  );
                  return Positioned(
                    bottom: 44,
                    left: ((inset + trackW * activeFraction) - 88).clamp(
                      0.0,
                      (width - 176).clamp(0.0, double.infinity),
                    ),
                    child: IgnorePointer(
                      child: SeekbarThumbnailBubble(
                        position: previewPos,
                        chapterTitle: _chapterTitleFor(previewPos),
                        frame: _cachedFrameVN.value,
                      ),
                    ),
                  );
                },
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3.0,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6.0,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 13.0,
                  ),
                ),
                child: Slider(
                  value: widget.valueMs,
                  secondaryTrackValue: widget.bufferMs,
                  max: widget.maxMs,
                  activeColor: widget.activeColor,
                  secondaryActiveColor: Colors.white38,
                  inactiveColor: Colors.white24,
                  onChangeStart: (v) {
                    widget.onChangeStart();
                    _maybeFetchFrame(Duration(milliseconds: v.round()));
                  },
                  onChanged: (v) {
                    widget.onChanged(v);
                    _maybeFetchFrame(Duration(milliseconds: v.round()));
                  },
                  onChangeEnd: (v) {
                    _lastRequestedBucket = -1;
                    widget.onChangeEnd(v);
                  },
                ),
              ),
              if (widget.chapters.isNotEmpty && widget.maxMs > 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ChapterTicksPainter(
                        chapters: widget.chapters,
                        maxMs: widget.maxMs,
                        tickColor: FiraPalette.darkFlameGold,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ChapterTicksPainter extends CustomPainter {
  const _ChapterTicksPainter({
    required this.chapters,
    required this.maxMs,
    required this.tickColor,
  });

  final List<FiraPlayerChapter> chapters;
  final double maxMs;
  final Color tickColor;

  @override
  void paint(Canvas canvas, Size size) {
    const horizontalInset = 24.0;
    final trackWidth = size.width - horizontalInset * 2;
    if (trackWidth <= 0 || maxMs <= 0) return;

    final paint = Paint()
      ..color = tickColor.withValues(alpha: 0.9)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    final centerY = size.height / 2;

    for (final ch in chapters) {
      final ms = ch.start.inMilliseconds;
      if (ms <= 0 || ms >= maxMs) continue;
      final fraction = (ms / maxMs).clamp(0.0, 1.0);
      final x = horizontalInset + trackWidth * fraction;
      canvas.drawLine(Offset(x, centerY - 5), Offset(x, centerY + 5), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ChapterTicksPainter oldDelegate) =>
      oldDelegate.chapters != chapters ||
      oldDelegate.maxMs != maxMs ||
      oldDelegate.tickColor != tickColor;
}
