// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import 'package:material_ui/material_ui.dart';

/// Chooses an aspect-ratio-safe [BoxFit] for poster slots (default `2:3`).
///
/// When intrinsic [width] and [height] are known and positive, uses
/// [BoxFit.cover] if `width / height` lies within `[0.5 * targetRatio, 1.5 * targetRatio]`
/// and [BoxFit.contain] when outside (preventing awkward cropping of landscape
/// or square covers). When dimensions are unknown or invalid, preserves
/// [BoxFit.cover] so existing cards do not regress.
BoxFit choosePosterBoxFit({
  required int? width,
  required int? height,
  double targetRatio = 2 / 3,
}) {
  if (width == null || height == null || width <= 0 || height <= 0) {
    return BoxFit.cover;
  }
  if (!targetRatio.isFinite || targetRatio <= 0) {
    return BoxFit.cover;
  }
  final ratio = width / height;
  final minRatio = 0.5 * targetRatio;
  final maxRatio = 1.5 * targetRatio;
  if (ratio >= minRatio && ratio <= maxRatio) {
    return BoxFit.cover;
  }
  return BoxFit.contain;
}
