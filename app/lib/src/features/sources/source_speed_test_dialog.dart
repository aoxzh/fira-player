// Infuse-style built-in Network Share / Media Server Speed Test Dialog (`v0.2.6`).

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

/// Cinema playback readiness tier derived from measured throughput (Mbps).
enum SpeedTestReadiness {
  remux4k,
  stream4k,
  hd1080p,
  lowBandwidth;

  static SpeedTestReadiness fromMbps(double mbps) {
    if (mbps >= 100.0) return SpeedTestReadiness.remux4k;
    if (mbps >= 35.0) return SpeedTestReadiness.stream4k;
    if (mbps >= 12.0) return SpeedTestReadiness.hd1080p;
    return SpeedTestReadiness.lowBandwidth;
  }

  String get label => switch (this) {
    SpeedTestReadiness.remux4k => '4K HDR Remux Ready (>= 100 Mbps)',
    SpeedTestReadiness.stream4k => '4K Stream Ready (>= 35 Mbps)',
    SpeedTestReadiness.hd1080p => '1080p HD Ready (>= 12 Mbps)',
    SpeedTestReadiness.lowBandwidth => 'Low Bandwidth (< 12 Mbps)',
  };

  String localizedLabel(AppLocalizations l10n) => switch (this) {
    SpeedTestReadiness.remux4k => l10n.speedTestReadinessRemux4k,
    SpeedTestReadiness.stream4k => l10n.speedTestReadinessStream4k,
    SpeedTestReadiness.hd1080p => l10n.speedTestReadinessHd1080p,
    SpeedTestReadiness.lowBandwidth => l10n.speedTestReadinessLow,
  };

  TechBadgeTone get badgeTone => switch (this) {
    SpeedTestReadiness.remux4k => TechBadgeTone.gold,
    SpeedTestReadiness.stream4k => TechBadgeTone.cyan,
    SpeedTestReadiness.hd1080p => TechBadgeTone.neutral,
    SpeedTestReadiness.lowBandwidth => TechBadgeTone.flame,
  };
}

/// Opens the built-in speed test dialog for a network source or media server.
Future<void> showSourceSpeedTestDialog(
  BuildContext context, {
  required FiraSource source,
  int? sampleBytes,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) =>
        SourceSpeedTestDialog(source: source, sampleBytes: sampleBytes),
  );
}

class SourceSpeedTestDialog extends ConsumerStatefulWidget {
  const SourceSpeedTestDialog({
    super.key,
    required this.source,
    this.sampleBytes,
  });

  final FiraSource source;
  final int? sampleBytes;

  @override
  ConsumerState<SourceSpeedTestDialog> createState() =>
      _SourceSpeedTestDialogState();
}

class _SourceSpeedTestDialogState extends ConsumerState<SourceSpeedTestDialog> {
  bool _running = false;
  FiraSourceSpeedTest? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_runTest());
  }

  Future<void> _runTest() async {
    if (_running) return;
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(firaCoreProvider)
          .benchmarkSourceSpeed(
            widget.source.id,
            sampleBytes: widget.sampleBytes,
          );
      if (!mounted) return;
      setState(() {
        _result = res;
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      final raw = e.toString();
      setState(() {
        _error = raw.startsWith('Exception: ') ? raw.substring(11) : raw;
        _running = false;
      });
    }
  }

  static String _formatSampleSize(int bytes) {
    if (bytes <= 0) return '0 B';
    const mb = 1024 * 1024;
    const kb = 1024;
    if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
    if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final result = _result;
    final readiness = result != null
        ? SpeedTestReadiness.fromMbps(result.mbps)
        : null;
    final dialogWidth =
        (MediaQuery.sizeOf(context).width - 48).clamp(260.0, 460.0);

    return AlertDialog(
      key: const Key('source_speed_test_dialog'),
      title: Row(
        children: [
          Icon(Icons.speed_rounded, color: colors.cinemaCyan),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(
              l10n.speedTestDialogTitle(widget.source.name),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: dialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_running) ...[
                const SizedBox(height: FiraSpacing.sm),
                Center(
                  child: Column(
                    children: [
                      const SizedBox(
                        width: 44,
                        height: 44,
                        child: CircularProgressIndicator(strokeWidth: 3),
                      ),
                      const SizedBox(height: FiraSpacing.md),
                      Text(
                        l10n.speedTestBenchmarking,
                        style: textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      const LinearProgressIndicator(),
                    ],
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
              ] else if (_error != null) ...[
                Container(
                  padding: const EdgeInsets.all(FiraSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.danger.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(FiraRadius.md),
                    border: Border.all(
                      color: colors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        color: colors.danger,
                        size: 20,
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Expanded(
                        child: Text(
                          _error!,
                          key: const Key('speed_test_error_text'),
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.danger,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (result != null && readiness != null) ...[
                Container(
                  padding: const EdgeInsets.all(FiraSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.surfaceVariant,
                    borderRadius: BorderRadius.circular(FiraRadius.lg),
                    border: Border.all(color: colors.hairlineBorder),
                  ),
                  child: Column(
                    children: [
                      Text(
                        '${result.mbPerSec.toStringAsFixed(1)} MB/s',
                        key: const Key('speed_test_mb_per_sec'),
                        style: textTheme.displaySmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.cinemaCyan,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${result.mbps.toStringAsFixed(1)} Mbps',
                        key: const Key('speed_test_mbps'),
                        style: textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      TechBadge(
                        key: const Key('speed_test_readiness_badge'),
                        label: readiness.localizedLabel(l10n),
                        tone: readiness.badgeTone,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),
                _MetricRow(
                  icon: Icons.timer_outlined,
                  label: l10n.speedTestFirstByteLatency,
                  value: '${result.latencyMs} ms',
                  valueKey: const Key('speed_test_latency'),
                ),
                const SizedBox(height: FiraSpacing.xs),
                _MetricRow(
                  icon: Icons.data_usage_rounded,
                  label: l10n.speedTestSampleSize,
                  value: _formatSampleSize(result.bytesRead),
                  valueKey: const Key('speed_test_sample_size'),
                ),
                const SizedBox(height: FiraSpacing.xs),
                _MetricRow(
                  icon: Icons.schedule_rounded,
                  label: l10n.speedTestElapsedTime,
                  value: '${result.elapsedMs} ms',
                ),
                const SizedBox(height: FiraSpacing.xs),
                _MetricRow(
                  icon: Icons.insert_drive_file_outlined,
                  label: l10n.speedTestTestedPath,
                  value: result.testedPath.isEmpty ? '/' : result.testedPath,
                  valueKey: const Key('speed_test_tested_path'),
                  monospace: true,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton.icon(
          key: const Key('speed_test_run_again_btn'),
          onPressed: _running ? null : _runTest,
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(l10n.speedTestRunAgain),
        ),
        FilledButton(
          key: const Key('speed_test_close_btn'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectClose),
        ),
      ],
    );
  }
}

class _MetricRow extends StatelessWidget {
  const _MetricRow({
    required this.icon,
    required this.label,
    required this.value,
    this.valueKey,
    this.monospace = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final Key? valueKey;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: colors.onSurfaceVariant),
        const SizedBox(width: FiraSpacing.xs),
        Text(
          label,
          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
        const SizedBox(width: FiraSpacing.sm),
        Expanded(
          child: Text(
            value,
            key: valueKey,
            textAlign: TextAlign.end,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              fontFamily: monospace ? 'monospace' : null,
            ),
          ),
        ),
      ],
    );
  }
}
