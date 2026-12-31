// Live plugin invoke & latency tester sheet extracted from `plugins_page.dart`.
//
// Supports testing installed plugins and unsaved declarative rule drafts across
// subtitle, metadata, danmaku, browse, search, stream, and video capabilities
// with a Stopwatch latency pill, Pretty/Raw JSON toggle, and copy action.

import 'dart:convert';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'plugin_l10n.dart';

/// Standard test capabilities supported by FirePlayer's plugin workbench.
const List<String> kFiraPluginTestCapabilities = <String>[
  'search',
  'browse',
  'stream',
  'subtitle',
  'metadata',
  'danmaku',
  'video',
];

/// Returns default sample JSON params for [capability].
String defaultParamsForPluginCapability(String capability) =>
    switch (capability) {
      'browse' => '{"path":"","limit":20}',
      'stream' => '{"id":"demo","quality":"high"}',
      'subtitle' => '{"action":"search","title":"Dune","language":"zh-Hans"}',
      'danmaku' => '{"title":"Frieren","episodeNo":1}',
      'metadata' =>
        '{"query":"Interstellar","year":2014,"mediaKind":"movie"}',
      'video' =>
        '{"url":"https://archive.org/details/night_of_the_living_dead"}',
      'lyrics' => '{"title":"Sample","artist":"Artist"}',
      _ => '{"query":"Dune","limit":10}',
    };

/// Executes a read-only local dry-run preview for an unsaved declarative rule
/// JSON draft, interpolating request templates and checking `permissions.network`
/// without calling `FiraCore.pluginInvoke` (which only accepts installed plugins).
String dryRunDraftRule({
  required String draftRuleJson,
  required String capability,
  required String paramsJson,
}) {
  final trimmed = draftRuleJson.trim();
  if (trimmed.startsWith('fira://rule/')) {
    return jsonEncode({
      'mode': 'draft_dry_run',
      'valid': true,
      'format': 'share_code',
      'capability': capability,
      'note': 'Import share code to inspect resolved manifest and execute live calls.',
    });
  }
  final decoded = jsonDecode(trimmed);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Rule draft root must be a JSON object.');
  }
  final rawParams = paramsJson.trim().isEmpty ? '{}' : paramsJson.trim();
  final parsedParams = jsonDecode(rawParams);
  if (parsedParams is! Map<String, dynamic>) {
    throw const FormatException('Parameters must be a JSON object.');
  }

  final baseUrl = decoded['baseUrl']?.toString().trim() ?? '';
  final perms = decoded['permissions'];
  final allowedHosts = <String>[
    if (perms is Map && perms['network'] is List)
      for (final h in perms['network'] as List)
        if (h.toString().trim().isNotEmpty) h.toString().trim().toLowerCase(),
  ];

  final vars = <String, String>{
    'baseUrl': baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl,
    for (final entry in parsedParams.entries)
      entry.key: entry.value?.toString() ?? '',
  };
  String interpolate(String input) => input.replaceAllMapped(
    RegExp(r'\{\{\s*([a-zA-Z0-9_]+)\s*\}\}'),
    (m) => vars[m.group(1)] ?? m.group(0)!,
  );

  final warnings = <String>[];
  final capSpec = decoded[capability];
  Map<String, Object?>? resolvedRequest;
  Object? listPath;
  Object? declaredFields;

  if (capSpec is! Map<String, dynamic>) {
    warnings.add(
      'Rule draft does not define a "$capability" section.',
    );
  } else {
    final req = capSpec['request'];
    if (req is Map<String, dynamic>) {
      final method = (req['method']?.toString() ?? 'GET').toUpperCase();
      final rawUrl = req['url']?.toString() ?? '';
      final url = interpolate(rawUrl);
      final queryOut = <String, String>{};
      if (req['query'] is Map) {
        for (final entry in (req['query'] as Map).entries) {
          queryOut[entry.key.toString()] = interpolate(
            entry.value?.toString() ?? '',
          );
        }
      }
      final uri = Uri.tryParse(url);
      if (uri == null || uri.host.isEmpty) {
        warnings.add('Resolved request URL is invalid: $url');
      } else {
        final host = uri.host.toLowerCase();
        final covered = allowedHosts.any(
          (allowed) => host == allowed || host.endsWith('.$allowed'),
        );
        if (!covered) {
          warnings.add(
            'Host "$host" is not listed in permissions.network.',
          );
        }
      }
      resolvedRequest = {
        'method': method,
        'url': url,
        if (queryOut.isNotEmpty) 'query': queryOut,
      };
    }
    listPath = capSpec['list'];
    declaredFields = capSpec['fields'] ?? capSpec['url'];
  }

  return jsonEncode({
    'mode': 'draft_dry_run',
    'valid': warnings.isEmpty,
    'id': decoded['id']?.toString(),
    'name': decoded['name']?.toString(),
    'api': decoded['api']?.toString(),
    'capability': capability,
    'networkPermissions': allowedHosts,
    'resolvedRequest': ?resolvedRequest,
    'list': ?listPath,
    'extraction': ?declaredFields,
    'warnings': warnings,
  });
}

