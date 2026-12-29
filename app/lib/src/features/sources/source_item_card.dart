// Extracted Source item card, popup menu helper & scan error detail dialog
// from sources_page.dart to respect the <=1,000-line file guard.

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/task_progress_provider.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_task_progress_banner.dart';

/// Four-locale fallback helper shared with `sources_page.dart`.
String sourceLoc4(
  Locale l,
  String en,
  String zhHans,
  String zhHant,
  String ja,
) => switch (l.languageCode.toLowerCase()) {
  'ja' => ja,
  'zh' =>
    (l.scriptCode == 'Hant' || l.countryCode == 'TW' || l.countryCode == 'HK')
        ? zhHant
        : zhHans,
  _ => en,
};

/// Builds a compact menu item row used in Sources page & source card menus.
PopupMenuItem<String> buildSourceMenuItem(
  String value,
  IconData icon,
  String label, {
  Key? key,
  Color? color,
  bool enabled = true,
}) => PopupMenuItem<String>(
  key: key,
  value: value,
  enabled: enabled,
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, size: 18, color: color),
      const SizedBox(width: FiraSpacing.sm),
      Flexible(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: color != null ? TextStyle(color: color) : null,
        ),
      ),
    ],
  ),
);

/// Human-readable label for a source scan mode (`'direct'`, `'all'`, `'selected'`, `'on_demand'`).
String sourceScanModeLabel(String mode, [AppLocalizations? l10n]) =>
    switch (mode) {
      'direct' => l10n?.sourcesScanModeDirect ?? 'Direct Mode',
      'selected' => l10n?.sourcesScanModeSelected ?? 'Selected Folders',
      'on_demand' => l10n?.sourcesScanModeBrowseOnly ?? 'Browse Only',
      _ => l10n?.sourcesScanModeAll ?? 'Scan All',
    };

/// Whether a source kind supports built-in network throughput speed testing.
bool supportsSourceSpeedTest(String kind) => kind != 'local';

/// Opens an adaptive dialog displaying the complete scan error text with
/// Copy and Force Rescan retry actions.
Future<void> showSourceScanErrorDialog(
  BuildContext context, {
  required FiraSource source,
  VoidCallback? onForceRescan,
}) {
  final errText = source.lastScanError?.trim() ?? '';
  if (errText.isEmpty) return Future<void>.value();
  return showFiraAdaptiveDialog<void>(
    context: context,
    builder: (ctx) {
      final l10n = AppLocalizations.of(ctx);
      final colors = ctx.firaColors;
      return FiraAdaptiveDialog(
        key: Key('source_scan_error_dialog_${source.id}'),
        maxWidth: 520,
        titleText: l10n.sourcesScanErrorDetailTitle,
        subtitle: source.name,
        leading: Icon(Icons.error_outline_rounded, size: 20, color: colors.danger),
        closeTooltip: l10n.connectClose,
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
              errText,
              key: Key('source_scan_error_selectable_${source.id}'),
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
            key: Key('source_scan_error_copy_btn_${source.id}'),
            onPressed: () {
              unawaited(Clipboard.setData(ClipboardData(text: errText)));
              ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
                SnackBar(content: Text(l10n.sourcesErrorCopied)),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: Text(l10n.sourcesCopyErrorBtn),
          ),
          if (onForceRescan != null)
            FilledButton.tonalIcon(
              key: Key('source_scan_error_force_rescan_btn_${source.id}'),
              onPressed: () {
                Navigator.of(ctx).pop();
                onForceRescan();
              },
              icon: const Icon(Icons.restart_alt_rounded, size: 17),
              label: Text(l10n.sourcesForceRescanSource),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.connectClose),
          ),
        ],
      );
    },
  );
}

