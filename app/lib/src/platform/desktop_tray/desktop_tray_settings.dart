// 桌面端（Windows / macOS / Linux）系统托盘与关闭到托盘设置（持久化在 SQLite setting 表）。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';

abstract final class DesktopTraySettingKeys {
  static const trayEnabled = 'desktop.tray.enabled';
  static const closeToTray = 'desktop.close_to_tray';
}

class DesktopTraySettings {
  const DesktopTraySettings({
    this.trayEnabled = false,
    this.closeToTray = false,
  });

  final bool trayEnabled;
  final bool closeToTray;

  DesktopTraySettings copyWith({bool? trayEnabled, bool? closeToTray}) =>
      DesktopTraySettings(
        trayEnabled: trayEnabled ?? this.trayEnabled,
        closeToTray: closeToTray ?? this.closeToTray,
      );
}

final desktopTraySettingsProvider =
    NotifierProvider<DesktopTraySettingsNotifier, DesktopTraySettings>(
      DesktopTraySettingsNotifier.new,
    );

class DesktopTraySettingsNotifier extends Notifier<DesktopTraySettings> {
  bool _loaded = false;

  @override
  DesktopTraySettings build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return const DesktopTraySettings();
  }

  Future<void> _hydrate() async {
    try {
      final core = ref.read(firaCoreProvider);
      final enabled = await core.getSetting(DesktopTraySettingKeys.trayEnabled);
      final close = await core.getSetting(DesktopTraySettingKeys.closeToTray);
      if (!ref.mounted) return;
      state = DesktopTraySettings(
        trayEnabled: enabled == 'true' || enabled == '1',
        closeToTray: close == 'true' || close == '1',
      );
    } catch (_) {}
  }

  Future<void> setTrayEnabled(bool value) async {
    state = state.copyWith(trayEnabled: value);
    await ref
        .read(firaCoreProvider)
        .setSetting(DesktopTraySettingKeys.trayEnabled, value ? 'true' : 'false');
  }

  Future<void> setCloseToTray(bool value) async {
    state = state.copyWith(closeToTray: value);
    await ref
        .read(firaCoreProvider)
        .setSetting(DesktopTraySettingKeys.closeToTray, value ? 'true' : 'false');
  }
}