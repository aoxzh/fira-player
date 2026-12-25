// 设备角色识别与徽章组件（Desktop / Tablet / TV / Mobile），供 Fira Connect 与遥控器共享。

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../widgets/tech_badge.dart';

/// 局域网互联设备的角色分类。
enum ConnectDeviceRole {
  desktop,
  tablet,
  tv,
  mobile,
}

final RegExp _tvNamePattern = RegExp(
  r'\b(tv|box|shield|projector|apple\s*tv|fire\s*tv|google\s*tv|android\s*tv)\b|电视|盒子|投影',
  caseSensitive: false,
);

final RegExp _tabletNamePattern = RegExp(
  r'\b(ipad|tablet|tab|pad)\b|平板',
  caseSensitive: false,
);

/// 结合设备上报的平台标识与设备名称推断其角色（Desktop / Tablet / TV / Mobile）。
ConnectDeviceRole inferConnectDeviceRole(FiraConnectDevice device) {
  final platform = device.platform.trim().toLowerCase();
  final name = device.name.trim();

  if (platform == 'tv' ||
      platform == 'android_tv' ||
      platform == 'tvos' ||
      platform == 'appletv' ||
      _tvNamePattern.hasMatch(name)) {
    return ConnectDeviceRole.tv;
  }
  if (platform == 'windows' ||
      platform == 'macos' ||
      platform == 'linux' ||
      platform == 'desktop') {
    return ConnectDeviceRole.desktop;
  }
  if (platform == 'tablet' ||
      platform == 'ipados' ||
      _tabletNamePattern.hasMatch(name)) {
    return ConnectDeviceRole.tablet;
  }
  return ConnectDeviceRole.mobile;
}

/// 根据设备角色与底层平台返回对应图标。
IconData connectDeviceRoleIcon(
  ConnectDeviceRole role, {
  String platform = '',
}) {
  final p = platform.trim().toLowerCase();
  return switch (role) {
    ConnectDeviceRole.desktop => switch (p) {
      'windows' => Icons.desktop_windows_rounded,
      'macos' => Icons.laptop_mac_rounded,
      _ => Icons.computer_rounded,
    },
    ConnectDeviceRole.tablet => Icons.tablet_mac_rounded,
    ConnectDeviceRole.tv => Icons.tv_rounded,
    ConnectDeviceRole.mobile =>
      p == 'ios' ? Icons.phone_iphone_rounded : Icons.smartphone_rounded,
  };
}

/// 面向界面的设备角色短标签。
String connectDeviceRoleLabel(
  ConnectDeviceRole role, [
  AppLocalizations? l10n,
]) => switch (role) {
  ConnectDeviceRole.desktop => l10n?.connectRoleDesktop ?? 'Desktop',
  ConnectDeviceRole.tablet => l10n?.connectRoleTablet ?? 'Tablet',
  ConnectDeviceRole.tv => l10n?.connectRoleTv ?? 'TV',
  ConnectDeviceRole.mobile => l10n?.connectRoleMobile ?? 'Mobile',
};

/// 面向界面的系统平台显示名。
String connectPlatformDisplayName(String platform) =>
    switch (platform.trim().toLowerCase()) {
      'android' => 'Android',
      'windows' => 'Windows',
      'macos' => 'macOS',
      'linux' => 'Linux',
      'ios' => 'iOS',
      'ipados' => 'iPadOS',
      'tvos' => 'tvOS',
      'android_tv' => 'Android TV',
      _ => platform.isEmpty ? 'Fira' : platform,
    };

/// 统一的设备角色徽章（Desktop / Tablet / TV / Mobile）。
class ConnectDeviceRoleBadge extends StatelessWidget {
  const ConnectDeviceRoleBadge({super.key, required this.device});

  final FiraConnectDevice device;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final role = inferConnectDeviceRole(device);
    final tone = switch (role) {
      ConnectDeviceRole.desktop => TechBadgeTone.cyan,
      ConnectDeviceRole.tv => TechBadgeTone.flame,
      ConnectDeviceRole.tablet => TechBadgeTone.gold,
      ConnectDeviceRole.mobile => TechBadgeTone.neutral,
    };
    return TechBadge(
      label: connectDeviceRoleLabel(role, l10n),
      tone: tone,
    );
  }
}
