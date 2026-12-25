// 2026 Liquid Glass 自适应弹层与铰链安全对话框原语：
// - 紧凑手机（compact）：圆角 Liquid Glass 底部抽屉（带抓手条与 SafeArea）；
// - 平板 / 桌面 / 垂直铰链折叠屏（medium+ / vertical hinge）：
//   通过 DisplayFeatureSubScreen 严禁跨越物理铰链，默认呈右锚定悬浮玻璃侧边抽屉或居中玻璃对话框。

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../layout/adaptive_layout.dart';
import '../theme/theme.dart';
import 'fira_motion.dart';

/// Liquid Glass 风格铰链安全对话框容器。
class FiraAdaptiveDialog extends StatelessWidget {
  const FiraAdaptiveDialog({
    super.key,
    this.title,
    required this.content,
    this.actions,
    this.maxWidth = 520,
    this.padding = const EdgeInsets.all(FiraSpacing.xl),
  });

  final Widget? title;
  final Widget content;
  final List<Widget>? actions;
  final double maxWidth;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return DisplayFeatureSubScreen(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.lg),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Material(
              type: MaterialType.transparency,
              child: FiraGlassSurface(
                tier: FiraGlassTier.panel,
                enableDesktopBlur: true,
                showShadow: true,
                borderRadius: BorderRadius.circular(FiraRadius.panel),
                padding: padding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (title != null) ...[
                      DefaultTextStyle.merge(
                        style: textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        child: title!,
                      ),
                      const SizedBox(height: FiraSpacing.md),
                    ],
                    Flexible(child: content),
                    if (actions != null && actions!.isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.lg),
                      Wrap(
                        alignment: WrapAlignment.end,
                        spacing: FiraSpacing.sm,
                        runSpacing: FiraSpacing.sm,
                        children: actions!,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 弹出铰链安全 Liquid Glass 对话框（自动包裹 `DisplayFeatureSubScreen`，绝不横跨折叠屏铰链）。
Future<T?> showFiraAdaptiveDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  String? barrierLabel,
  Offset? anchorPoint,
}) {
  final colors = context.firaColors;
  final duration = FiraMotion.resolveDuration(context, FiraDurations.normal);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel:
        barrierLabel ??
        MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: colors.scrim.withValues(alpha: 0.56),
    transitionDuration: duration,
    anchorPoint: anchorPoint,
    pageBuilder: (dialogContext, _, _) => DisplayFeatureSubScreen(
      anchorPoint: anchorPoint,
      child: builder(dialogContext),
    ),
    transitionBuilder: (dialogContext, animation, _, child) {
      if (FiraMotion.reduceMotionOf(dialogContext)) return child;
      final fade = CurvedAnimation(
        parent: animation,
        curve: FiraSprings.fastEffectsCurve,
        reverseCurve: FiraCurves.exit,
      );
      final scale = Tween<double>(begin: 0.94, end: 1.0).animate(
        CurvedAnimation(
          parent: animation,
          curve: FiraSprings.defaultSpatialCurve,
          reverseCurve: FiraCurves.exit,
        ),
      );
      return FadeTransition(
        opacity: fade,
        child: ScaleTransition(scale: scale, child: child),
      );
    },
  );
}

/// 响应式 Liquid Glass 弹层：
/// - `compact` 窄屏（无垂直铰链）：圆角玻璃底部抽屉；
/// - `expanded+` 或垂直铰链折叠屏（且 `preferSideSheetOnWide == true`）：
///   右锚定悬浮玻璃侧边抽屉（`DisplayFeatureSubScreen` 保护，避免跨越物理铰链）；
/// - `medium` 展平平板或 `preferSideSheetOnWide == false`：居中玻璃对话框。
Future<T?> showFiraAdaptiveSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String? title,
  List<Widget>? actions,
  double sideSheetWidth = FiraSizes.adaptiveSideSheetWidth,
  double maxDialogWidth = 520,
  bool preferSideSheetOnWide = true,
  bool isScrollControlled = true,
  bool useSafeArea = true,
  bool barrierDismissible = true,
  Offset? anchorPoint,
}) {
  final adaptive = FiraAdaptiveInfo.of(context);

  // 1. Compact phone -> Rounded Liquid Glass bottom sheet
  if (!adaptive.isTabletOrFoldable) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      useSafeArea: useSafeArea,
      isDismissible: barrierDismissible,
      enableDrag: barrierDismissible,
      backgroundColor: Colors.transparent,
      barrierColor: context.firaColors.scrim.withValues(alpha: 0.54),
      builder: (sheetContext) => _FiraGlassBottomSheetFrame(
        key: const Key('fira_adaptive_bottom_sheet'),
        title: title,
        actions: actions,
        child: builder(sheetContext),
      ),
    );
  }

  // 2. Expanded / Large / Vertical-hinge Foldable -> Right-anchored Floating Glass Side Sheet
  if (preferSideSheetOnWide &&
      (adaptive.isExpandedOrLarger || adaptive.hasVerticalHinge)) {
    final colors = context.firaColors;
    final duration = FiraMotion.resolveDuration(context, FiraDurations.normal);
    // 默认停靠右半屏，防止折叠屏居中跨越铰链。
    final effectiveAnchor =
        anchorPoint ??
        (adaptive.hasVerticalHinge
            ? Offset(adaptive.size.width * 0.75, adaptive.size.height * 0.5)
            : null);

    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: colors.scrim.withValues(alpha: 0.48),
      transitionDuration: duration,
      anchorPoint: effectiveAnchor,
      pageBuilder: (dialogContext, _, _) => DisplayFeatureSubScreen(
        anchorPoint: effectiveAnchor,
        child: SafeArea(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: LayoutBuilder(
              builder: (ctx, constraints) {
                final clampedWidth = math.min(
                  sideSheetWidth.clamp(320.0, 440.0),
                  math.max(260.0, constraints.maxWidth - FiraSpacing.xl),
                );
                return Padding(
                  padding: const EdgeInsets.all(FiraSpacing.lg),
                  child: SizedBox(
                    width: clampedWidth,
                    height: double.infinity,
                    child: Material(
                      key: const Key('fira_adaptive_side_sheet'),
                      type: MaterialType.transparency,
                      child: FiraGlassSurface(
                        tier: FiraGlassTier.panel,
                        enableDesktopBlur: true,
                        showShadow: true,
                        borderRadius: BorderRadius.circular(FiraRadius.panel),
                        child: _FiraSheetChrome(
                          title: title,
                          actions: actions,
                          onClose: () => Navigator.of(ctx).maybePop(),
                          child: builder(ctx),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
      transitionBuilder: (dialogContext, animation, _, child) {
        if (FiraMotion.reduceMotionOf(dialogContext)) return child;
        final slide = Tween<Offset>(
          begin: const Offset(0.14, 0),
          end: Offset.zero,
        ).animate(
          CurvedAnimation(
            parent: animation,
            curve: FiraSprings.defaultSpatialCurve,
            reverseCurve: FiraCurves.exit,
          ),
        );
        final fade = CurvedAnimation(
          parent: animation,
          curve: FiraSprings.fastEffectsCurve,
          reverseCurve: FiraCurves.exit,
        );
        return FadeTransition(
          opacity: fade,
          child: SlideTransition(position: slide, child: child),
        );
      },
    );
  }

  // 3. Medium flat tablet or dialog-preferred -> Hinge-safe centered Liquid Glass dialog
  return showFiraAdaptiveDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    anchorPoint: anchorPoint,
    builder: (dialogContext) => FiraAdaptiveDialog(
      key: const Key('fira_adaptive_dialog_sheet'),
      maxWidth: maxDialogWidth,
      title: title != null ? Text(title) : null,
      actions: actions,
      content: builder(dialogContext),
    ),
  );
}

class _FiraGlassBottomSheetFrame extends StatelessWidget {
  const _FiraGlassBottomSheetFrame({
    super.key,
    this.title,
    this.actions,
    required this.child,
  });

  final String? title;
  final List<Widget>? actions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        FiraSpacing.sm,
        FiraSpacing.md,
        FiraSpacing.sm,
        FiraSpacing.sm + viewInsets.bottom,
      ),
      child: FiraGlassSurface(
        tier: FiraGlassTier.panel,
        enableDesktopBlur: true,
        showShadow: true,
        borderRadius: BorderRadius.circular(FiraRadius.panel),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: FiraSpacing.sm + 2),
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.onSurfaceVariant.withValues(
                      alpha: Theme.of(context).brightness == Brightness.dark
                          ? 0.36
                          : 0.28,
                    ),
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                  ),
                ),
              ),
              Flexible(
                child: _FiraSheetChrome(
                  title: title,
                  actions: actions,
                  showCloseButton: false,
                  child: child,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FiraSheetChrome extends StatelessWidget {
  const _FiraSheetChrome({
    this.title,
    this.actions,
    this.onClose,
    this.showCloseButton = true,
    required this.child,
  });

  final String? title;
  final List<Widget>? actions;
  final VoidCallback? onClose;
  final bool showCloseButton;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final hasHeader = title != null || (showCloseButton && onClose != null);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasHeader)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.lg + 4,
              FiraSpacing.md,
              FiraSpacing.md,
              FiraSpacing.sm,
            ),
            child: Row(
              children: [
                if (title != null)
                  Expanded(
                    child: Text(
                      title!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  )
                else
                  const Spacer(),
                if (showCloseButton && onClose != null)
                  IconButton(
                    key: const Key('fira_adaptive_sheet_close_btn'),
                    visualDensity: VisualDensity.compact,
                    onPressed: onClose,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        if (hasHeader) Divider(height: 1, color: colors.hairlineBorder),
        Flexible(child: child),
        if (actions != null && actions!.isNotEmpty) ...[
          Divider(height: 1, color: colors.hairlineBorder),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.lg,
              vertical: FiraSpacing.md,
            ),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.sm,
              children: actions!,
            ),
          ),
        ],
      ],
    );
  }
}
