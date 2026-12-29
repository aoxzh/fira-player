// Liquid Glass real-time progress UI for Source Import/Scan & Metadata Scraping.
//
// Strictly follows design/UI_DESIGN_SPEC.md:
// - L2 Floating Liquid Glass (`FiraGlassSurface`) on shell overlay, never nested glass;
// - Zero hardcoded `Color(0x...)`, exclusively `context.firaColors` & `Theme.of(context)`;
// - Zero `zh ?` / `isZh ?` ternaries, 4-locale localized strings & ARB keys;
// - Cooperative Cancel button on active tasks & Retry / View Error on failed tasks.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/task_progress_provider.dart';
import '../layout/adaptive_layout.dart';
import '../layout/tv_focus.dart';
import '../theme/theme.dart';
import 'fira_task_progress_rows.dart';

export 'fira_task_progress_rows.dart'
    show FiraSourceInlineScanProgress, showTaskProgressErrorDialog;

/// Global overlay mounted inside [FiraAppShell] so scan & metadata progress
/// remains visible across Home, Library, Detail, Sources, and every tab.
class FiraTaskProgressOverlay extends ConsumerWidget {
  const FiraTaskProgressOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(firaTaskProgressProvider);
    final adaptive = FiraAdaptiveInfo.of(context);
    final isCompactMobile =
        !context.uiProfile.isTv && adaptive.widthClass < WindowWidthClass.medium;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    if (!progress.hasVisibleTask) {
      return const SizedBox.shrink();
    }

    final notifier = ref.read(firaTaskProgressProvider.notifier);
    final banner = FiraTaskProgressBanner(
      state: progress,
      compact: isCompactMobile,
      onToggleCollapse: notifier.toggleCollapsed,
      onDismiss: notifier.dismiss,
      onCancelScan: () => unawaited(notifier.cancelScan()),
      onCancelEnrich: () => unawaited(notifier.cancelEnrich()),
      onRetryScan: notifier.retryScan,
      onRetryEnrich: notifier.retryEnrich,
    );

    if (isCompactMobile) {
      final mobileBottom =
          FiraSizes.floatingNavHeight +
          FiraSizes.floatingNavMargin * 2 +
          FiraSpacing.sm +
          bottomInset;
      return Positioned(
        left: FiraSpacing.lg,
        right: FiraSpacing.lg,
        bottom: mobileBottom,
        child: banner,
      );
    }

    return Positioned(
      right: FiraSpacing.xl,
      bottom: FiraSpacing.xl + bottomInset,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: banner,
      ),
    );
  }
}

/// Non-intrusive Liquid Glass floating/docked progress banner supporting
/// concurrent Source Scan & Metadata Scraping progress bars.
class FiraTaskProgressBanner extends StatelessWidget {
  const FiraTaskProgressBanner({
    super.key,
    required this.state,
    this.compact = false,
    this.onToggleCollapse,
    this.onDismiss,
    this.onCancelScan,
    this.onCancelEnrich,
    this.onRetryScan,
    this.onRetryEnrich,
    this.onViewScanError,
    this.onViewEnrichError,
  });

  final FiraTaskProgressState state;
  final bool compact;
  final VoidCallback? onToggleCollapse;
  final VoidCallback? onDismiss;
  final VoidCallback? onCancelScan;
  final VoidCallback? onCancelEnrich;
  final VoidCallback? onRetryScan;
  final VoidCallback? onRetryEnrich;
  final VoidCallback? onViewScanError;
  final VoidCallback? onViewEnrichError;

