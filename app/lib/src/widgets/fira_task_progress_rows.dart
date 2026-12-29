// Progress row widgets, inline source scan bar, and error detail dialog
// extracted from [fira_task_progress_banner.dart] for clean modularization.

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../bridge/task_progress_provider.dart';
import '../l10n/generated/app_localizations.dart';
import '../shared/locale_text.dart';
import '../theme/theme.dart';
import 'fira_adaptive_sheet.dart';

String tpLoc4(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => FiraLocaleText.resolve(
  locale,
  en: en,
  zhHans: zhHans,
  zhHant: zhHant,
  ja: ja,
);

const List<FontFeature> kTaskProgressTabularFigures = [
  FontFeature.tabularFigures(),
];

/// Opens an adaptive error detail dialog for failed background scan/enrich tasks.
Future<void> showTaskProgressErrorDialog(
  BuildContext context, {
  required String title,
  required String errorText,
  VoidCallback? onRetry,
}) {
  final cleaned = errorText.trim();
  if (cleaned.isEmpty) return Future<void>.value();
  return showFiraAdaptiveDialog<void>(
    context: context,
    builder: (ctx) {
      final l10n = Localizations.of<AppLocalizations>(ctx, AppLocalizations);
      final locale = Localizations.localeOf(ctx);
      final colors = ctx.firaColors;
      return FiraAdaptiveDialog(
        key: const Key('task_progress_error_dialog'),
        maxWidth: 500,
        titleText: l10n?.taskBannerErrorDialogTitle ?? title,
        subtitle: title,
        leading: Icon(
          Icons.error_outline_rounded,
          size: 20,
          color: colors.danger,
        ),
        closeTooltip: l10n?.connectClose ?? 'Close',
        content: SingleChildScrollView(
          padding: const EdgeInsets.all(FiraSpacing.lg),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(FiraSpacing.md),
            decoration: BoxDecoration(
              color: colors.surfaceVariant,
              borderRadius: BorderRadius.circular(FiraRadius.control),
              border: Border.all(color: colors.danger.withValues(alpha: 0.35)),
            ),
            child: SelectableText(
              cleaned,
              key: const Key('task_progress_error_selectable'),
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                color: colors.onSurface,
                height: 1.45,
              ),
            ),
          ),
        ),
        actions: [
          TextButton.icon(
            key: const Key('task_progress_error_copy_btn'),
            onPressed: () {
              unawaited(Clipboard.setData(ClipboardData(text: cleaned)));
              ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
                SnackBar(
                  content: Text(
                    l10n?.sourcesErrorCopied ??
                        tpLoc4(
                          locale,
                          en: 'Error details copied to clipboard',
                          zhHans: '已复制错误详情到剪贴板',
                          zhHant: '已複製錯誤詳情到剪貼簿',
                          ja: 'エラー詳細をクリップボードにコピーしました',
                        ),
                  ),
                ),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: Text(l10n?.sourcesCopyErrorBtn ?? 'Copy Error'),
          ),
          if (onRetry != null)
            FilledButton.tonalIcon(
              key: const Key('task_progress_error_dialog_retry_btn'),
              onPressed: () {
                Navigator.of(ctx).pop();
                onRetry();
              },
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(l10n?.taskBannerRetryBtn ?? 'Retry'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n?.connectClose ?? 'Close'),
          ),
        ],
      );
    },
  );
}

class FailedTaskActionsRow extends StatelessWidget {
  const FailedTaskActionsRow({
    super.key,
    required this.retryKey,
    required this.viewErrorKey,
    required this.locale,
    this.onRetry,
    this.onViewError,
  });

  final Key retryKey;
  final Key viewErrorKey;
  final Locale locale;
  final VoidCallback? onRetry;
  final VoidCallback? onViewError;

