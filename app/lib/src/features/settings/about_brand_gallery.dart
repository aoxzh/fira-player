// Collapsible Brand Icons & 8-Pose Flame Lion Mascot Gallery (PRD 4.5.2) plus
// Open Source & Third-Party Licenses and Runtime Diagnostics modals for About.
// Strictly uses `tokens.dart` (zero hardcoded hex colors) and finite animations.

import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import 'app_updater.dart';
import 'settings_card_primitives.dart';

/// Opens the structured Runtime Diagnostics preview modal.
Future<void> showAboutDiagnosticsModal(
  BuildContext context, {
  required int? proxyPort,
}) async {
  final tail = await AppDiagnosticLog.instance.readCombinedTail(
    maxChars: 16000,
  );
  final dir = await AppDiagnosticLog.instance.getLogDir();
  if (!context.mounted) return;
  final osLabel = kIsWeb ? 'Web' : Platform.operatingSystem.toUpperCase();
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final l10n = AppLocalizations.of(ctx);
      final colors = ctx.firaColors;
      final textTheme = Theme.of(ctx).textTheme;
      final contentText = tail.isEmpty ? l10n.aboutDiagnosticsEmpty : tail;
      return AlertDialog(
        key: const Key('about_diagnostics_dialog'),
        title: Row(
          children: [
            SettingsIconBadge(
              icon: Icons.terminal_rounded,
              tint: colors.cinemaCyan,
              size: 32,
              iconSize: 16,
            ),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Text(l10n.aboutDiagnosticsTitle),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: FiraSpacing.xs + 2,
                runSpacing: FiraSpacing.xs,
                children: [
                  const TechBadge(
                    label: 'v$kFiraAppVersion',
                    tone: TechBadgeTone.flame,
                  ),
                  TechBadge(label: osLabel, tone: TechBadgeTone.cyan),
                  if (proxyPort != null)
                    TechBadge(label: 'PROXY 127.0.0.1:$proxyPort'),
                ],
              ),
              if (dir != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  dir.path,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFamily: 'monospace',
                  ),
                ),
              ],
              const SizedBox(height: FiraSpacing.md),
              Flexible(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(FiraSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.surfaceVariant,
                    borderRadius: BorderRadius.circular(FiraRadius.sm),
                    border: Border.all(
                      color: colors.hairlineBorder,
                      width: 0.75,
                    ),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      contentText,
                      style: textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        height: 1.45,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: contentText));
              if (ctx.mounted) {
                ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
                  SnackBar(
                    content: Text(l10n.aboutDiagnosticsCopied),
                  ),
                );
              }
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: Text(l10n.commonCopy),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.connectClose),
          ),
        ],
      );
    },
  );
}

/// Opens the structured Open Source & Third-Party Licenses modal.
Future<void> showAboutLicensesModal(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final l10n = AppLocalizations.of(ctx);
      final colors = ctx.firaColors;
      final textTheme = Theme.of(ctx).textTheme;
      final entries = [
        (
          l10n.aboutBrandTitle,
          'MPL-2.0',
          TechBadgeTone.flame,
          l10n.aboutLicenseFiraDesc,
        ),
        (
          'libmpv · FFmpeg · libplacebo · libbluray',
          'LGPLv2.1+',
          TechBadgeTone.cyan,
          l10n.aboutLicenseMpvDesc,
        ),
        (
          'libass',
          'ISC',
          TechBadgeTone.neutral,
          l10n.aboutLicenseLibassDesc,
        ),
        (
          'OpenJDK 21 LTS (Isolated BD-J JRE)',
          'GPLv2+CE',
          TechBadgeTone.gold,
          l10n.aboutLicenseOpenJdkDesc,
        ),
        (
          'Flutter · Riverpod · media_kit · Anime4K · Rust Crates',
          'MIT / BSD / Apache-2.0',
          TechBadgeTone.neutral,
          l10n.aboutLicenseDepsDesc,
        ),
      ];

      return AlertDialog(
        key: const Key('about_licenses_dialog'),
        title: Row(
          children: [
            SettingsIconBadge(
              icon: Icons.balance_rounded,
              tint: colors.flameGold,
              size: 32,
              iconSize: 16,
            ),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Text(l10n.aboutLicensesTitle),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540, maxHeight: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.aboutLicensesIntro,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),
                for (var i = 0; i < entries.length; i++) ...[
                  if (i > 0) const SizedBox(height: FiraSpacing.sm),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.surfaceVariant.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(FiraRadius.md),
                      border: Border.all(
                        color: colors.hairlineBorder,
                        width: 0.75,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: FiraSpacing.xs + 2,
                          runSpacing: FiraSpacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              entries[i].$1,
                              style: textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            TechBadge(
                              label: entries[i].$2,
                              tone: entries[i].$3,
                            ),
                          ],
                        ),
                        const SizedBox(height: FiraSpacing.xs),
                        Text(
                          entries[i].$4,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              showLicensePage(
                context: context,
                applicationName: l10n.aboutBrandTitle,
                applicationVersion: 'v$kFiraAppVersion',
                applicationIcon: const Padding(
                  padding: EdgeInsets.all(FiraSpacing.sm),
                  child: FiraBrandMark(size: 48),
                ),
              );
            },
            child: Text(l10n.aboutLicensesFullPackages),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.connectClose),
          ),
        ],
      );
    },
  );
}

