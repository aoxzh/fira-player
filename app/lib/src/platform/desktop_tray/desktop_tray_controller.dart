// Windows 系统托盘控制器（使用 assets/brand/tray_icon.ico，测试环境自动跳过）。

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import 'desktop_tray_settings.dart';

const String _trayIconAsset = 'assets/brand/tray_icon.ico';

bool get isDesktopTraySupported => !kIsWeb && Platform.isWindows;

class DesktopTrayController {
  DesktopTrayController(this._ref);

  final Ref _ref;
  TrayIcon? _trayIcon;
  Image? _trayImage;
  Window? _window;
  int? _closeListener;
  bool _quitting = false;

  Future<void> applySettings(DesktopTraySettings settings) async {
    if (!isDesktopTraySupported) return;
    if (!settings.trayEnabled) {
      _disposeTray();
      return;
    }
    _installCloseHandler();
    if (_trayIcon != null) return;
    try {
      final icon = TrayIcon.create();
      final image = ImageAsset.fromAsset(_trayIconAsset);
      final menu = Menu.create();
      if (icon == null || image == null || menu == null) {
        icon?.dispose();
        image?.dispose();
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
      icon.setContextMenuTrigger(ContextMenuTrigger.rightClicked);
      icon.setVisible(true);
      icon.addListener((event) {
        if (event is TrayIconDoubleClickedEvent) _showWindow();
      });
      _trayIcon = icon;
      _trayImage = image;
    } catch (e) {
      debugPrint('Desktop tray init skipped: $e');
      _disposeTray();
    }
  }

  void _installCloseHandler() {
    if (_closeListener != null || !isDesktopTraySupported) return;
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