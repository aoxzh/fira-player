// Declarative API 1.3 plugin rule editor sheet extracted from `plugins_page.dart`.
//
// Features: starter API 1.3 rule template, Format JSON, Live Draft Test (opens
// `FiraPluginTestSheet`), and Save/Import with clear inline validation errors.

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'fira_plugin_test_sheet.dart';

/// Default API 1.3 starter template for declarative media source rules.
const String kFiraStarterRuleTemplate = '''{
  "api": "1.3",
  "id": "org.example.open-source",
  "name": "My Open Media Source",
  "version": "1.0.0",
  "author": "Community",
  "baseUrl": "https://api.example.org",
  "permissions": {
    "network": ["api.example.org"]
  },
  "search": {
    "request": {
      "method": "GET",
      "url": "{{baseUrl}}/v1/search",
      "query": {
        "q": "{{query}}",
        "limit": "{{limit}}"
      }
    },
    "list": "\$.items[*]",
    "fields": {
      "id": "\$.id",
      "title": "\$.title",
      "posterUrl": "\$.poster"
    }
  },
  "stream": {
    "request": {
      "url": "{{baseUrl}}/v1/items/{{id}}/stream"
    },
    "url": "\$.url",
    "mimeType": "\$.mimeType"
  }
}''';

/// Validates a rule JSON string (returns `null` when valid, or an error string).
String? validateRuleEditorInput(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return 'Rule JSON or share code cannot be empty.';
  }
  if (trimmed.startsWith('fira://rule/')) {
    return null;
  }
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! Map<String, dynamic>) {
      return 'Rule root must be a JSON object.';
    }
    if ((decoded['name']?.toString().trim() ?? '').isEmpty &&
        (decoded['id']?.toString().trim() ?? '').isEmpty) {
      return 'Rule JSON must include an "id" or "name" field.';
    }
    return null;
  } on FormatException catch (e) {
    return 'JSON syntax error: ${e.message}';
  }
}

/// Opens the declarative rule editor sheet and returns the validated rule text.
Future<String?> showFiraPluginRuleEditorSheet(
  BuildContext context, {
  String? initialText,
}) {
  final l10n = AppLocalizations.of(context);
  return showFiraAdaptiveSheet<String>(
    context: context,
    title: l10n.pluginsImportRule,
    subtitle: FiraLocaleText.of(
      context,
      en: 'Edit API 1.3 declarative JSON rules or paste a share code.',
      zhHans: '编辑 API 1.3 声明式 JSON 规则或粘贴分享码。',
      zhHant: '編輯 API 1.3 宣告式 JSON 規則或貼上分享碼。',
      ja: 'API 1.3 宣言型 JSON ルールを編集または共有コードを貼り付けます。',
    ),
    maxDialogWidth: 680,
    preferSideSheetOnWide: false,
    builder: (_) => FiraPluginRuleEditorBody(initialText: initialText),
  );
}

/// Interactive body widget for [showFiraPluginRuleEditorSheet].
class FiraPluginRuleEditorBody extends StatefulWidget {
  const FiraPluginRuleEditorBody({
    super.key,
    this.initialText,
    this.onTestDraftOverride,
  });

  final String? initialText;
  final Future<String> Function(String capability, String paramsJson)?
  onTestDraftOverride;

  @override
  State<FiraPluginRuleEditorBody> createState() =>
      _FiraPluginRuleEditorBodyState();
}

class _FiraPluginRuleEditorBodyState extends State<FiraPluginRuleEditorBody> {
  late final TextEditingController _controller;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initialText ?? kFiraStarterRuleTemplate,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _insertTemplate() {
    setState(() {
      _controller.text = kFiraStarterRuleTemplate;
      _error = null;
    });
  }

