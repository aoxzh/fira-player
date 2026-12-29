// 桌面端（Windows / macOS / Linux）系统托盘控制器（Windows 使用 tray_icon.ico，macOS/Linux 使用 mark.png，测试环境自动跳过）。

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'desktop_tray_settings.dart';

const String _winTrayIconAsset = 'assets/brand/tray_icon.ico';
const String _unixTrayIconAsset = 'assets/brand/mark.png';

/// Pure platform capability check for desktop system tray support.
bool isDesktopTraySupportedForPlatform({
  required bool isWeb,
  required bool isWindows,
  required bool isMacOS,
  required bool isLinux,
}) => !isWeb && (isWindows || isMacOS || isLinux);

/// Returns the tray icon asset path appropriate for the host desktop OS
/// (`.ico` on Windows; `.png` on macOS/Linux where `.ico` is unreliable).
String desktopTrayIconAssetForPlatform({required bool isWindows}) =>
    isWindows ? _winTrayIconAsset : _unixTrayIconAsset;

bool get isDesktopTraySupported => isDesktopTraySupportedForPlatform(
  isWeb: kIsWeb,
  isWindows: Platform.isWindows,
  isMacOS: Platform.isMacOS,
  isLinux: Platform.isLinux,
);

bool get _isFlutterTest => Platform.environment.containsKey('FLUTTER_TEST');

class DesktopTrayController {
  DesktopTrayController(this._ref);

  final Ref _ref;
  TrayIcon? _trayIcon;
  Image? _trayImage;
  Window? _window;
  int? _closeListener;
  bool _quitting = false;

  Future<void> applySettings(DesktopTraySettings settings) async {
    if (!isDesktopTraySupported || _isFlutterTest) return;
    if (!settings.trayEnabled) {
      _disposeTray();
      return;
    }
    _installCloseHandler();
    if (_trayIcon != null) return;
    try {
      final icon = TrayIcon.create();
      final asset = desktopTrayIconAssetForPlatform(
        isWindows: Platform.isWindows,
      );
      final image = ImageAsset.fromAsset(asset);
      final menu = Menu.create();
      if (icon == null || image == null || menu == null) {
        icon?.dispose();
        image?.dispose();
        menu?.dispose();
        return;
      }
      final showItem = MenuItem.createWithLabelAndType(
        'Show Fira Player',
        MenuItemType.normal,
      );
      final quitItem = MenuItem.createWithLabelAndType(
        'Quit Fira Player',
        MenuItemType.normal,
      );
      showItem?.addListener((event) {
        if (event is MenuItemClickedEvent) _showWindow();
      });
      quitItem?.addListener((event) {
        if (event is MenuItemClickedEvent) _quitApp();
      });
      if (showItem != null) menu.addItem(showItem);
      menu.addSeparator();
      if (quitItem != null) menu.addItem(quitItem);

      icon.icon = image;
      icon.setTooltip('Fira Player');
      icon.setContextMenu(menu);
      if (Platform.isMacOS) {
        icon.setContextMenuTrigger(ContextMenuTrigger.clicked);
      } else if (Platform.isWindows) {
        icon.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
        icon.addListener((event) {
          if (event is TrayIconDoubleClickedEvent) _showWindow();
        });
      } else if (Platform.isLinux) {
        icon.addListener((event) {
          if (event is TrayIconClickedEvent ||
              event is TrayIconDoubleClickedEvent) {
            _showWindow();
          }
        });
      }
      icon.setVisible(true);
      _trayIcon = icon;
      _trayImage = image;
    } catch (e) {
      debugPrint('Desktop tray init skipped: $e');
      _disposeTray();
    }
  }

  void _installCloseHandler() {
    if (_closeListener != null || !isDesktopTraySupported || _isFlutterTest) {
      return;
    }
    try {
      final win = WindowManager.instance.getCurrent();
      if (win == null) return;
      _window = win;
      _closeListener = win.addListener((event) {
        if (event is WindowCloseRequestedEvent) {
          final s = _ref.read(desktopTraySettingsProvider);
          if (!_quitting && s.trayEnabled && s.closeToTray && _trayIcon != null) {
            win.hide();
          }
        }
      });
    } catch (_) {}
  }

  void _showWindow() {
    try {
      _window?.show();
      _window?.focus();
    } catch (_) {}
  }

  void _quitApp() {
    _quitting = true;
    _disposeTray();
    exit(0);
  }

  void _disposeTray() {
    try {
      _trayIcon?.setVisible(false);
      _trayIcon?.dispose();
      _trayImage?.dispose();
    } catch (_) {}
    _trayIcon = null;
    _trayImage = null;
  }

  void dispose() {
    if (_closeListener != null) {
      try {
        _window?.removeListener(_closeListener!);
      } catch (_) {}
      _closeListener = null;
    }
    _disposeTray();
  }
}

final desktopTrayControllerProvider = Provider<DesktopTrayController>((ref) {
  final ctrl = DesktopTrayController(ref);
  ref.onDispose(ctrl.dispose);
  return ctrl;
});