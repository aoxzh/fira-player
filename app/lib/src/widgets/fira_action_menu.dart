// Generic adaptive action menu shared by pointer (desktop) and touch (mobile).
//
// Ported from lekis-music `action_menu.dart` using strictly `FiraColors` and
// `FiraSpacing` tokens (zero hardcoded `Color(0x...)`).

import 'package:material_ui/material_ui.dart';

import '../layout/tv_focus.dart';
import '../theme/tokens.dart';
import 'fira_adaptive_sheet.dart';
import 'fira_motion.dart';

/// Descriptor for a single action entry rendered in [showFiraActionList],
/// [showFiraPointerMenu], or [FiraActionMenuButton].
@immutable
class FiraMenuAction<T> {
  const FiraMenuAction(
    this.value,
    this.icon,
    this.label, {
    this.key,
    this.description,
    this.startsGroup = false,
    this.destructive = false,
    this.enabled = true,
    this.selected = false,
  });

  final T value;
  final IconData icon;
  final String label;
  final Key? key;
  final String? description;
  final bool startsGroup;
  final bool destructive;
  final bool enabled;
  final bool selected;

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final colors = context.firaColors;
    final foreground = !enabled
        ? theme.disabledColor
        : destructive
        ? colors.danger
        : colors.onSurface;
    final secondaryForeground = !enabled
        ? theme.disabledColor
        : destructive
        ? colors.danger.withValues(alpha: 0.85)
        : colors.onSurfaceVariant;
    final iconColor = !enabled
        ? theme.disabledColor
        : destructive
        ? colors.danger
        : colors.onSurfaceVariant;

    return Semantics(
      selected: selected ? true : null,
      child: Row(
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: FiraSpacing.md),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: foreground,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                if (description != null && description!.isNotEmpty)
                  Text(
                    description!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: secondaryForeground,
                    ),
                  ),
              ],
            ),
          ),
          if (selected) ...[
            const SizedBox(width: FiraSpacing.sm),
            Icon(Icons.check_rounded, color: colors.accent, size: 18),
          ],
        ],
      ),
    );
  }
}

bool _shouldPreferSheet(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  return context.uiProfile.isTouchFirst || width < 600;
}

List<PopupMenuEntry<T>> _buildPopupEntries<T>(
  List<FiraMenuAction<T>> actions, {
  ValueChanged<Future<Object?>>? onRoute,
}) => [
  for (final (index, action) in actions.indexed) ...[
    if (index > 0 && action.startsGroup) const PopupMenuDivider(),
    PopupMenuItem<T>(
      key: action.key,
      enabled: action.enabled,
      value: action.value,
      child: Builder(
        builder: (entryContext) {
          final route = ModalRoute.of(entryContext);
          if (route != null) {
            onRoute?.call(route.completed);
          }
          return action._buildContent(entryContext);
        },
      ),
    ),
  ],
];

