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
import 'community_sources_consent.dart';
import 'kazumi_rule_preview_card.dart';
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
  bool _showShop = false;
  bool _loadingShop = false;
  String? _shopError;
  List<KazumiRuleShopEntry> _shopEntries = const [];
  final Set<String> _installingNames = {};

  Future<void> _loadRuleShop() async {
    setState(() {
      _loadingShop = true;
      _shopError = null;
    });
    try {
      final community = ref.read(communitySourcesProvider);
      final repoUrl = community.customKazumiRepoUrl.trim().isNotEmpty
          ? community.customKazumiRepoUrl.trim()
          : kCommunityKazumiRulesIndexUrl;
      final engine = ref.read(kazumiEngineProvider);
      final list = await fetchKazumiRuleShopCatalog(
        repoUrl,
        fetcher: (u) => engine.fetcher(u),
      );
      if (mounted) {
        setState(() => _shopEntries = list);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _shopError = '$e');
      }
    } finally {
      if (mounted) setState(() => _loadingShop = false);
    }
  }

  Future<void> _installShopRule(KazumiRuleShopEntry entry) async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() => _installingNames.add(entry.name));
    try {
      await ref
          .read(kazumiRulesProvider.notifier)
          .importFromUrl(entry.ruleUrl);
      _snack(zh ? '已安装/更新规则：${entry.name}' : 'Installed rule: ${entry.name}');
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _installingNames.remove(entry.name));
    }
  }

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
      dialogKey: const Key('kazumi_rule_paste_dialog'),
      inputKey: const Key('kazumi_rule_dialog_input'),
      confirmKey: const Key('kazumi_rule_dialog_confirm_btn'),
      clipboardBtnKey: const Key('kazumi_rule_dialog_clipboard_btn'),
      title: l10n.animeRulePasteJson,
      hintText: '{"api":"1","type":"anime",...} or Kazumi Base64 share string',
      cancelLabel: l10n.serverCancel,
      confirmLabel: l10n.pluginsImportRule,
      initialValue: initialValue,
    );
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
    final url = await showDialog<String>(
      context: context,
      builder: (_) => _KazumiTextInputDialog(
        title: l10n.animeRuleImportUrl,
        hintText: 'https://example.invalid/rules/index.json',
        cancelLabel: l10n.serverCancel,
        confirmLabel: l10n.pluginsImportRule,
        width: 440,
      ),
    );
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
    final nextUrl = await showDialog<String>(
      context: context,
      builder: (_) => _KazumiTextInputDialog(
        title: zh ? '自定义社区规则仓库 (index.json)' : 'Custom Rule Repository',
        initialValue:
            current.isNotEmpty ? current : kCommunityKazumiRulesIndexUrl,
        hintText: 'https://example.invalid/rules/index.json',
        cancelLabel: l10n.serverCancel,
        confirmLabel: l10n.communitySourcesSyncNow,
        width: 460,
      ),
    );
    if (nextUrl == null || !mounted) return;
    if (!isValidKazumiHttpUrl(nextUrl)) {
      _snack(zh ? '请输入有效的 http(s) 规则仓库链接' : 'Please enter a valid http(s) URL');
      return;
    }
    setState(() {
      _busy = true;
      _shopEntries = const [];
    });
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

  Future<void> _testRuleSearch(KazumiRuleModel rule) {
    return showDialog<void>(
      context: context,
      builder: (_) => _KazumiRuleTestDialog(
        rule: rule,
        engine: ref.read(kazumiEngineProvider),
      ),
    );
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
                Icon(
                  Icons.auto_awesome_mosaic_rounded,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    '${l10n.animeManageRules} (${rules.length})',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (!isAppStore) ...[
                  ChoiceChip(
                    key: const Key('kazumi_rule_shop_toggle'),
                    avatar: Icon(
                      _showShop
                          ? Icons.rule_folder_rounded
                          : Icons.storefront_rounded,
                      size: 16,
                    ),
                    label: Text(
                      Localizations.localeOf(
                            context,
                          ).languageCode.startsWith('zh')
                          ? (_showShop ? '已安装' : '规则商店')
                          : (_showShop ? 'Installed' : 'Rule Shop'),
                    ),
                    selected: _showShop,
                    onSelected: (_) {
                      final next = !_showShop;
                      setState(() => _showShop = next);
                      if (next && _shopEntries.isEmpty && !_loadingShop) {
                        _loadRuleShop();
                      }
                    },
                  ),
                  const SizedBox(width: FiraSpacing.xs),
                ],
                IconButton(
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
              child: SizedBox(
                width: double.infinity,
                child: Text(
                  l10n.animeRuleDisclaimer,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          if (!isAppStore) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg),
              child: FiraSurfaceCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.xs,
                ),
                child: Wrap(
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.public_rounded,
                          size: 18,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        Flexible(
                          child: Text(
                            l10n.communitySourcesToggleLabel,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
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
                  key: const Key('kazumi_rules_clipboard_quick_btn'),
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
                  key: const Key('kazumi_rules_paste_json_btn'),
                  onPressed: _busy ? null : () => _pasteJson(),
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
          if (_busy || _loadingShop)
            const Padding(
              padding: EdgeInsets.only(top: FiraSpacing.sm),
              child: LinearProgressIndicator(),
            ),
          const SizedBox(height: FiraSpacing.md),
          Expanded(
            child: _showShop
                ? _buildRuleShopList(context, rules, colors)
                : rules.isEmpty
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
                      return FiraSurfaceCard(
                        padding: EdgeInsets.zero,
                        child: Material(
                          type: MaterialType.transparency,
                          borderRadius: BorderRadius.circular(FiraRadius.card),
                          clipBehavior: Clip.antiAlias,
                          child: ExpansionTile(
                            shape: const Border(),
                            collapsedShape: const Border(),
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
                              FiraMetaTag(label: 'v${rule.version}'),
                              if (rule.usePost)
                                const FiraMetaTag(label: 'POST'),
                              if (rule.useWebview)
                                const FiraMetaTag(label: 'WEBVIEW')
                              else
                                const FiraMetaTag(label: 'DIRECT'),
                            ],
                          ),
                          trailing: MediaQuery.sizeOf(context).width < 520
                              ? PopupMenuButton<String>(
                                  onSelected: (act) async {
                                    if (act == 'test') {
                                      await _testRuleSearch(rule);
                                    } else if (act == 'copy') {
                                      final code = ref
                                          .read(kazumiRulesProvider.notifier)
                                          .exportRuleBase64(rule);
                                      await Clipboard.setData(
                                        ClipboardData(text: code),
                                      );
                                      _snack(l10n.commonCopied);
                                    } else if (act == 'delete') {
                                      await ref
                                          .read(kazumiRulesProvider.notifier)
                                          .deleteRule(rule.name);
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    PopupMenuItem(
                                      value: 'test',
                                      child: Text(l10n.animeRuleTestSearch),
                                    ),
                                    PopupMenuItem(
                                      value: 'copy',
                                      child: Text(l10n.pluginsExportCode),
                                    ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text(l10n.pluginsUninstall),
                                    ),
                                  ],
                                )
                              : Row(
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
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildRuleShopList(
    BuildContext context,
    List<KazumiRuleModel> installedRules,
    FiraColors colors,
  ) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final installedByName = {for (final r in installedRules) r.name: r};

    if (_shopError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _shopError!,
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.danger, fontSize: 13),
              ),
              const SizedBox(height: FiraSpacing.sm),
              FilledButton.tonalIcon(
                onPressed: _loadRuleShop,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(zh ? '重新加载仓库' : 'Retry'),
              ),
            ],
          ),
        ),
      );
    }

    if (_shopEntries.isEmpty && !_loadingShop) {
      return Center(
        child: FilledButton.tonalIcon(
          onPressed: _loadRuleShop,
          icon: const Icon(Icons.storefront_rounded, size: 18),
          label: Text(zh ? '加载 Kazumi 规则商店' : 'Load Kazumi Rule Shop'),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        FiraSpacing.lg,
        0,
        FiraSpacing.lg,
        FiraSpacing.xl,
      ),
      itemCount: _shopEntries.length,
      separatorBuilder: (_, _) => const SizedBox(height: FiraSpacing.xs),
      itemBuilder: (_, idx) {
        final entry = _shopEntries[idx];
        final existing = installedByName[entry.name];
        final hasUpdate =
            existing != null && existing.version != entry.version;
        final busy = _installingNames.contains(entry.name);
        return FiraSurfaceCard(
          padding: EdgeInsets.zero,
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(FiraRadius.card),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              title: Row(
                children: [
                  Flexible(
                    child: Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.xs),
                  FiraMetaTag(
                    label: 'v${entry.version}',
                    tone: hasUpdate
                        ? FiraMetaTagTone.accent
                        : FiraMetaTagTone.neutral,
                  ),
                ],
              ),
              subtitle: entry.author.isNotEmpty
                  ? Text(
                      'API ${entry.api} · ${entry.author}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    )
                  : Text(
                      'API ${entry.api}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
              trailing: FilledButton.tonal(
                onPressed: busy ? null : () => _installShopRule(entry),
                child: busy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        existing == null
                            ? (zh ? '安装' : 'Install')
                            : (hasUpdate
                                  ? (zh ? '更新' : 'Update')
                                  : (zh ? '重装' : 'Reinstall')),
                      ),
              ),
            ),
          ),
        );
      },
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
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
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

class _KazumiTextInputDialog extends StatefulWidget {
  const _KazumiTextInputDialog({
    required this.title,
    required this.hintText,
    required this.cancelLabel,
    required this.confirmLabel,
    required this.width,
    this.initialValue = '',
  });

  final String title;
  final String hintText;
  final String cancelLabel;
  final String confirmLabel;
  final double width;
  final String initialValue;

  @override
  State<_KazumiTextInputDialog> createState() => _KazumiTextInputDialogState();
}

class _KazumiTextInputDialogState extends State<_KazumiTextInputDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget.initialValue,
  );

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
          controller: _ctrl,
          decoration: InputDecoration(hintText: widget.hintText),
          onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _KazumiRuleTestDialog extends StatefulWidget {
  const _KazumiRuleTestDialog({required this.rule, required this.engine});

  final KazumiRuleModel rule;
  final KazumiRuleEngine engine;

  @override
  State<_KazumiRuleTestDialog> createState() => _KazumiRuleTestDialogState();
}

class _KazumiRuleTestDialogState extends State<_KazumiRuleTestDialog> {
  final TextEditingController _queryCtrl = TextEditingController(text: 'anime');
  bool _running = false;
  String? _error;
  List<KazumiSearchItem> _results = const [];

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final items = await widget.engine.search(widget.rule, _queryCtrl.text);
      if (mounted) setState(() => _results = items);
    } catch (e) {
      if (mounted) {
        final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
        final reason = formatKazumiFailureLabel(
          classifyKazumiFailure(e),
          isZh: zh,
        );
        setState(() => _error = '$reason\n$e');
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text('${l10n.animeRuleTestSearch} · ${widget.rule.name}'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _queryCtrl,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: l10n.animeSearchHint,
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FilledButton(
                  onPressed: _running ? null : _run,
                  child: Text(l10n.pluginsInvokeRun),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
            if (_running) const LinearProgressIndicator(),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: context.firaColors.danger, fontSize: 12),
              ),
            if (_results.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _results.length,
                  itemBuilder: (_, idx) => ListTile(
                    dense: true,
                    title: Text(_results[idx].title),
                    subtitle: Text(
                      _results[idx].detailUrl,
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
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectClose),
        ),
      ],
    );
  }
}
