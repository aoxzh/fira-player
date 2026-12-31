// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Desktop always-on-top compact mini-mode controller:
// - Saves & restores full window geometry/style/always-on-top state
// - Clamps mini-window bounds to connected display work areas
// - Persists top-left coordinates under setting key `desktop.mini_player.position`
// - Uses `dev.fira.player/window` `setCompactWindow` on Windows/Linux and keeps
//   Linux CSD windows undecorated without mutating `titleBarStyle`.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
// ignore: depend_on_referenced_packages
import 'package:nativeapi/nativeapi.dart' as na show DisplayManager;
import 'package:window_manager/window_manager.dart';

import '../bridge/fira_core_service.dart';
import 'linux_window_chrome.dart';

abstract final class MiniModeSettingKeys {
  /// `x,y` of the mini window's top-left corner in logical screen pixels.
  static const String position = 'desktop.mini_player.position';
}

/// Default logical dimensions for the always-on-top compact mini window.
const Size kMiniWindowSize = Size(396, 122);

/// Edge gap from the monitor work-area corner when no saved position exists.
const double _kEdgeGap = 24;

/// Snapshot of normal desktop window attributes captured before entering mini-mode.
@immutable
class FullWindowSnapshot {
  const FullWindowSnapshot({
    required this.bounds,
    required this.maximized,
    this.fullScreen = false,
    required this.alwaysOnTop,
    required this.resizable,
    required this.maximizable,
    required this.titleBarHidden,
    required this.minimumSize,
  });

  final Rect bounds;
  final bool maximized;
  final bool fullScreen;
  final bool alwaysOnTop;
  final bool resizable;
  final bool maximizable;
  final bool titleBarHidden;
  final Size minimumSize;
}

/// Native window gateway swapped for a fake in unit tests.
abstract interface class MiniWindowGateway {
  bool get isAvailable;
  Future<FullWindowSnapshot> capture();
  List<Rect> workAreas();
  Future<void> applyMini(Rect bounds);
  Future<void> restore(FullWindowSnapshot snapshot);
  Rect? currentBounds();
  void startDragging();
  VoidCallback listenMoves(void Function(Rect bounds) onMoved);
  Future<String?> getSetting(String key);
  Future<void> setSetting(String key, String value);
}

/// Places and clamps the compact mini window inside connected display work areas.
///
/// Uses [saved] when at least 60% of the mini window overlaps a connected work
/// area; otherwise places it at the bottom-right corner of the monitor hosting
/// [fullBounds], clamped to remain fully visible when the work area allows.
Rect placeMiniWindow({
  required Offset? saved,
  required Rect fullBounds,
  required List<Rect> workAreas,
  Size size = kMiniWindowSize,
}) {
  if (saved != null && saved.dx.isFinite && saved.dy.isFinite) {
    final rect = saved & size;
    for (final area in workAreas) {
      final overlap = area.intersect(rect);
      if (overlap.width >= size.width * 0.6 &&
          overlap.height >= size.height * 0.6) {
        final maxLeft = (area.right - size.width).clamp(area.left, double.infinity);
        final maxTop = (area.bottom - size.height).clamp(area.top, double.infinity);
        final clampedLeft = rect.left.clamp(area.left, maxLeft).toDouble();
        final clampedTop = rect.top.clamp(area.top, maxTop).toDouble();
        return Offset(clampedLeft, clampedTop) & size;
      }
    }
  }
  final center = fullBounds.center;
  final area = workAreas.firstWhere(
    (a) => a.contains(center),
    orElse: () => workAreas.isNotEmpty ? workAreas.first : fullBounds,
  );
  final rawLeft = area.right - size.width - _kEdgeGap;
  final rawTop = area.bottom - size.height - _kEdgeGap;
  final maxLeft = (area.right - size.width).clamp(area.left, double.infinity);
  final maxTop = (area.bottom - size.height).clamp(area.top, double.infinity);
  return Offset(
        rawLeft.clamp(area.left, maxLeft).toDouble(),
        rawTop.clamp(area.top, maxTop).toDouble(),
      ) &
      size;
}

/// Parses a stored `x,y` mini-window coordinate.
Offset? parseMiniPosition(String? raw) {
  if (raw == null) return null;
  final parts = raw.split(',');
  if (parts.length != 2) return null;
  final x = double.tryParse(parts[0].trim());
  final y = double.tryParse(parts[1].trim());
  if (x == null || y == null || !x.isFinite || !y.isFinite) return null;
  return Offset(x, y);
}

/// Encodes a mini-window top-left coordinate as `x,y`.
String encodeMiniPosition(Offset position) =>
    '${position.dx.round()},${position.dy.round()}';

