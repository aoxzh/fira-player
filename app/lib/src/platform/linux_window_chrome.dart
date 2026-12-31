// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Integrated Linux desktop frameless CSD window chrome with automatic fallback.
//
// Mirrors `should_use_integrated_chrome()` in `linux/runner/my_application.cc`:
// - Steps aside when `FIRA_NATIVE_TITLEBAR=1` or `FIRA_LINUX_CSD=0`.
// - Steps aside automatically on tiling window managers (Sway, Hyprland, i3,
//   bspwm, awesome, dwm, qtile, xmonad, niri, river, etc.).
// - Uses `dev.fira.player/window` MethodChannel and `FiraColors` tokens.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../shared/locale_text.dart';
import '../theme/theme.dart';
import '../widgets/fira_mascot.dart';

/// Height of the integrated Linux desktop titlebar in logical pixels.
const double kLinuxTitleBarHeight = 34;

/// Thickness of invisible perimeter resize strips when unmaximized.
const double _kResizeEdgeSize = 5;
const double _kResizeCornerSize = 10;

/// Known Linux tiling window managers where WM-managed tiling chrome stays on.
const Set<String> _kTilingWindowManagers = {
  'i3',
  'sway',
  'hyprland',
  'bspwm',
  'dwm',
  'awesome',
  'river',
  'qtile',
  'xmonad',
  'herbstluftwm',
  'leftwm',
  'niri',
  'ratpoison',
  'spectrwm',
};

/// Decides whether integrated Linux CSD chrome should be active.
///
/// Mirrors `should_use_integrated_chrome()` in `linux/runner/my_application.cc`.
bool shouldUseLinuxIntegratedChrome({
  TargetPlatform? platform,
  Map<String, String>? environment,
}) {
  if (kIsWeb) return false;
  final effectivePlatform = platform ?? defaultTargetPlatform;
  if (effectivePlatform != TargetPlatform.linux) return false;

  final env = environment ?? Platform.environment;

  bool isTruthy(String? value) {
    if (value == null) return false;
    final v = value.trim().toLowerCase();
    return v == '1' || v == 'true' || v == 'yes';
  }

  bool isFalsy(String? value) {
    if (value == null) return false;
    final v = value.trim().toLowerCase();
    return v == '0' || v == 'false' || v == 'no';
  }

  if (isTruthy(env['FIRA_NATIVE_TITLEBAR'])) return false;
  final csdOverride = env['FIRA_LINUX_CSD'];
  if (isFalsy(csdOverride)) return false;
  if (isTruthy(csdOverride)) return true;

  for (final key in const [
    'SWAYSOCK',
    'HYPRLAND_INSTANCE_SIGNATURE',
    'I3SOCK',
  ]) {
    final value = env[key];
    if (value != null && value.trim().isNotEmpty) return false;
  }

  for (final key in const [
    'XDG_CURRENT_DESKTOP',
    'XDG_SESSION_DESKTOP',
    'DESKTOP_SESSION',
  ]) {
    final raw = env[key];
    if (raw == null || raw.isEmpty) continue;
    for (final part in raw.split(':')) {
      final token = part.trim().toLowerCase();
      if (_kTilingWindowManagers.contains(token)) return false;
    }
  }

  return true;
}

/// Native window operations needed by [LinuxWindowChrome]. Swapped for a fake
/// in widget tests so no GTK window is touched.
abstract interface class LinuxWindowChromeGateway {
  bool get isAttached;
  bool get isFocused;
  bool get isMaximized;
  bool get isFullScreen;

  bool attach();
  VoidCallback? listen(VoidCallback onChanged);
  void startDragging();
  void startResizing(ResizeEdge edge);
  void toggleMaximize();
  void showSystemMenu(Offset globalPosition);
  void minimize();
  void maximize();
  void unmaximize();
  void close();
}

class _NativeLinuxWindowChromeGateway implements LinuxWindowChromeGateway {
  static const MethodChannel _windowChannel = MethodChannel(
    'dev.fira.player/window',
  );

