// Liquid Glass real-time progress UI for Source Import/Scan & Metadata Scraping.
//
// Strictly follows design/UI_DESIGN_SPEC.md:
// - L2 Floating Liquid Glass (`FiraGlassSurface`) on shell overlay, never nested glass;
// - Zero hardcoded `Color(0x...)`, exclusively `context.firaColors` & `Theme.of(context)`;
// - Zero `zh ?` / `isZh ?` ternaries, 4-locale localized strings;
// - Tabular numeric figures (`FontFeature.tabularFigures()`) for smooth counters.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/task_progress_provider.dart';
import '../layout/adaptive_layout.dart';
import '../layout/tv_focus.dart';
import '../theme/theme.dart';

String _tpLoc4(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => switch (locale.languageCode.toLowerCase()) {
  'ja' => ja,
  'zh' =>
    (locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK')
        ? zhHant
        : zhHans,
  _ => en,
};

const List<FontFeature> _kTabularFigures = [FontFeature.tabularFigures()];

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

    final banner = FiraTaskProgressBanner(
      state: progress,
      compact: isCompactMobile,
      onToggleCollapse: () =>
          ref.read(firaTaskProgressProvider.notifier).toggleCollapsed(),
      onDismiss: () => ref.read(firaTaskProgressProvider.notifier).dismiss(),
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
  });

  final FiraTaskProgressState state;
  final bool compact;
  final VoidCallback? onToggleCollapse;
  final VoidCallback? onDismiss;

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
      label: _tpLoc4(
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
                _ScanProgressRow(
                  scan: state.scan,
                  locale: locale,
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
                _EnrichProgressRow(
                  enrich: state.enrich,
                  locale: locale,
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
            ? _tpLoc4(
                locale,
                en: 'Scan $pct%',
                zhHans: '扫描 $pct%',
                zhHant: '掃描 $pct%',
                ja: 'スキャン $pct%',
              )
            : _tpLoc4(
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
            ? _tpLoc4(
                locale,
                en: 'Metadata $pct%',
                zhHans: '元数据 $pct%',
                zhHant: '中繼資料 $pct%',
                ja: 'メタデータ $pct%',
              )
            : _tpLoc4(
                locale,
                en: 'Scraping…',
                zhHans: '刮削中…',
                zhHant: '刮削中…',
                ja: '取得中…',
              ),
      );
    }
    final isDoneOnly = !state.hasActiveTask;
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
            if (isDoneOnly)
              Icon(
                Icons.check_circle_rounded,
                size: 16,
                color: colors.success,
              )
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
                  fontFeatures: _kTabularFigures,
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
                ? _tpLoc4(
                    locale,
                    en: 'Expand progress',
                    zhHans: '展开进度',
                    zhHant: '展開進度',
                    ja: '進捗を展開',
                  )
                : _tpLoc4(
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
            tooltip: _tpLoc4(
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

class _ScanProgressRow extends StatelessWidget {
  const _ScanProgressRow({
    required this.scan,
    required this.locale,
    this.trailingControls,
  });

  final FiraScanTaskProgress scan;
  final Locale locale;
  final Widget? trailingControls;

  String _headline() {
    final hasName = scan.sourceName.trim().isNotEmpty;
    final quoted = hasName ? '"${scan.sourceName.trim()}"' : '';
    final multiPrefix = (scan.sourceIndex != null &&
            scan.sourceTotal != null &&
            scan.sourceTotal! > 1)
        ? '[${scan.sourceIndex}/${scan.sourceTotal}] '
        : '';

    if (scan.isError) {
      return hasName
          ? _tpLoc4(
              locale,
              en: 'Scan Failed · ${scan.sourceName.trim()}',
              zhHans: '扫描失败 · ${scan.sourceName.trim()}',
              zhHant: '掃描失敗 · ${scan.sourceName.trim()}',
              ja: 'スキャン失敗 · ${scan.sourceName.trim()}',
            )
          : _tpLoc4(
              locale,
              en: 'Scan Failed',
              zhHans: '扫描失败',
              zhHant: '掃描失敗',
              ja: 'スキャン失敗',
            );
    }

    if (scan.isCompleted) {
      return hasName
          ? _tpLoc4(
              locale,
              en: 'Completed · ${scan.sourceName.trim()}',
              zhHans: '扫描完成 · ${scan.sourceName.trim()}',
              zhHant: '掃描完成 · ${scan.sourceName.trim()}',
              ja: 'スキャン完了 · ${scan.sourceName.trim()}',
            )
          : _tpLoc4(
              locale,
              en: 'Scan Completed',
              zhHans: '片源扫描完成',
              zhHant: '片源掃描完成',
              ja: 'スキャン完了',
            );
    }

    final base = hasName
        ? _tpLoc4(
            locale,
            en: '${multiPrefix}Scanning $quoted',
            zhHans: '$multiPrefix正在扫描「${scan.sourceName.trim()}」',
            zhHant: '$multiPrefix正在掃描「${scan.sourceName.trim()}」',
            ja: '$multiPrefix「${scan.sourceName.trim()}」をスキャン中',
          )
        : _tpLoc4(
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
      return _tpLoc4(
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
    if (scan.isError) return scan.error ?? '';
    if (scan.isCompleted) {
      if (scan.completedSummary != null && scan.completedSummary!.isNotEmpty) {
        return scan.completedSummary!;
      }
      return _tpLoc4(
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
      'probing' => _tpLoc4(
        locale,
        en: 'Indexing media files and artwork…',
        zhHans: '正在解析媒体信息与海报…',
        zhHant: '正在解析媒體資訊與海報…',
        ja: 'メディア情報とアートワークを解析中…',
      ),
      _ => _tpLoc4(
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
        : scan.isCompleted
        ? colors.success
        : colors.accent;
    final icon = scan.isError
        ? Icons.error_outline_rounded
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
                  fontFeatures: _kTabularFigures,
                ),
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
        _SmoothLinearBar(
          barKey: const Key('task_progress_scan_bar'),
          value: scan.isError ? 1.0 : scan.fraction,
          color: iconColor,
          trackColor: colors.surfaceVariant,
          height: 5,
        ),
      ],
    );
  }
}

class _EnrichProgressRow extends StatelessWidget {
  const _EnrichProgressRow({
    required this.enrich,
    required this.locale,
    this.trailingControls,
  });

  final FiraEnrichTaskProgress enrich;
  final Locale locale;
  final Widget? trailingControls;

  String _headline() {
    if (enrich.isError) {
      return _tpLoc4(
        locale,
        en: 'Metadata Scraping Failed',
        zhHans: '元数据刮削失败',
        zhHant: '中繼資料刮削失敗',
        ja: 'メタデータ取得失敗',
      );
    }
    if (enrich.isCompleted) {
      return _tpLoc4(
        locale,
        en: 'Metadata Completed',
        zhHans: '元数据刮削完成',
        zhHant: '中繼資料刮削完成',
        ja: 'メタデータ取得完了',
      );
    }
    final base = _tpLoc4(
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
      return _tpLoc4(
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
    if (enrich.isError) return enrich.error ?? '';
    if (enrich.isCompleted) {
      if (enrich.completedSummary != null &&
          enrich.completedSummary!.isNotEmpty) {
        return enrich.completedSummary!;
      }
      return _tpLoc4(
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
    return _tpLoc4(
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
        : enrich.isCompleted
        ? colors.success
        : colors.accent;
    final icon = enrich.isError
        ? Icons.error_outline_rounded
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
                  fontFeatures: _kTabularFigures,
                ),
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
        _SmoothLinearBar(
          barKey: const Key('task_progress_enrich_bar'),
          value: enrich.isError ? 1.0 : enrich.fraction,
          color: iconColor,
          trackColor: colors.surfaceVariant,
          height: 5,
        ),
      ],
    );
  }
}

/// Compact inline progress bar rendered directly inside an actively scanning
/// `_SourceItemCard` on `SourcesPage`.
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
        ? _tpLoc4(
            locale,
            en: '${p.done} found',
            zhHans: '已发现 ${p.done}',
            zhHant: '已發現 ${p.done}',
            ja: '${p.done} 件検出',
          )
        : _tpLoc4(
            locale,
            en: 'Discovering…',
            zhHans: '正在遍历…',
            zhHant: '正在遍歷…',
            ja: '探索中…',
          );

    final stageText = (p != null && p.currentLabel.trim().isNotEmpty)
        ? p.currentLabel.trim()
        : _tpLoc4(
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
                  fontFeatures: _kTabularFigures,
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs + 1),
          _SmoothLinearBar(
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

class _SmoothLinearBar extends StatelessWidget {
  const _SmoothLinearBar({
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
