// Isolated Kazumi-compatible NSFW Online Rules management sheet.
//
// Supports:
// - Importing user-supplied JSON object/array or Kazumi Base64 share strings
// - Importing local `.json` rule files
// - Importing a single rule URL or `index.json` rule collection subscription
// - Toggling rules ON/OFF, live search testing, exporting JSON/Base64, and deletion
//
// Compliance: Fira Player bundles ZERO adult websites or media streams.

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../anime/kazumi_rule_preview_card.dart';
import 'nsfw_online_store.dart';

/// Opens the isolated NSFW online rule manager sheet.
Future<void> showNsfwRulesSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const FractionallySizedBox(
      heightFactor: 0.88,
      child: NsfwRulesSheet(),
    ),
  );
}

class NsfwRulesSheet extends ConsumerStatefulWidget {
  const NsfwRulesSheet({super.key});

  @override
  ConsumerState<NsfwRulesSheet> createState() => _NsfwRulesSheetState();
}

class _NsfwRulesSheetState extends ConsumerState<NsfwRulesSheet> {
  bool _busy = false;
  int _syncCompleted = 0;
  int _syncTotal = 0;

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> _pasteJson({String initialValue = ''}) async {
    final l10n = AppLocalizations.of(context);
    final raw = await showKazumiRuleImportDialog(
      context,
      dialogKey: const Key('nsfw_rule_paste_dialog'),
      inputKey: const Key('nsfw_rule_dialog_input'),
      confirmKey: const Key('nsfw_rule_dialog_confirm_btn'),
      clipboardBtnKey: const Key('nsfw_rule_dialog_clipboard_btn'),
      title: l10n.animeRulePasteJson,
      hintText: '{"api":"1","type":"nsfw",...} or Kazumi Base64 share string',
      cancelLabel: l10n.serverCancel,
      confirmLabel: l10n.pluginsImportRule,
      initialValue: initialValue,
    );
    if (raw == null || raw.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final count = await ref
          .read(nsfwOnlineRulesProvider.notifier)
          .importFromJsonString(raw);
      _snack(l10n.nsfwOnlineImportedCount(count));
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pasteFromClipboardQuick() async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    String clipText = '';
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      clipText = data?.text?.trim() ?? '';
    } catch (_) {}
    if (!mounted) return;
    if (clipText.isEmpty) {
      _snack(zh ? '剪贴板为空，请先复制规则 JSON 或 Base64' : 'Clipboard is empty');
      return;
    }
    await _pasteJson(initialValue: clipText);
  }

