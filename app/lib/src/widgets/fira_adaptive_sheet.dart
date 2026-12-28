// 2026 Liquid Glass 自适应弹层与铰链安全对话框原语：
// - 紧凑手机（compact）：圆角 Liquid Glass 底部抽屉（带抓手条、统一顶栏与 SafeArea）；
// - 平板 / 桌面 / 垂直铰链折叠屏（medium+ / vertical hinge）：
//   通过 DisplayFeatureSubScreen 严禁跨越物理铰链，默认呈右锚定悬浮玻璃侧边抽屉或居中玻璃对话框。

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../layout/adaptive_layout.dart';
import '../theme/theme.dart';
import 'fira_motion.dart';

/// Unified sheet / dialog header bar with title, optional subtitle, optional
/// leading icon, trailing actions, clean circular close button, and hairline divider.
class FiraSheetHeader extends StatelessWidget {
  const FiraSheetHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.extraSubtitle,
    this.leading,
    this.trailing,
    this.onClose,
    this.closeButtonKey,
    this.closeTooltip,
    this.showDivider = true,
    this.padding,
  });

  final String title;
  final String? subtitle;
  final Widget? extraSubtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onClose;
  final Key? closeButtonKey;
  final String? closeTooltip;
  final bool showDivider;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final platform = Theme.of(context).platform;
    final isTouch =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding:
              padding ??
              EdgeInsets.fromLTRB(
                FiraSpacing.lg,
                isTouch && onClose != null ? 3 : FiraSpacing.md,
                isTouch && onClose != null ? FiraSpacing.xs : FiraSpacing.md,
                isTouch && onClose != null ? 3 : FiraSpacing.md,
              ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: FiraSpacing.sm + 2),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.xxs),
                      Text(
                        subtitle!.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ],
                    if (extraSubtitle != null) ...[
                      const SizedBox(height: FiraSpacing.xxs),
                      extraSubtitle!,
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: FiraSpacing.sm),
                trailing!,
              ],
              if (onClose != null) ...[
                const SizedBox(width: FiraSpacing.xs + 2),
                Builder(
                  builder: (ctx) {
                    final platform = Theme.of(ctx).platform;
                    final isTouch =
                        platform == TargetPlatform.android ||
                        platform == TargetPlatform.iOS;
                    final hitDim = isTouch ? FiraSizes.touchTargetMin : 36.0;
                    return Tooltip(
                      message:
                          closeTooltip ??
                          MaterialLocalizations.of(ctx).closeButtonTooltip,
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          key: closeButtonKey,
                          onTap: onClose,
                          customBorder: const CircleBorder(),
                          child: SizedBox(
                            width: hitDim,
                            height: hitDim,
                            child: Center(
                              child: Container(
                                width: 30,
                                height: 30,
                                decoration: BoxDecoration(
                                  color: colors.surfaceVariant.withValues(
                                    alpha: isDark ? 0.72 : 0.88,
                                  ),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colors.hairlineBorder,
                                    width: 0.75,
                                  ),
                                ),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 17,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
        if (showDivider)
          Divider(height: 1, thickness: 0.75, color: colors.hairlineBorder),
      ],
    );
  }
}

/// Sticky bottom action footer for adaptive sheets & dialogs with hairline top divider.
class FiraSheetFooter extends StatelessWidget {
  const FiraSheetFooter({
    super.key,
    required this.children,
    this.leading,
    this.padding,
  });

  final List<Widget> children;
  final Widget? leading;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty && leading == null) return const SizedBox.shrink();
    final colors = context.firaColors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: 1, thickness: 0.75, color: colors.hairlineBorder),
        Padding(
          padding:
              padding ??
              const EdgeInsets.symmetric(
                horizontal: FiraSpacing.lg,
                vertical: FiraSpacing.md,
              ),
          child: Row(
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: FiraSpacing.sm),
              ],
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.xs,
                  children: children,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Liquid Glass 风格铰链安全对话框容器。
class FiraAdaptiveDialog extends StatelessWidget {
  const FiraAdaptiveDialog({
    super.key,
    this.title,
    this.titleText,
    this.subtitle,
    this.extraSubtitle,
    this.leading,
    this.headerTrailing,
    this.onClose,
    this.closeButtonKey,
    this.closeTooltip,
    required this.content,
    this.actions,
    this.footerLeading,
    this.maxWidth = 520,
    this.maxHeight,
    this.padding,
    this.contentPadding,
  });

  final Widget? title;
  final String? titleText;
  final String? subtitle;
  final Widget? extraSubtitle;
  final Widget? leading;
  final Widget? headerTrailing;
  final VoidCallback? onClose;
  final Key? closeButtonKey;
  final String? closeTooltip;
  final Widget content;
  final List<Widget>? actions;
  final Widget? footerLeading;
  final double maxWidth;
  final double? maxHeight;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colors = context.firaColors;
    final useStructuredChrome = titleText != null || onClose != null;
    final outerPadding = useStructuredChrome
        ? EdgeInsets.zero
        : (padding ?? const EdgeInsets.all(FiraSpacing.xl));

    return DisplayFeatureSubScreen(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.lg),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: maxHeight ?? double.infinity,
            ),
            child: Material(
              type: MaterialType.transparency,
              child: FiraGlassSurface(
                tier: FiraGlassTier.panel,
                enableDesktopBlur: true,
                showShadow: true,
                borderRadius: BorderRadius.circular(FiraRadius.panel),
                padding: outerPadding,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (titleText != null)
                      FiraSheetHeader(
                        title: titleText!,
                        subtitle: subtitle,
                        extraSubtitle: extraSubtitle,
                        leading: leading,
                        trailing: headerTrailing,
                        onClose: onClose,
                        closeButtonKey: closeButtonKey,
                        closeTooltip: closeTooltip,
                      )
                    else if (title != null) ...[
                      DefaultTextStyle.merge(
                        style: textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        child: title!,
                      ),
                      const SizedBox(height: FiraSpacing.md),
                    ],
                    Flexible(
                      child: contentPadding != null
                          ? Padding(padding: contentPadding!, child: content)
                          : content,
                    ),
                    if (actions != null && actions!.isNotEmpty)
                      if (useStructuredChrome)
                        FiraSheetFooter(
                          leading: footerLeading,
                          children: actions!,
                        )
                      else ...[
                        const SizedBox(height: FiraSpacing.lg),
                        Divider(
                          height: 1,
                          thickness: 0.75,
                          color: colors.hairlineBorder,
                        ),
                        const SizedBox(height: FiraSpacing.md),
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
  String? subtitle,
  Widget? headerLeading,
  Widget? headerTrailing,
  List<Widget>? actions,
  Widget? footerLeading,
  double sideSheetWidth = FiraSizes.adaptiveSideSheetWidth,
  double maxDialogWidth = 520,
  bool preferSideSheetOnWide = true,
  bool isScrollControlled = true,
  bool useSafeArea = true,
  bool barrierDismissible = true,
  bool showCloseButton = true,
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
        subtitle: subtitle,
        headerLeading: headerLeading,
        headerTrailing: headerTrailing,
        actions: actions,
        footerLeading: footerLeading,
        showCloseButton: showCloseButton && title != null,
        onClose: () => Navigator.of(sheetContext).maybePop(),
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
                  sideSheetWidth.clamp(320.0, 460.0),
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
                          subtitle: subtitle,
                          headerLeading: headerLeading,
                          headerTrailing: headerTrailing,
                          actions: actions,
                          footerLeading: footerLeading,
                          showCloseButton: showCloseButton,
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
      maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.86,
      titleText: title,
      subtitle: subtitle,
      leading: headerLeading,
      headerTrailing: headerTrailing,
      onClose: showCloseButton
          ? () => Navigator.of(dialogContext).maybePop()
          : null,
      closeButtonKey: const Key('fira_adaptive_sheet_close_btn'),
      actions: actions,
      footerLeading: footerLeading,
      content: builder(dialogContext),
    ),
  );
}

class _FiraGlassBottomSheetFrame extends StatelessWidget {
  const _FiraGlassBottomSheetFrame({
    super.key,
    this.title,
    this.subtitle,
    this.headerLeading,
    this.headerTrailing,
    this.actions,
    this.footerLeading,
    this.showCloseButton = false,
    this.onClose,
    required this.child,
  });

  final String? title;
  final String? subtitle;
  final Widget? headerLeading;
  final Widget? headerTrailing;
  final List<Widget>? actions;
  final Widget? footerLeading;
  final bool showCloseButton;
  final VoidCallback? onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        FiraSpacing.sm,
        FiraSpacing.md,
        FiraSpacing.sm,
        FiraSpacing.sm + viewInsets.bottom,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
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
                    subtitle: subtitle,
                    headerLeading: headerLeading,
                    headerTrailing: headerTrailing,
                    actions: actions,
                    footerLeading: footerLeading,
                    showCloseButton: showCloseButton,
                    onClose: onClose,
                    child: child,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FiraSheetChrome extends StatelessWidget {
  const _FiraSheetChrome({
    this.title,
    this.subtitle,
    this.headerLeading,
    this.headerTrailing,
    this.actions,
    this.footerLeading,
    this.onClose,
    this.showCloseButton = true,
    required this.child,
  });

  final String? title;
  final String? subtitle;
  final Widget? headerLeading;
  final Widget? headerTrailing;
  final List<Widget>? actions;
  final Widget? footerLeading;
  final VoidCallback? onClose;
  final bool showCloseButton;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hasHeader =
        title != null ||
        headerTrailing != null ||
        (showCloseButton && onClose != null);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasHeader)
          FiraSheetHeader(
            title: title ?? '',
            subtitle: subtitle,
            leading: headerLeading,
            trailing: headerTrailing,
            onClose: showCloseButton ? onClose : null,
            closeButtonKey: const Key('fira_adaptive_sheet_close_btn'),
          ),
        Flexible(child: child),
        if ((actions != null && actions!.isNotEmpty) || footerLeading != null)
          FiraSheetFooter(
            leading: footerLeading,
            children: actions ?? const [],
          ),
      ],
    );
  }
}
