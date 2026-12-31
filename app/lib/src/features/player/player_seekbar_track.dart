// Minimalist 2026 Cinema seekbar track with chapter notch ticks (PLY-09) and
// floating 16:9 Trickplay / BIF thumbnail preview bubble on hover & scrub.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'player_bookmarks_sheet.dart';
import 'player_engine.dart';
import 'player_seek_preview.dart';

export 'player_seek_preview.dart';

/// Computes accelerated TV D-Pad scrub step in milliseconds based on how many
/// consecutive repeat events have fired while holding Left/Right:
/// - taps / repeats 0..3: 10s
/// - repeats 4..8: 20s
/// - repeats 9..14: 30s
/// - repeats 15+: 60s
int computeTvDpadSeekStepMs(int repeatCount) {
  if (repeatCount >= 15) return 60000;
  if (repeatCount >= 9) return 30000;
  if (repeatCount >= 4) return 20000;
  return 10000;
}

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

/// Paints gold A-B repeat loop pins and highlighted A-B span along the
/// seekbar track centerline.
class SeekbarAbLoopPainter extends CustomPainter {
  const SeekbarAbLoopPainter({
    this.abLoopStart,
    this.abLoopEnd,
    required this.maxMs,
    this.horizontalInset = 24.0,
    this.color = FiraPalette.darkFlameGold,
  });

  final Duration? abLoopStart;
  final Duration? abLoopEnd;
  final double maxMs;
  final double horizontalInset;
  final Color color;

  double? _xFor(Duration? pos, double trackWidth) {
    if (pos == null || maxMs <= 0 || trackWidth <= 0) return null;
    final frac = (pos.inMilliseconds / maxMs).clamp(0.0, 1.0);
    return horizontalInset + trackWidth * frac;
  }

  void _paintPin(Canvas canvas, double x, double centerY, String tag) {
    final stemPaint = Paint()
      ..color = color
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(x, centerY - 11.0),
      Offset(x, centerY + 8.0),
      stemPaint,
    );

