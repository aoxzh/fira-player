// 手机遥控器核心交互组件：Apple TV / Infuse 风格双模式触控板、方向盘与快捷影院控制网格。

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';

/// 遥控主控区交互模式：手势触控板 vs 物理感方向盘（D-Pad）。
enum RemotePadMode {
  touchpad,
  dpad,
}

/// 可循环切换的播放倍速档位（与影院常用倍速一致）。
const List<double> kRemoteSpeedCycle = <double>[1.0, 1.25, 1.5, 2.0, 0.75];

/// 计算下一个倍速档位。
double nextRemotePlaybackSpeed(double current) {
  final idx = kRemoteSpeedCycle.indexWhere((s) => (s - current).abs() < 0.01);
  if (idx < 0) return kRemoteSpeedCycle.first;
  return kRemoteSpeedCycle[(idx + 1) % kRemoteSpeedCycle.length];
}

/// 格式化倍速文本（如 `1.0x`、`1.25x`、`0.75x`）。
String formatRemoteSpeed(double speed) {
  if ((speed - speed.roundToDouble()).abs() < 0.01) {
    return '${speed.toStringAsFixed(1)}x';
  }
  final s = speed.toStringAsFixed(2);
  return '${s.endsWith('0') ? s.substring(0, s.length - 1) : s}x';
}

/// Apple TV / Infuse 风格暗黑玻璃触控板：
/// - 单击：播放 / 暂停
/// - 双击：全屏切换
/// - 左滑 / 右滑：快退 -10s / 快进 +10s（带方向波纹反馈）
/// - 上滑 / 下滑：音量 +10% / -10%
class RemoteTouchpadSurface extends StatefulWidget {
  const RemoteTouchpadSurface({
    super.key,
    required this.isPlaying,
    required this.enabled,
    required this.onTogglePlay,
    required this.onDoubleTapAction,
    required this.onSeekRelativeMs,
    required this.onVolumeDelta,
  });

  final bool isPlaying;
  final bool enabled;
  final VoidCallback onTogglePlay;
  final VoidCallback onDoubleTapAction;
  final ValueChanged<int> onSeekRelativeMs;
  final ValueChanged<double> onVolumeDelta;

  @override
  State<RemoteTouchpadSurface> createState() => _RemoteTouchpadSurfaceState();
}

class _RemoteTouchpadSurfaceState extends State<RemoteTouchpadSurface> {
  Offset _dragDelta = Offset.zero;
  String? _rippleLabel;
  IconData? _rippleIcon;
  Alignment _rippleAlignment = Alignment.center;
  Timer? _rippleTimer;
  bool _pressing = false;

  @override
  void dispose() {
    _rippleTimer?.cancel();
    super.dispose();
  }

  void _showRipple(
    String label,
    IconData icon, {
    Alignment alignment = Alignment.center,
  }) {
    _rippleTimer?.cancel();
    setState(() {
      _rippleLabel = label;
      _rippleIcon = icon;
      _rippleAlignment = alignment;
    });
    _rippleTimer = Timer(const Duration(milliseconds: 680), () {
      if (mounted) {
        setState(() {
          _rippleLabel = null;
          _rippleIcon = null;
        });
      }
    });
  }

  void _handleTap() {
    if (!widget.enabled) return;
    final l10n = AppLocalizations.of(context);
    unawaited(HapticFeedback.selectionClick());
    _showRipple(
      widget.isPlaying ? l10n.connectPause : l10n.connectPlay,
      widget.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
    );
    widget.onTogglePlay();
  }

  void _handleDoubleTap() {
    if (!widget.enabled) return;
    final l10n = AppLocalizations.of(context);
    unawaited(HapticFeedback.lightImpact());
    _showRipple(l10n.connectRemoteFullscreen, Icons.fullscreen_rounded);
    widget.onDoubleTapAction();
  }

  void _handlePanStart(DragStartDetails details) {
    if (!widget.enabled) return;
    _dragDelta = Offset.zero;
    setState(() => _pressing = true);
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (!widget.enabled) return;
    _dragDelta += details.delta;
  }

