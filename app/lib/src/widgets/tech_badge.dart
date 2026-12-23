// 2026 影院单色玻璃规格微标签（Apple TV / Infuse 风格：极简半透明玻璃片，仅 DV / HDR10+ 保留克制微光）。

import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';

enum TechBadgeTone { neutral, flame, gold, cyan }

class TechBadge extends StatelessWidget {
  const TechBadge({
    super.key,
    required this.label,
    this.tone = TechBadgeTone.neutral,
  });

  final String label;
  final TechBadgeTone tone;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.firaColors;
    final upper = label.toUpperCase();
    final isPremiumHdr =
        upper.contains('DV') ||
        upper.contains('DOLBY') ||
        upper.contains('HDR10+');

    final Color bg;
    final Color border;
    final Color fg;

    if (isDark) {
      bg = tone == TechBadgeTone.flame
          ? colors.accent.withValues(alpha: 0.14)
          : colors.glassSurface;
      border = Colors.white.withValues(alpha: 0.14);
      fg = switch (tone) {
        TechBadgeTone.flame => colors.accent,
        TechBadgeTone.gold =>
          isPremiumHdr ? colors.flameGold : colors.cinemaWhiteButton.withValues(alpha: 0.88),
        TechBadgeTone.cyan =>
          isPremiumHdr ? colors.cinemaCyan : colors.cinemaWhiteButton.withValues(alpha: 0.88),
        TechBadgeTone.neutral => colors.cinemaWhiteButton.withValues(alpha: 0.82),
      };
    } else {
      bg = tone == TechBadgeTone.flame
          ? colors.accentSoft
          : colors.surfaceVariant;
      border = colors.hairlineBorder;
      fg = switch (tone) {
        TechBadgeTone.flame => colors.accent,
        TechBadgeTone.gold => colors.flameGold,
        TechBadgeTone.cyan => colors.cinemaCyan,
        TechBadgeTone.neutral => colors.onSurfaceVariant,
      };
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(FiraRadius.xs),
        border: Border.all(color: border, width: 0.65),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.45,
          color: fg,
        ),
      ),
    );
  }
}
