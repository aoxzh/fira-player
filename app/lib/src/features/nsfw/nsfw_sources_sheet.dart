// Guided Peach-Mitao NSFW Sources Manager Sheet (`NsfwSourcesSheet`).
//
// Supports all 5 pluggable source adapters:
// 1. MacCMS v10 JSON API (`maccms_json`)
// 2. Self-Hosted Peach Server (`peach_server`, default `allowLan: true`)
// 3. Custom JSON Feed (`custom_json` with URL templates + dot-path `fieldMap`)
// 4. Direct Feed (`direct_feed` — JSON playlist / M3U / RSS)
// 5. Iwara-Compatible API (`iwara_api` — optional Account Sign-In / Bearer Token)
//
// Follows design/UI_DESIGN_SPEC.md:
// - Strictly <= 2 badges per source card (adapter type + health status; no redundant ON/OFF tag).
// - Strictly 1 primary CTA (+ Add Source) + 1 secondary (Import JSON) + overflow menu.
// - Per-source secrets saved strictly in `source_secrets.json` and NEVER exported.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_store.dart';
import 'nsfw_source_editor_dialog.dart';

/// Opens the Peach-Mitao NSFW Sources Manager inside a `FiraAdaptiveSheet`.
Future<void> showNsfwSourcesSheet(BuildContext context) {
  final nl = NsfwL10n.of(context);
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: nl.manageSourcesSheetTitle,
    maxDialogWidth: 660,
    builder: (_) => const NsfwSourcesSheet(),
  );
}

class NsfwSourcesSheet extends ConsumerStatefulWidget {
  const NsfwSourcesSheet({super.key});

  @override
  ConsumerState<NsfwSourcesSheet> createState() => _NsfwSourcesSheetState();
}

class _NsfwSourcesSheetState extends ConsumerState<NsfwSourcesSheet> {
  final Map<String, bool> _testingById = {};
  final Map<String, NsfwConnectionTestResult> _testResults = {};

