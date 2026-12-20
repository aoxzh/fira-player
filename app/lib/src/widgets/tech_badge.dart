// 影院技术规格微徽章（4K / DV / HDR10 / HEVC / ASS / Rust Range Proxy）。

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
    final colors = context.firaColors;
    final (fg, bg) = switch (tone) {
      TechBadgeTone.flame => (
        colors.accent,
        colors.accent.withValues(alpha: 0.16),
      ),
      TechBadgeTone.gold => (
        colors.flameGold,
        colors.flameGold.withValues(alpha: 0.16),
      ),
      TechBadgeTone.cyan => (
        colors.cinemaCyan,
        colors.cinemaCyan.withValues(alpha: 0.15),
      ),
      TechBadgeTone.neutral => (
        colors.onSurfaceVariant,
        colors.surfaceVariant,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(FiraRadius.xs),
        border: Border.all(color: fg.withValues(alpha: 0.38), width: 0.8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: fg,
        ),
      ),
    );
  }
}
