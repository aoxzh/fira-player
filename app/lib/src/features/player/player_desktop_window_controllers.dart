// Desktop window controllers (Always-on-Top pin, Always-on-Top Mini Window,
// and Cinema Fullscreen controller), extracted from player_pro_controls.dart
// to keep every player module well under the 1,000-line ceiling.

import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

/// Standalone desktop Always-on-Top pin mode (decoupled from Mini-Window sizing).
enum FiraAlwaysOnTopMode { off, always, whilePlaying }

/// Controls main desktop window Always-on-Top state independently of
/// [DesktopMiniWindowController] (never mutates window bounds or minimum size).
class DesktopAlwaysOnTopController {
  DesktopAlwaysOnTopController({DesktopWindowAdapter? adapter})
    : _adapter = adapter ?? const _RealWindowManagerAdapter();

  final DesktopWindowAdapter _adapter;
  FiraAlwaysOnTopMode _mode = FiraAlwaysOnTopMode.off;
  bool _isPlaying = false;
  bool _isPinned = false;

  bool get isSupported => _adapter.isSupported;
  FiraAlwaysOnTopMode get mode => _mode;
  bool get isPlaying => _isPlaying;
  bool get isPinned => _isPinned;
  bool get shouldBePinned =>
      _mode == FiraAlwaysOnTopMode.always ||
      (_mode == FiraAlwaysOnTopMode.whilePlaying && _isPlaying);

  Future<bool> _applyPin(bool target) async {
    if (!_adapter.isSupported) return false;
    try {
      await _adapter.setAlwaysOnTop(target);
      _isPinned = target;
    } catch (_) {}
    return _isPinned;
  }

  Future<bool> setMode(FiraAlwaysOnTopMode mode) {
    _mode = mode;
    return _applyPin(shouldBePinned);
  }

  Future<bool> togglePin() => setMode(
    _mode == FiraAlwaysOnTopMode.off
        ? FiraAlwaysOnTopMode.always
        : FiraAlwaysOnTopMode.off,
  );

  Future<bool> cycleMode() => setMode(switch (_mode) {
    FiraAlwaysOnTopMode.off => FiraAlwaysOnTopMode.always,
    FiraAlwaysOnTopMode.always => FiraAlwaysOnTopMode.whilePlaying,
    FiraAlwaysOnTopMode.whilePlaying => FiraAlwaysOnTopMode.off,
  });

  Future<bool> syncPlaybackState({required bool isPlaying}) async {
    _isPlaying = isPlaying;
    if (_mode != FiraAlwaysOnTopMode.whilePlaying) return _isPinned;
    final desired = shouldBePinned;
    return desired == _isPinned ? _isPinned : _applyPin(desired);
  }

  Future<void> restoreIfNeeded() async {
    final wasPinned = _isPinned;
    _mode = FiraAlwaysOnTopMode.off;
    if (wasPinned) await _applyPin(false);
  }
}

/// 桌面窗口管理适配器（便于测试注入，不依赖真实桌面窗口句柄）。
abstract class DesktopWindowAdapter {
  bool get isSupported;
  Future<Rect> getBounds();
  Future<void> setBounds(Rect bounds);
  Future<void> setAlwaysOnTop(bool alwaysOnTop);
  Future<void> setMinimumSize(Size size);
}

class _RealWindowManagerAdapter implements DesktopWindowAdapter {
  const _RealWindowManagerAdapter();

  @override
  bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Window? get _win => WindowManager.instance.getCurrent();

  @override
  Future<Rect> getBounds() async => _win?.bounds.toRect() ?? Rect.zero;

  @override
  Future<void> setBounds(Rect bounds) async {
    final win = _win;
    if (win != null) win.bounds = bounds.toNative();
  }

  @override
  Future<void> setAlwaysOnTop(bool alwaysOnTop) async {
    final win = _win;
    if (win != null) win.isAlwaysOnTop = alwaysOnTop;
  }

  @override
  Future<void> setMinimumSize(Size size) async {
    final win = _win;
    if (win != null) win.minimumSize = size.toNative();
  }
}

