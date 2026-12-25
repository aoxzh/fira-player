// Obsidian Cinema 单色规格微标签兼容层：
// 保留 TechBadge / TechBadgeTone 公开接口，统一委托至 FiraMetaTag（零彩虹着色）。

import 'package:material_ui/material_ui.dart';

import 'fira_ui_kit.dart';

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
    // Map all legacy decorative tones to monochrome neutral FiraMetaTag.
    // Callers needing semantic state colors should use FiraMetaTag directly.
    return FiraMetaTag(
      label: label,
      icon: icon,
      tone: FiraMetaTagTone.neutral,
    );
  }
}
