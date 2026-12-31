// Extracted left Liquid Glass navigation rail for SettingsPage two-pane layout.

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'settings_card_primitives.dart';

/// Descriptor for a single top-level Settings navigation rail item.
@immutable
class SettingsNavEntry<T extends Enum> {
  const SettingsNavEntry({
    required this.value,
    required this.icon,
    required this.label,
  });

  final T value;
  final IconData icon;
  final String label;
}

/// Left Liquid Glass category rail used inside SettingsPage's `FiraTwoPane`.
class SettingsNavRail<T extends Enum> extends StatelessWidget {
  const SettingsNavRail({
    super.key,
    required this.title,
    required this.entries,
    required this.selectedListenable,
    required this.disableAnim,
    required this.onSelect,
  });

  final String title;
  final List<SettingsNavEntry<T>> entries;
  final ValueListenable<T> selectedListenable;
  final bool disableAnim;
  final ValueChanged<T> onSelect;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const Key('settings_two_pane_layout'),
      padding: EdgeInsets.fromLTRB(
        FiraSpacing.md,
        FiraSpacing.lg,
        0,
        FiraSpacing.lg + MediaQuery.paddingOf(context).bottom,
      ),
      child: FiraGlassSurface(
        key: const Key('settings_glass_rail'),
        tier: FiraGlassTier.panel,
        enableDesktopBlur: true,
        borderRadius: BorderRadius.circular(FiraRadius.panel),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            FiraSpacing.md,
            FiraSpacing.lg,
            FiraSpacing.md,
            FiraSpacing.lg,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.only(
                left: FiraSpacing.sm,
                bottom: FiraSpacing.md + 2,
              ),
              child: Text(
                title,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ValueListenableBuilder<T>(
              valueListenable: selectedListenable,
              builder: (_, selectedCat, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final entry in entries)
                    SettingsNavRailItem(
                      key: Key('settings_nav_${entry.value.name}'),
                      icon: entry.icon,
                      label: entry.label,
                      selected: selectedCat == entry.value,
                      disableAnim: disableAnim,
                      onTap: () => onSelect(entry.value),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