    final badgeRect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(x, centerY - 14.0), width: 13.0, height: 12.0),
      const Radius.circular(3.0),
    );
    canvas.drawRRect(badgeRect, Paint()..color = color);
    final tp = TextPainter(
      text: TextSpan(
        text: tag,
        style: const TextStyle(
          color: FiraPalette.oledBackground,
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(x - tp.width / 2, centerY - 14.0 - tp.height / 2),
    );
    tp.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final trackWidth = size.width - horizontalInset * 2;
    if (maxMs <= 0 || trackWidth <= 0) return;

    final centerY = size.height / 2;
    final xA = _xFor(abLoopStart, trackWidth);
    final xB = _xFor(abLoopEnd, trackWidth);

    if (xA != null && xB != null && xB > xA) {
      final spanRect = RRect.fromRectAndRadius(
        Rect.fromLTRB(xA, centerY - 3.0, xB, centerY + 3.0),
        const Radius.circular(FiraRadius.pill),
      );
      canvas.drawRRect(
        spanRect,
        Paint()..color = color.withValues(alpha: 0.42),
      );
      canvas.drawRRect(
        spanRect,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }

    if (xA != null) _paintPin(canvas, xA, centerY, 'A');
    if (xB != null) _paintPin(canvas, xB, centerY, 'B');
  }

  @override
  bool shouldRepaint(covariant SeekbarAbLoopPainter oldDelegate) =>
      oldDelegate.abLoopStart != abLoopStart ||
      oldDelegate.abLoopEnd != abLoopEnd ||
      oldDelegate.maxMs != maxMs ||
      oldDelegate.horizontalInset != horizontalInset ||
      oldDelegate.color != color;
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
    this.focusNode,
    this.abLoopStart,
    this.abLoopEnd,
    this.bookmarks = const [],
    this.onTapBookmark,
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

  /// Optional [FocusNode] for TV D-Pad accelerated seekbar scrubbing.
  final FocusNode? focusNode;

  /// Optional A-B repeat start/end markers rendered as gold pins & span.
  final Duration? abLoopStart;
  final Duration? abLoopEnd;

  /// Optional timestamped video bookmarks rendered as cyan diamond pins.
  final List<FiraVideoBookmark> bookmarks;
  final ValueChanged<FiraVideoBookmark>? onTapBookmark;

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
  final ValueNotifier<bool> _focusedVN = ValueNotifier<bool>(false);
  FocusNode? _ownedFocusNode;
  final FocusNode _sliderNoFocusNode = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
    debugLabel: 'ChapterSeekbarInnerSliderNoFocus',
  );
  late final Listenable _previewListenable;
  late final Listenable _chapterTickListenable;
  double _lastTrackWidth = 0.0;
  bool _postFrameSyncScheduled = false;
  int _lastRequestedBucket = -1;
  int? _lastHapticChapterIdx;
  int _dpadRepeatCount = 0;
  bool _dpadScrubbing = false;
  Timer? _dpadCommitTimer;
  DateTime _lastHoverAt = DateTime.fromMillisecondsSinceEpoch(0);

  FocusNode get _effectiveFocusNode =>
      widget.focusNode ?? (_ownedFocusNode ??= FocusNode(debugLabel: 'ChapterSeekbarDpad'));

  @override
  void initState() {
    super.initState();
    _previewListenable = Listenable.merge([
      _hoverFractionVN,
      _localDragMsVN,
      _cachedFrameVN,
      _layoutRevisionVN,
    ]);
    _chapterTickListenable = Listenable.merge([
      _hoverFractionVN,
      _localDragMsVN,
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
    _dpadCommitTimer?.cancel();
    _ownedFocusNode?.dispose();
    _sliderNoFocusNode.dispose();
    _hoverFractionVN.dispose();
    _localDragMsVN.dispose();
    _cachedFrameVN.dispose();
    _layoutRevisionVN.dispose();
    _focusedVN.dispose();
    super.dispose();
  }

  void _maybeTriggerChapterHaptic(double posMs) {
    if (widget.chapters.isEmpty) return;
    final chapter = findActiveChapterForPosition(
      widget.chapters,
      Duration(milliseconds: posMs.round()),
    );
    final idx = chapter?.index;
    if (idx != null && _lastHapticChapterIdx != null && idx != _lastHapticChapterIdx) {
      unawaited(HapticFeedback.selectionClick());
    }
    _lastHapticChapterIdx = idx;
  }

  void _commitDpadScrub() {
    _dpadCommitTimer?.cancel();
    _dpadCommitTimer = null;
    if (!_dpadScrubbing) return;
    final target = _localDragMsVN.value ?? widget.valueMs;
    _dpadScrubbing = false;
    _dpadRepeatCount = 0;
    _localDragMsVN.value = null;
    _lastRequestedBucket = -1;
    _lastHapticChapterIdx = null;
    widget.onChangeEnd(target);
  }

  KeyEventResult _handleDpadKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    final isLeft = key == LogicalKeyboardKey.arrowLeft;
    final isRight = key == LogicalKeyboardKey.arrowRight;
    if (!isLeft && !isRight) {
      // Never trap Up/Down/Tab/Back focus traversal inside Slider on long durations.
      return KeyEventResult.ignored;
    }
    if (event is KeyUpEvent) {
      _commitDpadScrub();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!_dpadScrubbing) {
      _dpadScrubbing = true;
      _dpadRepeatCount = 0;
      widget.onChangeStart();
    } else if (event is KeyRepeatEvent) {
      _dpadRepeatCount += 1;
    } else {
      _dpadRepeatCount = (_dpadRepeatCount + 1).clamp(0, 20);
    }
    final stepMs = computeTvDpadSeekStepMs(_dpadRepeatCount);
    final baseMs = _localDragMsVN.value ?? widget.valueMs;
    final delta = isRight ? stepMs.toDouble() : -stepMs.toDouble();
    final nextMs = (baseMs + delta).clamp(0.0, widget.maxMs);
    _localDragMsVN.value = nextMs;
    _maybeTriggerChapterHaptic(nextMs);
    widget.onChanged(nextMs);
    _maybeFetchFrame(Duration(milliseconds: nextMs.round()));
    _dpadCommitTimer?.cancel();
    _dpadCommitTimer = Timer(const Duration(milliseconds: 480), _commitDpadScrub);
    return KeyEventResult.handled;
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
          child: SizedBox(
            height: 48.0,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3.5,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 7.0,
                ),
                overlayShape: const RoundSliderOverlayShape(
                  overlayRadius: 22.0,
                ),
              ),
              child: FiraSlider(
                focusNode: _sliderNoFocusNode,
                value: widget.valueMs.clamp(0.0, widget.maxMs),
                secondaryTrackValue: widget.bufferMs.clamp(0.0, widget.maxMs),
                max: widget.maxMs,
                activeColor: widget.activeColor,
                secondaryActiveColor: Colors.white38,
                inactiveColor: Colors.white24,
                onChangeStart: (v) {
                  _localDragMsVN.value = v;
                  _lastHapticChapterIdx = findActiveChapterForPosition(
                    widget.chapters,
                    Duration(milliseconds: v.round()),
                  )?.index;
                  widget.onChangeStart();
                  _maybeFetchFrame(Duration(milliseconds: v.round()));
                },
                onChanged: (v) {
                  _localDragMsVN.value = v;
                  _maybeTriggerChapterHaptic(v);
                  widget.onChanged(v);
                  _maybeFetchFrame(Duration(milliseconds: v.round()));
                },
                onChangeEnd: (v) {
                  _localDragMsVN.value = null;
                  _lastRequestedBucket = -1;
                  _lastHapticChapterIdx = null;
                  widget.onChangeEnd(v);
                },
              ),
            ),
          ),
        );

        final hasAbMarkers =
            widget.maxMs > 0 &&
            (widget.abLoopStart != null || widget.abLoopEnd != null);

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
                    animation: _chapterTickListenable,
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
            if (hasAbMarkers)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    key: const Key('seekbar_ab_loop_markers'),
                    painter: SeekbarAbLoopPainter(
                      abLoopStart: widget.abLoopStart,
                      abLoopEnd: widget.abLoopEnd,
                      maxMs: widget.maxMs,
                      horizontalInset: inset,
                    ),
                  ),
                ),
              ),
            if (widget.bookmarks.isNotEmpty && widget.maxMs > 0)
              for (final bm in widget.bookmarks)
                if (bm.positionMs >= 0 && bm.positionMs <= widget.maxMs)
                  Positioned(
                    left:
                        (inset +
                                trackW *
                                    (bm.positionMs / widget.maxMs).clamp(
                                      0.0,
                                      1.0,
                                    ) -
                                8.0)
                            .clamp(0.0, math.max(0.0, width - 16.0)),
                    bottom: 4.0,
                    width: 16.0,
                    height: 16.0,
                    child: Tooltip(
                      message: bm.tooltipText,
                      child: GestureDetector(
                        key: Key('seekbar_bookmark_pin_${bm.id}'),
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onTapBookmark == null
                            ? null
                            : () => widget.onTapBookmark!(bm),
                        child: Center(
                          child: Transform.rotate(
                            angle: math.pi / 4,
                            child: Container(
                              width: 7.5,
                              height: 7.5,
                              decoration: BoxDecoration(
                                color: FiraPalette.darkCinemaCyan,
                                border: Border.all(
                                  color: FiraPalette.oledBackground,
                                  width: 1.0,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ],
        );

        final interactiveTrack = Focus(
          key: const Key('seekbar_dpad_focus'),
          focusNode: _effectiveFocusNode,
          onFocusChange: (focused) {
            _focusedVN.value = focused;
            if (!focused) _commitDpadScrub();
          },
          onKeyEvent: _handleDpadKey,
          child: MouseRegion(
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
                Positioned.fill(
                  child: IgnorePointer(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _focusedVN,
                      builder: (_, focused, _) => focused
                          ? DecoratedBox(
                              key: const Key('seekbar_tv_focus_ring'),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  FiraRadius.pill,
                                ),
                                border: Border.all(
                                  color: FiraPalette.darkFlameGold,
                                  width: 2.0,
                                ),
                                color: FiraPalette.darkFlameGold.withValues(
                                  alpha: 0.10,
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
                trackStack,
              ],
            ),
          ),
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