  @override
  Widget build(BuildContext context) {
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final colors = context.firaColors;
    final retryLabel =
        l10n?.taskBannerRetryBtn ??
        tpLoc4(locale, en: 'Retry', zhHans: '重试', zhHant: '重試', ja: '再試行');
    final viewErrorLabel =
        l10n?.taskBannerViewErrorBtn ??
        tpLoc4(
          locale,
          en: 'View Error',
          zhHans: '查看错误',
          zhHant: '檢視錯誤',
          ja: 'エラー詳細',
        );

    return Padding(
      padding: const EdgeInsets.only(top: FiraSpacing.xs + 2),
      child: Wrap(
        spacing: FiraSpacing.xs,
        runSpacing: FiraSpacing.xs,
        children: [
          if (onRetry != null)
            FilledButton.tonalIcon(
              key: retryKey,
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.sm + 2,
                  vertical: 4,
                ),
              ),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 14),
              label: Text(retryLabel),
            ),
          if (onViewError != null)
            OutlinedButton.icon(
              key: viewErrorKey,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: colors.danger,
                side: BorderSide(color: colors.danger.withValues(alpha: 0.45)),
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.sm + 2,
                  vertical: 4,
                ),
              ),
              onPressed: onViewError,
              icon: const Icon(Icons.info_outline_rounded, size: 14),
              label: Text(viewErrorLabel),
            ),
        ],
      ),
    );
  }
}

class ScanProgressRow extends StatelessWidget {
  const ScanProgressRow({
    super.key,
    required this.scan,
    required this.locale,
    this.onCancel,
    this.onRetry,
    this.onViewError,
    this.trailingControls,
  });

  final FiraScanTaskProgress scan;
  final Locale locale;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;
  final VoidCallback? onViewError;
  final Widget? trailingControls;

  String _headline() {
    final hasName = scan.sourceName.trim().isNotEmpty;
    final quoted = hasName ? '"${scan.sourceName.trim()}"' : '';
    final multiPrefix =
        (scan.sourceIndex != null &&
            scan.sourceTotal != null &&
            scan.sourceTotal! > 1)
        ? '[${scan.sourceIndex}/${scan.sourceTotal}] '
        : '';

    if (scan.isCancelled) {
      return hasName
          ? tpLoc4(
              locale,
              en: 'Scan Cancelled · ${scan.sourceName.trim()}',
              zhHans: '已取消扫描 · ${scan.sourceName.trim()}',
              zhHant: '已取消掃描 · ${scan.sourceName.trim()}',
              ja: 'スキャン中止 · ${scan.sourceName.trim()}',
            )
          : tpLoc4(
              locale,
              en: 'Scan Cancelled',
              zhHans: '已取消扫描',
              zhHant: '已取消掃描',
              ja: 'スキャンを中止しました',
            );
    }

    if (scan.isError) {
      return hasName
          ? tpLoc4(
              locale,
              en: 'Scan Failed · ${scan.sourceName.trim()}',
              zhHans: '扫描失败 · ${scan.sourceName.trim()}',
              zhHant: '掃描失敗 · ${scan.sourceName.trim()}',
              ja: 'スキャン失敗 · ${scan.sourceName.trim()}',
            )
          : tpLoc4(
              locale,
              en: 'Scan Failed',
              zhHans: '扫描失败',
              zhHant: '掃描失敗',
              ja: 'スキャン失敗',
            );
    }

    if (scan.isCompleted) {
      return hasName
          ? tpLoc4(
              locale,
              en: 'Completed · ${scan.sourceName.trim()}',
              zhHans: '扫描完成 · ${scan.sourceName.trim()}',
              zhHant: '掃描完成 · ${scan.sourceName.trim()}',
              ja: 'スキャン完了 · ${scan.sourceName.trim()}',
            )
          : tpLoc4(
              locale,
              en: 'Scan Completed',
              zhHans: '片源扫描完成',
              zhHant: '片源掃描完成',
              ja: 'スキャン完了',
            );
    }

    final base = hasName
        ? tpLoc4(
            locale,
            en: '${multiPrefix}Scanning $quoted',
            zhHans: '$multiPrefix正在扫描「${scan.sourceName.trim()}」',
            zhHant: '$multiPrefix正在掃描「${scan.sourceName.trim()}」',
            ja: '$multiPrefix「${scan.sourceName.trim()}」をスキャン中',
          )
        : tpLoc4(
            locale,
            en: '${multiPrefix}Scanning Sources',
            zhHans: '$multiPrefix正在扫描片源',
            zhHant: '$multiPrefix正在掃描片源',
            ja: '$multiPrefixソースをスキャン中',
          );

    if (scan.total != null && scan.total! > 0) {
      final pct = scan.percent ?? 0;
      return '$base · ${scan.done} / ${scan.total} ($pct%)';
    }
    if (scan.done > 0) {
      return tpLoc4(
        locale,
        en: '$base · ${scan.done} found',
        zhHans: '$base · 已发现 ${scan.done} 项',
        zhHant: '$base · 已發現 ${scan.done} 項',
        ja: '$base · ${scan.done} 件検出',
      );
    }
    return '$base…';
  }

