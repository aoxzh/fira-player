// Obsidian Cinema 规格微标签组件：
// 保留 TechBadge / TechBadgeTone 公开接口，统一委托至 FiraMetaTag（单色克制，零彩虹着色），
// 并为 4K / HDR10 / DV / Atmos / DTS:X / HEVC 规格标签提供清晰视觉层次与紧凑排版。

import 'package:material_ui/material_ui.dart';

import '../theme/tokens.dart';
import 'fira_ui_kit.dart';

enum TechBadgeTone { neutral, flame, gold, cyan }

/// 识别核心画质/音轨旗舰规格（4K / HDR10 / DV / Atmos / DTS:X）用于微调字距与外轮廓对比度。
bool isPremiumMediaSpecLabel(String label) {
  final upper = label.trim().toUpperCase();
  return upper == '4K' ||
      upper == '8K' ||
      upper == 'DV' ||
      upper.startsWith('DOLBY') ||
      upper.startsWith('HDR') ||
      upper.contains('ATMOS') ||
      upper.contains('DTS:X') ||
      upper.contains('DTS-X') ||
      upper == 'TRUEHD';
}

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
    final premium = isPremiumMediaSpecLabel(label);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = context.firaColors;

    // Map all legacy decorative tones to monochrome neutral FiraMetaTag.
    // Callers needing semantic state colors should use FiraMetaTag directly.
    final tag = FiraMetaTag(
      label: label,
      icon: icon,
      tone: FiraMetaTagTone.neutral,
    );

    if (!premium) return tag;

    // Subtle crisp outer highlight ring for flagship cinema specs (4K / HDR10 / DV / Atmos / DTS:X).
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        boxShadow: [
          BoxShadow(
            color: (isDark ? Colors.white : colors.onSurface).withValues(
              alpha: isDark ? 0.08 : 0.06,
            ),
            blurRadius: 4,
            spreadRadius: 0,
          ),
        ],
      ),
      child: tag,
    );
  }
}
