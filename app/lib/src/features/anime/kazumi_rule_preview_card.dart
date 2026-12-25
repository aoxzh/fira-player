// Shared Kazumi-compatible rule import preview card, 1-tap clipboard import
// dialog, and live search source latency + hit badge helpers.
//
// Used by both Online Anime (`KazumiRulesSheet`, `KazumiLiveSearchPanel`) and
// isolated Online NSFW (`NsfwRulesSheet`, `NsfwOnlinePanel`). All colors come
// strictly from `tokens.dart` (`context.firaColors`).

import 'package:flutter/services.dart' show Clipboard;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'kazumi_rule_service.dart';

/// Parsed live preview result for user-entered or pasted rule JSON/Base64.
@immutable
class KazumiRulePreviewResult {
  const KazumiRulePreviewResult({
    this.rules = const [],
    this.error,
    this.isEmpty = false,
  });

  final List<KazumiRuleModel> rules;
  final String? error;
  final bool isEmpty;

  bool get isValid => !isEmpty && error == null && rules.isNotEmpty;
}

/// Safely parses raw JSON object/array or Kazumi Base64 string without throwing.
KazumiRulePreviewResult parseKazumiRulePreview(String rawInput) {
  final cleaned = stripKazumiBom(rawInput);
  if (cleaned.isEmpty) {
    return const KazumiRulePreviewResult(isEmpty: true);
  }
  try {
    final rules = parseKazumiRulesJson(cleaned);
    return KazumiRulePreviewResult(rules: rules);
  } on FormatException catch (e) {
    return KazumiRulePreviewResult(error: e.message);
  } catch (e) {
    return KazumiRulePreviewResult(error: '$e');
  }
}

/// Formats a millisecond search duration concisely (`320ms` or `1.4s`).
String formatSearchLatency(int latencyMs) {
  final clamped = latencyMs < 0 ? 0 : latencyMs;
  if (clamped >= 1000) {
    return '${(clamped / 1000).toStringAsFixed(1)}s';
  }
  return '${clamped}ms';
}

/// Subtle pill showing per-source latency and hit count (e.g. `320ms · 12`).
class KazumiLatencyHitPill extends StatelessWidget {
  const KazumiLatencyHitPill({
    super.key,
    required this.hitCount,
    this.latencyMs,
    this.hasError = false,
  });

  final int hitCount;
  final int? latencyMs;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    final Color accentColor;
    final Color bgColor;
    if (hasError) {
      accentColor = colors.danger;
      bgColor = colors.danger.withValues(alpha: 0.14);
    } else if (latencyMs != null && latencyMs! >= 1500) {
      accentColor = colors.warning;
      bgColor = colors.warning.withValues(alpha: 0.14);
    } else if (latencyMs != null && latencyMs! < 600 && hitCount > 0) {
      accentColor = colors.success;
      bgColor = colors.success.withValues(alpha: 0.14);
    } else {
      accentColor = colors.onSurfaceVariant;
      bgColor = colors.surfaceVariant;
    }