/// Source card adhering to strict badge budget (Protocol + Status), inline scan
/// progress, tappable full error diagnostics, and incremental/force rescan menu.
class SourceItemCard extends StatelessWidget {
  const SourceItemCard({
    super.key,
    required this.src,
    required this.l10n,
    required this.scanning,
    this.scanProgress,
    this.deleting = false,
    this.showNsfwToggle = false,
    this.isNsfwMarked = false,
    required this.onBrowseDirect,
    required this.onBrowse,
    required this.onSpeedTest,
    required this.onPickScanMode,
    required this.onToggleNsfw,
    required this.onEdit,
    this.onAddSiblingFolder,
    required this.onScan,
    this.onForceScan,
    this.onCancelScan,
    this.onDiagnose,
    required this.onDelete,
  });

  final FiraSource src;
  final AppLocalizations l10n;
  final bool scanning, deleting, showNsfwToggle, isNsfwMarked;
  final FiraScanTaskProgress? scanProgress;
  final VoidCallback? onBrowseDirect,
      onAddSiblingFolder,
      onForceScan,
      onCancelScan,
      onDiagnose;
  final VoidCallback onBrowse, onSpeedTest, onPickScanMode, onToggleNsfw, onEdit, onScan;
  final Future<void> Function() onDelete;