  String _subtitle() {
    if (scan.isCancelled) {
      return tpLoc4(
        locale,
        en: 'Stopped by user',
        zhHans: '已由用户中止',
        zhHant: '已由使用者中止',
        ja: 'ユーザーによって中止されました',
      );
    }
    if (scan.cancelling) {
      return tpLoc4(
        locale,
        en: 'Cancelling scan…',
        zhHans: '正在取消扫描…',
        zhHant: '正在取消掃描…',
        ja: 'スキャンを中止しています…',
      );
    }
    if (scan.isError) return scan.error ?? '';
    if (scan.isCompleted) {
      if (scan.completedSummary != null && scan.completedSummary!.isNotEmpty) {
        return scan.completedSummary!;
      }
      return tpLoc4(
        locale,
        en: 'Completed: +${scan.added} added, ${scan.updated} updated',
        zhHans: '已完成：新增 +${scan.added}，更新 ${scan.updated}',
        zhHant: '已完成：新增 +${scan.added}，更新 ${scan.updated}',
        ja: '完了：+${scan.added} 追加、${scan.updated} 更新',
      );
    }
    if (scan.currentLabel.trim().isNotEmpty) {
      return scan.currentLabel.trim();
    }
    return switch (scan.phase) {
      'probing' => tpLoc4(
        locale,
        en: 'Indexing media files and artwork…',
        zhHans: '正在解析媒体信息与海报…',
        zhHant: '正在解析媒體資訊與海報…',
        ja: 'メディア情報とアートワークを解析中…',
      ),
      _ => tpLoc4(
        locale,
        en: 'Discovering video files…',
        zhHans: '正在遍历目录发现影片…',
        zhHant: '正在遍歷目錄發現影片…',
        ja: '動画ファイルを探索中…',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final iconColor = scan.isError
        ? colors.danger
        : scan.isCancelled
        ? colors.onSurfaceVariant
        : scan.isCompleted
        ? colors.success
        : colors.accent;
    final icon = scan.isError
        ? Icons.error_outline_rounded
        : scan.isCancelled
        ? Icons.cancel_outlined
        : scan.isCompleted
        ? Icons.check_circle_rounded
        : Icons.radar_rounded;

    return Column(
      key: const Key('task_progress_scan_section'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: iconColor),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Text(
                _headline(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: kTaskProgressTabularFigures,
                ),
              ),
            ),
            if (scan.active && onCancel != null)
              IconButton(
                key: const Key('task_progress_scan_cancel_btn'),
                tooltip: tpLoc4(
                  locale,
                  en: 'Cancel Scan',
                  zhHans: '取消扫描',
                  zhHant: '取消掃描',
                  ja: 'スキャンを中止',
                ),
                onPressed: scan.cancelling ? null : onCancel,
                padding: const EdgeInsets.all(4),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.stop_circle_outlined,
                  size: 18,
                  color: scan.cancelling
                      ? colors.onSurfaceVariant
                      : colors.danger,
                ),
              ),
            if (trailingControls != null) ...[
              const SizedBox(width: FiraSpacing.xs),
              trailingControls!,
            ],
          ],
        ),
        const SizedBox(height: FiraSpacing.xs),
        Text(
          _subtitle(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodySmall?.copyWith(
            color: scan.isError ? colors.danger : colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: FiraSpacing.sm),
        SmoothTaskLinearBar(
          barKey: const Key('task_progress_scan_bar'),
          value: scan.isError ? 1.0 : scan.fraction,
          color: iconColor,
          trackColor: colors.surfaceVariant,
          height: 5,
        ),
        if (scan.isError && (onRetry != null || onViewError != null))
          FailedTaskActionsRow(
            retryKey: const Key('task_progress_scan_retry_btn'),
            viewErrorKey: const Key('task_progress_scan_view_error_btn'),
            locale: locale,
            onRetry: onRetry,
            onViewError: onViewError,
          ),
      ],
    );
  }
}

class EnrichProgressRow extends StatelessWidget {
  const EnrichProgressRow({
    super.key,
    required this.enrich,
    required this.locale,
    this.onCancel,
    this.onRetry,
    this.onViewError,
    this.trailingControls,
  });

  final FiraEnrichTaskProgress enrich;
  final Locale locale;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;
  final VoidCallback? onViewError;
  final Widget? trailingControls;

