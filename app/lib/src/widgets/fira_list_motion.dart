// FLIP-style row motion for lists rebuilt wholesale from Riverpod providers
// (queues, downloads, collections; ported from lekis-music).
//
// Rather than replaying imperative insert/remove calls via AnimatedList, the
// owner calls [FiraListMotion.listChanged] when the list snapshot changes and
// each visible row looks up its previous position within a bounded window.
// Unseen items fade in; removed items collapse via [FiraListRowCollapse].

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// Identity of the row at [index], or `null` when unloaded / out of range.
typedef FiraListKeyAt = Object? Function(int index);

/// Builds stable occurrence-qualified keys (`id`, `id#1`, `id#2`, ...) so
/// duplicate entries retain distinct identities during reorder animations.
List<Object> firaOccurrenceKeys<T>(
  Iterable<T> items,
  Object Function(T) keyOf,
) {
  final seen = <Object, int>{};
  return [
    for (final item in items)
      () {
        final key = keyOf(item);
        final n = seen.update(key, (v) => v + 1, ifAbsent: () => 0);
        return n == 0 ? key : '$key#$n';
      }(),
  ];
}

/// Displacement (in row heights) and opacity of a single row on the current frame.
@immutable
class FiraListRowMotion {
  const FiraListRowMotion(this.dy, this.opacity);

  static const FiraListRowMotion still = FiraListRowMotion(0, 1);

  final double dy;
  final double opacity;

  bool get isStill => dy == 0 && opacity >= 1;
}

/// Drives windowed FLIP row transitions for one list.
class FiraListMotion {
  FiraListMotion({
    required TickerProvider vsync,
    this.window = 4,
    Duration? duration,
  }) : _controller = AnimationController(
         vsync: vsync,
         duration: duration ?? defaultDuration,
       ) {
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) _clear();
    });
  }

  /// Crisp finite duration matching FirePlayer's spatial spring curve.
  static const Duration defaultDuration = Duration(milliseconds: 280);
  static final Curve _moveCurve = FiraSprings.defaultSpatialCurve;
  static const Curve _fadeCurve = Curves.easeOutCubic;

  /// Search radius (in rows) around a key's new index before treating it as new.
  final int window;

  final AnimationController _controller;
  FiraListKeyAt? _old;
  FiraListKeyAt? _now;
  int _oldLength = 0;
  int _nowLength = 0;
  Map<int, double> _residual = const {};
  final Map<int, double?> _deltas = <int, double?>{};
  int _generation = 0;
  bool _armed = false;
  bool _disposed = false;

  /// Rows listen to this to repaint during transitions.
  Listenable get listenable => _controller;

  /// Reports that the displayed list changed from [old] to [now]. Safe to call
  /// during `build`: rows paint at their previous slot on the current frame and
  /// animate to their new slot starting on the post-frame callback.
  void listChanged({
    required FiraListKeyAt old,
    required int oldLength,
    required FiraListKeyAt now,
    required int nowLength,
    bool animate = true,
  }) {
    final remaining = _remaining;
    final residual = <int, double>{};
    if (remaining != 0) {
      _deltas.forEach((index, delta) {
        if (delta != null && delta != 0) residual[index] = delta * remaining;
      });
    }
    _deltas.clear();
    if (!animate) {
      settle();
      return;
    }
    _old = old;
    _now = now;
    _oldLength = oldLength;
    _nowLength = nowLength;
    _residual = residual;
    _armed = true;
    final generation = ++_generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed || generation != _generation || !_armed) return;
      _armed = false;
      _controller.forward(from: 0);
    });
  }

  /// Immediately snaps all rows to their resting position.
  void settle() {
    _generation++;
    _controller.stop();
    _clear();
  }

  /// Computes row [index]'s current displacement and opacity.
  FiraListRowMotion at(int index) {
    if (_old == null || !(_armed || _controller.isAnimating)) {
      return FiraListRowMotion.still;
    }
    final delta = _deltas.putIfAbsent(index, () => _match(index));
    if (delta == null) {
      final t = _armed ? 0.0 : _controller.value;
      return FiraListRowMotion(0, _fadeCurve.transform(t));
    }
    if (delta == 0) return FiraListRowMotion.still;
    return FiraListRowMotion(delta * _remaining, 1);
  }

  double get _remaining {
    if (_armed) return 1;
    if (!_controller.isAnimating) return 0;
    return 1 - _moveCurve.transform(_controller.value);
  }

  double? _match(int index) {
    final old = _old!;
    final key = index < _nowLength ? _now!(index) : null;
    if (key == null) return 0;
    double atIndex(int i) => (i - index) + (_residual[i] ?? 0);
    if (index < _oldLength && old(index) == key) return atIndex(index);
    for (var d = 1; d <= window; d++) {
      final above = index - d;
      if (above >= 0 && above < _oldLength && old(above) == key) {
        return atIndex(above);
      }
      final below = index + d;
      if (below < _oldLength && old(below) == key) {
        return atIndex(below);
      }
    }
    return null;
  }

  void _clear() {
    _old = null;
    _now = null;
    _residual = const {};
    _deltas.clear();
    _armed = false;
  }

  void dispose() {
    _disposed = true;
    _controller.dispose();
  }
}

/// Paints a list row at its [FiraListMotion] position (hit-test follows paint).
class FiraListMotionRow extends StatelessWidget {
  const FiraListMotionRow({
    super.key,
    required this.motion,
    required this.index,
    required this.child,
  });

  final FiraListMotion motion;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: motion.listenable,
      child: child,
      builder: (context, child) {
        final m = motion.at(index);
        if (m.isStill) return child!;
        Widget out = child!;
        if (m.dy != 0) {
          out = FractionalTranslation(translation: Offset(0, m.dy), child: out);
        }
        if (m.opacity < 1) {
          out = Opacity(opacity: m.opacity, child: out);
        }
        return out;
      },
    );
  }
}

/// Smoothly collapses (height + opacity) a row while [collapsed] is `true`, and
/// expands back if the removal is undone. Respects reduced-motion settings.
class FiraListRowCollapse extends StatefulWidget {
  const FiraListRowCollapse({
    super.key,
    required this.collapsed,
    required this.child,
  });

  static const Duration duration = Duration(milliseconds: 180);

  final bool collapsed;
  final Widget child;

  @override
  State<FiraListRowCollapse> createState() => _FiraListRowCollapseState();
}

class _FiraListRowCollapseState extends State<FiraListRowCollapse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: FiraListRowCollapse.duration,
    value: widget.collapsed ? 0 : 1,
  );
  late final CurvedAnimation _size = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeInOutCubic,
  );
  late final CurvedAnimation _opacity = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.5, 1, curve: Curves.easeOut),
  );

  @override
  void didUpdateWidget(covariant FiraListRowCollapse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.collapsed == widget.collapsed) return;
    final target = widget.collapsed ? 0.0 : 1.0;
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.reduceMotionOf(context);
    if (reduceMotion) {
      _controller.value = target;
    } else {
      _controller.animateTo(target);
    }
  }

  @override
  void dispose() {
    _size.dispose();
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        if (_controller.value >= 1) return child!;
        return IgnorePointer(
          child: ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: _size.value,
              child: Opacity(opacity: _opacity.value, child: child),
            ),
          ),
        );
      },
    );
  }
}
