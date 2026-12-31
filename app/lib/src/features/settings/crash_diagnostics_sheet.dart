// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Upgraded local-only Crash & Playback Diagnostics Blackbox modal.
// Shows abnormal vs normal exit badge, Android ApplicationExitInfo PSS/RSS
// timeline, mpv first-frame render snapshot, rolling sanitized breadcrumbs,
// Copy Markdown, Clear All Logs, and Scan QR to Export to Phone.

import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../shared/locale_text.dart';
import '../../shared/perf_telemetry.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/tech_badge.dart';
import '../sources/lan_push_qr_dialog.dart'
    show LanPushDialogMode, showLanPushQrDialog;
import 'app_updater.dart' show kFiraAppVersion;
import 'crash_blackbox.dart';
import 'report_problem_sheet.dart';
import 'settings_card_primitives.dart' show SettingsIconBadge;

/// Opens the upgraded [CrashDiagnosticsSheet] modal while preserving the
/// legacy `Key('about_diagnostics_dialog')` contract.
Future<void> showCrashDiagnosticsSheet(
  BuildContext context, {
  required int? proxyPort,
  FiraCoreService? core,
  CrashBlackbox? blackbox,
  FiraPerfTelemetry? telemetry,
}) async {
  final box = blackbox ?? CrashBlackbox.instance;
  final report = await box.collectReport(maxLogChars: 16000);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => CrashDiagnosticsSheet(
      proxyPort: proxyPort,
      initialReport: report,
      blackbox: box,
      core: core,
      telemetry: telemetry,
    ),
  );
}

/// Interactive local crash & render diagnostics modal dialog.
class CrashDiagnosticsSheet extends StatefulWidget {
  const CrashDiagnosticsSheet({
    super.key,
    required this.proxyPort,
    required this.initialReport,
    this.blackbox,
    this.core,
    this.telemetry,
  });

  final int? proxyPort;
  final CrashBlackboxReportData initialReport;
  final CrashBlackbox? blackbox;
  final FiraCoreService? core;
  final FiraPerfTelemetry? telemetry;

  @override
  State<CrashDiagnosticsSheet> createState() => _CrashDiagnosticsSheetState();
}

class _CrashDiagnosticsSheetState extends State<CrashDiagnosticsSheet> {
  late CrashBlackboxReportData _report;
  late String _markdown;
  bool _clearing = false;

  CrashBlackbox get _blackbox => widget.blackbox ?? CrashBlackbox.instance;
  FiraPerfTelemetry get _telemetry =>
      widget.telemetry ?? FiraPerfTelemetry.instance;

  String _composeMarkdown(CrashBlackboxReportData report) {
    final base = _blackbox.buildMarkdownReport(
      report,
      appVersion: kFiraAppVersion,
      proxyPort: widget.proxyPort,
    );
    final snaps = _telemetry.allSnapshots();
    if (snaps.every((s) => s.isEmpty)) return base;
    return '$base\n\n## Performance Telemetry (P95)\n${_telemetry.formatDiagnosticSummary()}';
  }

  @override
  void initState() {
    super.initState();
    _report = widget.initialReport;
    _markdown = _composeMarkdown(_report);
  }

  FiraCoreService? _resolveCore(BuildContext context) {
    if (widget.core != null) return widget.core;
    try {
      return ProviderScope.containerOf(context, listen: false)
          .read(firaCoreProvider);
    } catch (_) {
      return null;
    }
  }

