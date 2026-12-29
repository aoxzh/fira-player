// 播放器 OSD 动效容器、触觉微交互按钮与底部留白计算（从 video_player_osd_controls.dart 拆分以严守 <=1000 行架构守卫）。
// 隐藏态在淡出结束后自动 Offstage，彻底释放隐藏 OSD 期间的 BackdropFilter 模糊开销。

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';

/// 播放器顶部/底部控制栏的平滑淡入淡出与滑动进出场容器。
///
/// 当 [visible] 变为 `false` 且淡出完成后，将子树置为 `Offstage`，避免隐藏态持续触发
/// `FiraGlassSurface` / `BackdropFilter` 合成开销，同时保持动画节点完整可复现。
class OsdAnimatedChrome extends StatefulWidget {
  const OsdAnimatedChrome({
    super.key,
    required this.visible,
    required this.hiddenOffset,
    required this.child,
  });

  final bool visible;
  final Offset hiddenOffset;
  final Widget child;

  @override
  State<OsdAnimatedChrome> createState() => _OsdAnimatedChromeState();
}

class _OsdAnimatedChromeState extends State<OsdAnimatedChrome> {
  late bool _fullyHidden;

  @override
  void initState() {
    super.initState();
    _fullyHidden = !widget.visible;
  }

  @override
  void didUpdateWidget(covariant OsdAnimatedChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && _fullyHidden) {
      _fullyHidden = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (!widget.visible && disableAnimations && !_fullyHidden) {
      _fullyHidden = true;
    }
    final slideDuration = disableAnimations
        ? Duration.zero
        : (widget.visible ? FiraDurations.normal : FiraDurations.fast);
    final fadeDuration = disableAnimations
        ? Duration.zero
        : (widget.visible ? FiraDurations.fast : FiraDurations.micro);
    return ExcludeFocus(
      excluding: !widget.visible,
      child: IgnorePointer(
        ignoring: !widget.visible,
        child: AnimatedSlide(
          offset: widget.visible ? Offset.zero : widget.hiddenOffset,
          duration: slideDuration,
          curve: FiraSprings.fastSpatialCurve,
          child: AnimatedOpacity(
            opacity: widget.visible ? 1.0 : 0.0,
            duration: fadeDuration,
            curve: FiraSprings.fastEffectsCurve,
            onEnd: () {
              if (!widget.visible && !_fullyHidden && mounted) {
                setState(() => _fullyHidden = true);
              }
            },
            child: Offstage(
              offstage: _fullyHidden && !widget.visible,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// 播放器传输按钮（播放/暂停、快进/快退、切集等）的按压微缩与桌面悬停轻浮反馈。
class OsdTactileButton extends StatefulWidget {
  const OsdTactileButton({
    super.key,
    required this.child,
    this.pressedScale = 0.90,
    this.hoverScale = 1.06,
  });

  final Widget child;
  final double pressedScale;
  final double hoverScale;

  @override
  State<OsdTactileButton> createState() => _OsdTactileButtonState();
}

class _OsdTactileButtonState extends State<OsdTactileButton> {
  bool _hovered = false;
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final targetScale = disableAnimations
        ? 1.0
        : (_pressed
              ? widget.pressedScale
              : ((!isMobile && _hovered) ? widget.hoverScale : 1.0));

    final interactive = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: targetScale,
        duration: disableAnimations ? Duration.zero : FiraDurations.fast,
        curve: FiraSprings.fastSpatialCurve,
        child: widget.child,
      ),
    );

    if (isMobile) return interactive;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: interactive,
    );
  }
}

/// 播放器中央/顶部手势 HUD 胶囊（进度/音量/亮度/2× 倍速）的有限缩放淡入淡出包装器。
class OsdAnimatedGestureHud extends StatelessWidget {
  const OsdAnimatedGestureHud({
    super.key,
    required this.child,
  });

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnimations ? Duration.zero : FiraDurations.fast;
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: FiraSprings.fastSpatialCurve,
      switchOutCurve: FiraSprings.fastEffectsCurve,
      transitionBuilder: (inner, animation) {
        if (disableAnimations) return inner;
        final scaleAnim = Tween<double>(begin: 0.92, end: 1.0).animate(
          CurvedAnimation(
            parent: animation,
            curve: FiraSprings.fastSpatialCurve,
          ),
        );
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: scaleAnim, child: inner),
        );
      },
      child: child ?? const SizedBox.shrink(key: ValueKey('hud_empty')),
    );
  }
}

/// 计算片头跳过 / Up Next 浮层距底部的安全留白高度，确保永不遮挡底部悬浮控制胶囊或进度条缩略图气泡。
double computeOverlayBottomClearance({
  required bool osdVisible,
  required bool compact,
  double bottomSafePadding = 0.0,
  bool isScrubbing = false,
}) {
  if (!osdVisible) {
    return bottomSafePadding + (compact ? 24.0 : 32.0);
  }
  final baseCapsuleHeight = compact ? 156.0 : 172.0;
  final scrubExtra = isScrubbing ? 28.0 : 0.0;
  return bottomSafePadding + baseCapsuleHeight + scrubExtra;
}
