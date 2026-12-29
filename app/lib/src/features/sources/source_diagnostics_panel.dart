// Rich connection diagnostics panel & modal for NetworkSourceDialog and SourcesPage.
// Renders structured diagnostics from `__fira_query__:source:diagnose:<json>`:
// latency (ms), stage, entry count, writable badge, server info, and TLS/auth error detail.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

/// Compact structured card rendering a [FiraSourceDiagnoseResult] inline inside
/// `NetworkSourceDialog` or inside the `SourcesPage` diagnostics modal.
class SourceDiagnosticsResultCard extends StatelessWidget {
  const SourceDiagnosticsResultCard({
    super.key,
    required this.result,
  });

  final FiraSourceDiagnoseResult result;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final tint = result.ok ? colors.success : colors.danger;

    return Container(
      key: const Key('source_diagnose_result_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(FiraSpacing.sm + 2),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(color: tint.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                result.ok
                    ? Icons.check_circle_outline_rounded
                    : Icons.error_outline_rounded,
                size: 16,
                color: tint,
              ),
              const SizedBox(width: FiraSpacing.xs),
              Expanded(
                child: Text(
                  result.ok
                      ? l10n.networkTestSuccess
                      : (result.errorCode ?? l10n.sourcesDiagnoseTitle),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelMedium?.copyWith(
                    color: tint,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              FiraMetaTag(
                key: const Key('source_diagnose_latency_badge'),
                label: l10n.sourcesDiagnoseLatency(result.latencyMs),
                icon: Icons.speed_rounded,
                tone: result.ok
                    ? FiraMetaTagTone.accent
                    : FiraMetaTagTone.neutral,
              ),
              FiraMetaTag(
                key: const Key('source_diagnose_stage_badge'),
                label: l10n.sourcesDiagnoseStage(result.stage),
                tone: result.ok
                    ? FiraMetaTagTone.neutral
                    : FiraMetaTagTone.danger,
              ),
              if (result.entryCount != null)
                FiraMetaTag(
                  key: const Key('source_diagnose_entries_badge'),
                  label: l10n.sourcesDiagnoseEntryCount(result.entryCount!),
                  icon: Icons.folder_outlined,
                  tone: FiraMetaTagTone.neutral,
                ),
              if (result.writable != null)
                FiraMetaTag(
                  key: const Key('source_diagnose_writable_badge'),
                  label: result.writable!
                      ? l10n.sourcesDiagnoseWritable
                      : l10n.sourcesDiagnoseReadOnly,
                  icon: result.writable!
                      ? Icons.edit_outlined
                      : Icons.lock_outline_rounded,
                  tone: result.writable!
                      ? FiraMetaTagTone.success
                      : FiraMetaTagTone.neutral,
                ),
            ],
          ),
          if (result.serverInfo != null && result.serverInfo!.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.xs),
            Text(
              result.serverInfo!,
              key: const Key('source_diagnose_server_info'),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          if (!result.ok &&
              result.errorDetail != null &&
              result.errorDetail!.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.xs),
            SelectableText(
              result.errorDetail!,
              key: const Key('source_diagnose_error_detail'),
              style: textTheme.bodySmall?.copyWith(
                color: colors.danger,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Runs `__fira_query__:source:diagnose:` for a saved [FiraSource] and displays
/// the structured connection diagnostics modal with a Re-test button.
Future<void> showSavedSourceDiagnosticsModal(
  BuildContext context, {
  required FiraSource source,
}) {
  return showFiraAdaptiveDialog<void>(
    context: context,
    builder: (_) => _SavedSourceDiagnosticsModal(source: source),
  );
}

class _SavedSourceDiagnosticsModal extends ConsumerStatefulWidget {
  const _SavedSourceDiagnosticsModal({required this.source});

  final FiraSource source;

  @override
  ConsumerState<_SavedSourceDiagnosticsModal> createState() =>
      _SavedSourceDiagnosticsModalState();
}

class _SavedSourceDiagnosticsModalState
    extends ConsumerState<_SavedSourceDiagnosticsModal> {
  bool _running = true;
  FiraSourceDiagnoseResult? _result;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _result = null;
    });
    try {
      final res = await ref
          .read(firaCoreProvider)
          .diagnoseSource(
            sourceId: widget.source.id,
            kind: widget.source.kind,
            address: widget.source.addresses.isNotEmpty
                ? widget.source.addresses.first
                : null,
            rootPath: widget.source.rootPath,
            username: widget.source.username,
            credentialRef: widget.source.credentialRef,
            allowInsecureTls: widget.source.allowInsecureTls,
          );
      if (!mounted) return;
      setState(() {
        _result = res;
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _result = FiraSourceDiagnoseResult(
          ok: false,
          stage: 'connect',
          errorDetail: '$e',
        );
        _running = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    return FiraAdaptiveDialog(
      key: Key('source_diagnostics_modal_${widget.source.id}'),
      maxWidth: 500,
      titleText: l10n.sourcesDiagnoseTitle,
      subtitle: widget.source.name,
      leading: Icon(
        Icons.wifi_tethering_rounded,
        size: 20,
        color: colors.accent,
      ),
      closeTooltip: l10n.connectClose,
      content: Padding(
        padding: const EdgeInsets.all(FiraSpacing.lg),
        child: _running
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: FiraSpacing.lg),
                child: Center(child: CircularProgressIndicator()),
              )
            : _result != null
            ? SourceDiagnosticsResultCard(result: _result!)
            : const SizedBox.shrink(),
      ),
      actions: [
        OutlinedButton.icon(
          key: const Key('source_diagnose_retest_btn'),
          onPressed: _running ? null : _run,
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: Text(l10n.networkTestBtn),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectClose),
        ),
      ],
    );
  }
}