  Future<void> _handleClearLogs() async {
    if (_clearing) return;
    final colors = context.firaColors;
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final clearLabel = l10n?.crashBlackboxClearLogs ?? 'Clear Logs';
    final confirmed = await showFiraAdaptiveDialog<bool>(
      context: context,
      builder: (ctx) => FiraAdaptiveDialog(
        key: const Key('crash_blackbox_clear_confirm_dialog'),
        title: Text(
          l10n?.crashBlackboxClearConfirmTitle ?? 'Clear Diagnostic Logs?',
        ),
        content: Text(
          l10n?.crashBlackboxClearConfirmBody ??
              'This permanently deletes local crash breadcrumbs, render snapshots, and diagnostic logs.',
        ),
        actions: [
          TextButton(
            key: const Key('crash_blackbox_clear_cancel_btn'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n?.commonCancel ?? 'Cancel'),
          ),
          FilledButton(
            key: const Key('crash_blackbox_clear_confirm_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: colors.onAccent,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(clearLabel),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _clearing = true);
    await _blackbox.clearAllLogs();
    final fresh = await _blackbox.collectReport(maxLogChars: 16000);
    if (!mounted) return;
    setState(() {
      _report = fresh;
      _markdown = _composeMarkdown(fresh);
      _clearing = false;
    });
    final clearedText =
        Localizations.of<AppLocalizations>(
          context,
          AppLocalizations,
        )?.crashBlackboxClearedToast ??
        'Local diagnostic logs cleared.';
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(clearedText)),
    );
  }

  Future<void> _handleQrExport() async {
    final core = _resolveCore(context);
    if (core == null) {
      final unavailableText =
          Localizations.of<AppLocalizations>(
            context,
            AppLocalizations,
          )?.crashBlackboxQrUnavailable ??
          'LAN QR export requires an active local core.';
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(unavailableText)),
      );
      return;
    }
    await showLanPushQrDialog(
      context,
      core: core,
      mode: LanPushDialogMode.diagnostics,
      diagnosticsMarkdown: _markdown,
      allowIptv: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final osLabel = kIsWeb ? 'Web' : Platform.operatingSystem.toUpperCase();
    final isAbnormal = _report.hasAbnormalSignal;
    final previewText = _report.combinedLogTail.isEmpty &&
            _report.breadcrumbs.isEmpty &&
            _report.lastRenderSnapshot == null &&
            _report.exitHistory.isEmpty &&
            (_report.nativeCrashLog == null || _report.nativeCrashLog!.isEmpty)
        ? l10n.aboutDiagnosticsEmpty
        : _markdown;

    return AlertDialog(
      key: const Key('about_diagnostics_dialog'),
      title: Row(
        children: [
          SettingsIconBadge(
            icon: Icons.terminal_rounded,
            tint: colors.cinemaCyan,
            size: 32,
            iconSize: 16,
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(l10n.crashBlackboxTitle),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: FiraSpacing.xs + 2,
              runSpacing: FiraSpacing.xs,
              children: [
                _ExitStatusBadge(isAbnormal: isAbnormal),
                const TechBadge(
                  label: 'v$kFiraAppVersion',
                  tone: TechBadgeTone.flame,
                ),
                TechBadge(label: osLabel, tone: TechBadgeTone.cyan),
                if (widget.proxyPort != null)
                  TechBadge(label: 'PROXY 127.0.0.1:${widget.proxyPort}'),
              ],
            ),
            if (_report.logDirPath != null) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                _report.logDirPath!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFamily: 'monospace',
                ),
              ),
            ],
            const SizedBox(height: FiraSpacing.md),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_report.exitHistory.isNotEmpty) ...[
                      _ExitHistorySection(records: _report.exitHistory),
                      const SizedBox(height: FiraSpacing.sm),
                    ],
                    if (_report.lastRenderSnapshot != null) ...[
                      _RenderSnapshotSection(
                        snapshot: _report.lastRenderSnapshot!,
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                    ],
                    _PerfTelemetrySection(
                      snapshots: _telemetry.allSnapshots(),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(FiraSpacing.md),
                      decoration: BoxDecoration(
                        color: colors.surfaceVariant,
                        borderRadius: BorderRadius.circular(FiraRadius.sm),
                        border: Border.all(
                          color: colors.hairlineBorder,
                          width: 0.75,
                        ),
                      ),
                      child: SelectableText(
                        previewText,
                        style: textTheme.bodySmall?.copyWith(
                          fontFamily: 'monospace',
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actionsOverflowButtonSpacing: FiraSpacing.xs,
      actions: [
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            TextButton.icon(
              key: const Key('crash_blackbox_clear_btn'),
              onPressed: _clearing ? null : _handleClearLogs,
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 16,
                color: colors.danger,
              ),
              label: Text(
                l10n.crashBlackboxClearLogs,
                style: TextStyle(color: colors.danger),
              ),
            ),
            TextButton.icon(
              key: const Key('crash_blackbox_report_problem_btn'),
              onPressed: () => showReportProblemSheet(
                context,
                diagnosticsExcerpt: _markdown,
                proxyPort: widget.proxyPort,
              ),
              icon: const Icon(Icons.bug_report_outlined, size: 16),
              label: Text(
                FiraLocaleText.of(
                  context,
                  en: 'Report Issue',
                  zhHans: '报告问题',
                  zhHant: '回報問題',
                  ja: '問題を報告',
                ),
              ),
            ),
            TextButton.icon(
              key: const Key('crash_blackbox_qr_export_btn'),
              onPressed: _handleQrExport,
              icon: const Icon(Icons.qr_code_2_rounded, size: 16),
              label: Text(l10n.crashBlackboxQrExport),
            ),
            TextButton.icon(
              key: const Key('crash_blackbox_copy_btn'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: _markdown));
                if (context.mounted) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(content: Text(l10n.aboutDiagnosticsCopied)),
                  );
                }
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(l10n.commonCopy),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(l10n.connectClose),
            ),
          ],
        ),
      ],
    );
  }
}