  @override
  Widget build(BuildContext context) {
    if (!state.hasVisibleTask) return const SizedBox.shrink();
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    if (state.collapsed) {
      return _buildCollapsedPill(context, locale, colors, textTheme);
    }

    final showScan = state.scan.isVisible;
    final showEnrich = state.enrich.isVisible;

    return Semantics(
      liveRegion: true,
      container: true,
      label: tpLoc4(
        locale,
        en: 'Background library tasks',
        zhHans: '片库后台任务进度',
        zhHant: '片庫背景任務進度',
        ja: 'ライブラリのバックグラウンド進行状況',
      ),
      child: Material(
        type: MaterialType.transparency,
        child: FiraGlassSurface(
          key: const Key('fira_task_progress_banner'),
          tier: FiraGlassTier.panel,
          enableDesktopBlur: true,
          showSpecularRim: true,
          showShadow: true,
          borderRadius: BorderRadius.circular(FiraRadius.card),
          padding: EdgeInsets.all(compact ? FiraSpacing.md : FiraSpacing.md + 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showScan)
                ScanProgressRow(
                  scan: state.scan,
                  locale: locale,
                  onCancel: state.scan.active ? onCancelScan : null,
                  onRetry: state.scan.isError ? onRetryScan : null,
                  onViewError: state.scan.isError
                      ? (onViewScanError ??
                            () => unawaited(
                              showTaskProgressErrorDialog(
                                context,
                                title: state.scan.sourceName.isNotEmpty
                                    ? state.scan.sourceName
                                    : tpLoc4(
                                        locale,
                                        en: 'Scan Failed',
                                        zhHans: '扫描失败',
                                        zhHant: '掃描失敗',
                                        ja: 'スキャン失敗',
                                      ),
                                errorText: state.scan.error ?? '',
                                onRetry: onRetryScan,
                              ),
                            ))
                      : null,
                  trailingControls: _BannerControls(
                    collapsed: false,
                    locale: locale,
                    onToggleCollapse: onToggleCollapse,
                    onDismiss: onDismiss,
                  ),
                ),
              if (showScan && showEnrich)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: FiraSpacing.md),
                  child: Divider(height: 1, color: colors.hairlineBorder),
                ),
              if (showEnrich)
                EnrichProgressRow(
                  enrich: state.enrich,
                  locale: locale,
                  onCancel: state.enrich.active ? onCancelEnrich : null,
                  onRetry: state.enrich.isError ? onRetryEnrich : null,
                  onViewError: state.enrich.isError
                      ? (onViewEnrichError ??
                            () => unawaited(
                              showTaskProgressErrorDialog(
                                context,
                                title: tpLoc4(
                                  locale,
                                  en: 'Metadata Scraping Failed',
                                  zhHans: '元数据刮削失败',
                                  zhHant: '中繼資料刮削失敗',
                                  ja: 'メタデータ取得失敗',
                                ),
                                errorText: state.enrich.error ?? '',
                                onRetry: onRetryEnrich,
                              ),
                            ))
                      : null,
                  trailingControls: showScan
                      ? null
                      : _BannerControls(
                          collapsed: false,
                          locale: locale,
                          onToggleCollapse: onToggleCollapse,
                          onDismiss: onDismiss,
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCollapsedPill(
    BuildContext context,
    Locale locale,
    FiraColors colors,
    TextTheme textTheme,
  ) {
    final parts = <String>[];
    if (state.scan.isVisible) {
      final pct = state.scan.percent;
      parts.add(
        pct != null
            ? tpLoc4(
                locale,
                en: 'Scan $pct%',
                zhHans: '扫描 $pct%',
                zhHant: '掃描 $pct%',
                ja: 'スキャン $pct%',
              )
            : tpLoc4(
                locale,
                en: 'Scanning…',
                zhHans: '正在扫描…',
                zhHant: '正在掃描…',
                ja: 'スキャン中…',
              ),
      );
    }
    if (state.enrich.isVisible) {
      final pct = state.enrich.percent;
      parts.add(
        pct != null
            ? tpLoc4(
                locale,
                en: 'Metadata $pct%',
                zhHans: '元数据 $pct%',
                zhHant: '中繼資料 $pct%',
                ja: 'メタデータ $pct%',
              )
            : tpLoc4(
                locale,
                en: 'Scraping…',
                zhHans: '刮削中…',
                zhHant: '刮削中…',
                ja: '取得中…',
              ),
      );
    }
    final isDoneOnly = !state.hasActiveTask;
    final hasError = state.scan.isError || state.enrich.isError;
    return Material(
      type: MaterialType.transparency,
      child: FiraGlassSurface(
        key: const Key('task_progress_collapsed_pill'),
        tier: FiraGlassTier.pill,
        enableDesktopBlur: true,
        showSpecularRim: true,
        showShadow: true,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.md,
          vertical: FiraSpacing.xs + 2,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasError)
              Icon(Icons.error_outline_rounded, size: 16, color: colors.danger)
            else if (isDoneOnly)
              Icon(Icons.check_circle_rounded, size: 16, color: colors.success)
            else
              SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.accent,
                ),
              ),
            const SizedBox(width: FiraSpacing.sm),
            Flexible(
              child: Text(
                parts.join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: kTaskProgressTabularFigures,
                ),
              ),
            ),
            const SizedBox(width: FiraSpacing.xs),
            _BannerControls(
              collapsed: true,
              locale: locale,
              onToggleCollapse: onToggleCollapse,
              onDismiss: onDismiss,
            ),
          ],
        ),
      ),
    );
  }
}

class _BannerControls extends StatelessWidget {
  const _BannerControls({
    required this.collapsed,
    required this.locale,
    this.onToggleCollapse,
    this.onDismiss,
  });

  final bool collapsed;
  final Locale locale;
  final VoidCallback? onToggleCollapse;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final platform = Theme.of(context).platform;
    final isTouch =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final minHit = isTouch ? FiraSizes.touchTargetMin : 36.0;
    final hitConstraints = BoxConstraints(minWidth: minHit, minHeight: minHit);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onToggleCollapse != null)
          IconButton(
            key: const Key('task_progress_toggle_collapse_btn'),
            tooltip: collapsed
                ? tpLoc4(
                    locale,
                    en: 'Expand progress',
                    zhHans: '展开进度',
                    zhHant: '展開進度',
                    ja: '進捗を展開',
                  )
                : tpLoc4(
                    locale,
                    en: 'Collapse progress',
                    zhHans: '收起进度',
                    zhHant: '收合進度',
                    ja: '進捗を折りたたむ',
                  ),
            onPressed: onToggleCollapse,
            padding: const EdgeInsets.all(4),
            constraints: hitConstraints,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              collapsed
                  ? Icons.expand_less_rounded
                  : Icons.expand_more_rounded,
              size: 18,
              color: colors.onSurfaceVariant,
            ),
          ),
        if (onDismiss != null)
          IconButton(
            key: const Key('task_progress_dismiss_btn'),
            tooltip: tpLoc4(
              locale,
              en: 'Hide progress',
              zhHans: '隐藏进度条',
              zhHant: '隱藏進度條',
              ja: '進行状況バーを閉じる',
            ),
            onPressed: onDismiss,
            padding: const EdgeInsets.all(4),
            constraints: hitConstraints,
            visualDensity: VisualDensity.compact,
            icon: Icon(
              Icons.close_rounded,
              size: 16,
              color: colors.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}
