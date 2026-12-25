// Minimalist 2026 Cinema seekbar track with chapter notch ticks (PLY-09) and
// floating 16:9 Trickplay / BIF thumbnail preview bubble on hover & scrub.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'player_engine.dart';
import 'player_seek_preview.dart';

export 'player_seek_preview.dart';

/// Backwards-compatible alias wrapper delegating to [PlayerSeekPreviewBubble].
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
  Widget build(BuildContext context) => PlayerSeekPreviewBubble(
    position: position,
    chapterTitle: chapterTitle,
    frame: frame,
  );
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
    this.previewGap = 16.0,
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

  /// Vertical separation between the top of the seekbar track and the bottom
  /// of the floating preview bubble rendered in the Overlay layer.
  final double previewGap;
  final TrickplayFrameLoader? onRequestTrickplayFrame;
  final VoidCallback onChangeStart;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  State<ChapterSeekbarTrack> createState() => _ChapterSeekbarTrackState();
}

class _ChapterSeekbarTrackState extends State<ChapterSeekbarTrack> {
  final OverlayPortalController _previewOverlayController =
      OverlayPortalController(debugLabel: 'ChapterSeekbarPreview');
  final LayerLink _trackLayerLink = LayerLink();
  final GlobalKey _trackTargetKey = GlobalKey();
  final ValueNotifier<double?> _hoverFractionVN = ValueNotifier<double?>(null);
  final ValueNotifier<double?> _localDragMsVN = ValueNotifier<double?>(null);
  final ValueNotifier<TrickplayPreviewFrame?> _cachedFrameVN =
      ValueNotifier<TrickplayPreviewFrame?>(null);
  final ValueNotifier<int> _layoutRevisionVN = ValueNotifier<int>(0);
  late final Listenable _previewListenable;
  double _lastTrackWidth = 0.0;
  bool _postFrameSyncScheduled = false;
  int _lastRequestedBucket = -1;
  DateTime _lastHoverAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    _previewListenable = Listenable.merge([
      _hoverFractionVN,
      _localDragMsVN,
      _cachedFrameVN,
      _layoutRevisionVN,
    ]);
    _previewOverlayController.show();
  }

  @override
  void didUpdateWidget(covariant ChapterSeekbarTrack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.onRequestTrickplayFrame != widget.onRequestTrickplayFrame) {
      _cachedFrameVN.value = null;
      _lastRequestedBucket = -1;
    }
    if (oldWidget.isScrubbing && !widget.isScrubbing) {
      _lastRequestedBucket = -1;
    }
  }

  @override
  void dispose() {
    _hoverFractionVN.dispose();
    _localDragMsVN.dispose();
    _cachedFrameVN.dispose();
    _layoutRevisionVN.dispose();
    super.dispose();
  }

  void _scheduleOverlayLayoutSync() {
    if (_postFrameSyncScheduled) return;
    _postFrameSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameSyncScheduled = false;
      if (mounted) {
        _layoutRevisionVN.value++;
      }
    });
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

  Widget _buildOverlayPreview({
    required BuildContext overlayContext,
    required double? externalScrubFraction,
    required double inset,
  }) {
    return AnimatedBuilder(
      animation: _previewListenable,
      builder: (ctx, _) {
        final localDragFraction =
            _localDragMsVN.value != null && widget.maxMs > 0
            ? (_localDragMsVN.value! / widget.maxMs).clamp(0.0, 1.0)
            : null;
        final activeFraction =
            localDragFraction ?? externalScrubFraction ?? _hoverFractionVN.value;
        if (activeFraction == null || widget.maxMs <= 0) {
          return const SizedBox.shrink();
        }

        final targetBox =
            _trackTargetKey.currentContext?.findRenderObject() as RenderBox?;
        final width = (targetBox != null && targetBox.hasSize)
            ? targetBox.size.width
            : _lastTrackWidth;
        if (width <= 0) {
          _scheduleOverlayLayoutSync();
          return const SizedBox.shrink();
        }

        final trackW = (width - inset * 2).clamp(1.0, double.infinity);
        final previewPos = Duration(
          milliseconds: (activeFraction * widget.maxMs).round(),
        );
        final activeChapter = findActiveChapterForPosition(
          widget.chapters,
          previewPos,
        );
        final thumbCenterX = inset + trackW * activeFraction;
        var left = computeClampedPreviewBubbleLeft(
          thumbCenterX: thumbCenterX,
          bubbleWidth: kSeekPreviewBubbleWidth,
          availableWidth: width,
          edgePadding: 0.0,
        );

        var verticalOffset = -widget.previewGap;
        final overlayBox =
            Overlay.maybeOf(ctx)?.context.findRenderObject() as RenderBox?;
        if (targetBox != null &&
            targetBox.hasSize &&
            targetBox.attached &&
            overlayBox != null &&
            overlayBox.hasSize &&
            overlayBox.attached) {
          final targetTopLeft = targetBox.localToGlobal(
            Offset.zero,
            ancestor: overlayBox,
          );
          final overlaySize = overlayBox.size;
          const viewportMargin = 8.0;
          if (overlaySize.width >=
              kSeekPreviewBubbleWidth + viewportMargin * 2) {
            final desiredGlobalLeft = targetTopLeft.dx + left;
            final clampedGlobalLeft = desiredGlobalLeft.clamp(
              viewportMargin,
              overlaySize.width - kSeekPreviewBubbleWidth - viewportMargin,
            );
            left = clampedGlobalLeft - targetTopLeft.dx;
          }
          final safeTop = MediaQuery.paddingOf(ctx).top + viewportMargin;
          final hasChapter =
              (activeChapter?.title.trim().isNotEmpty ?? false) ||
              (_cachedFrameVN.value?.chapterTitle?.trim().isNotEmpty ?? false);
          final estimatedBubbleHeight = hasChapter ? 132.0 : 106.0;
          final desiredTop =
              targetTopLeft.dy + verticalOffset - estimatedBubbleHeight;
          if (desiredTop < safeTop) {
            // Keep the bubble fully visible inside compact mini-windows.
            verticalOffset += (safeTop - desiredTop);
          }
        }

        return Align(
          alignment: Alignment.topLeft,
          child: CompositedTransformFollower(
            link: _trackLayerLink,
            showWhenUnlinked: false,
            targetAnchor: Alignment.topLeft,
            followerAnchor: Alignment.bottomLeft,
            offset: Offset(left, verticalOffset),
            child: IgnorePointer(
              child: PlayerSeekPreviewBubble(
                position: previewPos,
                chapterTitle: activeChapter?.title,
                frame: _cachedFrameVN.value,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildInlineFallbackPreview({
    required double width,
    required double trackW,
    required double inset,
    required double? externalScrubFraction,
  }) {
    return AnimatedBuilder(
      animation: _previewListenable,
      builder: (_, _) {
        final localDragFraction =
            _localDragMsVN.value != null && widget.maxMs > 0
            ? (_localDragMsVN.value! / widget.maxMs).clamp(0.0, 1.0)
            : null;
        final activeFraction =
            localDragFraction ?? externalScrubFraction ?? _hoverFractionVN.value;
        if (activeFraction == null || widget.maxMs <= 0) {
          return const SizedBox.shrink();
        }
        final previewPos = Duration(
          milliseconds: (activeFraction * widget.maxMs).round(),
        );
        final activeChapter = findActiveChapterForPosition(
          widget.chapters,
          previewPos,
        );
        final thumbCenterX = inset + trackW * activeFraction;
        final left = computeClampedPreviewBubbleLeft(
          thumbCenterX: thumbCenterX,
          bubbleWidth: kSeekPreviewBubbleWidth,
          availableWidth: width,
          edgePadding: 0.0,
        );
        return Positioned(
          bottom: 44,
          left: left,
          child: IgnorePointer(
            child: PlayerSeekPreviewBubble(
              position: previewPos,
              chapterTitle: activeChapter?.title,
              frame: _cachedFrameVN.value,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final externalScrubFraction = widget.isScrubbing && widget.maxMs > 0
        ? (widget.valueMs / widget.maxMs).clamp(0.0, 1.0)
        : null;
    if (externalScrubFraction != null) {
      _maybeFetchFrame(
        Duration(milliseconds: (externalScrubFraction * widget.maxMs).round()),
      );
    }

    final hasOverlay = Overlay.maybeOf(context) != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        const inset = 24.0;
        final trackW = (width - inset * 2).clamp(1.0, double.infinity);
        if ((width - _lastTrackWidth).abs() > 0.5) {
          _lastTrackWidth = width;
          if (hasOverlay &&
              (externalScrubFraction != null ||
                  _localDragMsVN.value != null ||
                  _hoverFractionVN.value != null)) {
            _scheduleOverlayLayoutSync();
          }
        }

        final sliderWidget = CompositedTransformTarget(
          key: _trackTargetKey,
          link: _trackLayerLink,
          child: SliderTheme(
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
                _localDragMsVN.value = v;
                widget.onChangeStart();
                _maybeFetchFrame(Duration(milliseconds: v.round()));
              },
              onChanged: (v) {
                _localDragMsVN.value = v;
                widget.onChanged(v);
                _maybeFetchFrame(Duration(milliseconds: v.round()));
              },
              onChangeEnd: (v) {
                _localDragMsVN.value = null;
                _lastRequestedBucket = -1;
                widget.onChangeEnd(v);
              },
            ),
          ),
        );

        final trackStack = Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (!hasOverlay)
              _buildInlineFallbackPreview(
                width: width,
                trackW: trackW,
                inset: inset,
                externalScrubFraction: externalScrubFraction,
              ),
            sliderWidget,
            if (widget.chapters.isNotEmpty && widget.maxMs > 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: Listenable.merge([
                      _hoverFractionVN,
                      _localDragMsVN,
                    ]),
                    builder: (_, _) {
                      final focusMs =
                          _localDragMsVN.value ??
                          (_hoverFractionVN.value != null
                              ? _hoverFractionVN.value! * widget.maxMs
                              : null);
                      final activeChapter = focusMs != null
                          ? findActiveChapterForPosition(
                              widget.chapters,
                              Duration(milliseconds: focusMs.round()),
                            )
                          : null;
                      return CustomPaint(
                        painter: ChapterNotchTicksPainter(
                          chapters: widget.chapters,
                          maxMs: widget.maxMs,
                          tickColor: FiraPalette.darkFlameGold,
                          currentMs: widget.valueMs,
                          activeChapterStartMs:
                              activeChapter?.start.inMilliseconds,
                          horizontalInset: inset,
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        );

        final interactiveTrack = MouseRegion(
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
          child: trackStack,
        );

        if (!hasOverlay) {
          return interactiveTrack;
        }

        // Render the floating 16:9 preview bubble in the enclosing Overlay so
        // it sits cleanly ABOVE and OUTSIDE any clipped FiraGlassSurface bar.
        return OverlayPortal(
          controller: _previewOverlayController,
          overlayChildBuilder: (overlayContext) => _buildOverlayPreview(
            overlayContext: overlayContext,
            externalScrubFraction: externalScrubFraction,
            inset: inset,
          ),
          child: interactiveTrack,
        );
      },
    );
  }
}
