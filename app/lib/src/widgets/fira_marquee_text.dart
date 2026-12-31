// Zero-ticker overflow marquee text (ported from lekis-music).
//
// Scrolls single-line text horizontally ONLY when:
// 1. [active] is `true`,
// 2. the rendered text actually overflows its available width, and
// 3. reduced motion (`disableAnimations` / `reduceMotion`) is OFF.
//
// When idle or fitting within bounds, renders a plain [Text] with zero active
// tickers so dense poster walls, HUDs, and queues stay 60/120 fps.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Overflow-aware, edge-faded, RTL-safe single-line marquee text widget.
class FiraMarqueeText extends StatefulWidget {
  const FiraMarqueeText(
    this.text, {
    super.key,
    this.style,
    this.active = true,
    this.velocity = 36.0,
    this.gap = 48.0,
    this.startPause = const Duration(milliseconds: 1400),
    this.loopPause = const Duration(milliseconds: 1800),
    this.fadeWidth = 18.0,
    this.textAlign,
    this.overflow = TextOverflow.ellipsis,
  });

  final String text;
  final TextStyle? style;

  /// Controls whether scrolling is allowed (e.g., `hovered || focused` or
  /// `true` in a player HUD title).
  final bool active;

  /// Scroll speed in logical pixels per second.
  final double velocity;

  /// Blank gap between the end of the text and the wrapped second copy.
  final double gap;

  /// Pause before the first scroll begins after becoming active or changing text.
  final Duration startPause;

  /// Pause at the origin between scroll loops.
  final Duration loopPause;

  /// Width of the soft edge fade in logical pixels.
  final double fadeWidth;

  final TextAlign? textAlign;
  final TextOverflow overflow;

  @override
  State<FiraMarqueeText> createState() => _FiraMarqueeTextState();
}

