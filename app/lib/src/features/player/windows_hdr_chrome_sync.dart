// SPDX-License-Identifier: MPL-2.0
// Non-occluding Windows native `pcNativeHdrMpv` child `HWND` chrome sync.
//
// Because stock Flutter 3.50.0 cannot render a transparent `FlutterView` over a
// D3D11 PQ HDR10 child `HWND`, this coordinator:
// - Applies physical-pixel `top`/`bottom` insets while OSD bars are visible so
//   Flutter's controls stay 100% uncovered and interactive.
// - Applies a `right` physical-pixel inset when the Cinema Drawer is docked.
// - Hides the child `HWND` (`setVisible(false)`) while full modals, sheets,
//   dialogs, or end/error overlays are open, and restores it on close.
// - Calls `clearInsets()` when OSD auto-hides for full-window 10-bit PQ HDR10.
// - Mirrors transient seek/volume/play-pause pills via `libmpv` `show-text`
//   while in full-screen HDR10 mode.

import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:media_kit/media_kit.dart';

import 'pc_native_hdr_surface.dart';

/// Physical-pixel inset rectangle sent to Windows `HdrSurfaceController::SetInsets`.
@immutable
class WindowsHdrPhysicalInsets {
  const WindowsHdrPhysicalInsets({
    this.left = 0,
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
  });

  static const WindowsHdrPhysicalInsets zero = WindowsHdrPhysicalInsets();

  final int left;
  final int top;
  final int right;
  final int bottom;

  bool get isZero => left == 0 && top == 0 && right == 0 && bottom == 0;

  @override
  bool operator ==(Object other) =>
      other is WindowsHdrPhysicalInsets &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);
}

/// Computes deduplicated physical-pixel insets for the Windows HDR10 child `HWND`.
WindowsHdrPhysicalInsets computeWindowsHdrPhysicalInsets({
  required bool osdVisible,
  required bool isPip,
  required double devicePixelRatio,
  double topBarLogicalPx = 0.0,
  double bottomBarLogicalPx = 0.0,
  bool cinemaDrawerDocked = false,
  double cinemaDrawerLogicalWidth = 0.0,
}) {
  final dpr = (devicePixelRatio.isFinite && devicePixelRatio > 0.0)
      ? devicePixelRatio
      : 1.0;
  int toPhys(double logical) =>
      (logical.isFinite && logical > 0.0) ? (logical * dpr).round() : 0;

  final showBars = osdVisible && !isPip;
  return WindowsHdrPhysicalInsets(
    top: showBars ? toPhys(topBarLogicalPx) : 0,
    bottom: showBars ? toPhys(bottomBarLogicalPx) : 0,
    right: (cinemaDrawerDocked && !isPip)
        ? toPhys(cinemaDrawerLogicalWidth)
        : 0,
  );
}

/// Synchronizes Windows `pcNativeHdrMpv` child `HWND` visibility, edge insets,
/// and native `show-text` transient feedback with Flutter player chrome.
class WindowsHdrChromeSync {
  WindowsHdrChromeSync({
    required this.surface,
    required this.playerGetter,
    required this.isActive,
    required this.devicePixelRatioGetter,
    this._isWindowsOverride,
    this.showTextOverride,
  });

  final PcNativeHdrSurfaceController surface;
  final Player? Function() playerGetter;
  final bool Function() isActive;
  final double Function() devicePixelRatioGetter;
  final bool? _isWindowsOverride;
  final Future<bool> Function(Player player, String text, Duration duration)?
  showTextOverride;

  bool _osdVisible = false;
  bool _isPip = false;
  double _topBarLogicalPx = 0.0;
  double _bottomBarLogicalPx = 0.0;
  bool _cinemaDrawerDocked = false;
  double _cinemaDrawerLogicalWidth = 0.0;
  int _openModalCount = 0;
  bool _fullOverlayActive = false;

  WindowsHdrPhysicalInsets? _lastInsets;
  bool? _lastVisible;

  bool get _isWindows => _isWindowsOverride ?? (!kIsWeb && Platform.isWindows);
  bool get _canSync => _isWindows && isActive() && surface.isAttached;
  bool get isHiddenByOverlay => _openModalCount > 0 || _fullOverlayActive;
  int get openModalCount => _openModalCount;
  WindowsHdrPhysicalInsets? get lastAppliedInsets => _lastInsets;
  bool? get lastAppliedVisible => _lastVisible;