/// Presents [actions] inside a touch-friendly modal sheet using Fira's
/// adaptive glass surface chrome.
Future<T?> showFiraActionList<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  Widget? artwork,
  required List<FiraMenuAction<T>> actions,
}) {
  return showFiraAdaptiveSheet<T>(
    context: context,
    title: title,
    subtitle: subtitle,
    headerLeading: artwork != null
        ? ExcludeSemantics(
            child: SizedBox.square(dimension: 40, child: artwork),
          )
        : null,
    preferSideSheetOnWide: false,
    builder: (sheetContext) {
      final colors = sheetContext.firaColors;
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.68,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xs),
          children: [
            for (final (index, action) in actions.indexed) ...[
              if (index > 0 && action.startsGroup)
                Divider(
                  height: FiraSpacing.md,
                  indent: FiraSpacing.lg,
                  endIndent: FiraSpacing.lg,
                  color: colors.hairlineBorder,
                ),
              Semantics(
                button: true,
                enabled: action.enabled,
                child: InkWell(
                  key: action.key,
                  onTap: action.enabled
                      ? () => Navigator.of(sheetContext).pop(action.value)
                      : null,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: FiraSizes.touchTargetMin,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.lg,
                        vertical: FiraSpacing.sm,
                      ),
                      child: action._buildContent(sheetContext),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// Presents a pointer-triggered popup menu anchored at global [position].
Future<T?> showFiraPointerMenu<T>(
  BuildContext context,
  Offset position,
  List<FiraMenuAction<T>> actions,
) => _showPopupMenu<T>(
  context,
  actions,
  (overlay) => overlay.globalToLocal(position) & Size.zero,
);

Future<T?> _showPopupMenu<T>(
  BuildContext context,
  List<FiraMenuAction<T>> actions,
  Rect Function(RenderBox overlay) anchor,
) async {
  final overlayState = Navigator.of(context).overlay;
  if (overlayState == null) return null;
  final overlay = overlayState.context.findRenderObject() as RenderBox?;
  if (overlay == null) return null;
  final colors = context.firaColors;
  Future<Object?>? dismissed;
  final initialRect = RelativeRect.fromRect(
    anchor(overlay),
    Offset.zero & overlay.size,
  );
  final value = await showMenu<T>(
    context: context,
    color: colors.surfaceElevated,
    elevation: FiraGlassTokens.floatingElevation,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(FiraRadius.control),
      side: BorderSide(color: colors.hairlineBorder),
    ),
    positionBuilder: (_, _) => context.mounted && overlay.attached
        ? RelativeRect.fromRect(anchor(overlay), Offset.zero & overlay.size)
        : initialRect,
    popUpAnimationStyle: AnimationStyle(
      duration: FiraMotion.resolveDuration(context, FiraDurations.fast),
      reverseDuration: FiraMotion.resolveDuration(context, FiraDurations.micro),
    ),
    items: _buildPopupEntries(actions, onRoute: (future) => dismissed = future),
  );
  await dismissed;
  return value;
}

/// Adaptive overflow/action trigger button: opens a pointer popup menu on
/// desktop/wide screens and a touch-friendly modal bottom sheet on mobile.
class FiraActionMenuButton<T> extends StatelessWidget {
  const FiraActionMenuButton({
    super.key,
    required this.title,
    this.subtitle,
    required this.tooltip,
    required this.actions,
    required this.onSelected,
    this.compact = false,
    this.enabled = true,
    this.artwork,
    this.child,
    this.triggerIcon,
    this.icon = Icons.more_horiz_rounded,
  });

  final String title;
  final String? subtitle;
  final String tooltip;
  final List<FiraMenuAction<T>> Function() actions;
  final ValueChanged<T> onSelected;
  final bool compact;
  final bool enabled;
  final Widget? artwork;
  final IconData icon;
  final Widget? child;
  final Widget? triggerIcon;

  Future<void> _open(BuildContext context) async {
    if (!enabled) return;
    final items = actions();
    if (items.isEmpty) return;
    final preferSheet = _shouldPreferSheet(context);
    if (preferSheet && MediaQuery.viewInsetsOf(context).bottom > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    final button = context.findRenderObject() as RenderBox?;
    final T? value;
    if (preferSheet || button == null) {
      value = await showFiraActionList<T>(
        context,
        title: title,
        subtitle: subtitle,
        artwork: artwork,
        actions: items,
      );
    } else {
      final initialButtonRect =
          button.localToGlobal(Offset.zero, ancestor: null);
      value = await _showPopupMenu<T>(context, items, (overlay) {
        if (button.attached) {
          final bottomLeft = button.localToGlobal(
            Offset(0, button.size.height),
            ancestor: overlay,
          );
          return bottomLeft & Size(button.size.width, 0);
        }
        return overlay.globalToLocal(initialButtonRect) & Size.zero;
      });
    }
    if (context.mounted && value != null) {
      onSelected(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final isTouch = context.uiProfile.isTouchFirst;
    final glyph =
        triggerIcon ??
        Icon(
          icon,
          size: compact ? 18 : 20,
          color: enabled
              ? colors.onSurfaceVariant
              : colors.onSurfaceVariant.withValues(alpha: 0.45),
        );
    final constraints = compact && !isTouch
        ? const BoxConstraints.tightFor(width: 36, height: 36)
        : isTouch
        ? const BoxConstraints(
            minWidth: FiraSizes.touchTargetMin,
            minHeight: FiraSizes.touchTargetMin,
          )
        : null;

    if (child != null) {
      return Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: enabled ? () => _open(context) : null,
          borderRadius: BorderRadius.circular(FiraRadius.sm),
          child: child,
        ),
      );
    }
    return IconButton(
      tooltip: tooltip,
      icon: glyph,
      constraints: constraints,
      padding: compact && !isTouch ? EdgeInsets.zero : null,
      onPressed: enabled ? () => _open(context) : null,
    );
  }
}
