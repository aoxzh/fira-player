// 插件管理页：支持声明式 JSON 规则（API 1.3）、QuickJS 与 wasmi WASM 插件管理与在线测试。

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../anime/kazumi_rules_sheet.dart';

class PluginsPage extends ConsumerStatefulWidget {
  const PluginsPage({super.key});

  @override
  ConsumerState<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends ConsumerState<PluginsPage> {
  bool _busy = false;
  String _channel = 'open_source';

  void _refresh() {
    ref.invalidate(pluginsProvider);
    ref.invalidate(channelPluginsProvider(_channel));
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> _installFromFolder() async {
    // ignore: deprecated_member_use
    final folder = await FilePicker.getDirectoryPath();
    if (folder == null || folder.trim().isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final info = await ref.read(firaCoreProvider).pluginInstallDir(folder);
      _refresh();
      _snack('${info.name} v${info.version}');
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importRule() async {
    final l10n = AppLocalizations.of(context);
    final raw = await showDialog<String>(
      context: context,
      builder: (_) => _RuleImportDialog(l10n: l10n),
    );
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final list = await ref.read(firaCoreProvider).pluginImportRule(raw);
      _refresh();
      _snack('${l10n.pluginsImportRule}: ${list.length}');
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installPublicDomainExample() async {
    if (_busy) return;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() => _busy = true);
    try {
      final core = ref.read(firaCoreProvider);
      final json = await core.builtinPublicDomainRuleJson();
      final imported = await core.pluginImportRule(json);
      _refresh();
      _snack(
        zh
            ? '已安装 Internet Archive 公版电影示例规则（${imported.length} 条）'
            : 'Installed Internet Archive Public Domain example (${imported.length})',
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportRuleCode(FiraPluginInfo plugin) async {
    final l10n = AppLocalizations.of(context);
    try {
      final code = await ref
          .read(firaCoreProvider)
          .pluginExportRuleShareCode(plugin.id);
      await Clipboard.setData(ClipboardData(text: code));
      _snack(l10n.pluginsCopied);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _testInvoke(FiraPluginInfo plugin) async {
    final l10n = AppLocalizations.of(context);
    await showDialog<void>(
      context: context,
      builder: (_) => _PluginInvokeDialog(plugin: plugin, l10n: l10n),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final pluginsAsync = ref.watch(channelPluginsProvider(_channel));

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.pluginsTitle),
        actions: [
          TextButton.icon(
            onPressed: _busy ? null : () => showKazumiRulesSheet(context),
            icon: const Icon(Icons.live_tv_rounded, size: 18),
            label: Text(l10n.animeManageRules),
          ),
          TextButton.icon(
            onPressed: _busy ? null : _importRule,
            icon: const Icon(Icons.code_rounded, size: 18),
            label: Text(l10n.pluginsImportRule),
          ),
          TextButton.icon(
            onPressed: _busy ? null : _installFromFolder,
            icon: const Icon(Icons.folder_open_rounded, size: 18),
            label: Text(l10n.pluginsInstallFolder),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.lg,
              FiraSpacing.md,
              FiraSpacing.lg,
              FiraSpacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.pluginsNote,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
                const SizedBox(height: FiraSpacing.sm),
                Wrap(
                  spacing: FiraSpacing.md,
                  runSpacing: FiraSpacing.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SegmentedButton<String>(
                      key: const Key('plugins_channel_selector'),
                      segments: [
                        ButtonSegment(
                          value: 'open_source',
                          label: Text(zh ? '开源渠道' : 'Open Source'),
                        ),
                        ButtonSegment(
                          value: 'app_store',
                          label: Text(zh ? '商店渠道' : 'App Store'),
                        ),
                      ],
                      selected: {_channel},
                      onSelectionChanged: (set) =>
                          setState(() => _channel = set.first),
                    ),
                    if (_channel == 'open_source')
                      FilledButton.tonalIcon(
                        key: const Key('plugins_install_pd_example_btn'),
                        onPressed: _busy ? null : _installPublicDomainExample,
                        icon: const Icon(Icons.public_rounded, size: 18),
                        label: Text(
                          zh
                              ? '一键安装 Internet Archive 公版电影示例'
                              : 'Install Internet Archive Public Domain Example',
                        ),
                      ),
                  ],
                ),
                if (_channel == 'app_store') ...[
                  const SizedBox(height: FiraSpacing.xs),
                  Text(
                    zh
                        ? '商店渠道策略：按 PRD 4.8 仅展示合规内置扩展，自动隐藏第三方解析源插件。'
                        : 'App Store channel policy (PRD 4.8): third-party scraping plugins are hidden.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.flameGold,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: pluginsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('$e')),
              data: (plugins) {
                if (plugins.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(FiraSpacing.xl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            l10n.pluginsEmpty,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                          const SizedBox(height: FiraSpacing.lg),
                          Wrap(
                            spacing: FiraSpacing.sm,
                            runSpacing: FiraSpacing.sm,
                            children: [
                              FilledButton.icon(
                                onPressed: _busy ? null : _importRule,
                                icon: const Icon(Icons.code_rounded),
                                label: Text(l10n.pluginsImportRule),
                              ),
                              OutlinedButton.icon(
                                onPressed: _busy ? null : _installFromFolder,
                                icon: const Icon(Icons.folder_open_rounded),
                                label: Text(l10n.pluginsInstallFolder),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  padding: const EdgeInsets.all(FiraSpacing.lg),
                  itemCount: plugins.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: FiraSpacing.sm),
                  itemBuilder: (context, index) {
                    final p = plugins[index];
                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(FiraSpacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Wrap(
                                    spacing: FiraSpacing.xs,
                                    runSpacing: FiraSpacing.xs,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        '${p.name} v${p.version}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      TechBadge(
                                        label: p.runtime.toUpperCase(),
                                        tone: TechBadgeTone.cyan,
                                      ),
                                      if (p.verified)
                                        TechBadge(
                                          label: l10n.pluginsVerified,
                                          tone: TechBadgeTone.gold,
                                        ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: p.enabled,
                                  onChanged: _busy
                                      ? null
                                      : (v) async {
                                          try {
                                            await ref
                                                .read(firaCoreProvider)
                                                .pluginSetEnabled(p.id, v);
                                            _refresh();
                                          } catch (e) {
                                            _snack('$e');
                                          }
                                        },
                                ),
                              ],
                            ),
                            Text(
                              [
                                p.id,
                                if (p.author.isNotEmpty) p.author,
                                if (p.domains.isNotEmpty)
                                  p.domains.join(', '),
                              ].join(' · '),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                            if (p.loadError != null &&
                                p.loadError!.isNotEmpty) ...[
                              const SizedBox(height: FiraSpacing.xs),
                              Text(
                                p.loadError!,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.danger),
                              ),
                            ],
                            const SizedBox(height: FiraSpacing.xs),
                            Wrap(
                              spacing: FiraSpacing.xs,
                              children: [
                                if (p.enabled && p.capabilities.isNotEmpty)
                                  TextButton.icon(
                                    onPressed: () => _testInvoke(p),
                                    icon: const Icon(
                                      Icons.play_arrow_rounded,
                                      size: 16,
                                    ),
                                    label: Text(l10n.pluginsTestCall),
                                  ),
                                if (p.runtime == 'rule')
                                  TextButton.icon(
                                    onPressed: () => _exportRuleCode(p),
                                    icon: const Icon(
                                      Icons.share_rounded,
                                      size: 16,
                                    ),
                                    label: Text(l10n.pluginsExportCode),
                                  ),
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () async {
                                          try {
                                            await ref
                                                .read(firaCoreProvider)
                                                .pluginUninstall(p.id);
                                            _refresh();
                                          } catch (e) {
                                            _snack('$e');
                                          }
                                        },
                                  child: Text(
                                    l10n.pluginsUninstall,
                                    style: TextStyle(color: colors.danger),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _RuleImportDialog extends StatefulWidget {
  const _RuleImportDialog({required this.l10n});

  final AppLocalizations l10n;

  @override
  State<_RuleImportDialog> createState() => _RuleImportDialogState();
}

class _RuleImportDialogState extends State<_RuleImportDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return AlertDialog(
      title: Text(l10n.pluginsImportRule),
      content: SizedBox(
        width: 480,
        child: TextField(
          controller: _ctrl,
          maxLines: 8,
          autofocus: true,
          decoration: InputDecoration(
            hintText: l10n.pluginsRuleInputHint,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: Text(l10n.connectAdd),
        ),
      ],
    );
  }
}

class _PluginInvokeDialog extends ConsumerStatefulWidget {
  const _PluginInvokeDialog({required this.plugin, required this.l10n});

  final FiraPluginInfo plugin;
  final AppLocalizations l10n;

  @override
  ConsumerState<_PluginInvokeDialog> createState() =>
      _PluginInvokeDialogState();
}

class _PluginInvokeDialogState extends ConsumerState<_PluginInvokeDialog> {
  late String _capability;
  final TextEditingController _paramsCtrl = TextEditingController(
    text: '{"query":"Dune"}',
  );
  bool _running = false;
  String? _output;

  @override
  void initState() {
    super.initState();
    _capability = widget.plugin.capabilities.isNotEmpty
        ? widget.plugin.capabilities.first
        : '';
  }

  @override
  void dispose() {
    _paramsCtrl.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _output = null;
    });
    try {
      final res = await ref
          .read(firaCoreProvider)
          .pluginInvoke(
            pluginId: widget.plugin.id,
            capability: _capability,
            paramsJson: _paramsCtrl.text,
          );
      if (mounted) setState(() => _output = res);
    } catch (e) {
      if (mounted) setState(() => _output = '$e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return AlertDialog(
      title: Text('${l10n.pluginsTestCall} · ${widget.plugin.name}'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.plugin.capabilities.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: _capability,
                  isExpanded: true,
                  items: [
                    for (final c in widget.plugin.capabilities)
                      DropdownMenuItem(value: c, child: Text(c)),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _capability = v);
                  },
                ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                controller: _paramsCtrl,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: l10n.pluginsInvokeQuery,
                  border: const OutlineInputBorder(),
                ),
              ),
              if (_output != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                Container(
                  padding: const EdgeInsets.all(FiraSpacing.sm),
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    borderRadius: BorderRadius.circular(FiraRadius.sm),
                  ),
                  child: SelectableText(
                    _output!,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectClose),
        ),
        FilledButton(
          onPressed: (_running || _capability.isEmpty) ? null : _run,
          child: Text(l10n.pluginsInvokeRun),
        ),
      ],
    );
  }
}