  void _formatJson() {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) {
      setState(() => _error = 'Rule JSON cannot be empty.');
      return;
    }
    try {
      final decoded = jsonDecode(trimmed);
      _controller.text = const JsonEncoder.withIndent('  ').convert(decoded);
      setState(() => _error = null);
    } on FormatException catch (e) {
      setState(() => _error = 'JSON syntax error: ${e.message}');
    }
  }

  Future<void> _testDraft() async {
    final raw = _controller.text.trim();
    final err = validateRuleEditorInput(raw);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() => _error = null);
    String name = 'Draft Rule';
    String id = 'draft.rule';
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        name = decoded['name']?.toString().trim().isNotEmpty == true
            ? decoded['name'].toString().trim()
            : name;
        id = decoded['id']?.toString().trim().isNotEmpty == true
            ? decoded['id'].toString().trim()
            : id;
      }
    } catch (_) {}

    final draftPlugin = FiraPluginInfo(
      id: id,
      name: name,
      version: 'draft',
      author: 'Local',
      kinds: const ['source', 'rule'],
      runtime: 'rule',
      enabled: true,
      capabilities: const ['search', 'browse', 'stream'],
      domains: const [],
      verified: false,
      installedAt: 0,
    );
    await showFiraPluginTestSheet(
      context,
      plugin: draftPlugin,
      draftRuleJson: raw,
      onInvokeOverride: widget.onTestDraftOverride,
    );
  }

  void _save() {
    final raw = _controller.text.trim();
    final err = validateRuleEditorInput(raw);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() => _error = null);
    Navigator.of(context).pop(raw);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final locale = Localizations.maybeLocaleOf(context);
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(FiraSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs,
            children: [
              OutlinedButton.icon(
                key: const Key('plugin_rule_template_btn'),
                onPressed: _insertTemplate,
                icon: const Icon(Icons.description_outlined, size: 16),
                label: Text(
                  FiraLocaleText.resolve(
                    locale,
                    en: 'API 1.3 Template',
                    zhHans: 'API 1.3 模板',
                    zhHant: 'API 1.3 範本',
                    ja: 'API 1.3 テンプレート',
                  ),
                ),
              ),
              OutlinedButton.icon(
                key: const Key('plugin_rule_format_btn'),
                onPressed: _formatJson,
                icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                label: Text(
                  FiraLocaleText.resolve(
                    locale,
                    en: 'Format JSON',
                    zhHans: '格式化 JSON',
                    zhHant: '格式化 JSON',
                    ja: 'JSON 整形',
                  ),
                ),
              ),
              OutlinedButton.icon(
                key: const Key('plugin_rule_test_draft_btn'),
                onPressed: _testDraft,
                icon: const Icon(Icons.science_outlined, size: 16),
                label: Text(
                  FiraLocaleText.resolve(
                    locale,
                    en: 'Live Draft Test',
                    zhHans: '实时草稿测试',
                    zhHant: '即時草稿測試',
                    ja: '下書きテスト',
                  ),
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Container(
              key: const Key('plugin_rule_error_banner'),
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.sm + 2,
                vertical: FiraSpacing.xs + 2,
              ),
              decoration: BoxDecoration(
                color: colors.danger.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(FiraRadius.sm),
                border: Border.all(
                  color: colors.danger.withValues(alpha: 0.35),
                  width: 0.75,
                ),
              ),
              child: Text(
                _error!,
                style: textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.sm),
          SizedBox(
            height: 220,
            child: TextField(
              key: const Key('plugin_rule_editor_input'),
              controller: _controller,
              expands: true,
              maxLines: null,
              minLines: null,
              autocorrect: false,
              textAlignVertical: TextAlignVertical.top,
              style: textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                height: 1.45,
              ),
              decoration: InputDecoration(
                hintText: l10n.pluginsRuleInputHint,
                border: const OutlineInputBorder(),
                contentPadding: const EdgeInsets.all(FiraSpacing.md),
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(l10n.connectCancel),
              ),
              const SizedBox(width: FiraSpacing.sm),
              FilledButton.icon(
                key: const Key('plugin_rule_save_btn'),
                onPressed: _save,
                icon: const Icon(Icons.save_outlined, size: 17),
                label: Text(l10n.connectAdd),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