  String _headline() {
    if (enrich.isCancelled) {
      return tpLoc4(
        locale,
        en: 'Metadata Scraping Cancelled',
        zhHans: '已取消元数据刮削',
        zhHant: '已取消中繼資料刮削',
        ja: 'メタデータ取得を中止しました',
      );
    }
    if (enrich.isError) {
      return tpLoc4(
        locale,
        en: 'Metadata Scraping Failed',
        zhHans: '元数据刮削失败',
        zhHant: '中繼資料刮削失敗',
        ja: 'メタデータ取得失敗',
      );
    }
    if (enrich.isCompleted) {
      return tpLoc4(
        locale,
        en: 'Metadata Completed',
        zhHans: '元数据刮削完成',
        zhHant: '中繼資料刮削完成',
        ja: 'メタデータ取得完了',
      );
    }
    final base = tpLoc4(
      locale,
      en: 'Scraping Metadata',
      zhHans: '正在刮削元数据',
      zhHant: '正在刮削中繼資料',
      ja: 'メタデータを取得中',
    );
    if (enrich.total != null && enrich.total! > 0) {
      final pct = enrich.percent ?? 0;
      return '$base · ${enrich.done} / ${enrich.total} ($pct%)';
    }
    if (enrich.done > 0) {
      return tpLoc4(
        locale,
        en: '$base · ${enrich.done} processed',
        zhHans: '$base · 已处理 ${enrich.done} 项',
        zhHant: '$base · 已處理 ${enrich.done} 項',
        ja: '$base · ${enrich.done} 件処理済み',
      );
    }
    return '$base…';
  }

  String _subtitle() {
    if (enrich.isCancelled) {
      return tpLoc4(
        locale,
        en: 'Stopped by user',
        zhHans: '已由用户中止',
        zhHant: '已由使用者中止',
        ja: 'ユーザーによって中止されました',
      );
    }
    if (enrich.cancelling) {
      return tpLoc4(
        locale,
        en: 'Cancelling metadata scraping…',
        zhHans: '正在取消元数据刮削…',
        zhHant: '正在取消中繼資料刮削…',
        ja: 'メタデータ取得を中止しています…',
      );
    }
    if (enrich.isError) return enrich.error ?? '';
    if (enrich.isCompleted) {
      if (enrich.completedSummary != null &&
          enrich.completedSummary!.isNotEmpty) {
        return enrich.completedSummary!;
      }
      return tpLoc4(
        locale,
        en: 'Completed: ${enrich.matched} matched, ${enrich.pendingReview} pending',
        zhHans: '已完成：匹配 ${enrich.matched}，待确认 ${enrich.pendingReview}',
        zhHant: '已完成：匹配 ${enrich.matched}，待確認 ${enrich.pendingReview}',
        ja: '完了：一致 ${enrich.matched}、確認待ち ${enrich.pendingReview}',
      );
    }
    if (enrich.currentTitle.trim().isNotEmpty) {
      return enrich.currentTitle.trim();
    }
    return tpLoc4(
      locale,
      en: 'Matching posters, ratings, and cast…',
      zhHans: '正在匹配海报、评分与演职员…',
      zhHant: '正在匹配海報、評分與演職員…',
      ja: 'ポスター・評価・キャストを照合中…',
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final iconColor = enrich.isError
        ? colors.danger
        : enrich.isCancelled
        ? colors.onSurfaceVariant
        : enrich.isCompleted
        ? colors.success
        : colors.accent;
    final icon = enrich.isError
        ? Icons.error_outline_rounded
        : enrich.isCancelled
        ? Icons.cancel_outlined
        : enrich.isCompleted
        ? Icons.check_circle_rounded
        : Icons.auto_awesome_rounded;

    return Column(
      key: const Key('task_progress_enrich_section'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: iconColor),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Text(
                _headline(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontFeatures: kTaskProgressTabularFigures,
                ),
              ),
            ),
            if (enrich.active && onCancel != null)
              IconButton(
                key: const Key('task_progress_enrich_cancel_btn'),
                tooltip: tpLoc4(
                  locale,
                  en: 'Cancel Metadata Scraping',
                  zhHans: '取消元数据刮削',
                  zhHant: '取消中繼資料刮削',
                  ja: 'メタデータ取得を中止',
                ),
                onPressed: enrich.cancelling ? null : onCancel,
                padding: const EdgeInsets.all(4),
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.stop_circle_outlined,
                  size: 18,
                  color: enrich.cancelling
                      ? colors.onSurfaceVariant
                      : colors.danger,
                ),
              ),
            if (trailingControls != null) ...[
              const SizedBox(width: FiraSpacing.xs),
              trailingControls!,
            ],
          ],
        ),
        const SizedBox(height: FiraSpacing.xs),
        Text(
          _subtitle(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodySmall?.copyWith(
            color: enrich.isError ? colors.danger : colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: FiraSpacing.sm),
        SmoothTaskLinearBar(
          barKey: const Key('task_progress_enrich_bar'),
          value: enrich.isError ? 1.0 : enrich.fraction,
          color: iconColor,
          trackColor: colors.surfaceVariant,
          height: 5,
        ),
        if (enrich.isError && (onRetry != null || onViewError != null))
          FailedTaskActionsRow(
            retryKey: const Key('task_progress_enrich_retry_btn'),
            viewErrorKey: const Key('task_progress_enrich_view_error_btn'),
            locale: locale,
            onRetry: onRetry,
            onViewError: onViewError,
          ),
      ],
    );
  }
}