class _NativeMiniWindowGateway implements MiniWindowGateway {
  _NativeMiniWindowGateway(this._ref);

  static const MethodChannel _runner = MethodChannel('dev.fira.player/window');

  final Ref _ref;
  Window? _cached;

  Window? get _window {
    final cached = _cached;
    if (cached != null) return cached;
    try {
      return _cached = WindowManager.instance.getCurrent();
    } catch (_) {
      return null;
    }
  }

  bool get _usesLinuxIntegratedChrome =>
      !kIsWeb && Platform.isLinux && shouldUseLinuxIntegratedChrome();

  @override
  bool get isAvailable =>
      !kIsWeb &&
      !Platform.environment.containsKey('FLUTTER_TEST') &&
      (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  @override
  Future<FullWindowSnapshot> capture() async {
    final w = _window;
    if (w == null) throw StateError('the app window is not active');
    final fullScreen = w.isFullScreen;
    if (fullScreen) await _setFullScreen(w, false);
    return FullWindowSnapshot(
      bounds: w.bounds.toRect(),
      maximized: w.isMaximized,
      fullScreen: fullScreen,
      alwaysOnTop: w.isAlwaysOnTop,
      resizable: w.isResizable,
      maximizable: w.isMaximizable,
      titleBarHidden:
          _usesLinuxIntegratedChrome || w.titleBarStyle == TitleBarStyle.hidden,
      minimumSize: w.minimumSize.toSize(),
    );
  }

  Future<void> _setFullScreen(Window window, bool fullScreen) async {
    if (window.isFullScreen == fullScreen) return;
    if (!Platform.isMacOS) {
      window.isFullScreen = fullScreen;
      return;
    }
    final finished = Completer<void>();
    final listener = window.addListener((event) {
      if ((fullScreen && event is WindowEnteredFullScreenEvent) ||
          (!fullScreen && event is WindowExitedFullScreenEvent)) {
        if (!finished.isCompleted) finished.complete();
      }
    });
    try {
      window.isFullScreen = fullScreen;
      await finished.future.timeout(const Duration(seconds: 5));
    } finally {
      window.removeListener(listener);
    }
  }

  @override
  List<Rect> workAreas() {
    try {
      return [
        for (final d in na.DisplayManager.instance.getAll())
          d.workArea.toRect(),
      ];
    } catch (error) {
      debugPrint('mini mode: reading displays failed: $error');
      return const [];
    }
  }

  Future<void> _setRunnerCompact(bool compact) async {
    if (!Platform.isWindows && !Platform.isLinux) return;
    try {
      await _runner.invokeMethod<void>('setCompactWindow', compact);
    } catch (_) {}
  }

  @override
  Future<void> applyMini(Rect bounds) async {
    final w = _window;
    if (w == null) throw StateError('the app window is unavailable');
    await _setFullScreen(w, false);
    if (w.isMaximized) w.unmaximize();
    await _setRunnerCompact(true);
    w.minimumSize = const Size(200, 72).toNative();
    w.isMaximizable = false;
    if (!_usesLinuxIntegratedChrome) {
      w.titleBarStyle = TitleBarStyle.hidden;
    }
    w.isResizable = false;
    w.bounds = bounds.toNative();
    w.isAlwaysOnTop = true;
    if (w.isMinimized) w.restore();
    if (!w.isVisible) w.show();
  }

  @override
  Future<void> restore(FullWindowSnapshot snapshot) async {
    final w = _window;
    if (w == null) throw StateError('the app window is unavailable');
    w.isAlwaysOnTop = snapshot.alwaysOnTop;
    w.isResizable = snapshot.resizable;
    if (!_usesLinuxIntegratedChrome) {
      w.titleBarStyle = snapshot.titleBarHidden
          ? TitleBarStyle.hidden
          : TitleBarStyle.normal;
    }
    w.isMaximizable = snapshot.maximizable;
    await _setRunnerCompact(false);
    w.minimumSize = snapshot.minimumSize.toNative();
    w.bounds = snapshot.bounds.toNative();
    if (snapshot.maximized) w.maximize();
    if (w.isMinimized) w.restore();
    if (!w.isVisible) w.show();
    w.focus();
    if (snapshot.fullScreen) await _setFullScreen(w, true);
  }

  @override
  Rect? currentBounds() => _window?.bounds.toRect();

  @override
  void startDragging() => _window?.startDragging();

  @override
  VoidCallback listenMoves(void Function(Rect bounds) onMoved) {
    final w = _window;
    if (w == null) return () {};
    final id = w.addListener((event) {
      if (event is WindowMovedEvent) onMoved(w.bounds.toRect());
    });
    return () => w.removeListener(id);
  }

  @override
  Future<String?> getSetting(String key) =>
      _ref.read(firaCoreProvider).getSetting(key);

  @override
  Future<void> setSetting(String key, String value) =>
      _ref.read(firaCoreProvider).setSetting(key, value);
}

final miniWindowGatewayProvider = Provider<MiniWindowGateway>(
  _NativeMiniWindowGateway.new,
);

final miniModeSupportedProvider = Provider<bool>(
  (ref) => ref.watch(miniWindowGatewayProvider).isAvailable,
);

final desktopMiniModeProvider =
    NotifierProvider<DesktopMiniModeController, bool>(
      DesktopMiniModeController.new,
    );

/// Controls toggling, clamping, and restoring the desktop always-on-top mini window.
class DesktopMiniModeController extends Notifier<bool> {
  FullWindowSnapshot? _full;
  VoidCallback? _stopListening;
  Timer? _saveTimer;
  Offset? _pendingPosition;
  bool _busy = false;

