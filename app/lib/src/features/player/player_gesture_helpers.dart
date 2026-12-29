// Cumulative double-tap seek accumulator, side-specific animated seek pill,
// macOS trackpad 2-finger horizontal scrub helpers, and VideoPlayerGestureLayer.

import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        PointerPanZoomUpdateEvent,
        PointerScrollEvent,
        kMiddleMouseButton;
import 'package:flutter/services.dart' show HapticFeedback, HardwareKeyboard;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'player_gesture_prefs.dart'
    show FiraMouseMiddleClickAction, FiraMouseWheelAction;
import 'video_player_hud.dart' show FiraDragGestureMode;

/// Tracks rapid multi-tap double-tap seeking (`+10s -> +20s -> +30s` or
/// `-10s -> -20s -> -30s`) within a rolling [windowDuration] (default 700ms).
class CumulativeSeekAccumulator {
  CumulativeSeekAccumulator({
    this.windowDuration = const Duration(milliseconds: 700),
    this.onExpired,
  });

  final Duration windowDuration;
  final VoidCallback? onExpired;

  Timer? _timer;
  int _direction = 0; // -1 = left/rewind, +1 = right/forward, 0 = inactive
  int _accumulatedSeconds = 0;
  int _tapCount = 0;

  /// Active seek direction (`-1` rewind, `+1` forward, `0` idle).
  int get direction => _direction;

  /// Total accumulated seek magnitude in seconds (always >= 0).
  int get accumulatedSeconds => _accumulatedSeconds;

  /// Signed total seconds (e.g. `-20`, `+30`).
  int get signedTotalSeconds => _direction * _accumulatedSeconds;

  /// Number of accumulated taps in the current burst.
  int get tapCount => _tapCount;

  /// Whether a cumulative multi-tap window is currently active.
  bool get isActive => _direction != 0 && _accumulatedSeconds > 0;

  /// Records a seek tap on side [dir] (`-1` for left, `+1` for right) by [stepSeconds].
  /// Returns the updated signed total seconds (e.g. `+10`, `+20`, `-30`).
  int registerTap({required int dir, required int stepSeconds}) {
    final cleanDir = dir < 0 ? -1 : 1;
    final cleanStep = stepSeconds.clamp(1, 120);
    if (_direction != cleanDir) {
      _direction = cleanDir;
      _accumulatedSeconds = cleanStep;
      _tapCount = 1;
    } else {
      _accumulatedSeconds += cleanStep;
      _tapCount += 1;
    }
    _restartTimer();
    return signedTotalSeconds;
  }

  /// Returns `true` if [dir] matches the currently active side so a single tap
  /// can continue accumulating without waiting for another double-tap gesture.
  bool canAccumulateSingleTap(int dir) {
    if (!isActive) return false;
    return _direction == (dir < 0 ? -1 : 1);
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = Timer(windowDuration, () {
      _direction = 0;
      _accumulatedSeconds = 0;
      _tapCount = 0;
      onExpired?.call();
    });
  }