/// Compact inline progress bar rendered directly inside an actively scanning
/// `SourceItemCard` on `SourcesPage`.
class FiraSourceInlineScanProgress extends StatelessWidget {
  const FiraSourceInlineScanProgress({
    super.key,
    required this.sourceId,
    this.progress,
  });

  final int sourceId;
  final FiraScanTaskProgress? progress;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final locale = Localizations.localeOf(context);
    final p = progress;
    final hasTotal = p != null && p.total != null && p.total! > 0;
    final fraction = p?.fraction;

    final counterText = hasTotal
        ? '${p.done} / ${p.total} (${p.percent ?? 0}%)'
        : (p != null && p.done > 0)
        ? tpLoc4(
            locale,
            en: '${p.done} found',
            zhHans: '已发现 ${p.done}',
            zhHant: '已發現 ${p.done}',
            ja: '${p.done} 件検出',
          )
        : tpLoc4(
            locale,
            en: 'Discovering…',
            zhHans: '正在遍历…',
            zhHant: '正在遍歷…',
            ja: '探索中…',
          );

    final stageText = (p != null && p.cancelling)
        ? tpLoc4(
            locale,
            en: 'Cancelling scan…',
            zhHans: '正在取消扫描…',
            zhHant: '正在取消掃描…',
            ja: 'スキャンを中止しています…',
          )
        : (p != null && p.currentLabel.trim().isNotEmpty)
        ? p.currentLabel.trim()
        : tpLoc4(
            locale,
            en: 'Scanning media files…',
            zhHans: '正在扫描媒体文件…',
            zhHant: '正在掃描媒體檔案…',
            ja: 'メディアファイルをスキャン中…',
          );

    return Padding(
      key: Key('source_inline_progress_$sourceId'),
      padding: const EdgeInsets.only(top: FiraSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  stageText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              Text(
                counterText,
                key: Key('source_inline_progress_counter_$sourceId'),
                maxLines: 1,
                style: textTheme.labelSmall?.copyWith(
                  color: colors.accent,
                  fontWeight: FontWeight.w600,
                  fontFeatures: kTaskProgressTabularFigures,
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs + 1),
          SmoothTaskLinearBar(
            barKey: Key('source_inline_progress_bar_$sourceId'),
            value: fraction,
            color: colors.accent,
            trackColor: colors.surfaceVariant,
            height: 4,
          ),
        ],
      ),
    );
  }
}

class SmoothTaskLinearBar extends StatelessWidget {
  const SmoothTaskLinearBar({
    super.key,
    required this.barKey,
    required this.value,
    required this.color,
    required this.trackColor,
    required this.height,
  });

  final Key barKey;
  final double? value;
  final Color color;
  final Color trackColor;
  final double height;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: value == null
          ? LinearProgressIndicator(
              key: barKey,
              value: null,
              minHeight: height,
              color: color,
              backgroundColor: trackColor,
            )
          : TweenAnimationBuilder<double>(
              tween: Tween<double>(end: value!.clamp(0.0, 1.0)),
              duration: FiraDurations.normal,
              curve: FiraCurves.standard,
              builder: (context, animatedValue, _) => LinearProgressIndicator(
                key: barKey,
                value: animatedValue,
                minHeight: height,
                color: color,
                backgroundColor: trackColor,
              ),
            ),
    );
  }
}