  void _snack(String msg) {
    if (!mounted) return;
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _openEditor({NsfwSourceConfig? existing}) async {
    final secret = existing != null
        ? ref.read(nsfwOnlineSecretsProvider)[existing.id]
        : null;
    final res =
        await showFiraAdaptiveDialog<(NsfwSourceConfig, NsfwSourceSecret?)>(
          context: context,
          builder: (_) => NsfwSourceEditorDialog(
            existing: existing,
            existingSecret: secret,
          ),
        );
    if (res == null || !mounted) return;
    try {
      await ref
          .read(nsfwOnlineSourcesProvider.notifier)
          .upsertSource(res.$1, secret: res.$2);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _openJsonImport({String initialText = ''}) async {
    final imported = await showFiraAdaptiveDialog<int>(
      context: context,
      builder: (_) => NsfwSourceJsonImportDialog(initialText: initialText),
    );
    if (imported != null && imported > 0 && mounted) {
      _snack(NsfwL10n.of(context).sourcesImported(imported));
    }
  }

  Future<void> _importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    await _openJsonImport(initialText: data?.text?.trim() ?? '');
  }

  Future<void> _testSource(NsfwSourceConfig source) async {
    if (_testingById[source.id] == true) return;
    setState(() => _testingById[source.id] = true);
    try {
      final secret = ref.read(nsfwOnlineSecretsProvider)[source.id];
      final res = await ref
          .read(nsfwSourceEngineProvider)
          .testConnection(source, secret: secret);
      await ref
          .read(nsfwOnlineSourcesProvider.notifier)
          .recordHealth(
            source.id,
            ok: res.ok,
            errorMessage: res.failure?.message ?? res.message,
          );
      if (!mounted) return;
      setState(() => _testResults[source.id] = res);
    } finally {
      if (mounted) setState(() => _testingById.remove(source.id));
    }
  }

  Future<void> _exportRedacted(NsfwSourceConfig source) async {
    final json = ref
        .read(nsfwOnlineSourcesProvider.notifier)
        .exportSingleRedactedJson(source);
    await Clipboard.setData(ClipboardData(text: json));
    if (mounted) _snack(NsfwL10n.of(context).exportedRedactedSnack);
  }

  Future<void> _exportAllRedacted() async {
    final json = ref
        .read(nsfwOnlineSourcesProvider.notifier)
        .exportAllRedactedJson();
    await Clipboard.setData(ClipboardData(text: json));
    if (mounted) _snack(NsfwL10n.of(context).exportedRedactedSnack);
  }

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final sources = ref.watch(nsfwOnlineSourcesProvider);
    final secrets = ref.watch(nsfwOnlineSecretsProvider);

    return SizedBox(
      key: const Key('nsfw_sources_sheet'),
      height: 540,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FiraSurfaceCard(
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    nl.sourcesDisclaimer,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          // Action row: 1 Primary CTA + 1 Secondary + overflow menu (safe at 360-400dp)
          Row(
            children: [
              Flexible(
                child: FilledButton.icon(
                  key: const Key('nsfw_sources_add_btn'),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.md,
                      vertical: FiraSpacing.sm,
                    ),
                  ),
                  onPressed: () => unawaited(_openEditor()),
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: Text(
                    nl.addSource,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              Flexible(
                child: OutlinedButton.icon(
                  key: const Key('nsfw_sources_import_json_btn'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.md,
                      vertical: FiraSpacing.sm,
                    ),
                  ),
                  onPressed: () => unawaited(_openJsonImport()),
                  icon: const Icon(Icons.data_object_rounded, size: 16),
                  label: Text(
                    nl.importJson,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.xs),
              PopupMenuButton<String>(
                key: const Key('nsfw_sources_overflow_btn'),
                tooltip: nl.manageSources,
                icon: const Icon(Icons.more_horiz_rounded),
                onSelected: (value) {
                  if (value == 'clipboard') {
                    unawaited(_importFromClipboard());
                  } else if (value == 'export_all') {
                    unawaited(_exportAllRedacted());
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    key: const Key('nsfw_sources_clipboard_item'),
                    value: 'clipboard',
                    child: Row(
                      children: [
                        const Icon(Icons.content_paste_go_rounded, size: 18),
                        const SizedBox(width: FiraSpacing.sm),
                        Text(nl.importClipboard),
                      ],
                    ),
                  ),
                  if (sources.isNotEmpty)
                    PopupMenuItem(
                      key: const Key('nsfw_sources_export_all_item'),
                      value: 'export_all',
                      child: Row(
                        children: [
                          const Icon(Icons.ios_share_rounded, size: 18),
                          const SizedBox(width: FiraSpacing.sm),
                          Text(nl.exportRedacted),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          Expanded(
            child: sources.isEmpty
                ? Center(
                    child: Text(
                      nl.noSourcesBody,
                      textAlign: TextAlign.center,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: sources.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: FiraSpacing.sm),
                    itemBuilder: (context, index) {
                      final source = sources[index];
                      final testing = _testingById[source.id] == true;
                      final testRes = _testResults[source.id];
                      final hasSecret = secrets[source.id]?.isEmpty == false;
                      return _SourceItemCard(
                        key: Key('nsfw_source_card_${source.id}'),
                        source: source,
                        hasSecret: hasSecret,
                        testing: testing,
                        testResult: testRes,
                        onToggle: (v) => ref
                            .read(nsfwOnlineSourcesProvider.notifier)
                            .toggleEnabled(source.id, v),
                        onTest: () => unawaited(_testSource(source)),
                        onEdit: () => unawaited(_openEditor(existing: source)),
                        onExportRedacted: () =>
                            unawaited(_exportRedacted(source)),
                        onDelete: () => ref
                            .read(nsfwOnlineSourcesProvider.notifier)
                            .deleteSource(source.id),
                      );
                    },
                  ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('nsfw_sources_sheet_close_btn'),
              onPressed: () => Navigator.of(context).maybePop(),
              child: Text(nl.close),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceItemCard extends StatelessWidget {
  const _SourceItemCard({
    super.key,
    required this.source,
    required this.hasSecret,
    required this.testing,
    required this.testResult,
    required this.onToggle,
    required this.onTest,
    required this.onEdit,
    required this.onExportRedacted,
    required this.onDelete,
  });

  final NsfwSourceConfig source;
  final bool hasSecret;
  final bool testing;
  final NsfwConnectionTestResult? testResult;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTest;
  final VoidCallback onEdit;
  final VoidCallback onExportRedacted;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    // Max 2 badges per card: adapter type + health status (no ON/OFF badge next to Switch!)
    final healthTone = switch (source.lastStatus) {
      'ok' => FiraMetaTagTone.success,
      'error' => FiraMetaTagTone.danger,
      _ => FiraMetaTagTone.neutral,
    };
    final healthLabel = switch (source.lastStatus) {
      'ok' => nl.statusOnline,
      'error' => nl.statusError,
      _ => nl.statusIdle,
    };

    final metaParts = <String>[
      source.baseUrl,
      if (source.allowLan) 'LAN',
      if (hasSecret) 'Auth',
    ];

    return FiraSurfaceCard(
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            source.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        FiraMetaTag(label: nl.adapterLabel(source.adapterType)),
                        const SizedBox(width: FiraSpacing.xs),
                        FiraMetaTag(label: healthLabel, tone: healthTone),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      metaParts.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                key: Key('nsfw_source_switch_${source.id}'),
                value: source.enabled,
                onChanged: onToggle,
              ),
            ],
          ),
          if (testResult != null) ...[
            const SizedBox(height: FiraSpacing.xs),
            Text(
              testResult!.ok
                  ? nl.connectionOk(
                      testResult!.latencyMs,
                      testResult!.categoryCount,
                      testResult!.sampleItemCount,
                    )
                  : (testResult!.failure != null
                        ? '${nl.failureLabel(testResult!.failure!.code)} · ${testResult!.failure!.message}'
                        : (testResult!.message ?? nl.statusError)),
              key: Key('nsfw_source_test_result_${source.id}'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textTheme.labelSmall?.copyWith(
                color: testResult!.ok ? colors.success : colors.danger,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.sm),
          Row(
            children: [
              OutlinedButton.icon(
                key: Key('nsfw_source_test_btn_${source.id}'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, FiraSizes.segmentedHeight),
                ),
                onPressed: testing ? null : onTest,
                icon: testing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.radar_rounded, size: 16),
                label: Text(testing ? nl.testing : nl.testConnection),
              ),
              const Spacer(),
              PopupMenuButton<String>(
                key: Key('nsfw_source_menu_${source.id}'),
                icon: const Icon(Icons.more_horiz_rounded, size: 20),
                onSelected: (v) {
                  if (v == 'edit') onEdit();
                  if (v == 'export') onExportRedacted();
                  if (v == 'delete') onDelete();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'edit',
                    child: Row(
                      children: [
                        const Icon(Icons.edit_outlined, size: 18),
                        const SizedBox(width: FiraSpacing.sm),
                        Text(nl.editSource),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    key: Key('nsfw_source_export_${source.id}'),
                    value: 'export',
                    child: Row(
                      children: [
                        const Icon(Icons.ios_share_rounded, size: 18),
                        const SizedBox(width: FiraSpacing.sm),
                        Text(nl.exportRedacted),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    key: Key('nsfw_source_delete_${source.id}'),
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: colors.danger,
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        Text(
                          nl.delete,
                          style: TextStyle(color: colors.danger),
                        ),
                      ],
                    ),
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