  /// Immediately clears the active window and cancels any pending timer.
  void reset() {
    _timer?.cancel();
    _timer = null;
    _direction = 0;
    _accumulatedSeconds = 0;
    _tapCount = 0;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Converts a horizontal macOS trackpad scroll/pan delta (`dx` in logical pixels)
/// into a seek offset duration, clamped to valid media bounds.
Duration computeTrackpadHorizontalScrubPosition({
  required Duration currentPosition,
  required Duration duration,
  required double deltaDx,
  double msPerPixel = 45.0,
}) {
  final deltaMs = (deltaDx * msPerPixel).round();
  final maxPos = duration > Duration.zero ? duration : const Duration(hours: 24);
  final raw = currentPosition + Duration(milliseconds: deltaMs);
  if (raw.isNegative) return Duration.zero;
  if (raw > maxPos) return maxPos;
  return raw;
}

/// Resolves the effective mouse wheel action, overriding to [FiraMouseWheelAction.zoom]
/// when [ctrlWheelZoom] is enabled and Ctrl is held.
FiraMouseWheelAction resolveEffectiveMouseWheelAction({
  required FiraMouseWheelAction configured,
  required bool ctrlWheelZoom,
  required bool isControlPressed,
}) {
  if (ctrlWheelZoom && isControlPressed) {
    return FiraMouseWheelAction.zoom;
  }
  return configured;
}

/// Computes the signed step direction (`+1` up/increase, `-1` down/decrease, `0` none)
/// for a vertical mouse wheel delta [scrollDeltaDy] respecting [invertMouseWheel].
int computeMouseWheelStepDirection({
  required double scrollDeltaDy,
  required bool invertMouseWheel,
}) {
  if (scrollDeltaDy == 0) return 0;
  final rawDir = scrollDeltaDy < 0 ? 1 : -1;
  return invertMouseWheel ? -rawDir : rawDir;
}

/// Side-specific animated indicator pill rendered on the left or right third of
/// the player viewport during cumulative double-tap seeking (`+10s -> +20s -> +30s`).
class CumulativeSeekSidePill extends StatelessWidget {
  const CumulativeSeekSidePill({
    super.key,
    required this.direction,
    required this.accumulatedSeconds,
    this.tapCount = 1,
  });

  final int direction;
  final int accumulatedSeconds;
  final int tapCount;

  @override
  Widget build(BuildContext context) {
    final isForward = direction >= 0;
    final sign = isForward ? '+' : '-';
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final accent = isForward
        ? FiraPalette.darkAccent
        : FiraPalette.darkCinemaCyan;

    return IgnorePointer(
      child: Align(
        alignment: isForward ? Alignment.centerRight : Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.xl),
          child: TweenAnimationBuilder<double>(
            key: ValueKey('cumulative_seek_pulse_${direction}_$tapCount'),
            tween: Tween<double>(begin: 0.90, end: 1.0),
            duration: disableAnimations ? Duration.zero : FiraDurations.fast,
            curve: FiraSprings.fastSpatialCurve,
            builder: (_, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: FiraGlassSurface(
              key: Key(
                isForward
                    ? 'gesture_cumulative_seek_right'
                    : 'gesture_cumulative_seek_left',
              ),
              tier: FiraGlassTier.pill,
              enableDesktopBlur: true,
              showSpecularRim: true,
              showShadow: true,
              tintColor: FiraPalette.darkSurfaceElevated,
              opacity: 0.86,
              borderRadius: BorderRadius.circular(FiraRadius.pill),
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.lg,
                vertical: FiraSpacing.md,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!isForward) ...[
                    Icon(Icons.fast_rewind_rounded, color: accent, size: 22),
                    const SizedBox(width: FiraSpacing.xs + 2),
                  ],
                  Text(
                    '$sign${accumulatedSeconds}s',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (isForward) ...[
                    const SizedBox(width: FiraSpacing.xs + 2),
                    Icon(Icons.fast_forward_rounded, color: accent, size: 22),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 播放器手势交互层：
/// - 鼠标滚轮调音 & macOS 双指横向触控板快进/快退
/// - 桌面双击全屏
/// - 触控左右三分区连续累加双击快退/快进（+10s -> +20s -> +30s）+ 触觉反馈
/// - 长按 2× 倍速（起/止中度震动反馈）
/// - 双指捏合缩放（回弹 100% 轻触反馈）
/// - 左右滑进度、左侧上下滑亮度、右侧上下滑音量
class VideoPlayerGestureLayer extends StatefulWidget {
  const VideoPlayerGestureLayer({
    super.key,
    this.locked = false,
    this.gesturesDisabled = false,
    required this.volume,
    required this.brightness,
    this.volumeVN,
    this.brightnessVN,
    required this.speed,
    this.zoomScale = 1.0,
    this.zoomScaleVN,
    this.doubleTapSeekSec = 10,
    this.holdBoostSpeed = 2.0,
    this.swipeVolumeMax = 150.0,
    this.mouseWheelAction = FiraMouseWheelAction.volume,
    this.invertMouseWheel = false,
    this.ctrlWheelZoom = true,
    this.mouseMiddleClickAction = FiraMouseMiddleClickAction.playPause,
    this.mouseWheelSeekStepSec = 5,
    this.mouseWheelZoomStep = 0.1,
    this.mouseWheelSpeedStep = 0.1,
    this.cumulativeSeekWindow = const Duration(milliseconds: 700),
    required this.positionVN,
    required this.durationVN,
    required this.onHover,
    required this.onTapToggleOsd,
    required this.onRevealLockHint,
    required this.onSeekRelative,
    required this.onSeekCommit,
    required this.onDoubleTapPlayPause,
    this.onCumulativeDoubleTapSeek,
    this.onMouseWheelVolumeDelta,
    this.onMouseWheelZoomDelta,
    this.onMouseWheelSpeedDelta,
    this.onMouseMiddleClickAction,
    this.onToggleMute,
    this.onTakeScreenshot,
    this.onSpeedChanged,
    this.isControlPressedOverride,
    this.onDoubleClickToggleFullscreen,
    this.onVolumeDragStart,
    this.onZoomChanged,
    this.onZoomEnd,
    this.onPanDelta,
    required this.onBrightnessChanged,
    required this.onVolumeChanged,
    required this.onDragStateChanged,
    required this.onSpeedBoostChanged,
    required this.child,
  });

  final bool locked;
  final bool gesturesDisabled;
  final double volume;
  final double brightness;
  final ValueNotifier<double>? volumeVN;
  final ValueNotifier<double>? brightnessVN;
  final double speed;
  final double zoomScale;
  final ValueListenable<double>? zoomScaleVN;
  final int doubleTapSeekSec;
  final double holdBoostSpeed;
  final double swipeVolumeMax;
  final FiraMouseWheelAction mouseWheelAction;
  final bool invertMouseWheel;
  final bool ctrlWheelZoom;
  final FiraMouseMiddleClickAction mouseMiddleClickAction;
  final int mouseWheelSeekStepSec;
  final double mouseWheelZoomStep;
  final double mouseWheelSpeedStep;
  final Duration cumulativeSeekWindow;
  final ValueNotifier<Duration> positionVN;
  final ValueNotifier<Duration> durationVN;
  final VoidCallback onHover;
  final VoidCallback onTapToggleOsd;
  final VoidCallback onRevealLockHint;
  final ValueChanged<Duration> onSeekRelative;
  final ValueChanged<Duration> onSeekCommit;
  final VoidCallback onDoubleTapPlayPause;
  final void Function(Duration step, int totalSignedSeconds)?
      onCumulativeDoubleTapSeek;
  final ValueChanged<double>? onMouseWheelVolumeDelta;
  final ValueChanged<double>? onMouseWheelZoomDelta;
  final ValueChanged<double>? onMouseWheelSpeedDelta;
  final ValueChanged<FiraMouseMiddleClickAction>? onMouseMiddleClickAction;
  final VoidCallback? onToggleMute;
  final VoidCallback? onTakeScreenshot;
  final ValueChanged<double>? onSpeedChanged;
  final bool Function()? isControlPressedOverride;
  final VoidCallback? onDoubleClickToggleFullscreen;
  final VoidCallback? onVolumeDragStart;
  final ValueChanged<double>? onZoomChanged;
  final ValueChanged<double>? onZoomEnd;
  final void Function(Offset delta, Size viewportSize)? onPanDelta;
  final ValueChanged<double> onBrightnessChanged;
  final ValueChanged<double> onVolumeChanged;
  final void Function(
    FiraDragGestureMode mode,
    Duration seekOrigin,
    Duration? scrubPreview,
  ) onDragStateChanged;
  final void Function(bool active, double rate) onSpeedBoostChanged;
  final Widget child;

  @override
  State<VideoPlayerGestureLayer> createState() =>
      _VideoPlayerGestureLayerState();
}

class _VideoPlayerGestureLayerState extends State<VideoPlayerGestureLayer> {
  late CumulativeSeekAccumulator _cumulativeSeek;
  Offset? _lastTapDownPos;
  PointerDeviceKind? _lastTapKind;
  FiraDragGestureMode _dragMode = FiraDragGestureMode.none;
  Offset _scaleStartFocal = Offset.zero;
  Duration _seekOrigin = Duration.zero;
  Duration? _scrubPreviewPos;
  double _dragBrightness = 1.0;
  double _dragVolume = 100.0;
  double _pinchStartZoom = 1.0;
  double _currentZoom = 1.0;
  bool _crossedOneZoom = false;
  bool _boostActive = false;
  double _speedBeforeBoost = 1.0;
  Timer? _trackpadCommitTimer;
  bool _trackpadScrubActive = false;
  bool _panZoomHorizontalScrub = false;

  @override
  void initState() {
    super.initState();
    _cumulativeSeek = CumulativeSeekAccumulator(
      windowDuration: widget.cumulativeSeekWindow,
      onExpired: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void didUpdateWidget(covariant VideoPlayerGestureLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cumulativeSeekWindow != widget.cumulativeSeekWindow) {
      _cumulativeSeek.dispose();
      _cumulativeSeek = CumulativeSeekAccumulator(
        windowDuration: widget.cumulativeSeekWindow,
        onExpired: () {
          if (mounted) setState(() {});
        },
      );
    }
    if ((widget.locked && !oldWidget.locked) ||
        (widget.gesturesDisabled && !oldWidget.gesturesDisabled)) {
      _cancelActiveGesturesOnDisable();
    }
  }

  void _cancelActiveGesturesOnDisable() {
    _trackpadCommitTimer?.cancel();
    _trackpadCommitTimer = null;
    _trackpadScrubActive = false;
    _panZoomHorizontalScrub = false;
    if (_cumulativeSeek.isActive) {
      _cumulativeSeek.reset();
    }
    final hadBoost = _boostActive;
    final restoreSpeed = _speedBeforeBoost;
    final hadDrag =
        _dragMode != FiraDragGestureMode.none || _scrubPreviewPos != null;
    final origin = _seekOrigin;
    _boostActive = false;
    _dragMode = FiraDragGestureMode.none;
    _scrubPreviewPos = null;
    if (hadBoost || hadDrag) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (hadBoost) {
          widget.onSpeedBoostChanged(false, restoreSpeed);
        }
        if (hadDrag) {
          widget.onDragStateChanged(FiraDragGestureMode.none, origin, null);
        }
      });
    }
  }

  @override
  void dispose() {
    _trackpadCommitTimer?.cancel();
    _cumulativeSeek.dispose();
    super.dispose();
  }

  double get _effectiveZoomScale => widget.zoomScaleVN?.value ?? widget.zoomScale;

  void _resetDrag() {
    if (_dragMode == FiraDragGestureMode.none && _scrubPreviewPos == null) {
      return;
    }
    _dragMode = FiraDragGestureMode.none;
    _scrubPreviewPos = null;
    widget.onDragStateChanged(_dragMode, _seekOrigin, null);
  }

  void _endSpeedBoost() {
    if (!_boostActive) return;
    _boostActive = false;
    unawaited(HapticFeedback.mediumImpact());
    widget.onSpeedBoostChanged(false, _speedBeforeBoost);
  }

  int _resolveZoneDirection(double dx, double width) {
    if (dx < width * 0.30) return -1;
    if (dx > width * 0.70) return 1;
    return 0;
  }

  void _triggerCumulativeSeek(int dir) {
    final stepSec = widget.doubleTapSeekSec.clamp(1, 120);
    final totalSigned = _cumulativeSeek.registerTap(
      dir: dir,
      stepSeconds: stepSec,
    );
    unawaited(HapticFeedback.selectionClick());
    setState(() {});
    final step = Duration(seconds: stepSec * (dir < 0 ? -1 : 1));
    if (widget.onCumulativeDoubleTapSeek != null) {
      widget.onCumulativeDoubleTapSeek!(step, totalSigned);
    } else {
      widget.onSeekRelative(step);
    }
  }

  void _applyHorizontalTrackpadDelta(double deltaDx, {required bool debounceCommit}) {
    if (!_trackpadScrubActive && !_panZoomHorizontalScrub) {
      _seekOrigin = widget.positionVN.value;
      _scrubPreviewPos = _seekOrigin;
      _dragMode = FiraDragGestureMode.seek;
    }
    _scrubPreviewPos = computeTrackpadHorizontalScrubPosition(
      currentPosition: _scrubPreviewPos ?? _seekOrigin,
      duration: widget.durationVN.value,
      deltaDx: deltaDx,
    );
    widget.onDragStateChanged(
      FiraDragGestureMode.seek,
      _seekOrigin,
      _scrubPreviewPos,
    );
    if (debounceCommit) {
      _trackpadScrubActive = true;
      _trackpadCommitTimer?.cancel();
      _trackpadCommitTimer = Timer(const Duration(milliseconds: 220), () {
        if (!mounted || !_trackpadScrubActive) return;
        _trackpadScrubActive = false;
        final target = _scrubPreviewPos;
        if (target != null) {
          widget.onSeekCommit(target);
        }
        _resetDrag();
      });
    }
  }

  bool _isControlPressed() {
    final override = widget.isControlPressedOverride;
    if (override != null) return override();
    return HardwareKeyboard.instance.isControlPressed;
  }

  void _handleVerticalMouseWheel(double dy) {
    final dir = computeMouseWheelStepDirection(
      scrollDeltaDy: dy,
      invertMouseWheel: widget.invertMouseWheel,
    );
    if (dir == 0) return;

    final effectiveAction = resolveEffectiveMouseWheelAction(
      configured: widget.mouseWheelAction,
      ctrlWheelZoom: widget.ctrlWheelZoom,
      isControlPressed: _isControlPressed(),
    );

    switch (effectiveAction) {
      case FiraMouseWheelAction.volume:
        final delta = dir * 5.0;
        if (widget.onMouseWheelVolumeDelta != null) {
          widget.onMouseWheelVolumeDelta!(delta);
        } else {
          final maxVol = widget.swipeVolumeMax.clamp(100.0, 200.0);
          final current = widget.volumeVN?.value ?? widget.volume;
          widget.onVolumeChanged((current + delta).clamp(0.0, maxVol));
        }
      case FiraMouseWheelAction.seek:
        final stepSec = widget.mouseWheelSeekStepSec.clamp(1, 120);
        widget.onSeekRelative(Duration(seconds: dir * stepSec));
      case FiraMouseWheelAction.zoom:
        final delta = dir * widget.mouseWheelZoomStep;
        if (widget.onMouseWheelZoomDelta != null) {
          widget.onMouseWheelZoomDelta!(delta);
        } else if (widget.onZoomChanged != null) {
          final nextZoom = (_effectiveZoomScale + delta).clamp(0.5, 3.0);
          widget.onZoomChanged!(nextZoom);
          widget.onZoomEnd?.call(nextZoom);
        }
      case FiraMouseWheelAction.speed:
        final delta = dir * widget.mouseWheelSpeedStep;
        if (widget.onMouseWheelSpeedDelta != null) {
          widget.onMouseWheelSpeedDelta!(delta);
        } else if (widget.onSpeedChanged != null) {
          final nextSpeed = (((widget.speed + delta) * 100).round() / 100.0)
              .clamp(0.25, 4.0);
          widget.onSpeedChanged!(nextSpeed);
        }
    }
  }

  void _handleMouseMiddleClick() {
    final action = widget.mouseMiddleClickAction;
    if (action == FiraMouseMiddleClickAction.none) return;
    if (widget.onMouseMiddleClickAction != null) {
      widget.onMouseMiddleClickAction!(action);
      return;
    }
    switch (action) {
      case FiraMouseMiddleClickAction.playPause:
        widget.onDoubleTapPlayPause();
      case FiraMouseMiddleClickAction.fullscreen:
        widget.onDoubleClickToggleFullscreen?.call();
      case FiraMouseMiddleClickAction.mute:
        widget.onToggleMute?.call();
      case FiraMouseMiddleClickAction.screenshot:
        widget.onTakeScreenshot?.call();
      case FiraMouseMiddleClickAction.none:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.gesturesDisabled) {
      return widget.child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (event.kind == PointerDeviceKind.mouse &&
            (event.buttons & kMiddleMouseButton) != 0) {
          if (widget.locked) {
            widget.onRevealLockHint();
          } else {
            _handleMouseMiddleClick();
          }
        }
      },
      onPointerSignal: (signal) {
        if (signal is PointerScrollEvent && !widget.locked) {
          final dx = signal.scrollDelta.dx;
          final dy = signal.scrollDelta.dy;
          if (dx.abs() > dy.abs() && dx != 0) {
            // macOS 2-finger horizontal trackpad scrub.
            _applyHorizontalTrackpadDelta(dx, debounceCommit: true);
          } else if (dy != 0) {
            _handleVerticalMouseWheel(dy);
          }
        }
      },
      onPointerPanZoomStart: (_) {
        _panZoomHorizontalScrub = false;
      },
      onPointerPanZoomUpdate: (PointerPanZoomUpdateEvent event) {
        if (widget.locked) return;
        final dx = event.panDelta.dx;
        final dy = event.panDelta.dy;
        final isPinch = (event.scale - 1.0).abs() > 0.08;
        if (!isPinch && dx.abs() > dy.abs() && dx.abs() > 0.5) {
          _applyHorizontalTrackpadDelta(dx, debounceCommit: false);
          _panZoomHorizontalScrub = true;
        }
      },
      onPointerPanZoomEnd: (_) {
        if (_panZoomHorizontalScrub) {
          _panZoomHorizontalScrub = false;
          final target = _scrubPreviewPos;
          if (target != null) {
            widget.onSeekCommit(target);
          }
          _resetDrag();
        }
      },
      child: MouseRegion(
        onHover: (_) => widget.onHover(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) {
                _lastTapDownPos = d.localPosition;
                _lastTapKind = d.kind;
              },
              onDoubleTapDown: (d) {
                _lastTapDownPos = d.localPosition;
                _lastTapKind = d.kind;
              },
              onTap: () {
                if (widget.locked) {
                  widget.onRevealLockHint();
                  return;
                }
                if (_cumulativeSeek.isActive) {
                  final w = MediaQuery.sizeOf(context).width;
                  final dx = _lastTapDownPos?.dx ?? (w / 2);
                  final dir = _resolveZoneDirection(dx, w);
                  if (dir != 0 && _cumulativeSeek.canAccumulateSingleTap(dir)) {
                    _triggerCumulativeSeek(dir);
                    return;
                  }
                  _cumulativeSeek.reset();
                  setState(() {});
                }
                widget.onTapToggleOsd();
              },
              onDoubleTap: () {
                if (widget.locked) {
                  widget.onRevealLockHint();
                  return;
                }
                if (_lastTapKind == PointerDeviceKind.mouse &&
                    widget.onDoubleClickToggleFullscreen != null) {
                  widget.onDoubleClickToggleFullscreen!();
                  return;
                }
                final w = MediaQuery.sizeOf(context).width;
                final dx = _lastTapDownPos?.dx ?? (w / 2);
                final dir = _resolveZoneDirection(dx, w);
                if (dir != 0) {
                  _triggerCumulativeSeek(dir);
                } else {
                  if (_cumulativeSeek.isActive) {
                    _cumulativeSeek.reset();
                    setState(() {});
                  }
                  widget.onDoubleTapPlayPause();
                }
              },
              onLongPressStart: (_) {
                if (widget.locked) {
                  widget.onRevealLockHint();
                  return;
                }
                _speedBeforeBoost = widget.speed;
                _boostActive = true;
                unawaited(HapticFeedback.mediumImpact());
                final targetBoost = widget.holdBoostSpeed.clamp(1.25, 4.0);
                final effectiveBoost = widget.speed >= targetBoost
                    ? (widget.speed + 1.0).clamp(targetBoost, 4.0)
                    : targetBoost;
                widget.onSpeedBoostChanged(true, effectiveBoost);
              },
              onLongPressEnd: (_) => _endSpeedBoost(),
              onLongPressCancel: _endSpeedBoost,
              onScaleStart: (d) {
                if (widget.locked) {
                  widget.onRevealLockHint();
                  return;
                }
                _scaleStartFocal = d.localFocalPoint;
                _dragBrightness = widget.brightnessVN?.value ?? widget.brightness;
                final maxVol = widget.swipeVolumeMax.clamp(100.0, 200.0);
                _dragVolume = (widget.volumeVN?.value ?? widget.volume)
                    .clamp(0.0, maxVol);
                _pinchStartZoom = _effectiveZoomScale;
                _currentZoom = _effectiveZoomScale;
                _crossedOneZoom = false;
                if (d.pointerCount >= 2 && widget.onZoomChanged != null) {
                  _dragMode = FiraDragGestureMode.zoom;
                  _scrubPreviewPos = null;
                  widget.onDragStateChanged(_dragMode, _seekOrigin, null);
                } else {
                  _dragMode = FiraDragGestureMode.none;
                }
              },
              onScaleUpdate: (d) {
                if (widget.locked) return;
                if (d.pointerCount >= 2 && widget.onZoomChanged != null) {
                  if (_dragMode != FiraDragGestureMode.zoom) {
                    _dragMode = FiraDragGestureMode.zoom;
                    _scrubPreviewPos = null;
                    _pinchStartZoom = _effectiveZoomScale;
                  }
                  final prevZoom = _currentZoom;
                  _currentZoom = (_pinchStartZoom * d.scale).clamp(0.5, 3.0);
                  if (!_crossedOneZoom &&
                      ((prevZoom < 1.0 && _currentZoom >= 1.0) ||
                          (prevZoom > 1.0 && _currentZoom <= 1.0))) {
                    _crossedOneZoom = true;
                    unawaited(HapticFeedback.lightImpact());
                  }
                  widget.onZoomChanged!(_currentZoom);
                  widget.onDragStateChanged(_dragMode, _seekOrigin, null);
                  return;
                }
                if (_dragMode == FiraDragGestureMode.zoom) return;

                if (widget.onPanDelta != null &&
                    _effectiveZoomScale > 1.01 &&
                    d.pointerCount == 1) {
                  widget.onPanDelta!(
                    d.focalPointDelta,
                    MediaQuery.sizeOf(context),
                  );
                  return;
                }

                if (_dragMode == FiraDragGestureMode.none) {
                  final total = d.localFocalPoint - _scaleStartFocal;
                  if (total.distance < 3.0) return;
                  if (total.dx.abs() > total.dy.abs()) {
                    _dragMode = FiraDragGestureMode.seek;
                    _seekOrigin = widget.positionVN.value;
                    _scrubPreviewPos = _seekOrigin;
                  } else {
                    _dragMode = _scaleStartFocal.dx <
                            MediaQuery.sizeOf(context).width / 2
                        ? FiraDragGestureMode.brightness
                        : FiraDragGestureMode.volume;
                    if (_dragMode == FiraDragGestureMode.volume) {
                      widget.onVolumeDragStart?.call();
                      final maxVol = widget.swipeVolumeMax.clamp(100.0, 200.0);
                      _dragVolume = (widget.volumeVN?.value ?? widget.volume)
                          .clamp(0.0, maxVol);
                    }
                  }
                  widget.onDragStateChanged(
                    _dragMode,
                    _seekOrigin,
                    _scrubPreviewPos,
                  );
                }

                final delta = d.focalPointDelta;
                if (_dragMode == FiraDragGestureMode.brightness) {
                  final h = MediaQuery.sizeOf(context).height.clamp(240.0, 2000.0);
                  final step = -delta.dy / (h * 0.65);
                  _dragBrightness = (_dragBrightness + step).clamp(0.05, 1.0);
                  widget.onBrightnessChanged(_dragBrightness);
                } else if (_dragMode == FiraDragGestureMode.volume) {
                  final h = MediaQuery.sizeOf(context).height.clamp(240.0, 2000.0);
                  final maxVol = widget.swipeVolumeMax.clamp(100.0, 200.0);
                  final step = -delta.dy / (h * 0.65);
                  _dragVolume =
                      (_dragVolume + step * maxVol).clamp(0.0, maxVol);
                  widget.onVolumeChanged(_dragVolume);
                } else if (_dragMode == FiraDragGestureMode.seek) {
                  final w = MediaQuery.sizeOf(context).width.clamp(300.0, 2000.0);
                  final deltaMs = (delta.dx / w * 120000).round();
                  final dur = widget.durationVN.value;
                  final maxPos =
                      dur > Duration.zero ? dur : const Duration(hours: 24);
                  final raw =
                      (_scrubPreviewPos ?? _seekOrigin) +
                      Duration(milliseconds: deltaMs);
                  _scrubPreviewPos = raw.isNegative
                      ? Duration.zero
                      : (raw > maxPos ? maxPos : raw);
                  widget.onDragStateChanged(
                    _dragMode,
                    _seekOrigin,
                    _scrubPreviewPos,
                  );
                }
              },
              onScaleEnd: (_) {
                if (_dragMode == FiraDragGestureMode.seek &&
                    _scrubPreviewPos != null) {
                  widget.onSeekCommit(_scrubPreviewPos!);
                } else if (_dragMode == FiraDragGestureMode.zoom) {
                  widget.onZoomEnd?.call(_currentZoom);
                }
                _resetDrag();
              },
              child: widget.child,
            ),
            if (_cumulativeSeek.isActive && !widget.locked)
              CumulativeSeekSidePill(
                direction: _cumulativeSeek.direction,
                accumulatedSeconds: _cumulativeSeek.accumulatedSeconds,
                tapCount: _cumulativeSeek.tapCount,
              ),
          ],
        ),
      ),
    );
  }
}