class _FiraMarqueeTextState extends State<FiraMarqueeText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  Timer? _pauseTimer;
  TextPainter? _cachedPainter;
  String? _cachedKey;
  double _cycleDistance = 0;
  bool _scrolling = false;
  int _resetGen = 0;

  @override
  void initState() {
    super.initState();
    _controller.addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(covariant FiraMarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.active != widget.active ||
        oldWidget.style != widget.style ||
        oldWidget.velocity != widget.velocity ||
        oldWidget.gap != widget.gap) {
      _stopAndReset();
    }
  }

  @override
  void dispose() {
    _pauseTimer?.cancel();
    _cachedPainter?.dispose();
    _cachedPainter = null;
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  TextPainter _painterFor(
    String text,
    TextStyle style,
    TextDirection direction,
    TextScaler scaler,
  ) {
    final key =
        '$text|${style.hashCode}|${direction.index}|${scaler.scale(14).toStringAsFixed(2)}';
    if (_cachedPainter != null && _cachedKey == key) {
      return _cachedPainter!;
    }
    _cachedPainter?.dispose();
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: direction,
      textScaler: scaler,
    )..layout();
    _cachedPainter = painter;
    _cachedKey = key;
    return painter;
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && _scrolling) {
      _controller.value = 0;
      _pauseTimer?.cancel();
      _pauseTimer = Timer(widget.loopPause, _kickOffScroll);
    }
  }

  void _scheduleControllerReset() {
    final gen = ++_resetGen;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _resetGen) return;
      if (!_controller.isAnimating && _controller.value != 0) {
        _controller.value = 0;
      }
    });
  }

  void _stopAndReset() {
    _pauseTimer?.cancel();
    _pauseTimer = null;
    _scrolling = false;
    _cycleDistance = 0;
    if (_controller.isAnimating) {
      _controller.stop(canceled: false);
    }
    if (_controller.value != 0) {
      _scheduleControllerReset();
    }
  }

  void _syncSchedule({
    required bool shouldScroll,
    required double cycleDistance,
  }) {
    if (!shouldScroll || cycleDistance <= 0) {
      if (_scrolling || _pauseTimer != null || _controller.value != 0) {
        _stopAndReset();
      }
      return;
    }
    final changedDistance = (_cycleDistance - cycleDistance).abs() > 1.0;
    _cycleDistance = cycleDistance;
    if (!_scrolling) {
      _scrolling = true;
      _pauseTimer?.cancel();
      _pauseTimer = Timer(widget.startPause, _kickOffScroll);
    } else if (changedDistance && _controller.isAnimating) {
      _controller.stop(canceled: false);
      _scheduleControllerReset();
      _pauseTimer?.cancel();
      _pauseTimer = Timer(widget.startPause, _kickOffScroll);
    }
  }

  void _kickOffScroll() {
    if (!mounted || !_scrolling || _cycleDistance <= 0) return;
    _resetGen++;
    final ms = ((_cycleDistance / widget.velocity.clamp(8.0, 240.0)) * 1000)
        .round()
        .clamp(400, 120000);
    _controller.duration = Duration(milliseconds: ms);
    _controller.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final baseStyle = DefaultTextStyle.of(context).style.merge(widget.style);
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (!maxWidth.isFinite || maxWidth <= 0 || widget.text.isEmpty) {
          _syncSchedule(shouldScroll: false, cycleDistance: 0);
          return Text(
            widget.text,
            maxLines: 1,
            softWrap: false,
            overflow: widget.overflow,
            textAlign: widget.textAlign,
            style: widget.style,
          );
        }

        final painter = _painterFor(
          widget.text,
          baseStyle,
          textDirection,
          textScaler,
        );

        final textWidth = painter.width;
        final textHeight = painter.height;
        final overflows = textWidth > maxWidth + 0.5;
        final shouldScroll = widget.active && overflows && !reduceMotion;

        if (!shouldScroll) {
          _syncSchedule(shouldScroll: false, cycleDistance: 0);
          return Text(
            widget.text,
            maxLines: 1,
            softWrap: false,
            overflow: widget.overflow,
            textAlign: widget.textAlign,
            style: widget.style,
          );
        }

        final cycleDistance = textWidth + widget.gap;
        _syncSchedule(shouldScroll: true, cycleDistance: cycleDistance);

        final isRtl = textDirection == TextDirection.rtl;
        final fadeFraction = (widget.fadeWidth / maxWidth).clamp(0.0, 0.25);

        return Semantics(
          label: widget.text,
          excludeSemantics: true,
          child: RepaintBoundary(
            child: SizedBox(
              width: maxWidth,
              height: textHeight,
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  final progress =
                      _controller.isAnimating ? _controller.value : 0.0;
                  final offset = progress * cycleDistance;
                  final hasLeadingFade = offset > 0.5;
                  final leftStop = hasLeadingFade ? fadeFraction : 0.0;
                  final rightStop = (1.0 - fadeFraction).clamp(leftStop, 1.0);
                  final dx = isRtl ? offset : -offset;
                  final wrapDx = isRtl
                      ? offset - cycleDistance
                      : cycleDistance - offset;

                  return ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) => LinearGradient(
                      colors: [
                        if (hasLeadingFade)
                          Colors.transparent
                        else
                          Colors.white,
                        Colors.white,
                        Colors.white,
                        Colors.transparent,
                      ],
                      stops: [0.0, leftStop, rightStop, 1.0],
                    ).createShader(bounds),
                    child: ClipRect(
                      child: Stack(
                        clipBehavior: Clip.hardEdge,
                        children: [
                          Positioned(
                            left: isRtl ? null : dx,
                            right: isRtl ? -dx : null,
                            top: 0,
                            bottom: 0,
                            child: Align(
                              alignment: isRtl
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: child,
                            ),
                          ),
                          if (offset > 0.5)
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _MarqueeWrapPainter(
                                  painter: painter,
                                  dx: isRtl
                                      ? maxWidth - textWidth + wrapDx
                                      : wrapDx,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
                child: Text(
                  widget.text,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  style: baseStyle,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MarqueeWrapPainter extends CustomPainter {
  const _MarqueeWrapPainter({required this.painter, required this.dx});

  final TextPainter painter;
  final double dx;

  @override
  void paint(Canvas canvas, Size size) {
    final dy = (size.height - painter.height) / 2;
    painter.paint(canvas, Offset(dx, dy));
  }

  @override
  bool shouldRepaint(covariant _MarqueeWrapPainter oldDelegate) =>
      oldDelegate.dx != dx || oldDelegate.painter != painter;
}