class _ExitStatusBadge extends StatelessWidget {
  const _ExitStatusBadge({required this.isAbnormal});

  final bool isAbnormal;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final tint = isAbnormal ? colors.danger : colors.success;
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final label = isAbnormal
        ? (l10n?.crashBlackboxAbnormalExit ?? 'ABNORMAL EXIT')
        : (l10n?.crashBlackboxNormalExit ?? 'NORMAL EXIT');
    return Container(
      key: Key(
        isAbnormal
            ? 'crash_status_abnormal_badge'
            : 'crash_status_normal_badge',
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.sm,
        vertical: FiraSpacing.xxs + 1,
      ),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        border: Border.all(color: tint, width: 0.75),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            isAbnormal
                ? Icons.warning_amber_rounded
                : Icons.check_circle_outline_rounded,
            size: 12,
            color: tint,
          ),
          const SizedBox(width: FiraSpacing.xs),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: tint,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExitHistorySection extends StatelessWidget {
  const _ExitHistorySection({required this.records});

  final List<AndroidExitRecord> records;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      key: const Key('crash_exit_history_section'),
      padding: const EdgeInsets.all(FiraSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.sm),
        border: Border.all(color: colors.hairlineBorder, width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            Localizations.of<AppLocalizations>(
                  context,
                  AppLocalizations,
                )?.crashBlackboxExitHistoryTitle ??
                'Android Exit History',
            style: textTheme.labelMedium?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: FiraSpacing.xs),
          for (final rec in records.take(6))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xxs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    rec.reason,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: rec.isAbnormal ? colors.danger : colors.onSurface,
                      fontWeight: FontWeight.w600,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'PSS ${rec.pssMb.toStringAsFixed(0)} MB · RSS ${rec.rssMb.toStringAsFixed(0)} MB',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontFamily: 'monospace',
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _RenderSnapshotSection extends StatelessWidget {
  const _RenderSnapshotSection({required this.snapshot});

  final MpvRenderSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final detail =
        'vo=${snapshot.vo} · hwdec=${snapshot.hwdecCurrent ?? snapshot.hwdec} · '
        'pixfmt=${snapshot.pixelFormat ?? 'n/a'} · '
        '${snapshot.width ?? 0}x${snapshot.height ?? 0}';
    return Container(
      key: const Key('crash_render_snapshot_section'),
      padding: const EdgeInsets.all(FiraSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.sm),
        border: Border.all(color: colors.hairlineBorder, width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            Localizations.of<AppLocalizations>(
                  context,
                  AppLocalizations,
                )?.crashBlackboxRenderSnapshotTitle ??
                'mpv Render Snapshot',
            style: textTheme.labelMedium?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: FiraSpacing.xs),
          Text(
            detail,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}

class _PerfTelemetrySection extends StatelessWidget {
  const _PerfTelemetrySection({required this.snapshots});

  final List<P95MetricSnapshot> snapshots;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final hasAnySample = snapshots.any((s) => !s.isEmpty);

    return Container(
      key: const Key('crash_perf_telemetry_section'),
      padding: const EdgeInsets.all(FiraSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.sm),
        border: Border.all(color: colors.hairlineBorder, width: 0.75),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n?.crashBlackboxPerfTelemetryTitle ?? 'Performance Telemetry (P95)',
            style: textTheme.labelMedium?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: FiraSpacing.xs),
          if (!hasAnySample)
            Text(
              l10n?.crashBlackboxPerfTelemetryEmpty ??
                  'No latency samples recorded in this session yet.',
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            )
          else
            for (final snap in snapshots)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1.5),
                child: Text(
                  snap.formatCompact(),
                  style: textTheme.bodySmall?.copyWith(
                    color: snap.isEmpty
                        ? colors.onSurfaceVariant
                        : colors.onSurface,
                    fontFamily: 'monospace',
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}