  MiniWindowGateway get _gateway => ref.read(miniWindowGatewayProvider);

  @override
  bool build() {
    ref.onDispose(() {
      _stopListening?.call();
      _stopListening = null;
      _saveTimer?.cancel();
      _saveTimer = null;
    });
    return false;
  }

  Future<void> toggle() => state ? exit() : enter();

  Future<void> enter() async {
    if (state || _busy || !ref.read(miniModeSupportedProvider)) return;
    _busy = true;
    MiniWindowGateway? gateway;
    try {
      gateway = _gateway;
      final full = await gateway.capture();
      if (!ref.mounted) return;
      _full = full;
      Offset? saved;
      try {
        saved = parseMiniPosition(
          await gateway.getSetting(MiniModeSettingKeys.position),
        );
      } catch (error) {
        debugPrint('mini mode: reading position failed: $error');
      }
      if (!ref.mounted) return;
      final bounds = placeMiniWindow(
        saved: saved,
        fullBounds: full.bounds,
        workAreas: gateway.workAreas(),
      );
      state = true;
      await gateway.applyMini(bounds);
      if (!ref.mounted) {
        await _restoreFull(gatewayOverride: gateway);
        return;
      }
      _stopListening = gateway.listenMoves(_onMoved);
    } catch (error, stack) {
      debugPrint('mini mode: enter failed: $error\n$stack');
      await _restoreFull(gatewayOverride: gateway);
    } finally {
      _busy = false;
    }
  }

  Future<void> exit() async {
    if (!state || _busy) return;
    _busy = true;
    try {
      final gateway = _gateway;
      final bounds = gateway.currentBounds();
      if (bounds != null) _pendingPosition = bounds.topLeft;
      await _flushPosition(gatewayOverride: gateway);
      if (!ref.mounted) return;
      await _restoreFull(gatewayOverride: gateway);
    } finally {
      _busy = false;
    }
  }

  void startDragging() {
    if (!state) return;
    _gateway.startDragging();
  }

  Future<void> _restoreFull({MiniWindowGateway? gatewayOverride}) async {
    _stopListening?.call();
    _stopListening = null;
    final full = _full;
    try {
      final gateway = gatewayOverride ?? (ref.mounted ? _gateway : null);
      if (full != null && gateway != null) {
        await gateway.restore(full);
      }
      _full = null;
      if (!ref.mounted) return;
      state = false;
    } catch (error, stack) {
      debugPrint('mini mode: restore failed: $error\n$stack');
      if (!ref.mounted) return;
      state = full != null;
      if (state) {
        final gateway = gatewayOverride ?? _gateway;
        _stopListening = gateway.listenMoves(_onMoved);
      }
    }
  }

  void _onMoved(Rect bounds) {
    if (!state) return;
    _pendingPosition = bounds.topLeft;
    _saveTimer?.cancel();
    _saveTimer = Timer(
      const Duration(milliseconds: 400),
      () => unawaited(_flushPosition()),
    );
  }

  Future<void> _flushPosition({MiniWindowGateway? gatewayOverride}) async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final position = _pendingPosition;
    _pendingPosition = null;
    if (position == null) return;
    try {
      final gateway = gatewayOverride ?? (ref.mounted ? _gateway : null);
      if (gateway == null) return;
      await gateway.setSetting(
        MiniModeSettingKeys.position,
        encodeMiniPosition(position),
      );
    } catch (error) {
      debugPrint('mini mode: saving position failed: $error');
    }
  }
}