    final parts = <String>[
      if (latencyMs != null) formatSearchLatency(latencyMs!),
      '$hitCount',
    ];

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.xs + 2,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        border: Border.all(color: accentColor.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            hasError
                ? Icons.error_outline_rounded
                : (latencyMs != null && latencyMs! < 600
                      ? Icons.bolt_rounded
                      : Icons.speed_rounded),
            size: 12,
            color: accentColor,
          ),
          const SizedBox(width: 3),
          Text(
            parts.join(' · '),
            style: textTheme.labelSmall?.copyWith(
              color: accentColor,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Live parsed preview card rendered inside rule import dialogs before importing.
class KazumiRulePreviewCard extends StatelessWidget {
  const KazumiRulePreviewCard({
    super.key,
    required this.preview,
  });

  final KazumiRulePreviewResult preview;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    if (preview.isEmpty) {
      return FiraSurfaceCard(
        key: const Key('rule_preview_empty_card'),
        backgroundColor: colors.surfaceVariant,
        padding: const EdgeInsets.all(FiraSpacing.sm),
        child: Row(
          children: [
            Icon(
              Icons.preview_outlined,
              size: 16,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: FiraSpacing.xs),
            Expanded(
              child: Text(
                zh
                    ? '粘贴 JSON 或 Base64 规则后将实时预览名称、域名与解析能力'
                    : 'Paste rule JSON or Base64 to preview name, host & capabilities',
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (!preview.isValid) {
      return FiraSurfaceCard(
        key: const Key('rule_preview_error_card'),
        backgroundColor: colors.danger.withValues(alpha: 0.1),
        padding: const EdgeInsets.all(FiraSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.error_outline_rounded, size: 16, color: colors.danger),
            const SizedBox(width: FiraSpacing.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    zh ? '规则格式校验失败' : 'Invalid Rule Format',
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.danger,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (preview.error != null && preview.error!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      preview.error!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }

    final visibleRules = preview.rules.take(3).toList(growable: false);
    final hiddenCount = preview.rules.length - visibleRules.length;

    return FiraSurfaceCard(
      key: const Key('rule_preview_valid_card'),
      backgroundColor: colors.surfaceVariant,
      padding: const EdgeInsets.all(FiraSpacing.sm + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.check_circle_outline_rounded,
                size: 16,
                color: colors.success,
              ),
              const SizedBox(width: FiraSpacing.xs),
              Expanded(
                child: Text(
                  zh
                      ? '校验通过 · 共 ${preview.rules.length} 条可导入规则'
                      : 'Valid · ${preview.rules.length} rule(s) ready to import',
                  style: textTheme.labelMedium?.copyWith(
                    color: colors.success,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs),
          for (var i = 0; i < visibleRules.length; i++) ...[
            if (i > 0)
              Divider(
                height: FiraSpacing.sm,
                color: colors.hairlineBorder,
              ),
            _RulePreviewRow(rule: visibleRules[i], zh: zh),
          ],
          if (hiddenCount > 0) ...[
            const SizedBox(height: FiraSpacing.xs),
            Text(
              zh ? '以及另外 $hiddenCount 条规则...' : '+ $hiddenCount more rule(s)...',
              style: textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RulePreviewRow extends StatelessWidget {
  const _RulePreviewRow({required this.rule, required this.zh});

  final KazumiRuleModel rule;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final hasChapter = rule.isApiChapter || rule.chapterRoads.isNotEmpty;
    final searchLabel = rule.isApiSearch
        ? (zh ? '搜索: API' : 'Search: API')
        : (zh ? '搜索: XPath' : 'Search: XPath');
    final chapterLabel = rule.isApiChapter
        ? (zh ? '选集: API' : 'Chapters: API')
        : (hasChapter
              ? (zh ? '选集: XPath' : 'Chapters: XPath')
              : (zh ? '选集: 未配置' : 'Chapters: None'));
    final snifferLabel = rule.useWebview
        ? (zh ? '嗅探: WebView' : 'Sniffer: WebView')
        : (zh ? '嗅探: 直连' : 'Sniffer: Direct');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                rule.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: FiraSpacing.xs),
            FiraMetaTag(label: 'v${rule.version}'),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          rule.baseURL,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelSmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: FiraSpacing.xs),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xxs,
          children: [
            FiraMetaTag(label: searchLabel, tone: FiraMetaTagTone.accent),
            FiraMetaTag(
              label: chapterLabel,
              tone: hasChapter
                  ? FiraMetaTagTone.success
                  : FiraMetaTagTone.neutral,
            ),
            FiraMetaTag(
              label: snifferLabel,
              tone: rule.useWebview
                  ? FiraMetaTagTone.neutral
                  : FiraMetaTagTone.success,
            ),
            if (rule.usePost) const FiraMetaTag(label: 'POST'),
            if (rule.adBlocker) const FiraMetaTag(label: 'AdBlock'),
          ],
        ),
      ],
    );
  }
}

/// Interactive rule import dialog with 1-tap "Paste from Clipboard" and live
/// JSON/Base64 validation preview before confirming import.
Future<String?> showKazumiRuleImportDialog(
  BuildContext context, {
  Key? dialogKey,
  Key? inputKey,
  Key? confirmKey,
  Key? clipboardBtnKey,
  required String title,
  required String hintText,
  required String cancelLabel,
  required String confirmLabel,
  String initialValue = '',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _KazumiRuleImportDialog(
      key: dialogKey,
      inputKey: inputKey,
      confirmKey: confirmKey,
      clipboardBtnKey: clipboardBtnKey,
      title: title,
      hintText: hintText,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
      initialValue: initialValue,
    ),
  );
}

class _KazumiRuleImportDialog extends StatefulWidget {
  const _KazumiRuleImportDialog({
    super.key,
    this.inputKey,
    this.confirmKey,
    this.clipboardBtnKey,
    required this.title,
    required this.hintText,
    required this.cancelLabel,
    required this.confirmLabel,
    this.initialValue = '',
  });

  final Key? inputKey;
  final Key? confirmKey;
  final Key? clipboardBtnKey;
  final String title;
  final String hintText;
  final String cancelLabel;
  final String confirmLabel;
  final String initialValue;

  @override
  State<_KazumiRuleImportDialog> createState() =>
      _KazumiRuleImportDialogState();
}

class _KazumiRuleImportDialogState extends State<_KazumiRuleImportDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialValue,
  );
  late KazumiRulePreviewResult _preview = parseKazumiRulePreview(
    widget.initialValue,
  );
  String? _clipboardFeedback;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    setState(() {
      _preview = parseKazumiRulePreview(value);
      _clipboardFeedback = null;
    });
  }

  Future<void> _pasteFromClipboard() async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (!mounted) return;
      if (text.isEmpty) {
        setState(() {
          _clipboardFeedback = zh ? '剪贴板为空' : 'Clipboard is empty';
        });
        return;
      }
      _ctrl.text = text;
      _ctrl.selection = TextSelection.collapsed(offset: text.length);
      _onChanged(text);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _clipboardFeedback = zh ? '无法读取剪贴板' : 'Unable to read clipboard';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final hasExplicitInvalidInput = !_preview.isEmpty && !_preview.isValid;

    return AlertDialog(
      title: Text(widget.title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.tonalIcon(
                      key:
                          widget.clipboardBtnKey ??
                          const Key('rule_dialog_paste_clipboard_btn'),
                      onPressed: _pasteFromClipboard,
                      icon: const Icon(Icons.content_paste_go_rounded, size: 16),
                      label: Text(zh ? '从剪贴板粘贴' : 'Paste from Clipboard'),
                    ),
                    if (_ctrl.text.isNotEmpty)
                      TextButton.icon(
                        onPressed: () {
                          _ctrl.clear();
                          _onChanged('');
                        },
                        icon: const Icon(Icons.clear_rounded, size: 16),
                        label: Text(zh ? '清空' : 'Clear'),
                      ),
                    if (_clipboardFeedback != null)
                      Text(
                        _clipboardFeedback!,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.sm),
                TextField(
                  key: widget.inputKey,
                  controller: _ctrl,
                  autofocus: widget.initialValue.isEmpty,
                  minLines: 4,
                  maxLines: 9,
                  onChanged: _onChanged,
                  decoration: InputDecoration(
                    hintText: widget.hintText,
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                KazumiRulePreviewCard(preview: _preview),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          key: widget.confirmKey,
          onPressed: hasExplicitInvalidInput
              ? null
              : () {
                  final trimmed = _ctrl.text.trim();
                  if (trimmed.isEmpty) return;
                  final current = parseKazumiRulePreview(trimmed);
                  if (!current.isValid) {
                    setState(() => _preview = current);
                    return;
                  }
                  Navigator.of(context).pop(trimmed);
                },
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