  static String _formatLastScanned(int? rawTs, AppLocalizations l10n) {
    if (rawTs == null || rawTs <= 0) return l10n.sourcesNeverScanned;
    final dt = DateTime.fromMillisecondsSinceEpoch(
      rawTs < 100000000000 ? rawTs * 1000 : rawTs,
    );
    String two(int n) => n.toString().padLeft(2, '0');
    return l10n.sourcesLastScanned(
      '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final isTouch =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final hitDim = isTouch ? FiraSizes.touchTargetMin : 40.0;
    final hitConstraints = BoxConstraints(minWidth: hitDim, minHeight: hitDim);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l = Localizations.localeOf(context);
    final colors = context.firaColors;
    final isDirect = src.scanMode == 'direct';
    final hasError =
        src.lastScanError != null && src.lastScanError!.trim().isNotEmpty;
    final rootDisplay = src.rootPath.length > 28
        ? '/…${src.rootPath.substring(src.rootPath.length - 24)}'
        : '/${src.rootPath}';
    final (protoLabel, protoIcon, protoColor) = resolveFiraProtocolVisual(
      src.kind,
      colors,
      isDark,
    );
    final badgeTint = hasError ? colors.danger : protoColor;
    final (statusLabel, statusTone, statusIcon) = scanning
        ? (l10n.sourcesScanningBadge, FiraMetaTagTone.accent, Icons.sync_rounded)
        : hasError
        ? (
            sourceLoc4(l, 'Error', '扫描异常', '掃描異常', 'エラー'),
            FiraMetaTagTone.danger,
            Icons.error_outline_rounded,
          )
        : isDirect
        ? (
            sourceLoc4(l, 'Direct', '直连就绪', '直連就緒', 'ダイレクト'),
            FiraMetaTagTone.success,
            Icons.bolt_rounded,
          )
        : (src.lastScannedAt != null && src.lastScannedAt! > 0)
        ? (
            sourceLoc4(l, 'Ready', '已就绪', '已就緒', '準備完了'),
            FiraMetaTagTone.success,
            Icons.check_circle_outline_rounded,
          )
        : (
            sourceLoc4(l, 'Pending', '待扫描', '待掃描', '未スキャン'),
            FiraMetaTagTone.neutral,
            Icons.schedule_rounded,
          );

    final metaParts = <String>[
      if (src.addresses.isNotEmpty) src.addresses.first,
      sourceScanModeLabel(src.scanMode, l10n),
      if (src.rootPath.isNotEmpty) rootDisplay,
      if (src.addresses.length > 1)
        sourceLoc4(
          l,
          '${src.addresses.length} endpoints',
          '${src.addresses.length} 线路',
          '${src.addresses.length} 線路',
          '${src.addresses.length} 経路',
        ),
    ];

    return FiraSurfaceCard(
      margin: const EdgeInsets.only(bottom: FiraSpacing.md),
      padding: const EdgeInsets.all(FiraSpacing.md),
      isError: hasError,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: badgeTint.withValues(alpha: isDark ? 0.14 : 0.10),
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                  border: Border.all(
                    color: badgeTint.withValues(alpha: isDark ? 0.30 : 0.25),
                    width: 0.75,
                  ),
                ),
                child: Icon(protoIcon, size: 18, color: badgeTint),
              ),
              const SizedBox(width: FiraSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Strict Badge Budget: max 2 badges (Protocol + Status).
                    Wrap(
                      spacing: FiraSpacing.xs + 2,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          src.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        FiraProtocolBadge(
                          key: Key('source_protocol_badge_${src.id}'),
                          label: protoLabel,
                          color: protoColor,
                        ),
                        FiraMetaTag(
                          key: Key('source_status_pill_${src.id}'),
                          label: statusLabel,
                          icon: statusIcon,
                          tone: statusTone,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isDirect
                          ? l10n.sourcesDirectModeHint
                          : _formatLastScanned(src.lastScannedAt, l10n),
                      key: Key('source_last_scanned_${src.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    if (hasError)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            key: Key('source_scan_error_btn_${src.id}'),
                            borderRadius: BorderRadius.circular(FiraRadius.tag),
                            onTap: () => unawaited(
                              showSourceScanErrorDialog(
                                context,
                                source: src,
                                onForceRescan: (scanning || deleting)
                                    ? null
                                    : (onForceScan ?? onScan),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Text(
                                      l10n.sourcesLastScanError(
                                        src.lastScanError!.trim(),
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: colors.danger),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.open_in_new_rounded,
                                    size: 14,
                                    color: colors.danger,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (scanning)
            FiraSourceInlineScanProgress(
              sourceId: src.id,
              progress: scanProgress,
            ),
          const SizedBox(height: FiraSpacing.sm),
          Divider(height: 1, color: colors.hairlineBorder),
          const SizedBox(height: FiraSpacing.xs),
          Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonalIcon(
                    key: Key(
                      onBrowseDirect != null
                          ? 'source_browse_direct_${src.id}'
                          : 'source_browse_${src.id}',
                    ),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                    ),
                    onPressed: deleting ? null : (onBrowseDirect ?? onBrowse),
                    icon: Icon(
                      onBrowseDirect != null
                          ? Icons.bolt_rounded
                          : Icons.folder_open_outlined,
                      size: 15,
                    ),
                    label: Text(
                      onBrowseDirect != null
                          ? l10n.sourcesBrowseDirectBtn
                          : l10n.sourcesActionBrowsePlay,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.xs),
              if (scanning && onCancelScan != null)
                IconButton(
                  key: Key('source_cancel_scan_${src.id}'),
                  tooltip: l10n.sourcesCancelScanBtn,
                  padding: const EdgeInsets.all(6),
                  constraints: hitConstraints,
                  onPressed: (scanProgress?.cancelling ?? false)
                      ? null
                      : onCancelScan,
                  icon: Icon(
                    Icons.stop_circle_outlined,
                    size: 19,
                    color: (scanProgress?.cancelling ?? false)
                        ? colors.onSurfaceVariant
                        : colors.danger,
                  ),
                ),
              IconButton(
                key: Key('source_scan_${src.id}'),
                tooltip: l10n.actionScan,
                padding: const EdgeInsets.all(6),
                constraints: hitConstraints,
                onPressed: (scanning || deleting) ? null : onScan,
                icon: scanning
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
              ),
              if (deleting)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: SizedBox.square(
                    key: Key('source_deleting_indicator_${src.id}'),
                    dimension: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.danger,
                    ),
                  ),
                )
              else
                PopupMenuButton<String>(
                  key: Key('source_more_menu_${src.id}'),
                  tooltip: l10n.mediaActionMore,
                  padding: const EdgeInsets.all(6),
                  constraints: hitConstraints,
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    size: 19,
                    color: colors.onSurfaceVariant,
                  ),
                  onSelected: (choice) {
                    switch (choice) {
                      case 'rescan':
                        onScan();
                      case 'force_rescan':
                        onForceScan?.call();
                      case 'scan_mode':
                        onPickScanMode();
                      case 'diagnose':
                        onDiagnose?.call();
                      case 'speed_test':
                        onSpeedTest();
                      case 'add_folder':
                        onAddSiblingFolder?.call();
                      case 'edit':
                        onEdit();
                      case 'nsfw':
                        onToggleNsfw();
                      case 'delete':
                        unawaited(onDelete());
                    }
                  },
                  itemBuilder: (_) => [
                    buildSourceMenuItem(
                      'rescan',
                      Icons.refresh_rounded,
                      sourceLoc4(
                        l,
                        'Re-scan Source',
                        '重新扫描此源',
                        '重新掃描此來源',
                        'このソースを再スキャン',
                      ),
                      key: Key('source_rescan_${src.id}'),
                      enabled: !scanning && !deleting,
                    ),
                    if (onForceScan != null)
                      buildSourceMenuItem(
                        'force_rescan',
                        Icons.restart_alt_rounded,
                        l10n.sourcesForceRescanSource,
                        key: Key('source_force_rescan_${src.id}'),
                        enabled: !scanning && !deleting,
                      ),
                    buildSourceMenuItem(
                      'scan_mode',
                      Icons.tune_rounded,
                      '${l10n.sourcesChangeScanModeTooltip} (${sourceScanModeLabel(src.scanMode, l10n)})',
                      key: Key('source_scan_mode_${src.id}'),
                    ),
                    if (onDiagnose != null && src.kind != 'local')
                      buildSourceMenuItem(
                        'diagnose',
                        Icons.wifi_tethering_rounded,
                        l10n.sourcesDiagnoseBtn,
                        key: Key('source_diagnose_${src.id}'),
                      ),
                    if (supportsSourceSpeedTest(src.kind))
                      buildSourceMenuItem(
                        'speed_test',
                        Icons.speed_rounded,
                        l10n.sourcesSpeedTest,
                        key: Key('source_speed_test_${src.id}'),
                      ),
                    if (onAddSiblingFolder != null)
                      buildSourceMenuItem(
                        'add_folder',
                        Icons.create_new_folder_outlined,
                        l10n.sourcesAddSiblingFolder,
                        key: Key('source_add_folder_${src.id}'),
                      ),
                    if (src.kind != 'local')
                      buildSourceMenuItem(
                        'edit',
                        Icons.edit_outlined,
                        l10n.sourcesActionEdit,
                        key: Key('source_edit_${src.id}'),
                      ),
                    if (showNsfwToggle)
                      buildSourceMenuItem(
                        'nsfw',
                        isNsfwMarked
                            ? Icons.lock_open_rounded
                            : Icons.lock_outline_rounded,
                        isNsfwMarked
                            ? sourceLoc4(
                                l,
                                'Unmark Private NSFW',
                                '取消私密 NSFW 标记',
                                '取消私密 NSFW 標記',
                                'プライベート NSFW 解除',
                              )
                            : sourceLoc4(
                                l,
                                'Mark as Private NSFW',
                                '标记为私密 NSFW 源',
                                '標記為私密 NSFW 來源',
                                'プライベート NSFW に設定',
                              ),
                        key: Key('source_nsfw_toggle_${src.id}'),
                      ),
                    const PopupMenuDivider(),
                    buildSourceMenuItem(
                      'delete',
                      Icons.delete_outline_rounded,
                      l10n.sourcesActionDelete,
                      key: Key('source_delete_${src.id}'),
                      color: colors.danger,
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}
