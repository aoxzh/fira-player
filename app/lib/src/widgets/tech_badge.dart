// 2026 影院单色玻璃规格微标签（Apple TV / Infuse 风格：极简半透明玻璃片，仅 DV / HDR10+ 保留克制微光）。

import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import 'fira_motion.dart';

enum TechBadgeTone { neutral, flame, gold, cyan }

class TechBadge extends StatelessWidget {
  const TechBadge({
    super.key,
    required this.label,
    this.tone = TechBadgeTone.neutral,
    this.icon,
  });

  final String label;
  final TechBadgeTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.firaColors;
    final upper = label.toUpperCase();
    final isPremiumHdr =
        upper.contains('DV') ||
        upper.contains('DOLBY') ||
        upper.contains('HDR10+');
    final isUhd = upper.contains('4K') || upper.contains('UHD');

    final Color bg;
    final Color border;
    final Color fg;

    if (isDark) {
      bg = switch (tone) {
        TechBadgeTone.flame => colors.accent.withValues(alpha: 0.16),
        TechBadgeTone.gold when isPremiumHdr =>
          colors.flameGold.withValues(alpha: 0.14),
        TechBadgeTone.cyan when isUhd =>
          colors.cinemaCyan.withValues(alpha: 0.12),
        _ => colors.glassSurface,
      };
      border = switch (tone) {
        TechBadgeTone.flame => colors.accent.withValues(alpha: 0.34),
        TechBadgeTone.gold when isPremiumHdr =>
          colors.flameGold.withValues(alpha: 0.32),
        TechBadgeTone.cyan when isUhd =>
          colors.cinemaCyan.withValues(alpha: 0.28),
        _ => colors.cinemaWhiteButton.withValues(alpha: 0.16),
      };
      fg = switch (tone) {
        TechBadgeTone.flame => colors.accent,
        TechBadgeTone.gold =>
          isPremiumHdr
              ? colors.flameGold
              : colors.cinemaWhiteButton.withValues(alpha: 0.9),
        TechBadgeTone.cyan =>
          isPremiumHdr || isUhd
              ? colors.cinemaCyan
              : colors.cinemaWhiteButton.withValues(alpha: 0.9),
        TechBadgeTone.neutral =>
          colors.cinemaWhiteButton.withValues(alpha: 0.85),
      };
    } else {
      bg = tone == TechBadgeTone.flame
          ? colors.accentSoft
          : colors.surfaceVariant;
      border = switch (tone) {
        TechBadgeTone.flame => colors.accent.withValues(alpha: 0.28),
        TechBadgeTone.gold => colors.flameGold.withValues(alpha: 0.26),
        TechBadgeTone.cyan => colors.cinemaCyan.withValues(alpha: 0.26),
        TechBadgeTone.neutral => colors.hairlineBorder,
      };
      fg = switch (tone) {
        TechBadgeTone.flame => colors.accent,
        TechBadgeTone.gold => colors.flameGold,
        TechBadgeTone.cyan => colors.cinemaCyan,
        TechBadgeTone.neutral => colors.onSurfaceVariant,
      };
    }

    final labelWidget = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 10.5,
        height: 1.15,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.5,
        color: fg,
      ),
    );

    return AnimatedContainer(
      duration: FiraMotion.resolveDuration(context, FiraDurations.fast),
      curve: FiraCurves.standard,
      padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(FiraRadius.xs),
        border: Border.all(color: border, width: 0.75),
      ),
      child: icon == null
          ? labelWidget
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 11, color: fg),
                const SizedBox(width: 3.5),
                Flexible(child: labelWidget),
              ],
            ),
    );
  }
}