/// Interactive collapsible Brand Icons & 8-Pose Flame Lion Mascot Gallery (PRD 4.5.2).
class AboutBrandGalleryDrawer extends StatelessWidget {
  const AboutBrandGalleryDrawer({
    super.key,
    required this.selectedIconIndex,
    required this.selectedPose,
    required this.onSelectIcon,
    required this.onSelectPose,
  });

  final int selectedIconIndex;
  final FiraMascotPose selectedPose;
  final ValueChanged<int> onSelectIcon;
  final ValueChanged<FiraMascotPose> onSelectPose;

  static List<(String asset, String name, String desc)> _brandIcons(
    AppLocalizations l10n,
  ) => [
    (
      'assets/brand/mark.png',
      l10n.aboutIconClassicName,
      l10n.aboutIconClassicDesc,
    ),
    (
      'assets/brand/alt_ready_to_play.webp',
      l10n.aboutIconReadyName,
      l10n.aboutIconReadyDesc,
    ),
    (
      'assets/brand/alt_headphones.webp',
      l10n.aboutIconAudioName,
      l10n.aboutIconAudioDesc,
    ),
  ];

  static (String name, String note) _poseMeta(
    FiraMascotPose pose,
    AppLocalizations l10n,
  ) => switch (pose) {
    FiraMascotPose.happy => (
      l10n.aboutMascotHappyName,
      l10n.aboutMascotHappyNote,
    ),
    FiraMascotPose.roaring => (
      l10n.aboutMascotRoaringName,
      l10n.aboutMascotRoaringNote,
    ),
    FiraMascotPose.flying => (
      l10n.aboutMascotFlyingName,
      l10n.aboutMascotFlyingNote,
    ),
    FiraMascotPose.thinking => (
      l10n.aboutMascotThinkingName,
      l10n.aboutMascotThinkingNote,
    ),
    FiraMascotPose.sleeping => (
      l10n.aboutMascotSleepingName,
      l10n.aboutMascotSleepingNote,
    ),
    FiraMascotPose.shocked => (
      l10n.aboutMascotShockedName,
      l10n.aboutMascotShockedNote,
    ),
    FiraMascotPose.cheering => (
      l10n.aboutMascotCheeringName,
      l10n.aboutMascotCheeringNote,
    ),
    FiraMascotPose.sad => (
      l10n.aboutMascotSadName,
      l10n.aboutMascotSadNote,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnim ? Duration.zero : FiraDurations.fast;
    final icons = _brandIcons(l10n);
    final selectedIcon = icons[selectedIconIndex.clamp(0, 2)];
    final poseInfo = _poseMeta(selectedPose, l10n);

    return Container(
      key: const Key('about_brand_gallery_content'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        FiraSpacing.md,
        FiraSpacing.xs,
        FiraSpacing.md,
        FiraSpacing.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(height: 1, color: colors.hairlineBorder),
          const SizedBox(height: FiraSpacing.md),
          Text(
            l10n.aboutBrandIconsTitle,
            style: textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              for (var i = 0; i < icons.length; i++)
                _GalleryTile(
                  selected: i == selectedIconIndex,
                  duration: duration,
                  onTap: () => onSelectIcon(i),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(FiraRadius.sm),
                        child: Image.asset(
                          icons[i].$1,
                          width: 48,
                          height: 48,
                          fit: BoxFit.cover,
                          cacheWidth: 128,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.local_fire_department_rounded,
                            size: 36,
                            color: colors.accent,
                          ),
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xs + 2),
                      Text(
                        icons[i].$2,
                        style: textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs + 2),
          Text(
            selectedIcon.$3,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          Text(
            l10n.aboutMascotGalleryTitle,
            style: textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              for (final pose in FiraMascotPose.values)
                _GalleryTile(
                  selected: pose == selectedPose,
                  duration: duration,
                  onTap: () => onSelectPose(pose),
                  child: SizedBox(
                    width: 66,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FiraMascot(pose: pose, size: 46),
                        const SizedBox(height: FiraSpacing.xs),
                        Text(
                          _poseMeta(pose, l10n).$1,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: textTheme.labelSmall?.copyWith(
                            fontWeight: pose == selectedPose
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(FiraRadius.sm),
              border: Border.all(
                color: colors.accent.withValues(alpha: 0.2),
                width: 0.75,
              ),
            ),
            child: Row(
              children: [
                FiraMascot(pose: selectedPose, size: 36),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    '${poseInfo.$1} · ${poseInfo.$2}',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurface,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GalleryTile extends StatelessWidget {
  const _GalleryTile({
    required this.selected,
    required this.duration,
    required this.onTap,
    required this.child,
  });

  final bool selected;
  final Duration duration;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(FiraRadius.md),
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.sm + 2,
          vertical: FiraSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: selected
              ? colors.accent.withValues(alpha: 0.12)
              : colors.surfaceElevated,
          borderRadius: BorderRadius.circular(FiraRadius.md),
          border: Border.all(
            color: selected ? colors.accent : colors.hairlineBorder,
            width: selected ? 1.2 : 0.75,
          ),
        ),
        child: child,
      ),
    );
  }
}
