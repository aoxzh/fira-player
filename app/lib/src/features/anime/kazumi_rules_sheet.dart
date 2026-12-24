// Kazumi 规则管理器（支持粘贴 JSON、导入本地 .json、从 URL/仓库 index.json 拉取、
// 启停开关、字段检视、实时搜索测试、导出 JSON 与删除）。
// 严格合规：不内置任何第三方侵权站点规则；全部配色来自 tokens.dart。

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'community_sources_consent.dart';
import 'kazumi_rule_service.dart';

/// 弹出 Kazumi 规则管理抽屉。
Future<void> showKazumiRulesSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const FractionallySizedBox(
      heightFactor: 0.88,
      child: KazumiRulesSheet(),
    ),
  );
}

class KazumiRulesSheet extends ConsumerStatefulWidget {
  const KazumiRulesSheet({super.key});

  @override
  ConsumerState<KazumiRulesSheet> createState() => _KazumiRulesSheetState();
}

class _KazumiRulesSheetState extends ConsumerState<KazumiRulesSheet> {
  bool _busy = false;

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> _pasteJson() async {
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.animeRulePasteJson),
        content: SizedBox(
          width: 480,
          child: TextField(
            controller: controller,
            minLines: 6,
            maxLines: 12,
            decoration: const InputDecoration(
              hintText: '{"api":"1","type":"anime",...} or Kazumi Base64 share string',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.serverCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(l10n.pluginsImportRule),
          ),
        ],
      ),
    );
    controller.dispose();
    if (raw == null || raw.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final count = await ref
          .read(kazumiRulesProvider.notifier)
          .importFromJsonString(raw);
      _snack('${l10n.pluginsImportRule}: $count');
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
          .read(kazumiRulesProvider.notifier)
          .importFromJsonString(content);
      _snack('${l10n.pluginsImportRule}: $count');
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFromUrl() async {
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.animeRuleImportUrl),
        content: SizedBox(
          width: 440,
          child: TextField(
            controller: controller,
            decoration: const InputDecoration(
              hintText: 'https://example.invalid/rules/index.json',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.serverCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(l10n.pluginsImportRule),
          ),
        ],
      ),
    );
    controller.dispose();
    if (url == null || url.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final count = await ref
          .read(kazumiRulesProvider.notifier)
          .importFromUrl(url);
      _snack('${l10n.pluginsImportRule}: $count');
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _configureCustomRepoUrl() async {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final current = ref.read(communitySourcesProvider).customKazumiRepoUrl;
    final ctrl = TextEditingController(
      text: current.isNotEmpty ? current : kCommunityKazumiRulesIndexUrl,
    );
    final nextUrl = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '自定义社区规则仓库 (index.json)' : 'Custom Rule Repository'),
        content: SizedBox(
          width: 460,
          child: TextField(
            controller: ctrl,
            decoration: const InputDecoration(
              hintText: 'https://example.invalid/rules/index.json',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(l10n.serverCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: Text(l10n.communitySourcesSyncNow),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (nextUrl == null || !isValidKazumiHttpUrl(nextUrl) || !mounted) return;
    setState(() => _busy = true);
    try {
      final notifier = ref.read(communitySourcesProvider.notifier);
      await notifier.setCustomKazumiRepoUrl(nextUrl);
      final count = await notifier.syncCommunityKazumiRules(
        overrideRepoUrl: nextUrl,
      );
      _snack(l10n.communitySourcesSyncSuccess(count));
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testRuleSearch(KazumiRuleModel rule) async {
    final l10n = AppLocalizations.of(context);
    final queryCtrl = TextEditingController(text: 'anime');
    var running = false;
    String? error;
    List<KazumiSearchItem> results = const [];

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('${l10n.animeRuleTestSearch} · ${rule.name}'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: queryCtrl,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: l10n.animeSearchHint,
                        ),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    FilledButton(
                      onPressed: running
                          ? null
                          : () async {
                              setDialogState(() {
                                running = true;
                                error = null;
                              });
                              try {
                                final items = await ref
                                    .read(kazumiEngineProvider)
                                    .search(rule, queryCtrl.text);
                                if (ctx.mounted) {
                                  setDialogState(() => results = items);
                                }
                              } catch (e) {
                                if (ctx.mounted) {
                                  final zh = Localizations.localeOf(
                                    ctx,
                                  ).languageCode.startsWith('zh');
                                  final reason = formatKazumiFailureLabel(
                                    classifyKazumiFailure(e),
                                    isZh: zh,
                                  );
                                  setDialogState(() => error = '$reason\n$e');
                                }
                              } finally {
                                if (ctx.mounted) {
                                  setDialogState(() => running = false);
                                }
                              }
                            },
                      child: Text(l10n.pluginsInvokeRun),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
                if (running) const LinearProgressIndicator(),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(color: ctx.firaColors.danger, fontSize: 12),
                  ),
                if (results.isNotEmpty)
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: results.length,
                      itemBuilder: (_, idx) => ListTile(
                        dense: true,
                        title: Text(results[idx].title),
                        subtitle: Text(
                          results[idx].detailUrl,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l10n.connectClose),
            ),
          ],
        ),
      ),
    );
    queryCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final rules = ref.watch(kazumiRulesProvider);
    final community = ref.watch(communitySourcesProvider);
    final isAppStore = ref.watch(communityAppStoreChannelProvider);

    return SafeArea(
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
                Icon(Icons.auto_awesome_mosaic_rounded, color: colors.accent),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    '${l10n.animeManageRules} (${rules.length})',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(FiraSpacing.sm + 2),
              decoration: BoxDecoration(
                color: colors.surfaceVariant,
                borderRadius: BorderRadius.circular(FiraRadius.md),
                border: Border.all(color: colors.outline),
              ),
              child: Text(
                l10n.animeRuleDisclaimer,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          if (!isAppStore) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceElevated,
                  borderRadius: BorderRadius.circular(FiraRadius.md),
                  border: Border.all(color: colors.outline),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.public_rounded,
                      size: 18,
                      color: colors.flameGold,
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    Expanded(
                      child: Text(
                        l10n.communitySourcesToggleLabel,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _busy || community.syncing
                          ? null
                          : () => showCommunitySourcesConsentDialog(
                              context,
                              ref,
                              domain: CommunitySourceDomain.anime,
                            ),
                      icon: const Icon(Icons.sync_rounded, size: 16),
                      label: Text(l10n.communitySourcesSyncNow),
                    ),
                    FilterChip(
                      selected: community.enabled,
                      showCheckmark: true,
                      label: Text(
                        community.enabled ? 'ON' : 'OFF',
                      ),
                      onSelected: _busy || community.syncing
                          ? null
                          : (v) async {
                              if (v) {
                                await showCommunitySourcesConsentDialog(
                                  context,
                                  ref,
                                  domain: CommunitySourceDomain.anime,
                                );
                              } else {
                                await ref
                                    .read(communitySourcesProvider.notifier)
                                    .setEnabled(false);
                                _snack(l10n.communitySourcesSyncedOff);
                              }
                            },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: FiraSpacing.md),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg),
            child: Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.sm,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _pasteJson,
                  icon: const Icon(Icons.paste_rounded, size: 18),
                  label: Text(l10n.animeRulePasteJson),
                ),
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _importLocalFile,
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: Text(l10n.animeRuleImportFile),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _importFromUrl,
                  icon: const Icon(Icons.link_rounded, size: 18),
                  label: Text(l10n.animeRuleImportUrl),
                ),
                if (!isAppStore)
                  OutlinedButton.icon(
                    key: const Key('kazumi_custom_repo_btn'),
                    onPressed: _busy ? null : _configureCustomRepoUrl,
                    icon: const Icon(Icons.cloud_sync_rounded, size: 18),
                    label: Text(
                      Localizations.localeOf(
                            context,
                          ).languageCode.startsWith('zh')
                          ? '自定义规则仓库'
                          : 'Custom Rule Repo',
                    ),
                  ),
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () async {
                          await ref
                              .read(kazumiRulesProvider.notifier)
                              .addPublicDomainSample();
                          _snack(l10n.animeTryPublicDomain);
                        },
                  icon: const Icon(Icons.public_rounded, size: 18),
                  label: Text(l10n.animeTryPublicDomain),
                ),
              ],
            ),
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: FiraSpacing.sm),
              child: LinearProgressIndicator(),
            ),
          const SizedBox(height: FiraSpacing.md),
          Expanded(
            child: rules.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(FiraSpacing.xl),
                      child: Text(
                        l10n.animeEmptyRulesBody,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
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
                    itemBuilder: (_, idx) {
                      final rule = rules[idx];
                      return Card(
                        child: ExpansionTile(
                          leading: Switch(
                            value: rule.enabled,
                            onChanged: (v) => ref
                                .read(kazumiRulesProvider.notifier)
                                .toggleEnabled(rule.name, v),
                          ),
                          title: Text(
                            rule.name,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Wrap(
                            spacing: FiraSpacing.xs,
                            runSpacing: FiraSpacing.xs,
                            children: [
                              TechBadge(
                                label: 'v${rule.version}',
                                tone: TechBadgeTone.neutral,
                              ),
                              if (rule.usePost)
                                const TechBadge(
                                  label: 'POST',
                                  tone: TechBadgeTone.gold,
                                ),
                              if (rule.useWebview)
                                const TechBadge(
                                  label: 'WEBVIEW',
                                  tone: TechBadgeTone.flame,
                                )
                              else
                                const TechBadge(
                                  label: 'DIRECT',
                                  tone: TechBadgeTone.cyan,
                                ),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: l10n.animeRuleTestSearch,
                                onPressed: () => _testRuleSearch(rule),
                                icon: const Icon(Icons.play_arrow_rounded),
                              ),
                              IconButton(
                                tooltip: l10n.pluginsExportCode,
                                onPressed: () async {
                                  final code = ref
                                      .read(kazumiRulesProvider.notifier)
                                      .exportRuleBase64(rule);
                                  await Clipboard.setData(
                                    ClipboardData(text: code),
                                  );
                                  _snack(l10n.commonCopied);
                                },
                                icon: const Icon(Icons.copy_rounded, size: 18),
                              ),
                              IconButton(
                                tooltip: l10n.pluginsUninstall,
                                onPressed: () => ref
                                    .read(kazumiRulesProvider.notifier)
                                    .deleteRule(rule.name),
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  color: colors.danger,
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                FiraSpacing.lg,
                                0,
                                FiraSpacing.lg,
                                FiraSpacing.md,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _RuleFieldRow('baseURL', rule.baseURL),
                                  _RuleFieldRow('searchURL', rule.searchURL),
                                  _RuleFieldRow('searchList', rule.searchList),
                                  _RuleFieldRow('searchName', rule.searchName),
                                  _RuleFieldRow(
                                    'searchResult',
                                    rule.searchResult,
                                  ),
                                  _RuleFieldRow(
                                    'chapterRoads',
                                    rule.chapterRoads,
                                  ),
                                  _RuleFieldRow(
                                    'chapterResult',
                                    rule.chapterResult,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _RuleFieldRow extends StatelessWidget {
  const _RuleFieldRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 108,
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colors.flameGold,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value.isEmpty ? '—' : value,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
