// Settings search reveal & finite pulse-highlight wrapper.
//
// Ported from lekis-music `settings_reveal.dart` with smooth scroll-into-view,
// a finite single-shot accent pulse border/glow, reduced-motion respect, and
// deterministic controller/animation disposal.

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'settings_search_index.dart';

/// Compact Settings search input paired with match count badge and reveal chips.
class SettingsQuickSearchBar extends StatelessWidget {
  const SettingsQuickSearchBar({
    super.key,
    required this.controller,
    required this.langCode,
    required this.isFiltering,
    required this.visibleSectionCount,
    required this.revealTargets,
    required this.onQueryChanged,
    required this.onClear,
    required this.onSelectTarget,
  });

  final TextEditingController controller;
  final String langCode;
  final bool isFiltering;
  final int visibleSectionCount;
  final List<(String keyId, String label, VoidCallback onJump)> revealTargets;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClear;
  final ValueChanged<VoidCallback> onSelectTarget;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('settings_quick_search_field'),
            controller: controller,
            onChanged: onQueryChanged,
            decoration: InputDecoration(
              hintText: settingsQuickSearchHint(langCode),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 19,
                color: isFiltering ? colors.accent : colors.onSurfaceVariant,
              ),
              suffixIcon: isFiltering
                  ? IconButton(
                      key: const Key('settings_quick_search_clear_btn'),
                      tooltip: settingsQuickSearchResetLabel(langCode),
                      onPressed: onClear,
                      icon: const Icon(Icons.close_rounded, size: 18),
                    )
                  : null,
            ),
          ),
          if (isFiltering) ...[
            const SizedBox(height: FiraSpacing.xs + 2),
            Row(
              children: [
                FiraMetaTag(
                  label: settingsQuickSearchCountLabel(
                    langCode,
                    visibleSectionCount,
                  ),
                  tone: visibleSectionCount > 0
                      ? FiraMetaTagTone.accent
                      : FiraMetaTagTone.neutral,
                ),
                const Spacer(),
                TextButton(
                  onPressed: onClear,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(settingsQuickSearchResetLabel(langCode)),
                ),
              ],
            ),
            if (visibleSectionCount > 0 && revealTargets.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.xs),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  for (final target in revealTargets)
                    ActionChip(
                      key: Key('settings_reveal_chip_${target.$1}'),
                      label: Text(target.$2),
                      onPressed: () => onSelectTarget(target.$3),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Empty-state card shown when a Settings search query matches zero sections.
class SettingsQuickSearchEmptyCard extends StatelessWidget {
  const SettingsQuickSearchEmptyCard({
    super.key,
    required this.langCode,
    required this.query,
    required this.onClear,
  });

  final String langCode;
  final String query;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return FiraSurfaceCard(
      key: const Key('settings_quick_search_empty'),
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.xl,
        vertical: FiraSpacing.xl + 4,
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.manage_search_rounded,
              size: 34,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(height: FiraSpacing.sm),
            Text(
              settingsQuickSearchEmptyTitle(langCode, query),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              settingsQuickSearchEmptyBody(langCode),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: FiraSpacing.md),
            OutlinedButton.icon(
              onPressed: onClear,
              icon: const Icon(Icons.close_rounded, size: 16),
              label: Text(settingsQuickSearchResetLabel(langCode)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Broadcasts a requested reveal target key down the Settings widget subtree.
class SettingsReveal extends InheritedWidget {
  const SettingsReveal({
    super.key,
    required this.target,
    required this.request,
    required super.child,
  });

  final Key? target;
  final Object? request;

  /// Wraps [child] so it scrolls into view and pulses when [target] matches.
  static Widget control(BuildContext context, Widget child, {Key? key}) {
    final reveal = context.dependOnInheritedWidgetOfExactType<SettingsReveal>();
    final matchKey = key ?? child.key;
    if (reveal == null ||
        reveal.target == null ||
        reveal.request == null ||
        reveal.target != matchKey) {
      return child;
    }
    return _RevealedPulse(
      key: ObjectKey(reveal.request),
      child: child,
    );
  }

  @override
  bool updateShouldNotify(SettingsReveal oldWidget) =>
      target != oldWidget.target || request != oldWidget.request;
}

/// Declarative wrapper identifying a settings section or tile that can be
/// revealed from search results.
class SettingsRevealTarget extends StatelessWidget {
  const SettingsRevealTarget({
    super.key,
    required this.targetKey,
    required this.child,
  });

  final Key targetKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SettingsReveal.control(context, child, key: targetKey);
  }
}

class _RevealedPulse extends StatefulWidget {
  const _RevealedPulse({super.key, required this.child});

  final Widget child;

  @override
  State<_RevealedPulse> createState() => _RevealedPulseState();
}

class _RevealedPulseState extends State<_RevealedPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curved;
  late final Animation<double> _intensity;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _curved = CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
    _intensity = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 20),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.35), weight: 25),
      TweenSequenceItem(tween: Tween(begin: 0.35, end: 0.85), weight: 20),
      TweenSequenceItem(tween: Tween(begin: 0.85, end: 0.0), weight: 35),
    ]).animate(_curved);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final disableAnim = MediaQuery.disableAnimationsOf(context);
      Scrollable.ensureVisible(
        context,
        alignment: 0.18,
        duration: disableAnim ? Duration.zero : FiraDurations.normal,
        curve: Curves.easeOutCubic,
      );
      if (!disableAnim) {
        _controller.forward(from: 0);
      }
    });
  }

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final radius = BorderRadius.circular(FiraRadius.card);
    if (disableAnim) {
      return DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: colors.accent.withValues(alpha: 0.72),
            width: 1.5,
          ),
        ),
        child: widget.child,
      );
    }

    return AnimatedBuilder(
      animation: _intensity,
      child: widget.child,
      builder: (context, child) {
        final alpha = _intensity.value;
        if (alpha <= 0.001) return child!;
        return DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: radius,
            color: colors.accent.withValues(alpha: alpha * 0.07),
            border: Border.all(
              color: colors.accent.withValues(alpha: alpha * 0.90),
              width: 1.5,
            ),
          ),
          child: child,
        );
      },
    );
  }
}
