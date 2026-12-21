// 设置页 · 桌面托盘与应用更新检查卡片。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../platform/desktop_tray/desktop_tray_controller.dart';
import '../../platform/desktop_tray/desktop_tray_settings.dart';
import '../../platform/external_url.dart';
import '../../theme/theme.dart';
import 'app_updater.dart';

class DesktopProductivityCard extends ConsumerStatefulWidget {
  const DesktopProductivityCard({super.key});

  @override
  ConsumerState<DesktopProductivityCard> createState() =>
      _DesktopProductivityCardState();
}

class _DesktopProductivityCardState
    extends ConsumerState<DesktopProductivityCard> {
  bool _checking = false;
  AppUpdateCheckResult? _updateResult;

  Future<void> _checkUpdates() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _updateResult = null;
    });
    final res = await checkForFiraUpdate();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _updateResult = res;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final tray = ref.watch(desktopTraySettingsProvider);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(FiraSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isDesktopTraySupported) ...[
              Row(
                children: [
                  Icon(Icons.desktop_windows_rounded, color: colors.cinemaCyan),
                  const SizedBox(width: FiraSpacing.sm),
                  Text(
                    l10n.trayTitle,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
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
              Divider(color: colors.outline),
              const SizedBox(height: FiraSpacing.xs),
            ],
            Row(
              children: [
                Icon(Icons.system_update_alt_rounded, color: colors.flameGold),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.updaterTitle,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'v$kFiraAppVersion',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: _checking ? null : _checkUpdates,
                  icon: _checking
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l10n.updaterCheck),
                ),
              ],
            ),
            if (_updateResult case final AppUpdateUpToDate _) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                l10n.updaterUpToDate,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.cinemaCyan),
              ),
            ] else if (_updateResult case final AppUpdateAvailable avail) ...[
              const SizedBox(height: FiraSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${l10n.updaterAvailable}: ${avail.info.version}',
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium?.copyWith(color: colors.flameGold),
                    ),
                  ),
                  TextButton(
                    onPressed: () => openExternalUrl(avail.info.releaseUrl),
                    child: Text(l10n.updaterDownload),
                  ),
                ],
              ),
            ] else if (_updateResult case final AppUpdateError err) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                err.message,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ],
          ],
        ),
      ),
    );
  }
}