  /// Updates chrome state and applies only changed `setVisible` / `setInsets` /
  /// `clearInsets` commands to the Windows native child `HWND`.
  Future<void> sync({
    bool? osdVisible,
    bool? isPip,
    double? topBarLogicalPx,
    double? bottomBarLogicalPx,
    bool? cinemaDrawerDocked,
    double? cinemaDrawerLogicalWidth,
    bool? fullOverlayActive,
    double? devicePixelRatio,
    bool force = false,
  }) async {
    if (osdVisible != null) _osdVisible = osdVisible;
    if (isPip != null) _isPip = isPip;
    if (topBarLogicalPx != null) _topBarLogicalPx = topBarLogicalPx;
    if (bottomBarLogicalPx != null) _bottomBarLogicalPx = bottomBarLogicalPx;
    if (cinemaDrawerDocked != null) _cinemaDrawerDocked = cinemaDrawerDocked;
    if (cinemaDrawerLogicalWidth != null) {
      _cinemaDrawerLogicalWidth = cinemaDrawerLogicalWidth;
    }
    if (fullOverlayActive != null) _fullOverlayActive = fullOverlayActive;

    if (!_canSync) return;

    final shouldBeVisible = !isHiddenByOverlay;
    if (force || _lastVisible != shouldBeVisible) {
      _lastVisible = shouldBeVisible;
      await surface.setVisible(shouldBeVisible);
    }

    if (!shouldBeVisible) {
      return;
    }

    final insets = computeWindowsHdrPhysicalInsets(
      osdVisible: _osdVisible,
      isPip: _isPip,
      devicePixelRatio: devicePixelRatio ?? devicePixelRatioGetter(),
      topBarLogicalPx: _topBarLogicalPx,
      bottomBarLogicalPx: _bottomBarLogicalPx,
      cinemaDrawerDocked: _cinemaDrawerDocked,
      cinemaDrawerLogicalWidth: _cinemaDrawerLogicalWidth,
    );

    if (!force && _lastInsets == insets) return;
    _lastInsets = insets;
    if (insets.isZero) {
      await surface.clearInsets();
    } else {
      await surface.setInsets(
        left: insets.left,
        top: insets.top,
        right: insets.right,
        bottom: insets.bottom,
      );
    }
  }

  /// Tracks opening of a full-window Flutter modal, sheet, or dialog.
  Future<void> onModalOpened() async {
    _openModalCount++;
    await sync();
  }

  /// Tracks dismissal of a full-window Flutter modal, sheet, or dialog.
  Future<void> onModalClosed() async {
    if (_openModalCount > 0) _openModalCount--;
    await sync();
  }

  /// Docks the right-side Cinema Drawer by applying a physical-pixel right inset
  /// so HDR10 video keeps playing in the uncovered left pane.
  Future<void> onCinemaDrawerOpened(double logicalWidth) => sync(
    cinemaDrawerDocked: true,
    cinemaDrawerLogicalWidth: logicalWidth,
  );

  /// Undocks the right-side Cinema Drawer and clears the right inset.
  Future<void> onCinemaDrawerClosed() => sync(
    cinemaDrawerDocked: false,
    cinemaDrawerLogicalWidth: 0.0,
  );

  /// Forces an inset recalculation after `WM_SIZE` / `WM_DPICHANGED` metrics change.
  Future<void> onMetricsChanged({double? devicePixelRatio}) =>
      sync(devicePixelRatio: devicePixelRatio, force: true);

  /// Mirrors a transient seek/volume/play-pause pill via `libmpv` `show-text`
  /// while the child `HWND` fills the window (OSD hidden, no modal covering it).
  Future<bool> mirrorTransientFeedback(
    String text, {
    Duration duration = const Duration(milliseconds: 1200),
  }) async {
    final trimmed = text.trim();
    if (!_canSync || trimmed.isEmpty || _osdVisible || isHiddenByOverlay) {
      return false;
    }
    final player = playerGetter();
    if (player == null) return false;
    final override = showTextOverride;
    if (override != null) {
      return override(player, trimmed, duration);
    }
    return PcNativeHdrSurfaceController.showNativeOsdText(
      player,
      trimmed,
      duration: duration,
    );
  }

  /// Clears tracked overlay/inset state and restores full-window visibility.
  void reset({bool restoreSurface = false}) {
    final hadMutation =
        _lastVisible == false || (_lastInsets != null && !_lastInsets!.isZero);
    _osdVisible = false;
    _isPip = false;
    _cinemaDrawerDocked = false;
    _cinemaDrawerLogicalWidth = 0.0;
    _openModalCount = 0;
    _fullOverlayActive = false;
    _lastInsets = null;
    _lastVisible = null;
    if (restoreSurface && hadMutation && _isWindows && surface.isAttached) {
      unawaited(surface.clearInsets());
      unawaited(surface.setVisible(true));
    }
  }
}