  Window? _window;

  Window? _resolve() {
    if (_window != null) return _window;
    try {
      return _window = WindowManager.instance.getCurrent();
    } catch (_) {
      return null;
    }
  }

  @override
  bool get isAttached => _window != null;

  @override
  bool get isFocused {
    try {
      return _resolve()?.isFocused ?? true;
    } catch (_) {
      return true;
    }
  }

  @override
  bool get isMaximized {
    try {
      return _resolve()?.isMaximized ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  bool get isFullScreen {
    try {
      return _resolve()?.isFullScreen ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  bool attach() => _resolve() != null;

  @override
  VoidCallback? listen(VoidCallback onChanged) {
    final w = _resolve();
    if (w == null) return null;
    try {
      final id = w.addListener((event) {
        switch (event) {
          case WindowFocusedEvent():
          case WindowBlurredEvent():
          case WindowMaximizedEvent():
          case WindowRestoredEvent():
          case WindowEnteredFullScreenEvent():
          case WindowExitedFullScreenEvent():
            onChanged();
          default:
            break;
        }
      });
      return () {
        try {
          w.removeListener(id);
        } catch (_) {}
      };
    } catch (_) {
      return null;
    }
  }

  @override
  void startDragging() {
    try {
      _resolve()?.startDragging();
    } catch (_) {}
  }

  @override
  void startResizing(ResizeEdge edge) {
    try {
      _resolve()?.startResizing(edge);
    } catch (_) {}
  }

  @override
  void toggleMaximize() {
    try {
      final w = _resolve();
      if (w == null) return;
      if (!w.performTitleBarDoubleClick()) {
        if (w.isMaximized) {
          w.unmaximize();
        } else {
          w.maximize();
        }
      }
    } catch (_) {}
  }

  @override
  void showSystemMenu(Offset globalPosition) {
    try {
      _resolve()?.showSystemMenu(globalPosition.toNative());
    } catch (_) {}
  }

  @override
  void minimize() {
    try {
      final w = _resolve();
      if (w == null) return;
      if (w.isMinimized) {
        w.restore();
      } else {
        w.minimize();
      }
    } catch (_) {}
  }

  @override
  void maximize() {
    try {
      _resolve()?.maximize();
    } catch (_) {}
  }

  @override
  void unmaximize() {
    try {
      _resolve()?.unmaximize();
    } catch (_) {}
  }

  @override
  void close() {
    unawaited(
      _windowChannel.invokeMethod<void>('closeWindow').catchError((Object _) {
        try {
          _resolve()?.close();
        } catch (_) {}
      }),
    );
  }
}

/// Wraps desktop app content on stacking Linux environments with an integrated
/// frameless caption bar, 1 px outer window frame, and perimeter resize edges.
///
/// Acts as a zero-overhead passthrough on non-Linux platforms, tiling WMs,
/// `flutter test` runs (unless [enabledOverride] is set), or explicit opt-out.
class LinuxWindowChrome extends StatefulWidget {
  const LinuxWindowChrome({
    super.key,
    required this.child,
    this.gateway,
    this.enabledOverride,
  });

  final Widget child;

  @visibleForTesting
  final LinuxWindowChromeGateway? gateway;

  @visibleForTesting
  final bool? enabledOverride;

  static const Key titleBarKey = ValueKey('linux-titlebar');
  static const Key dragAreaKey = ValueKey('linux-titlebar.drag-area');
  static const Key minimizeKey = ValueKey('linux-titlebar.minimize');
  static const Key maximizeKey = ValueKey('linux-titlebar.maximize');
  static const Key closeKey = ValueKey('linux-titlebar.close');
  static const Key frameBorderKey = ValueKey('linux-window.frame-border');
  static const Key hoverTooltipKey = ValueKey('linux-titlebar.hover-tooltip');

  static Key resizeEdgeKey(ResizeEdge edge) =>
      ValueKey('linux-resize.${edge.name}');

  @override
  State<LinuxWindowChrome> createState() => _LinuxWindowChromeState();
}

class _LinuxWindowChromeState extends State<LinuxWindowChrome> {
  static const Duration _tooltipDelay = Duration(milliseconds: 500);

  late final LinuxWindowChromeGateway _gateway =
      widget.gateway ?? _NativeLinuxWindowChromeGateway();
  VoidCallback? _unlisten;
  bool _retriedPostFrame = false;

  bool _focused = true;
  bool _maximized = false;
  bool _fullScreen = false;

  Timer? _tooltipTimer;
  String? _visibleTooltip;
  double _visibleTooltipRightInset = FiraSpacing.xs;

  bool get _enabled =>
      widget.enabledOverride ??
      (!Platform.environment.containsKey('FLUTTER_TEST') &&
          shouldUseLinuxIntegratedChrome());

  @override
  void initState() {
    super.initState();
    if (_enabled) {
      _tryAttach();
    }
  }

  @override
  void dispose() {
    _tooltipTimer?.cancel();
    _tooltipTimer = null;
    _unlisten?.call();
    _unlisten = null;
    super.dispose();
  }

  void _onButtonHoverChanged(String? label, double rightInset) {
    _tooltipTimer?.cancel();
    _tooltipTimer = null;
    if (label == null || _fullScreen) {
      if (_visibleTooltip != null && mounted) {
        setState(() => _visibleTooltip = null);
      }
      return;
    }
    if (_visibleTooltip != null) {
      if (mounted) {
        setState(() {
          _visibleTooltip = label;
          _visibleTooltipRightInset = rightInset;
        });
      }
      return;
    }
    _tooltipTimer = Timer(_tooltipDelay, () {
      if (!mounted || _fullScreen) return;
      setState(() {
        _visibleTooltip = label;
        _visibleTooltipRightInset = rightInset;
      });
    });
  }

  void _tryAttach() {
    if (!mounted || _unlisten != null) return;
    if (_gateway.attach()) {
      _unlisten = _gateway.listen(_syncWindowState);
      _syncWindowState(notify: false);
      return;
    }
    if (_retriedPostFrame) return;
    _retriedPostFrame = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryAttach());
  }

  void _syncWindowState({bool notify = true}) {
    final focused = _gateway.isFocused;
    final maximized = _gateway.isMaximized;
    final fullScreen = _gateway.isFullScreen;
    if (focused == _focused &&
        maximized == _maximized &&
        fullScreen == _fullScreen) {
      return;
    }
    if (fullScreen) {
      _tooltipTimer?.cancel();
      _tooltipTimer = null;
    }
    if (!notify) {
      _focused = focused;
      _maximized = maximized;
      _fullScreen = fullScreen;
      if (fullScreen) _visibleTooltip = null;
      return;
    }
    if (!mounted) return;
    setState(() {
      _focused = focused;
      _maximized = maximized;
      _fullScreen = fullScreen;
      if (fullScreen) _visibleTooltip = null;
    });
  }

  Widget _resizeEdge({
    required ResizeEdge edge,
    required MouseCursor cursor,
    double? left,
    double? right,
    double? top,
    double? bottom,
    double? width,
    double? height,
  }) => Positioned(
    left: left,
    right: right,
    top: top,
    bottom: bottom,
    width: width,
    height: height,
    child: MouseRegion(
      cursor: cursor,
      child: GestureDetector(
        key: LinuxWindowChrome.resizeEdgeKey(edge),
        behavior: HitTestBehavior.translucent,
        onPanStart: (_) => _gateway.startResizing(edge),
      ),
    ),
  );

  List<Widget> _buildResizeEdges() => [
    _resizeEdge(
      edge: ResizeEdge.top,
      cursor: SystemMouseCursors.resizeUp,
      left: _kResizeCornerSize,
      right: _kResizeEdgeSize,
      top: 0,
      height: _kResizeEdgeSize - 1,
    ),
    _resizeEdge(
      edge: ResizeEdge.bottom,
      cursor: SystemMouseCursors.resizeDown,
      left: _kResizeCornerSize,
      right: _kResizeCornerSize,
      bottom: 0,
      height: _kResizeEdgeSize,
    ),
    _resizeEdge(
      edge: ResizeEdge.left,
      cursor: SystemMouseCursors.resizeLeft,
      left: 0,
      top: _kResizeCornerSize,
      bottom: _kResizeCornerSize,
      width: _kResizeEdgeSize,
    ),
    _resizeEdge(
      edge: ResizeEdge.right,
      cursor: SystemMouseCursors.resizeRight,
      right: 0,
      top: _kResizeEdgeSize,
      bottom: _kResizeCornerSize,
      width: _kResizeEdgeSize,
    ),
    _resizeEdge(
      edge: ResizeEdge.topLeft,
      cursor: SystemMouseCursors.resizeUpLeft,
      left: 0,
      top: 0,
      width: _kResizeCornerSize,
      height: _kResizeCornerSize,
    ),
    _resizeEdge(
      edge: ResizeEdge.topRight,
      cursor: SystemMouseCursors.resizeUpRight,
      right: 0,
      top: 0,
      width: _kResizeEdgeSize,
      height: _kResizeEdgeSize,
    ),
    _resizeEdge(
      edge: ResizeEdge.bottomLeft,
      cursor: SystemMouseCursors.resizeDownLeft,
      left: 0,
      bottom: 0,
      width: _kResizeCornerSize,
      height: _kResizeCornerSize,
    ),
    _resizeEdge(
      edge: ResizeEdge.bottomRight,
      cursor: SystemMouseCursors.resizeDownRight,
      right: 0,
      bottom: 0,
      width: _kResizeCornerSize,
      height: _kResizeCornerSize,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    if (!_enabled) return widget.child;

    final theme = Theme.of(context);
    final colors = context.firaColors;
    final borderColor = _focused
        ? colors.hairlineBorder
        : colors.hairlineBorder.withValues(alpha: 0.5);
    final showFrameAndResize = !_fullScreen && !_maximized;
    final tooltipText = _fullScreen ? null : _visibleTooltip;

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _fullScreen
                ? const SizedBox.shrink()
                : _LinuxTitleBar(
                    focused: _focused,
                    maximized: _maximized,
                    gateway: _gateway,
                    onButtonHoverChanged: _onButtonHoverChanged,
                  ),
            Expanded(child: widget.child),
          ],
        ),
        if (tooltipText != null)
          Positioned(
            top: kLinuxTitleBarHeight + 4,
            right: _visibleTooltipRightInset,
            child: IgnorePointer(
              child: DecoratedBox(
                key: LinuxWindowChrome.hoverTooltipKey,
                decoration: BoxDecoration(
                  color: colors.surfaceElevated,
                  borderRadius: BorderRadius.circular(FiraRadius.xs),
                  border: Border.all(color: colors.hairlineBorder),
                  boxShadow: [
                    BoxShadow(
                      color: colors.glassShadow.withValues(alpha: 0.35),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.sm,
                    vertical: FiraSpacing.xs,
                  ),
                  child: Text(
                    tooltipText,
                    maxLines: 1,
                    softWrap: false,
                    style: (theme.textTheme.labelSmall ?? const TextStyle())
                        .copyWith(
                          color: colors.onSurface,
                          decoration: TextDecoration.none,
                        ),
                  ),
                ),
              ),
            ),
          ),
        if (showFrameAndResize) ..._buildResizeEdges(),
        if (showFrameAndResize)
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                key: LinuxWindowChrome.frameBorderKey,
                decoration: BoxDecoration(
                  border: Border.all(color: borderColor),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _LinuxTitleBar extends StatelessWidget {
  const _LinuxTitleBar({
    required this.focused,
    required this.maximized,
    required this.gateway,
    required this.onButtonHoverChanged,
  });

  final bool focused;
  final bool maximized;
  final LinuxWindowChromeGateway gateway;
  final void Function(String? label, double rightInset) onButtonHoverChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.firaColors;
    final isDark = theme.brightness == Brightness.dark;
    final appTitle = FiraLocaleText.of(
      context,
      en: 'Fira Player',
      zhHans: '焰狮影院',
      zhHant: '焰獅影院',
      ja: 'Fira Player',
    );
    final bg = Color.alphaBlend(
      colors.surfaceElevated.withValues(alpha: isDark ? 0.55 : 0.40),
      theme.colorScheme.surface,
    );
    final fgOpacity = focused ? 0.90 : 0.52;

    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.35,
      child: AnimatedContainer(
        key: LinuxWindowChrome.titleBarKey,
        duration: FiraDurations.normal,
        curve: FiraCurves.standard,
        height: kLinuxTitleBarHeight,
        decoration: BoxDecoration(
          color: bg,
          border: Border(bottom: BorderSide(color: colors.hairlineBorder)),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  key: LinuxWindowChrome.dragAreaKey,
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => gateway.startDragging(),
                  onDoubleTap: gateway.toggleMaximize,
                  onSecondaryTapDown: (details) =>
                      gateway.showSystemMenu(details.globalPosition),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.md,
                    ),
                    child: Row(
                      children: [
                        Opacity(
                          opacity: focused ? 1.0 : 0.65,
                          child: const FiraBrandMark(size: 16),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        Expanded(
                          child: Text(
                            appTitle,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: (theme.textTheme.labelMedium ??
                                    const TextStyle())
                                .copyWith(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0,
                                  color: colors.onSurface.withValues(
                                    alpha: fgOpacity,
                                  ),
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.xs),
              _WindowControlButton(
                key: LinuxWindowChrome.minimizeKey,
                kind: _WindowControlKind.minimize,
                tooltip: FiraLocaleText.of(
                  context,
                  en: 'Minimize',
                  zhHans: '最小化',
                  zhHant: '最小化',
                  ja: '最小化',
                ),
                focused: focused,
                onPressed: gateway.minimize,
                onHoverChanged: (label) =>
                    onButtonHoverChanged(label, FiraSpacing.xs + 68),
              ),
              _WindowControlButton(
                key: LinuxWindowChrome.maximizeKey,
                kind: maximized
                    ? _WindowControlKind.restore
                    : _WindowControlKind.maximize,
                tooltip: maximized
                    ? FiraLocaleText.of(
                        context,
                        en: 'Restore',
                        zhHans: '还原',
                        zhHant: '還原',
                        ja: '元のサイズに戻す',
                      )
                    : FiraLocaleText.of(
                        context,
                        en: 'Maximize',
                        zhHans: '最大化',
                        zhHant: '最大化',
                        ja: '最大化',
                      ),
                focused: focused,
                onPressed: maximized ? gateway.unmaximize : gateway.maximize,
                onHoverChanged: (label) =>
                    onButtonHoverChanged(label, FiraSpacing.xs + 34),
              ),
              _WindowControlButton(
                key: LinuxWindowChrome.closeKey,
                kind: _WindowControlKind.close,
                tooltip: FiraLocaleText.of(
                  context,
                  en: 'Close',
                  zhHans: '关闭',
                  zhHant: '關閉',
                  ja: '閉じる',
                ),
                focused: focused,
                isClose: true,
                onPressed: gateway.close,
                onHoverChanged: (label) =>
                    onButtonHoverChanged(label, FiraSpacing.xs),
              ),
              const SizedBox(width: FiraSpacing.xs),
            ],
          ),
        ),
      ),
    );
  }
}

enum _WindowControlKind { minimize, maximize, restore, close }

class _WindowControlButton extends StatefulWidget {
  const _WindowControlButton({
    super.key,
    required this.kind,
    required this.tooltip,
    required this.focused,
    required this.onPressed,
    required this.onHoverChanged,
    this.isClose = false,
  });

  final _WindowControlKind kind;
  final String tooltip;
  final bool focused;
  final VoidCallback onPressed;
  final ValueChanged<String?> onHoverChanged;
  final bool isClose;

  @override
  State<_WindowControlButton> createState() => _WindowControlButtonState();
}

/// Computes WCAG 2.1 contrast ratio between two opaque colors.
@visibleForTesting
double linuxChromeContrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = la > lb ? la : lb;
  final darker = la > lb ? lb : la;
  return (lighter + 0.05) / (darker + 0.05);
}

/// Picks the higher-contrast foreground ink (`lightOnSurface` vs
/// `darkOnSurface`) for the close button's danger hover/pressed background.
@visibleForTesting
Color linuxChromeReadableOnColor(Color background) {
  final darkRatio = linuxChromeContrastRatio(
    FiraPalette.lightOnSurface,
    background,
  );
  final lightRatio = linuxChromeContrastRatio(
    FiraPalette.darkOnSurface,
    background,
  );
  return darkRatio >= lightRatio
      ? FiraPalette.lightOnSurface
      : FiraPalette.darkOnSurface;
}

class _WindowControlButtonState extends State<_WindowControlButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final Color bg;
    final Color fg;
    if (widget.isClose && (_hovered || _pressed)) {
      bg = _pressed
          ? Color.alphaBlend(
              Colors.black.withValues(alpha: isDark ? 0.0 : 0.12),
              colors.danger,
            )
          : colors.danger;
      fg = linuxChromeReadableOnColor(bg);
    } else if (_pressed) {
      bg = colors.onSurface.withValues(alpha: isDark ? 0.16 : 0.12);
      fg = colors.onSurface;
    } else if (_hovered) {
      bg = colors.onSurface.withValues(alpha: isDark ? 0.10 : 0.08);
      fg = colors.onSurface;
    } else {
      bg = Colors.transparent;
      fg = colors.onSurface.withValues(alpha: widget.focused ? 0.78 : 0.45);
    }

    // Avoid Material Tooltip here: LinuxWindowChrome sits above Navigator
    // inside MaterialApp.builder where no Overlay ancestor exists.
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) {
          setState(() => _hovered = true);
          widget.onHoverChanged(widget.tooltip);
        },
        onExit: (_) {
          setState(() {
            _hovered = false;
            _pressed = false;
          });
          widget.onHoverChanged(null);
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) {
            setState(() => _pressed = true);
            widget.onHoverChanged(null);
          },
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onPressed,
          child: SizedBox(
            width: 34,
            height: kLinuxTitleBarHeight,
            child: Center(
              child: AnimatedContainer(
                duration: FiraDurations.micro,
                width: 26,
                height: 24,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Center(
                  child: CustomPaint(
                    size: const Size.square(10),
                    painter: _WindowControlPainter(
                      kind: widget.kind,
                      color: fg,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WindowControlPainter extends CustomPainter {
  const _WindowControlPainter({required this.kind, required this.color});

  final _WindowControlKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (kind) {
      case _WindowControlKind.minimize:
        final y = size.height * 0.55;
        canvas.drawLine(Offset(1, y), Offset(size.width - 1, y), paint);
      case _WindowControlKind.maximize:
        final rect = Rect.fromLTWH(1, 1, size.width - 2, size.height - 2);
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(1.5)),
          paint,
        );
      case _WindowControlKind.restore:
        final front = Rect.fromLTWH(1, 3, size.width - 4, size.height - 4);
        canvas.drawRRect(
          RRect.fromRectAndRadius(front, const Radius.circular(1.2)),
          paint,
        );
        final back = Path()
          ..moveTo(3, 3)
          ..lineTo(3, 1.5)
          ..lineTo(size.width - 1, 1.5)
          ..lineTo(size.width - 1, size.height - 3)
          ..lineTo(size.width - 3, size.height - 3);
        canvas.drawPath(back, paint);
      case _WindowControlKind.close:
        canvas.drawLine(
          const Offset(1.5, 1.5),
          Offset(size.width - 1.5, size.height - 1.5),
          paint,
        );
        canvas.drawLine(
          Offset(size.width - 1.5, 1.5),
          Offset(1.5, size.height - 1.5),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(_WindowControlPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.color != color;
}