  Future<void> _importLocalFile() async {
    final l10n = AppLocalizations.of(context);
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final content = await File(path).readAsString();
      final count = await ref
          .read(nsfwOnlineRulesProvider.notifier)
          .importFromJsonString(content);
      _snack(l10n.nsfwOnlineImportedCount(count));
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFromUrl() async {
    final l10n = AppLocalizations.of(context);
    final url = await showDialog<String>(
      context: context,
      builder: (_) => _NsfwTextInputDialog(
        key: const Key('nsfw_rule_url_dialog'),
        title: l10n.animeRuleImportUrl,
        hintText: 'https://example.invalid/nsfw-rules/index.json',
        cancelLabel: l10n.serverCancel,
        confirmLabel: l10n.pluginsImportRule,
        width: 460,
      ),
    );
    if (url == null || url.isEmpty || !mounted) return;
    setState(() {
      _busy = true;
      _syncCompleted = 0;
      _syncTotal = 0;
    });
    try {
      final count = await ref
          .read(nsfwOnlineRulesProvider.notifier)
          .importFromUrl(
            url,
            onProgress: (completed, total) {
              if (!mounted) return;
              setState(() {
                _syncCompleted = completed;
                _syncTotal = total;
              });
            },
          );
      _snack(l10n.nsfwOnlineImportedCount(count));
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _syncCompleted = 0;
          _syncTotal = 0;
        });
      }
    }
  }

  Future<void> _testRule(KazumiRuleModel rule) {
    return showDialog<void>(
      context: context,
      builder: (_) => _NsfwRuleTestDialog(
        rule: rule,
        engine: ref.read(nsfwOnlineEngineProvider),
      ),
    );
  }

  Future<void> _copyText(String value) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    _snack(AppLocalizations.of(context).pluginsCopied);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final rules = ref.watch(nsfwOnlineRulesProvider);

    return SafeArea(
      key: const Key('nsfw_rules_sheet'),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.lg,
              FiraSpacing.md,
              FiraSpacing.md,
              FiraSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(Icons.rule_folder_rounded, color: colors.onSurfaceVariant),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    '${l10n.nsfwOnlineRulesSheetTitle} (${rules.length})',
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('nsfw_rules_sheet_close_btn'),
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg),
            child: FiraSurfaceCard(
              backgroundColor: colors.surfaceVariant,
              padding: const EdgeInsets.all(FiraSpacing.sm + 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.verified_user_outlined,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      l10n.nsfwOnlineRulesDisclaimer,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg),
            child: Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.sm,
              children: [
                FilledButton.icon(
                  key: const Key('nsfw_rules_clipboard_quick_btn'),
                  onPressed: _busy ? null : _pasteFromClipboardQuick,
                  icon: const Icon(Icons.content_paste_go_rounded, size: 18),
                  label: Text(
                    Localizations.localeOf(
                          context,
                        ).languageCode.startsWith('zh')
                        ? '从剪贴板导入'
                        : 'Paste from Clipboard',
                  ),
                ),
                FilledButton.tonalIcon(
                  key: const Key('nsfw_rules_paste_json_btn'),
                  onPressed: _busy ? null : () => _pasteJson(),
                  icon: const Icon(Icons.paste_rounded, size: 18),
                  label: Text(l10n.animeRulePasteJson),
                ),
                FilledButton.tonalIcon(
                  key: const Key('nsfw_rules_import_file_btn'),
                  onPressed: _busy ? null : _importLocalFile,
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: Text(l10n.animeRuleImportFile),
                ),
                OutlinedButton.icon(
                  key: const Key('nsfw_rules_import_url_btn'),
                  onPressed: _busy ? null : _importFromUrl,
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: Text(l10n.animeRuleImportUrl),
                ),
              ],
            ),
          ),
          if (_busy) ...[
            const SizedBox(height: FiraSpacing.sm),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg),
              child: LinearProgressIndicator(
                value: _syncTotal > 0 ? _syncCompleted / _syncTotal : null,
                minHeight: 2,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          Expanded(
            child: rules.isEmpty
                ? Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(FiraSpacing.xl),
                      child: FiraEmptyState(
                        key: const Key('nsfw_rules_empty_state'),
                        pose: FiraMascotPose.thinking,
                        title: l10n.nsfwOnlineEmptyRulesTitle,
                        body: l10n.nsfwOnlineEmptyRulesBody,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(
                      FiraSpacing.lg,
                      0,
                      FiraSpacing.lg,
                      FiraSpacing.xl,
                    ),
                    itemCount: rules.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: FiraSpacing.sm),
                    itemBuilder: (context, index) {
                      final rule = rules[index];
                      return _NsfwRuleCard(
                        key: Key('nsfw_rule_card_${rule.name}'),
                        rule: rule,
                        onToggle: (v) => ref
                            .read(nsfwOnlineRulesProvider.notifier)
                            .toggleEnabled(rule.name, v),
                        onTest: () => _testRule(rule),
                        onCopyJson: () => _copyText(
                          ref
                              .read(nsfwOnlineRulesProvider.notifier)
                              .exportRuleJson(rule),
                        ),
                        onCopyBase64: () => _copyText(
                          ref
                              .read(nsfwOnlineRulesProvider.notifier)
                              .exportRuleBase64(rule),
                        ),
                        onDelete: () => ref
                            .read(nsfwOnlineRulesProvider.notifier)
                            .deleteRule(rule.name),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _NsfwRuleCard extends StatelessWidget {
  const _NsfwRuleCard({
    super.key,
    required this.rule,
    required this.onToggle,
    required this.onTest,
    required this.onCopyJson,
    required this.onCopyBase64,
    required this.onDelete,
  });

  final KazumiRuleModel rule;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTest;
  final VoidCallback onCopyJson;
  final VoidCallback onCopyBase64;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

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
                    Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xxs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          rule.name,
                          style: textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        FiraMetaTag(label: 'v${rule.version}'),
                        FiraMetaTag(label: rule.isApiSearch ? 'API' : 'XPath'),
                        if (rule.useWebview) const FiraMetaTag(label: 'WebView'),
                        if (rule.adBlocker) const FiraMetaTag(label: 'AdBlock'),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      rule.baseURL,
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
                key: Key('nsfw_rule_switch_${rule.name}'),
                value: rule.enabled,
                onChanged: onToggle,
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              OutlinedButton.icon(
                key: Key('nsfw_rule_test_btn_${rule.name}'),
                onPressed: onTest,
                icon: const Icon(Icons.play_arrow_rounded, size: 16),
                label: Text(l10n.nsfwOnlineRuleTestBtn),
              ),
              TextButton.icon(
                onPressed: onCopyJson,
                icon: const Icon(Icons.code_rounded, size: 16),
                label: Text(l10n.nsfwOnlineCopyJson),
              ),
              TextButton.icon(
                onPressed: onCopyBase64,
                icon: const Icon(Icons.share_rounded, size: 16),
                label: Text(l10n.nsfwOnlineCopyBase64),
              ),
              TextButton.icon(
                key: Key('nsfw_rule_delete_btn_${rule.name}'),
                onPressed: onDelete,
                style: TextButton.styleFrom(foregroundColor: colors.danger),
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label: Text(l10n.sourcesDeleteConfirmBtn),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NsfwTextInputDialog extends StatefulWidget {
  const _NsfwTextInputDialog({
    super.key,
    required this.title,
    required this.hintText,
    required this.cancelLabel,
    required this.confirmLabel,
    this.width = 440,
  });

  final String title;
  final String hintText;
  final String cancelLabel;
  final String confirmLabel;
  final double width;

  @override
  State<_NsfwTextInputDialog> createState() => _NsfwTextInputDialogState();
}

class _NsfwTextInputDialogState extends State<_NsfwTextInputDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: widget.width,
        child: TextField(
          key: const Key('nsfw_rule_dialog_input'),
          controller: _ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: widget.hintText,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          key: const Key('nsfw_rule_dialog_confirm_btn'),
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _NsfwRuleTestDialog extends StatefulWidget {
  const _NsfwRuleTestDialog({required this.rule, required this.engine});

  final KazumiRuleModel rule;
  final KazumiRuleEngine engine;

  @override
  State<_NsfwRuleTestDialog> createState() => _NsfwRuleTestDialogState();
}

class _NsfwRuleTestDialogState extends State<_NsfwRuleTestDialog> {
  final TextEditingController _ctrl = TextEditingController();
  bool _running = false;
  String? _error;
  List<KazumiSearchItem>? _results;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _runTest() async {
    final kw = _ctrl.text.trim();
    if (kw.isEmpty || _running) return;
    setState(() {
      _running = true;
      _error = null;
      _results = null;
    });
    try {
      final hits = await widget.engine
          .search(widget.rule, kw)
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() => _results = hits);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;

    return AlertDialog(
      title: Text(l10n.nsfwOnlineRuleTestTitle(widget.rule.name)),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('nsfw_rule_test_input'),
                    controller: _ctrl,
                    autofocus: true,
                    onSubmitted: (_) => _runTest(),
                    decoration: InputDecoration(
                      hintText: l10n.nsfwOnlineRuleTestHint,
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FilledButton(
                  key: const Key('nsfw_rule_test_run_btn'),
                  onPressed: _running ? null : _runTest,
                  child: Text(l10n.nsfwOnlineRuleTestBtn),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
            if (_running)
              const LinearProgressIndicator(minHeight: 2)
            else if (_error != null)
              Text(
                _error!,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.danger),
              )
            else if (_results != null)
              if (_results!.isEmpty)
                Text(
                  l10n.nsfwOnlineRuleTestEmpty,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _results!.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final hit = _results![i];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          hit.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          hit.detailUrl,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    },
                  ),
                ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectClose),
        ),
      ],
    );
  }
}
