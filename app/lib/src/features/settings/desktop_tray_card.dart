// 设置页 · 桌面端（Windows / macOS / Linux）系统托盘卡片（软件更新入口统一收口在「关于」卡片中，避免重复）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../platform/desktop_tray/desktop_tray_controller.dart';
import '../../platform/desktop_tray/desktop_tray_settings.dart';
import '../../theme/theme.dart';
import 'settings_card_primitives.dart';

class DesktopProductivityCard extends ConsumerWidget {
  const DesktopProductivityCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isDesktopTraySupported) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final tray = ref.watch(desktopTraySettingsProvider);

    return SettingsCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.desktop_windows_rounded,
            title: l10n.trayTitle,
          ),
          const SizedBox(height: FiraSpacing.sm),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.trayEnable),
            value: tray.trayEnabled,
            onChanged: (v) async {
              await ref
                  .read(desktopTraySettingsProvider.notifier)
                  .setTrayEnabled(v);
              await ref
                  .read(desktopTrayControllerProvider)
                  .applySettings(ref.read(desktopTraySettingsProvider));
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.trayCloseToTray),
            value: tray.closeToTray,
            onChanged: tray.trayEnabled
                ? (v) => ref
                      .read(desktopTraySettingsProvider.notifier)
                      .setCloseToTray(v)
                : null,
          ),
        ],
      ),
    );
  }
}