/// 桌面端置顶小窗（Always-on-Top Mini Window，PLY-11）控制器。
class DesktopMiniWindowController {
  DesktopMiniWindowController({
    DesktopWindowAdapter? adapter,
    this.miniSize = const Size(512, 288),
    this.defaultMinSize = const Size(960, 620),
  }) : _adapter = adapter ?? const _RealWindowManagerAdapter();

  final DesktopWindowAdapter _adapter;
  final Size miniSize;
  final Size defaultMinSize;

  bool _isMiniMode = false;
  Rect? _savedBounds;

  bool get isSupported => _adapter.isSupported;
  bool get isMiniMode => _isMiniMode;
  Rect? get savedBounds => _savedBounds;

  Future<bool> enterMiniMode() async {
    if (!_adapter.isSupported || _isMiniMode) return _isMiniMode;
    try {
      final current = await _adapter.getBounds();
      _savedBounds = current;
      await _adapter.setMinimumSize(const Size(360, 202));
      await _adapter.setAlwaysOnTop(true);
      await _adapter.setBounds(
        Rect.fromLTWH(
          current.right - miniSize.width,
          current.bottom - miniSize.height,
          miniSize.width,
          miniSize.height,
        ),
      );
      _isMiniMode = true;
    } catch (_) {
      return false;
    }
    return true;
  }

  Future<bool> exitMiniMode() async {
    if (!_adapter.isSupported || !_isMiniMode) return false;
    try {
      await _adapter.setAlwaysOnTop(false);
      await _adapter.setMinimumSize(defaultMinSize);
      final prev = _savedBounds;
      if (prev != null) {
        await _adapter.setBounds(prev);
      }
      _isMiniMode = false;
      _savedBounds = null;
    } catch (_) {
      return false;
    }
    return true;
  }

  Future<bool> toggleMiniMode() async {
    if (_isMiniMode) {
      await exitMiniMode();
    } else {
      await enterMiniMode();
    }
    return _isMiniMode;
  }

  Future<void> restoreIfNeeded() async {
    if (_isMiniMode) {
      await exitMiniMode();
    }
  }
}

/// 桌面端全屏切换适配器（独立于 [DesktopWindowAdapter]，便于测试注入）。
abstract class DesktopFullscreenAdapter {
  bool get isSupported;
  Future<bool> getFullScreen();
  Future<void> setFullScreen(bool fullscreen);
}

class _RealFullscreenAdapter implements DesktopFullscreenAdapter {
  const _RealFullscreenAdapter();

  @override
  bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Window? get _win => WindowManager.instance.getCurrent();

  @override
  Future<bool> getFullScreen() async => _win?.isFullScreen ?? false;

  @override
  Future<void> setFullScreen(bool fullscreen) async {
    final win = _win;
    if (win != null) win.isFullScreen = fullscreen;
  }
}

/// 桌面端影院全屏状态控制器（支持双击切换全屏、Esc 优先退出全屏、退出播放器自动恢复窗口）。
class DesktopFullscreenController {
  DesktopFullscreenController({DesktopFullscreenAdapter? adapter})
    : _adapter = adapter ?? const _RealFullscreenAdapter();

  final DesktopFullscreenAdapter _adapter;
  bool _isFullScreen = false;

  bool get isSupported => _adapter.isSupported;
  bool get isFullScreen => _isFullScreen;

  Future<bool> syncState() async {
    if (!_adapter.isSupported) return false;
    try {
      _isFullScreen = await _adapter.getFullScreen();
    } catch (_) {}
    return _isFullScreen;
  }

  Future<bool> setFullScreen(bool value) async {
    if (!_adapter.isSupported) return false;
    try {
      await _adapter.setFullScreen(value);
      _isFullScreen = value;
    } catch (_) {
      return _isFullScreen;
    }
    return _isFullScreen;
  }

  Future<bool> toggleFullScreen() async {
    await syncState();
    return setFullScreen(!_isFullScreen);
  }

  /// 处理 Esc 键：若当前处于全屏则仅退出全屏并返回 `true`，否则返回 `false` 交由上层退出页面。
  Future<bool> handleEscapeKey() async {
    if (!_adapter.isSupported) return false;
    await syncState();
    if (!_isFullScreen) return false;
    await setFullScreen(false);
    return true;
  }

  Future<void> restoreIfNeeded() async {
    if (_isFullScreen) {
      await setFullScreen(false);
    }
  }
}