/// Opens the live plugin test sheet/dialog.
Future<void> showFiraPluginTestSheet(
  BuildContext context, {
  required FiraPluginInfo plugin,
  String? draftRuleJson,
  Future<String> Function(String capability, String paramsJson)? onInvokeOverride,
}) {
  final l10n = AppLocalizations.of(context);
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: '${l10n.pluginsTestCall} · ${plugin.name}',
    subtitle: draftRuleJson != null
        ? pluginText(
            context,
            en: 'Draft rule preview (in-memory read-only test)',
            zhHans: '规则草稿预览（内存只读测试，不写入片库）',
            zhHant: '規則草稿預覽（記憶體唯讀測試，不寫入片庫）',
            ja: 'ルール下書きプレビュー（メモリ上の読み取り専用テスト）',
          )
        : '${plugin.id} · v${plugin.version}',
    maxDialogWidth: 620,
    preferSideSheetOnWide: false,
    builder: (_) => FiraPluginTestSheetBody(
      plugin: plugin,
      draftRuleJson: draftRuleJson,
      onInvokeOverride: onInvokeOverride,
    ),
  );
}

/// Interactive body widget for [showFiraPluginTestSheet].
class FiraPluginTestSheetBody extends ConsumerStatefulWidget {
  const FiraPluginTestSheetBody({
    super.key,
    required this.plugin,
    this.draftRuleJson,
    this.onInvokeOverride,
  });

  final FiraPluginInfo plugin;
  final String? draftRuleJson;
  final Future<String> Function(String capability, String paramsJson)?
  onInvokeOverride;

  @override
  ConsumerState<FiraPluginTestSheetBody> createState() =>
      _FiraPluginTestSheetBodyState();
}