  void _handlePanEnd(DragEndDetails details) {
    if (mounted && _pressing) setState(() => _pressing = false);
    if (!widget.enabled) return;
    final velocity = details.velocity.pixelsPerSecond;
    final dx = _dragDelta.dx;
    final dy = _dragDelta.dy;
    _dragDelta = Offset.zero;

    const minDistance = 24.0;
    const minVelocity = 140.0;

    final horizontal = dx.abs() >= dy.abs();
    if (horizontal) {
      if (dx.abs() < minDistance && velocity.dx.abs() < minVelocity) return;
      final right = dx != 0 ? dx > 0 : velocity.dx > 0;
      unawaited(HapticFeedback.lightImpact());
      if (right) {
        _showRipple(
          '+10s',
          Icons.forward_10_rounded,
          alignment: Alignment.centerRight,
        );
        widget.onSeekRelativeMs(10000);
      } else {
        _showRipple(
          '-10s',
          Icons.replay_10_rounded,
          alignment: Alignment.centerLeft,
        );
        widget.onSeekRelativeMs(-10000);
      }
    } else {
      if (dy.abs() < minDistance && velocity.dy.abs() < minVelocity) return;
      final l10n = AppLocalizations.of(context);
      final up = dy != 0 ? dy < 0 : velocity.dy < 0;
      unawaited(HapticFeedback.selectionClick());
      if (up) {
        _showRipple(
          l10n.connectRemoteVolUpShort,
          Icons.volume_up_rounded,
          alignment: Alignment.topCenter,
        );
        widget.onVolumeDelta(0.1);
      } else {
        _showRipple(
          l10n.connectRemoteVolDownShort,
          Icons.volume_down_rounded,
          alignment: Alignment.bottomCenter,
        );
        widget.onVolumeDelta(-0.1);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final surfaceBase = isDark
        ? FiraPalette.darkSurfaceElevated
        : colors.surfaceVariant;

    return GestureDetector(
      key: const Key('remote_touchpad_surface'),
      behavior: HitTestBehavior.opaque,
      onTap: _handleTap,
      onDoubleTap: _handleDoubleTap,
      onPanStart: _handlePanStart,
      onPanUpdate: _handlePanUpdate,
      onPanEnd: _handlePanEnd,
      child: AnimatedContainer(
        duration: FiraDurations.fast,
        curve: FiraCurves.standard,
        height: 216,
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(FiraRadius.panel),
          gradient: RadialGradient(
            center: const Alignment(0, -0.15),
            radius: 1.05,
            colors: [
              _pressing
                  ? colors.accent.withValues(alpha: 0.16)
                  : colors.cinemaCyan.withValues(alpha: 0.08),
              surfaceBase,
            ],
          ),
          border: Border.all(
            color: _pressing
                ? colors.accent.withValues(alpha: 0.55)
                : colors.hairlineBorder,
            width: _pressing ? 1.4 : 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.10),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Stack(
          children: [
            // 四个方向微弱指引箭头，增强触控板视觉层次
            Positioned(
              top: 12,
              left: 0,
              right: 0,
              child: Center(
                child: Icon(
                  Icons.keyboard_arrow_up_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant.withValues(alpha: 0.42),
                ),
              ),
            ),
            Positioned(
              bottom: 30,
              left: 0,
              right: 0,
              child: Center(
                child: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant.withValues(alpha: 0.42),
                ),
              ),
            ),
            Positioned(
              left: 14,
              top: 0,
              bottom: 16,
              child: Center(
                child: Icon(
                  Icons.keyboard_arrow_left_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant.withValues(alpha: 0.42),
                ),
              ),
            ),
            Positioned(
              right: 14,
              top: 0,
              bottom: 16,
              child: Center(
                child: Icon(
                  Icons.keyboard_arrow_right_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant.withValues(alpha: 0.42),
                ),
              ),
            ),
            // 中央触控标识或瞬时方向反馈徽标
            AnimatedAlign(
              duration: FiraDurations.fast,
              curve: FiraCurves.expressive,
              alignment: _rippleLabel != null
                  ? _rippleAlignment
                  : Alignment.center,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: AnimatedSwitcher(
                  duration: FiraDurations.micro,
                  child: _rippleLabel != null
                      ? Container(
                          key: ValueKey(_rippleLabel),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: colors.accent.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(FiraRadius.pill),
                            border: Border.all(
                              color: colors.accent.withValues(alpha: 0.65),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _rippleIcon,
                                size: 20,
                                color: colors.accent,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _rippleLabel!,
                                key: const Key('remote_touchpad_ripple_label'),
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(
                                      color: colors.onSurface,
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ],
                          ),
                        )
                      : Column(
                          key: const ValueKey('idle_pad'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.touch_app_rounded,
                              size: 32,
                              color: colors.onSurfaceVariant.withValues(
                                alpha: 0.45,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              l10n.connectRemoteTouchpad,
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(
                                    color: colors.onSurfaceVariant.withValues(
                                      alpha: 0.65,
                                    ),
                                    letterSpacing: 0.8,
                                  ),
                            ),
                          ],
                        ),
                ),
              ),
            ),
            // 底部手势提示
            Positioned(
              left: 12,
              right: 12,
              bottom: 10,
              child: Text(
                l10n.connectRemoteTouchpadHint,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant.withValues(alpha: 0.65),
                  fontSize: 10.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Apple TV 风格圆形方向盘（D-Pad）+ 返回 / 菜单快捷键：
/// 适合浏览 PC / 平板 / TV 菜单、蓝光原盘菜单以及精准微调。
class RemoteDpadSurface extends StatelessWidget {
  const RemoteDpadSurface({
    super.key,
    required this.enabled,
    required this.isPlaying,
    required this.onDirection,
  });

  final bool enabled;
  final bool isPlaying;
  final ValueChanged<String> onDirection;

  void _trigger(String kind, {bool heavy = false}) {
    if (!enabled) return;
    unawaited(
      heavy ? HapticFeedback.lightImpact() : HapticFeedback.selectionClick(),
    );
    onDirection(kind);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ringColor = isDark
        ? FiraPalette.darkSurfaceElevated
        : colors.surfaceVariant;

    return Column(
      key: const Key('remote_dpad_surface'),
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final size = math.min(208.0, constraints.maxWidth).clamp(168.0, 208.0);
            final centerSize = size * 0.38;
            return SizedBox(
              width: size,
              height: size,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // 外圈环形方向盘底座
                  Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: ringColor,
                      border: Border.all(
                        color: colors.hairlineBorder,
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: isDark ? 0.42 : 0.12,
                          ),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                  ),
                  // 上
                  Positioned(
                    top: 6,
                    child: _DpadDirectionButton(
                      key: const Key('remote_dpad_up'),
                      tooltip: l10n.connectRemoteDpadUp,
                      icon: Icons.keyboard_arrow_up_rounded,
                      enabled: enabled,
                      onPressed: () => _trigger('dpad_up'),
                    ),
                  ),
                  // 下
                  Positioned(
                    bottom: 6,
                    child: _DpadDirectionButton(
                      key: const Key('remote_dpad_down'),
                      tooltip: l10n.connectRemoteDpadDown,
                      icon: Icons.keyboard_arrow_down_rounded,
                      enabled: enabled,
                      onPressed: () => _trigger('dpad_down'),
                    ),
                  ),
                  // 左
                  Positioned(
                    left: 6,
                    child: _DpadDirectionButton(
                      key: const Key('remote_dpad_left'),
                      tooltip: l10n.connectRemoteDpadLeft,
                      icon: Icons.keyboard_arrow_left_rounded,
                      enabled: enabled,
                      onPressed: () => _trigger('dpad_left'),
                    ),
                  ),
                  // 右
                  Positioned(
                    right: 6,
                    child: _DpadDirectionButton(
                      key: const Key('remote_dpad_right'),
                      tooltip: l10n.connectRemoteDpadRight,
                      icon: Icons.keyboard_arrow_right_rounded,
                      enabled: enabled,
                      onPressed: () => _trigger('dpad_right'),
                    ),
                  ),
                  // 中心 OK / 播放确认键
                  Material(
                    color: colors.accent,
                    shape: const CircleBorder(),
                    elevation: 4,
                    shadowColor: colors.accent.withValues(alpha: 0.45),
                    child: InkWell(
                      key: const Key('remote_dpad_select'),
                      customBorder: const CircleBorder(),
                      onTap: enabled
                          ? () => _trigger('dpad_select', heavy: true)
                          : null,
                      child: SizedBox(
                        width: centerSize,
                        height: centerSize,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              'OK',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    color: colors.onAccent,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.6,
                                  ),
                            ),
                            Icon(
                              isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 14,
                              color: colors.onAccent.withValues(alpha: 0.85),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: FiraSpacing.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _DpadSecondaryPill(
              key: const Key('remote_dpad_back'),
              icon: Icons.arrow_back_rounded,
              label: l10n.playerBack,
              enabled: enabled,
              onPressed: () => _trigger('back'),
            ),
            const SizedBox(width: FiraSpacing.md),
            _DpadSecondaryPill(
              key: const Key('remote_dpad_menu'),
              icon: Icons.menu_open_rounded,
              label: l10n.connectRemoteMenuInfo,
              enabled: enabled,
              onPressed: () => _trigger('menu'),
            ),
          ],
        ),
      ],
    );
  }
}

class _DpadDirectionButton extends StatelessWidget {
  const _DpadDirectionButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.enabled,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return IconButton(
      tooltip: tooltip,
      onPressed: enabled ? onPressed : null,
      iconSize: 30,
      constraints: const BoxConstraints.tightFor(width: 52, height: 52),
      style: IconButton.styleFrom(
        foregroundColor: colors.onSurface,
        hoverColor: colors.accent.withValues(alpha: 0.14),
        highlightColor: colors.accent.withValues(alpha: 0.22),
      ),
      icon: Icon(icon),
    );
  }
}

class _DpadSecondaryPill extends StatelessWidget {
  const _DpadSecondaryPill({
    super.key,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return OutlinedButton.icon(
      onPressed: enabled ? onPressed : null,
      style: OutlinedButton.styleFrom(
        foregroundColor: colors.onSurface,
        side: BorderSide(color: colors.hairlineBorder),
        backgroundColor: colors.surfaceElevated,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      ),
      icon: Icon(icon, size: 17),
      label: Text(label),
    );
  }
}

/// 影院快捷控制网格：倍速循环、音轨切换、字幕切换、全屏切换、快捷文本 / 时间跳转。
class RemoteQuickControlsGrid extends StatelessWidget {
  const RemoteQuickControlsGrid({
    super.key,
    required this.enabled,
    required this.speed,
    required this.onCycleSpeed,
    required this.onCycleAudio,
    required this.onCycleSubtitle,
    required this.onToggleFullscreen,
    required this.onOpenKeyboard,
  });

  final bool enabled;
  final double speed;
  final VoidCallback onCycleSpeed;
  final VoidCallback onCycleAudio;
  final VoidCallback onCycleSubtitle;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onOpenKeyboard;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Wrap(
      spacing: FiraSpacing.sm,
      runSpacing: FiraSpacing.sm,
      alignment: WrapAlignment.center,
      children: [
        _RemoteQuickActionTile(
          key: const Key('remote_action_speed'),
          icon: Icons.speed_rounded,
          label: formatRemoteSpeed(speed),
          subtitle: l10n.playerSpeed,
          highlight: (speed - 1.0).abs() > 0.01,
          enabled: enabled,
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            onCycleSpeed();
          },
        ),
        _RemoteQuickActionTile(
          key: const Key('remote_action_audio'),
          icon: Icons.audiotrack_rounded,
          label: l10n.playerAudio,
          subtitle: l10n.connectRemoteNextTrack,
          enabled: enabled,
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            onCycleAudio();
          },
        ),
        _RemoteQuickActionTile(
          key: const Key('remote_action_subtitle'),
          icon: Icons.subtitles_rounded,
          label: l10n.connectRemoteSubtitle,
          subtitle: l10n.connectRemoteCycle,
          enabled: enabled,
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            onCycleSubtitle();
          },
        ),
        _RemoteQuickActionTile(
          key: const Key('remote_action_fullscreen'),
          icon: Icons.fullscreen_rounded,
          label: l10n.connectRemoteFullscreen,
          subtitle: l10n.connectRemoteToggle,
          enabled: enabled,
          onTap: () {
            unawaited(HapticFeedback.lightImpact());
            onToggleFullscreen();
          },
        ),
        _RemoteQuickActionTile(
          key: const Key('remote_action_keyboard'),
          icon: Icons.keyboard_rounded,
          label: l10n.connectRemoteKeyboard,
          subtitle: l10n.connectRemoteJumpText,
          enabled: enabled,
          onTap: () {
            unawaited(HapticFeedback.selectionClick());
            onOpenKeyboard();
          },
        ),
      ],
    );
  }
}

class _RemoteQuickActionTile extends StatelessWidget {
  const _RemoteQuickActionTile({
    super.key,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.enabled,
    required this.onTap,
    this.highlight = false,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final bool enabled;
  final VoidCallback onTap;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tint = highlight ? colors.accent : colors.cinemaCyan;
    return Material(
      color: highlight
          ? colors.accent.withValues(alpha: 0.16)
          : colors.surfaceElevated,
      borderRadius: BorderRadius.circular(FiraRadius.md),
      child: InkWell(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        onTap: enabled ? onTap : null,
        child: Container(
          width: 96,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(FiraRadius.md),
            border: Border.all(
              color: highlight
                  ? colors.accent.withValues(alpha: 0.55)
                  : colors.hairlineBorder,
              width: 0.9,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: enabled ? tint : colors.onSurfaceVariant),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 10,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
