// 播放期间防息屏控制（Windows 直接调用 kernel32 SetThreadExecutionState；macOS/Linux 通过 DesktopPlatformBridge 调用原生 IOKit/D-Bus 休眠抑制）。

import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../features/player/desktop_platform_bridge.dart';

typedef _SetThreadExecutionStateNative = Uint32 Function(Uint32 esFlags);
typedef _SetThreadExecutionStateDart = int Function(int esFlags);

const int _esContinuous = 0x80000000;
const int _esSystemRequired = 0x00000001;
const int _esDisplayRequired = 0x00000002;

/// 跨平台播放防息屏控制器（播放视频时阻止显示器休眠与锁屏，退出或暂停时立即释放）。
class FiraWakelock {
  FiraWakelock._();

  static _SetThreadExecutionStateDart? _winSetState;
  static bool _winLoaded = false;

  static void _ensureWinLoaded() {
    if (_winLoaded || kIsWeb || !Platform.isWindows) return;
    _winLoaded = true;
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      _winSetState = kernel32.lookupFunction<
        _SetThreadExecutionStateNative,
        _SetThreadExecutionStateDart
      >('SetThreadExecutionState');
    } catch (_) {
      _winSetState = null;
    }
  }

  /// 开启或释放屏幕常亮锁。
  static void setKeepScreenOn(bool keepOn) {
    if (kIsWeb) return;
    if (Platform.isWindows) {
      _ensureWinLoaded();
      final fn = _winSetState;
      if (fn == null) return;
      try {
        fn(
          keepOn
              ? (_esContinuous | _esSystemRequired | _esDisplayRequired)
              : _esContinuous,
        );
      } catch (_) {}
    } else if (Platform.isMacOS || Platform.isLinux) {
      if (Platform.environment.containsKey('FLUTTER_TEST')) return;
      unawaited(DesktopPlatformBridge.instance.setKeepScreenOn(keepOn));
    }
  }
}