class _FiraPluginTestSheetBodyState
    extends ConsumerState<FiraPluginTestSheetBody> {
  late final List<String> _capabilities;
  late String _capability;
  late final TextEditingController _paramsCtrl;
  bool _running = false;
  bool _prettyPrint = false;
  bool _isError = false;
  int? _latencyMs;
  String? _rawOutput;

  @override
  void initState() {
    super.initState();
    final set = <String>{
      ...widget.plugin.capabilities,
      ...kFiraPluginTestCapabilities,
    };
    _capabilities = set.where((c) => c.trim().isNotEmpty).toList();
    _capability = widget.plugin.capabilities.isNotEmpty
        ? widget.plugin.capabilities.first
        : (_capabilities.isNotEmpty ? _capabilities.first : 'search');
    _paramsCtrl = TextEditingController(
      text: defaultParamsForPluginCapability(_capability),
    );
  }

  @override
  void dispose() {
    _paramsCtrl.dispose();
    super.dispose();
  }

  String _formatOutput(String raw) {
    if (!_prettyPrint) return raw;
    try {
      final decoded = jsonDecode(raw);
      return const JsonEncoder.withIndent('  ').convert(decoded);
    } catch (_) {
      return raw;
    }
  }

  bool _isValidJson(String raw) {
    try {
      jsonDecode(raw);
      return true;
    } catch (_) {
      return false;
    }
  }

  String _sanitizeError(Object error) {
    final firstLine = '$error'
        .trim()
        .split('\n')
        .first
        .trim()
        .replaceFirst(
          RegExp(
            r'^(?:StateError|Bad state|FormatException|Exception|PlatformException|AnyhowException):\s*',
          ),
          '',
        );
    return firstLine.length > 220
        ? '${firstLine.substring(0, 220)}…'
        : firstLine;
  }

  Future<void> _run() async {
    if (_running || _capability.isEmpty) return;
    setState(() {
      _running = true;
      _isError = false;
      _latencyMs = null;
      _rawOutput = null;
    });
    final watch = Stopwatch()..start();
    try {
      final String res;
      if (widget.onInvokeOverride != null) {
        res = await widget.onInvokeOverride!(_capability, _paramsCtrl.text);
      } else if (widget.draftRuleJson != null) {
        res = dryRunDraftRule(
          draftRuleJson: widget.draftRuleJson!,
          capability: _capability,
          paramsJson: _paramsCtrl.text,
        );
      } else {
        res = await ref
            .read(firaCoreProvider)
            .pluginInvoke(
              pluginId: widget.plugin.id,
              capability: _capability,
              paramsJson: _paramsCtrl.text,
            );
      }
      watch.stop();
      if (!mounted) return;
      setState(() {
        _latencyMs = watch.elapsedMilliseconds;
        _rawOutput = res;
        _isError = false;
      });
    } catch (e) {
      watch.stop();
      if (!mounted) return;
      setState(() {
        _latencyMs = watch.elapsedMilliseconds;
        _rawOutput = _sanitizeError(e);
        _isError = true;
      });
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _copyOutput() async {
    final raw = _rawOutput;
    if (raw == null) return;
    await Clipboard.setData(ClipboardData(text: _formatOutput(raw)));
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(l10n.pluginsCopied)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final locale = Localizations.maybeLocaleOf(context);
    final textTheme = Theme.of(context).textTheme;
    final displayOutput = _rawOutput != null ? _formatOutput(_rawOutput!) : null;
    final canPretty = _rawOutput != null && !_isError && _isValidJson(_rawOutput!);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(FiraSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: const Key('plugin_test_capability_dropdown'),
            initialValue: _capability,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: FiraLocaleText.resolve(
                locale,
                en: 'Capability',
                zhHans: '测试能力',
                zhHant: '測試能力',
                ja: '機能',
              ),
              border: const OutlineInputBorder(),
            ),
            items: [
              for (final cap in _capabilities)
                DropdownMenuItem(value: cap, child: Text(cap)),
            ],
            onChanged: _running
                ? null
                : (v) {
                    if (v == null) return;
                    setState(() {
                      _capability = v;
                      _paramsCtrl.text = defaultParamsForPluginCapability(v);
                    });
                  },
          ),
          const SizedBox(height: FiraSpacing.sm),
          TextField(
            key: const Key('plugin_test_params_input'),
            controller: _paramsCtrl,
            maxLines: 4,
            minLines: 2,
            autocorrect: false,
            style: textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
            decoration: InputDecoration(
              labelText: l10n.pluginsInvokeQuery,
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          Row(
            children: [
              if (_latencyMs != null)
                FiraMetaTag(
                  key: const Key('plugin_test_latency_pill'),
                  label: '$_latencyMs ms',
                  tone: _isError
                      ? FiraMetaTagTone.danger
                      : FiraMetaTagTone.success,
                ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(l10n.connectClose),
              ),
              const SizedBox(width: FiraSpacing.sm),
              FilledButton.icon(
                key: const Key('plugin_test_run_btn'),
                onPressed: (_running || _capability.isEmpty) ? null : _run,
                icon: _running
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow_rounded, size: 18),
                label: Text(l10n.pluginsInvokeRun),
              ),
            ],
          ),
          if (displayOutput != null) ...[
            const SizedBox(height: FiraSpacing.md),
            Row(
              children: [
                Text(
                  _isError
                      ? FiraLocaleText.resolve(
                          locale,
                          en: 'Error Response',
                          zhHans: '调用失败',
                          zhHant: '呼叫失敗',
                          ja: 'エラー応答',
                        )
                      : FiraLocaleText.resolve(
                          locale,
                          en: 'Response Output',
                          zhHans: '返回结果',
                          zhHant: '回傳結果',
                          ja: 'レスポンス出力',
                        ),
                  style: textTheme.labelMedium?.copyWith(
                    color: _isError ? colors.danger : colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                if (canPretty)
                  TextButton.icon(
                    key: const Key('plugin_test_format_toggle_btn'),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () =>
                        setState(() => _prettyPrint = !_prettyPrint),
                    icon: const Icon(Icons.data_object_rounded, size: 15),
                    label: Text(
                      _prettyPrint
                          ? FiraLocaleText.resolve(
                              locale,
                              en: 'Raw',
                              zhHans: '原始',
                              zhHant: '原始',
                              ja: '生JSON',
                            )
                          : FiraLocaleText.resolve(
                              locale,
                              en: 'Format',
                              zhHans: '格式化',
                              zhHant: '格式化',
                              ja: '整形',
                            ),
                    ),
                  ),
                IconButton(
                  key: const Key('plugin_test_copy_btn'),
                  tooltip: l10n.commonCopy,
                  visualDensity: VisualDensity.compact,
                  onPressed: _copyOutput,
                  icon: const Icon(Icons.copy_rounded, size: 16),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            Container(
              key: const Key('plugin_test_output_box'),
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 280),
              padding: const EdgeInsets.all(FiraSpacing.sm + 2),
              decoration: BoxDecoration(
                color: _isError
                    ? colors.danger.withValues(alpha: 0.08)
                    : colors.surfaceVariant,
                borderRadius: BorderRadius.circular(FiraRadius.sm),
                border: Border.all(
                  color: _isError
                      ? colors.danger.withValues(alpha: 0.35)
                      : colors.hairlineBorder,
                  width: 0.75,
                ),
              ),
              child: SingleChildScrollView(
                child: SelectableText(
                  displayOutput,
                  style: textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    height: 1.4,
                    color: _isError ? colors.danger : colors.onSurface,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
