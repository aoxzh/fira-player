// Windows AXTree crash-safe Slider primitive (ported from lekis-music).
//
// Material's [Slider] always wraps itself in an [OverlayPortal] for its value
// indicator. On Flutter <= 3.50 desktop accessibility bridge (`ui::AXTree`),
// that portal child's semantics node can be serialized as an orphan
// (https://github.com/flutter/flutter/issues/190357) or reparented without an
// update of its own, causing every subsequent accessibility update to fail and
// `flutter_windows.dll` to crash (`0xC0000005`).
//
// [SliderOverlayHost] isolates the portal inside a local [Overlay.wrap], and
// [FiraSlider] excludes Material's internal semantics while exposing a single,
// compliant slider semantics node with value, label, and increase/decrease
// actions. Also supports `dense` (compact desktop rows) and `flush`
// (edge-to-edge track alignment) geometry.

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';

/// Hosts a Material [Slider]'s value-indicator [OverlayPortal] inside its own
/// local overlay so an enclosing [ExcludeSemantics] keeps the portal node out
/// of the route overlay's desktop accessibility tree (`ui::AXTree`).
class SliderOverlayHost extends StatelessWidget {
  const SliderOverlayHost({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Overlay.wrap(
    alwaysSizeToContent: true,
    clipBehavior: Clip.none,
    child: child,
  );
}

/// Shared geometry constants for [FiraSlider] in standard and dense layouts.
abstract final class FiraSliderGeometry {
  /// Default continuous track thickness.
  static const double track = FiraSpacing.xs;

  /// Default resting thumb radius.
  static const double thumb = FiraSpacing.xs + FiraSpacing.xxs;

  /// Expanded thumb radius while scrubbing.
  static const double thumbDragging = FiraSpacing.sm;

  /// Standard touch target overlay radius on mobile.
  static const double overlay = FiraSizes.touchTargetMin / 2;

  /// Compact touch/hover overlay radius for dense desktop control rows.
  static const double overlayDense = FiraSpacing.md;
}

/// Crash-safe, continuous Material slider with single-node semantics,
/// [SliderOverlayHost] isolation, and optional `dense` / `flush` geometry.
class FiraSlider extends StatelessWidget {
  const FiraSlider({
    super.key,
    this.sliderKey,
    required this.value,
    this.secondaryTrackValue,
    this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.label,
    this.activeColor,
    this.inactiveColor,
    this.secondaryActiveColor,
    this.thumbColor,
    this.focusNode,
    this.autofocus = false,
    this.mouseCursor,
    this.allowedInteraction,
    this.semanticLabel,
    this.semanticFormatterCallback,
    this.trackHeight,
    this.thumbRadius,
    this.overlayRadius,
    this.dense = false,
    this.flush = false,
  });

  /// Optional key attached to the inner [Slider] widget (useful for preserving
  /// legacy widget-test selectors that inspect `tester.widget<Slider>(...)`).
  final Key? sliderKey;
  final double value;
  final double? secondaryTrackValue;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;
  final String? label;
  final Color? activeColor;
  final Color? inactiveColor;
  final Color? secondaryActiveColor;
  final Color? thumbColor;
  final FocusNode? focusNode;
  final bool autofocus;
  final MouseCursor? mouseCursor;
  final SliderInteraction? allowedInteraction;
  final String? semanticLabel;
  final SemanticFormatterCallback? semanticFormatterCallback;

  /// Track thickness override; `null` inherits from [SliderTheme].
  final double? trackHeight;

  /// Thumb radius override; `null` inherits from [SliderTheme].
  final double? thumbRadius;

  /// Overlay radius override; `null` inherits from [SliderTheme].
  final double? overlayRadius;

  /// Shrinks vertical padding for dense desktop transport rows.
  final bool dense;

  /// Removes horizontal overlay inset so the track aligns flush edge-to-edge.
  final bool flush;

  @override
  Widget build(BuildContext context) {
    final base = SliderTheme.of(context);
    final needsOverride =
        trackHeight != null ||
        thumbRadius != null ||
        overlayRadius != null ||
        dense ||
        flush;

    Widget slider = Slider(
      key: sliderKey,
      value: value,
      secondaryTrackValue: secondaryTrackValue,
      min: min,
      max: max,
      divisions: divisions,
      label: label,
      activeColor: activeColor,
      inactiveColor: inactiveColor,
      secondaryActiveColor: secondaryActiveColor,
      thumbColor: thumbColor,
      focusNode: focusNode,
      autofocus: autofocus,
      mouseCursor: mouseCursor,
      allowedInteraction: allowedInteraction,
      semanticFormatterCallback: semanticFormatterCallback,
      onChanged: onChanged,
      onChangeStart: onChangeStart,
      onChangeEnd: onChangeEnd,
    );

    if (needsOverride) {
      slider = SliderTheme(
        data: base.copyWith(
          trackHeight: trackHeight,
          padding: (dense || flush) ? EdgeInsets.zero : null,
          trackShape: flush ? const _FlushSliderTrackShape() : null,
          thumbShape: thumbRadius == null
              ? null
              : RoundSliderThumbShape(enabledThumbRadius: thumbRadius!),
          overlayShape: overlayRadius == null
              ? null
              : RoundSliderOverlayShape(overlayRadius: overlayRadius!),
        ),
        child: slider,
      );
    }

    final enabled = onChanged != null && max > min;
    final focusable = enabled && (focusNode?.canRequestFocus ?? true);
    final span = max - min;
    final step = divisions != null && divisions! > 0
        ? span / divisions!
        : span * _adjustmentFraction(Theme.of(context).platform);

    double clampValue(double v) => v.clamp(min, max).toDouble();
    String describe(double v) =>
        semanticFormatterCallback?.call(v) ??
        '${(span > 0 ? (v - min) / span * 100 : 0).round()}%';

    void nudge(double delta) {
      final next = clampValue(value + delta);
      onChangeStart?.call(value);
      onChanged?.call(next);
      onChangeEnd?.call(next);
    }

    return Semantics(
      container: true,
      slider: true,
      enabled: enabled,
      focusable: focusable,
      label: semanticLabel ?? label,
      value: describe(clampValue(value)),
      increasedValue: describe(clampValue(value + step)),
      decreasedValue: describe(clampValue(value - step)),
      textDirection: Directionality.maybeOf(context),
      onIncrease: enabled ? () => nudge(step) : null,
      onDecrease: enabled ? () => nudge(-step) : null,
      child: ExcludeSemantics(child: SliderOverlayHost(child: slider)),
    );
  }

  /// Matches Material's default keyboard / accessibility adjustment step.
  static double _adjustmentFraction(TargetPlatform platform) =>
      switch (platform) {
        TargetPlatform.iOS || TargetPlatform.macOS => 0.1,
        _ => 0.05,
      };
}

/// Full-bleed rounded track with zero horizontal inset for edge-to-edge alignment.
class _FlushSliderTrackShape extends RoundedRectSliderTrackShape {
  const _FlushSliderTrackShape();

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight ?? FiraSliderGeometry.track;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight) / 2;
    return Rect.fromLTWH(
      offset.dx,
      trackTop,
      parentBox.size.width,
      trackHeight,
    );
  }
}
