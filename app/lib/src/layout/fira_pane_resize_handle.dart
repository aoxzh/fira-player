// Draggable vertical divider handle for desktop split panes.
//
// Ported from lekis-music `resizable_pane_divider.dart`: sits as a thin
// transparent overlay strip centered over a seam so idle layout stays crisp
// (zero double borders, zero layout shift). Hovering shows the resizeColumn
// cursor and accent highlight; dragging updates the pane width smoothly;
// double-tapping resets to default width; arrow keys adjust width accessibly.

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

/// Interactive vertical sash handle for resizing an adjacent horizontal pane.
class FiraPaneResizeHandle extends StatefulWidget {
  const FiraPaneResizeHandle({
    super.key,
    required this.currentExtent,
    required this.onExtentChanged,
    this.onExtentChangeEnd,
    this.onReset,
    this.invertDelta = false,
    this.semanticLabel,
    this.keyboardStep = 16.0,
    this.minExtent,
    this.maxExtent,
  });

  /// Hit area width in logical pixels, centered over the divider seam.
  static const double hitWidth = 9.0;

  /// Current clamped logical width of the adjacent pane being resized.
  final double currentExtent;

  /// Called smoothly during drag or keyboard adjustment with desired target width.
  final ValueChanged<double> onExtentChanged;

  /// Called once when the horizontal drag completes or cancels.
  final VoidCallback? onExtentChangeEnd;

  /// Called on double-tap (or keyboard Enter/Home) to restore default pane width.
  final VoidCallback? onReset;

  /// Set `true` for a right-edge pane (dragging right shrinks the pane).
  final bool invertDelta;

  /// Optional accessibility label describing what this divider resizes.
  final String? semanticLabel;

  /// Pixel delta applied per ArrowLeft / ArrowRight key press.
  final double keyboardStep;

  /// Optional lower bound metadata exposed to semantics.
  final double? minExtent;

  /// Optional upper bound metadata exposed to semantics.
  final double? maxExtent;

  @override
  State<FiraPaneResizeHandle> createState() => _FiraPaneResizeHandleState();
}

class _FiraPaneResizeHandleState extends State<FiraPaneResizeHandle> {
  bool _hovering = false;
  bool _dragging = false;
  bool _focused = false;
  double _dragStartExtent = 0;
  double _dragStartGlobalX = 0;

  void _handleDragStart(DragStartDetails details) {
    setState(() => _dragging = true);
    _dragStartExtent = widget.currentExtent;
    _dragStartGlobalX = details.globalPosition.dx;
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final rawDelta = details.globalPosition.dx - _dragStartGlobalX;
    final sign = (widget.invertDelta ? -1.0 : 1.0) * (rtl ? -1.0 : 1.0);
    widget.onExtentChanged(_dragStartExtent + rawDelta * sign);
  }

  void _handleDragEnd([DragEndDetails? _]) {
    if (_dragging) {
      setState(() => _dragging = false);
    }
    widget.onExtentChangeEnd?.call();
  }

  void _handleDragCancel() {
    if (_dragging) {
      setState(() => _dragging = false);
    }
    widget.onExtentChangeEnd?.call();
  }

  void _nudge(double delta) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final sign = (widget.invertDelta ? -1.0 : 1.0) * (rtl ? -1.0 : 1.0);
    widget.onExtentChanged(widget.currentExtent + delta * sign);
    widget.onExtentChangeEnd?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final active = _hovering || _dragging || _focused;
    final lineWidth = _dragging ? 3.0 : (active ? 2.0 : 0.0);
    final lineColor = (_dragging || _focused)
        ? colors.accent
        : colors.accent.withValues(alpha: 0.65);

    final shortcuts = <ShortcutActivator, Intent>{
      const SingleActivator(LogicalKeyboardKey.arrowLeft):
          const _ResizeNudgeIntent(-1),
      const SingleActivator(LogicalKeyboardKey.arrowRight):
          const _ResizeNudgeIntent(1),
      const SingleActivator(LogicalKeyboardKey.arrowLeft, shift: true):
          const _ResizeNudgeIntent(-3),
      const SingleActivator(LogicalKeyboardKey.arrowRight, shift: true):
          const _ResizeNudgeIntent(3),
      if (widget.onReset != null) ...{
        const SingleActivator(LogicalKeyboardKey.enter):
            const _ResizeResetIntent(),
        const SingleActivator(LogicalKeyboardKey.home):
            const _ResizeResetIntent(),
      },
    };

    return Semantics(
      label: widget.semanticLabel ?? 'Resize split pane',
      slider: true,
      value: '${widget.currentExtent.round()} px',
      increasedValue:
          '${(widget.currentExtent + widget.keyboardStep).round()} px',
      decreasedValue:
          '${(widget.currentExtent - widget.keyboardStep).round()} px',
      onIncrease: () => _nudge(widget.keyboardStep),
      onDecrease: () => _nudge(-widget.keyboardStep),
      child: FocusableActionDetector(
        shortcuts: shortcuts,
        actions: {
          _ResizeNudgeIntent: CallbackAction<_ResizeNudgeIntent>(
            onInvoke: (intent) {
              _nudge(widget.keyboardStep * intent.steps);
              return null;
            },
          ),
          _ResizeResetIntent: CallbackAction<_ResizeResetIntent>(
            onInvoke: (_) {
              widget.onReset?.call();
              return null;
            },
          ),
        },
        onShowFocusHighlight: (focused) {
          if (mounted && _focused != focused) {
            setState(() => _focused = focused);
          }
        },
        onShowHoverHighlight: (hovering) {
          if (mounted && _hovering != hovering) {
            setState(() => _hovering = hovering);
          }
        },
        mouseCursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: _handleDragStart,
          onHorizontalDragUpdate: _handleDragUpdate,
          onHorizontalDragEnd: _handleDragEnd,
          onHorizontalDragCancel: _handleDragCancel,
          onDoubleTap: widget.onReset,
          child: SizedBox(
            width: FiraPaneResizeHandle.hitWidth,
            child: Center(
              child: AnimatedContainer(
                duration: disableAnim ? Duration.zero : FiraDurations.fast,
                curve: Curves.easeOut,
                width: lineWidth,
                decoration: BoxDecoration(
                  color: active ? lineColor : Colors.transparent,
                ),
                child: active
                    ? Center(
                        child: Container(
                          width: _dragging ? 4 : 3,
                          height: 32,
                          decoration: BoxDecoration(
                            color: colors.accent,
                            borderRadius: BorderRadius.circular(
                              FiraRadius.pill,
                            ),
                          ),
                        ),
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ResizeNudgeIntent extends Intent {
  const _ResizeNudgeIntent(this.steps);
  final int steps;
}

class _ResizeResetIntent extends Intent {
  const _ResizeResetIntent();
}
