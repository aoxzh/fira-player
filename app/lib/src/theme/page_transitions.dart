// Route motion for MaterialPageRoute across Android, Windows, and Linux
// (ported from lekis-music).

import 'package:material_ui/material_ui.dart';

/// Android 14+ predictive-back + fade-forwards page transition builder with a
/// short reduced-motion cross-fade fallback.
///
/// * Android: [PredictiveBackPageTransitionsBuilder] (peeks previous route on
///   system back gesture; programmatic transitions use fade forwards).
/// * Windows / Linux: [FadeForwardsPageTransitionsBuilder] (380 ms push / 320 ms pop).
/// * Reduced motion (`disableAnimations` or `reduceMotion`): 150 ms cross-fade,
///   no slide, keeping the underlying page stationary.
class FiraPageTransitionsBuilder extends PageTransitionsBuilder {
  const FiraPageTransitionsBuilder();

  /// Push duration. Fade-forwards intervals scale cleanly with this length.
  static const Duration forward = Duration(milliseconds: 380);

  /// Pop duration: slightly brisker so leaving never feels sluggish.
  static const Duration reverse = Duration(milliseconds: 320);

  /// Reduced-motion fade length within [forward] / [reverse].
  static const Duration _reducedFade = Duration(milliseconds: 150);

  static const _fadeForwards = FadeForwardsPageTransitionsBuilder();
  static const _predictiveBack = PredictiveBackPageTransitionsBuilder();

  static final Curve _reducedIn = Interval(
    0,
    _reducedFade.inMicroseconds / forward.inMicroseconds,
    curve: Curves.easeOut,
  );
  static final Curve _reducedOut = Interval(
    1 - _reducedFade.inMicroseconds / reverse.inMicroseconds,
    1,
    curve: Curves.easeIn,
  );

  static bool _reduceMotion(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.reduceMotionOf(context);

  @override
  Duration get transitionDuration => forward;

  @override
  Duration get reverseTransitionDuration => reverse;

  @override
  DelegatedTransitionBuilder? get delegatedTransition => _delegated;

  static Widget? _delegated(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    if (_reduceMotion(context)) return child;
    return _fadeForwards.delegatedTransition!(
      context,
      animation,
      secondaryAnimation,
      allowSnapshotting,
      child,
    );
  }

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (_reduceMotion(context)) {
      return _ReducedFadeTransition(
        animation: animation,
        curve: _reducedIn,
        reverseCurve: _reducedOut,
        child: child,
      );
    }
    final base = Theme.of(context).platform == TargetPlatform.android
        ? _predictiveBack
        : _fadeForwards;
    return base.buildTransitions(
      route,
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }
}

class _ReducedFadeTransition extends StatefulWidget {
  const _ReducedFadeTransition({
    required this.animation,
    required this.curve,
    required this.reverseCurve,
    required this.child,
  });

  final Animation<double> animation;
  final Curve curve;
  final Curve reverseCurve;
  final Widget child;

  @override
  State<_ReducedFadeTransition> createState() => _ReducedFadeTransitionState();
}

class _ReducedFadeTransitionState extends State<_ReducedFadeTransition> {
  late CurvedAnimation _opacity = CurvedAnimation(
    parent: widget.animation,
    curve: widget.curve,
    reverseCurve: widget.reverseCurve,
  );

  @override
  void didUpdateWidget(covariant _ReducedFadeTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation ||
        oldWidget.curve != widget.curve ||
        oldWidget.reverseCurve != widget.reverseCurve) {
      _opacity.dispose();
      _opacity = CurvedAnimation(
        parent: widget.animation,
        curve: widget.curve,
        reverseCurve: widget.reverseCurve,
      );
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FadeTransition(opacity: _opacity, child: widget.child);
}
