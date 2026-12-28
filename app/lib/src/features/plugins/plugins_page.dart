// 插件管理页：支持声明式 JSON 规则（API 1.3）、QuickJS 与 wasmi WASM 插件管理与在线测试。

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../anime/community_sources_consent.dart';
import '../anime/kazumi_rules_sheet.dart';
import 'community_source_entry_card.dart';
import 'official_plugins_hub_card.dart';
import 'plugin_browser_page.dart';
import 'plugin_gallery_sheet.dart';
import 'plugin_l10n.dart';
import 'plugin_settings_sheet.dart';

class PluginsPage extends ConsumerStatefulWidget {
  const PluginsPage({super.key});

  @override
  ConsumerState<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends ConsumerState<PluginsPage> {
  bool _busy = false;
  String _channel = 'open_source';

  @override
  void initState() {
    super.initState();
    final isAppStore = ref.read(communityAppStoreChannelProvider);
    _channel = isAppStore ? 'app_store' : 'open_source';
  }

  String _effectiveChannel(bool isAppStoreBuild) =>
      isAppStoreBuild ? 'app_store' : _channel;

  void _refresh() {
    final eff = _effectiveChannel(ref.read(communityAppStoreChannelProvider));
    ref.invalidate(pluginsProvider);
    ref.invalidate(channelPluginsProvider(eff));
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  String _sanitizePluginError(Object error) {
    final raw = '$error'.trim();
    final firstLine = raw.split('\n').first.trim();
    final stripped = firstLine.replaceFirst(
      RegExp(
        r'^(?:StateError|Bad state|FormatException|Exception|PlatformException|AnyhowException):\s*',
      ),
      '',
    );
    if (stripped.isEmpty) {
      // TODO(l10n-051): migrate pluginsGenericActionFailed to ARB
      return pluginText(
        context,
        en: 'Operation failed. Please try again.',
        zhHans: '操作失败，请稍后重试。',
        zhHant: '操作失敗，請稍後重試。',
        ja: '操作に失敗しました。しばらくしてから再試行してください。',
      );
    }
    return stripped.length > 160 ? '${stripped.substring(0, 160)}…' : stripped;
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
      _snack(_sanitizePluginError(e));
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
      _snack(_sanitizePluginError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _installPublicDomainExample() async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      final core = ref.read(firaCoreProvider);
      final json = await core.builtinPublicDomainRuleJson();
      final imported = await core.pluginImportRule(json);
      _refresh();
      _snack(l10n.pluginsInstalledPdExampleSnack(imported.length));
    } catch (e) {
      _snack(_sanitizePluginError(e));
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
      _snack(_sanitizePluginError(e));
    }
  }

  Future<void> _testInvoke(FiraPluginInfo plugin) async {
    final l10n = AppLocalizations.of(context);
    await showDialog<void>(
      context: context,
      builder: (_) => _PluginInvokeDialog(plugin: plugin, l10n: l10n),
    );
  }

  Future<void> _confirmUninstall(FiraPluginInfo plugin) async {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${l10n.pluginsUninstall} · ${plugin.name}'),
        content: Text(plugin.id),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.connectCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: colors.onAccent,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.pluginsUninstall),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(firaCoreProvider).pluginUninstall(plugin.id);
      _refresh();
    } catch (e) {
      _snack(_sanitizePluginError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final isAppStoreBuild = ref.watch(communityAppStoreChannelProvider);
    final effectiveChannel = _effectiveChannel(isAppStoreBuild);
    final pluginsAsync = ref.watch(channelPluginsProvider(effectiveChannel));

    final isCompactBar = MediaQuery.sizeOf(context).width < 600;
    final canPop = Navigator.of(context).canPop();
    final bottomPad = MediaQuery.paddingOf(context).bottom + FiraSpacing.xxl;

    final overflowMenu = PopupMenuButton<String>(
      key: const Key('plugins_compact_actions_menu'),
      tooltip: l10n.mediaActionMore,
      enabled: !_busy,
      icon: Icon(Icons.more_horiz_rounded, color: colors.onSurfaceVariant),
      onSelected: (action) {
        if (action == 'kazumi') {
          showKazumiRulesSheet(context);
        } else if (action == 'folder') {
          _installFromFolder();
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'folder',
          child: Row(
            children: [
              const Icon(Icons.folder_open_rounded, size: 18),
              const SizedBox(width: FiraSpacing.sm),
              Text(l10n.pluginsInstallFolder),
            ],
          ),
        ),
        if (effectiveChannel == 'open_source')
          PopupMenuItem(
            value: 'kazumi',
            child: Row(
              children: [
                const Icon(Icons.live_tv_rounded, size: 18),
                const SizedBox(width: FiraSpacing.sm),
                Text(l10n.animeManageRules),
              ],
            ),
          ),
      ],
    );

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.sm,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 920),
                  child: FiraPageHeader(
                    leading: canPop
                        ? IconButton(
                            key: const Key('plugins_back_btn'),
                            tooltip: l10n.playerBack,
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: const Icon(Icons.arrow_back_rounded),
                          )
                        : null,
                    title: l10n.pluginsTitle,
                    actions: [
                      if (effectiveChannel == 'open_source') ...[
                        if (isCompactBar)
                          IconButton(
                            key: const Key('plugins_compact_import_btn'),
                            tooltip: l10n.pluginsImportRule,
                            onPressed: _busy ? null : _importRule,
                            icon: const Icon(Icons.code_rounded),
                          )
                        else
                          FilledButton.icon(
                            key: const Key('plugins_compact_import_btn'),
                            onPressed: _busy ? null : _importRule,
                            icon: const Icon(Icons.code_rounded, size: 17),
                            label: Text(l10n.pluginsImportRule),
                          ),
                      ],
                      overflowMenu,
                    ],
                  ),
                ),
              ),
            ),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.md,
                  gutter,
                  bottomPad,
                ),
                child: Center(
                  child: ConstrainedBox(
                    key: const Key('plugins_page_content_constraint'),
                    constraints: const BoxConstraints(maxWidth: 920),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        OfficialPluginsHubCard(
                          channel: effectiveChannel,
                          busy: _busy,
                        ),
                        const SizedBox(height: FiraSpacing.lg),
                        CommunitySourceEntryCard(channel: effectiveChannel),
                        FiraSectionHeader(
                          title: l10n.pluginsCommunityHeader,
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        Wrap(
                          spacing: FiraSpacing.md,
                          runSpacing: FiraSpacing.sm,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (!isAppStoreBuild)
                              SegmentedButton<String>(
                                key: const Key('plugins_channel_selector'),
                                segments: [
                                  ButtonSegment(
                                    value: 'open_source',
                                    label: Text(l10n.pluginsChannelOpenSource),
                                  ),
                                  ButtonSegment(
                                    value: 'app_store',
                                    label: Text(l10n.pluginsChannelAppStore),
                                  ),
                                ],
                                selected: {effectiveChannel},
                                onSelectionChanged: (set) =>
                                    setState(() => _channel = set.first),
                              ),
                            Wrap(
                              spacing: FiraSpacing.sm,
                              runSpacing: FiraSpacing.xs,
                              children: [
                                OutlinedButton.icon(
                                  key: const Key('plugins_gallery_btn'),
                                  onPressed: _busy
                                      ? null
                                      : () => unawaited(
                                          showPluginGallerySheet(
                                            context,
                                            channel: effectiveChannel,
                                          ),
                                        ),
                                  icon: const Icon(
                                    Icons.storefront_rounded,
                                    size: 17,
                                  ),
                                  label: Text(
                                    pluginText(
                                      context,
                                      en: 'Plugin Gallery',
                                      zhHans: '插件画廊',
                                      zhHant: '外掛畫廊',
                                      ja: 'ギャラリー',
                                    ),
                                  ),
                                ),
                                if (effectiveChannel == 'open_source')
                                  OutlinedButton.icon(
                                    key: const Key(
                                      'plugins_install_pd_example_btn',
                                    ),
                                    onPressed: _busy
                                        ? null
                                        : _installPublicDomainExample,
                                    icon: const Icon(
                                      Icons.public_rounded,
                                      size: 17,
                                    ),
                                    label: Text(l10n.pluginsInstallPdExampleBtn),
                                  ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        Text(
                          effectiveChannel == 'app_store'
                              ? l10n.pluginsAppStorePolicyNote
                              : l10n.pluginsNote,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: FiraSpacing.md),
          pluginsAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: FiraSpacing.xl),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => FiraEmptyState(
              pose: FiraMascotPose.shocked,
              title: l10n.pluginsTitle,
              body: '$e',
              mascotSize: 112,
            ),
            data: (plugins) {
              if (plugins.isEmpty) {
                return FiraEmptyState(
                  pose: FiraMascotPose.thinking,
                  title: l10n.pluginsEmpty,
                  body: l10n.pluginsNote,
                  mascotSize: 116,
                  primaryAction: FilledButton.icon(
                    onPressed: _busy ? null : _importRule,
                    icon: const Icon(Icons.code_rounded),
                    label: Text(l10n.pluginsImportRule),
                  ),
                  secondaryAction: OutlinedButton.icon(
                    onPressed: _busy ? null : _installFromFolder,
                    icon: const Icon(Icons.folder_open_rounded),
                    label: Text(l10n.pluginsInstallFolder),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < plugins.length; i++) ...[
                    if (i > 0) const SizedBox(height: FiraSpacing.sm),
                    _PluginItemCard(
                      plugin: plugins[i],
                      l10n: l10n,
                      busy: _busy,
                      onToggle: (v) async {
                        try {
                          await ref
                              .read(firaCoreProvider)
                              .pluginSetEnabled(plugins[i].id, v);
                          _refresh();
                        } catch (e) {
                          _snack('$e');
                        }
                      },
                      onTest: () => _testInvoke(plugins[i]),
                      onBrowse: () => Navigator.of(context).push(
                        FiraCinemaPageRoute<void>(
                          builder: (_) => PluginBrowserPage(plugin: plugins[i]),
                        ),
                      ),
                      onSettings: () => unawaited(
                        showPluginSettingsSheet(context, plugin: plugins[i]),
                      ),
                      onExport: () => _exportRuleCode(plugins[i]),
                      onUninstall: () => _confirmUninstall(plugins[i]),
                    ),
                  ],
                ],
              );
            },
          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PluginItemCard extends StatelessWidget {
  const _PluginItemCard({
    required this.plugin,
    required this.l10n,
    required this.busy,
    required this.onToggle,
    required this.onTest,
    required this.onBrowse,
    required this.onSettings,
    required this.onExport,
    required this.onUninstall,
  });

  final FiraPluginInfo plugin;
  final AppLocalizations l10n;
  final bool busy;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTest;
  final VoidCallback onBrowse;
  final VoidCallback onSettings;
  final VoidCallback onExport;
  final VoidCallback onUninstall;

  @override
  Widget build(BuildContext context) {
    final p = plugin;
    final colors = context.firaColors;
    final hasError = p.loadError != null && p.loadError!.isNotEmpty;
    final runtimeIcon = switch (p.runtime) {
      'rule' => Icons.data_object_rounded,
      'wasm' => Icons.memory_rounded,
      _ => Icons.extension_rounded,
    };

    return FiraSurfaceCard(
      padding: const EdgeInsets.all(FiraSpacing.md),
      isError: hasError,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(
                runtimeIcon,
                size: 20,
                color: p.enabled
                    ? colors.onSurfaceVariant
                    : colors.onSurfaceVariant.withValues(alpha: 0.45),
              ),
              const SizedBox(width: FiraSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: FiraSpacing.xs + 2,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${p.name} v${p.version}',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        FiraMetaTag(label: p.runtime.toUpperCase()),
                        if (p.verified)
                          FiraMetaTag(label: l10n.pluginsVerified),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        p.id,
                        if (p.author.isNotEmpty) p.author,
                        if (p.domains.isNotEmpty) p.domains.join(', '),
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                key: Key('plugin_item_switch_${p.id}'),
                value: p.enabled,
                onChanged: busy ? null : onToggle,
              ),
            ],
          ),
            if (hasError) ...[
              const SizedBox(height: FiraSpacing.sm),
              Container(
                width: double.infinity,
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
                  p.loadError!,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.danger),
                ),
              ),
            ],
            const SizedBox(height: FiraSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    children: [
                      if (p.enabled &&
                          (p.capabilities.contains('browse') ||
                              (p.capabilities.contains('search') &&
                                  p.capabilities.contains('stream'))))
                        TextButton.icon(
                          key: Key('plugin_item_browse_${p.id}'),
                          onPressed: onBrowse,
                          icon: const Icon(Icons.explore_rounded, size: 16),
                          label: Text(
                            pluginText(
                              context,
                              en: 'Browse',
                              zhHans: '浏览播放',
                              zhHant: '瀏覽播放',
                              ja: '閲覧',
                            ),
                          ),
                        ),
                      if (p.enabled && p.capabilities.isNotEmpty)
                        TextButton.icon(
                          onPressed: onTest,
                          icon: const Icon(Icons.play_arrow_rounded, size: 16),
                          label: Text(l10n.pluginsTestCall),
                        ),
                    ],
                  ),
                ),
                PopupMenuButton<String>(
                  key: Key('plugin_item_more_${p.id}'),
                  tooltip: l10n.mediaActionMore,
                  icon: Icon(
                    Icons.more_horiz_rounded,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                  onSelected: (action) {
                    if (action == 'settings') onSettings();
                    if (action == 'export') onExport();
                    if (action == 'uninstall' && !busy) onUninstall();
                  },
                  itemBuilder: (ctx) => [
                    PopupMenuItem<String>(
                      key: Key('plugin_item_settings_${p.id}'),
                      value: 'settings',
                      child: Row(
                        children: [
                          const Icon(Icons.tune_rounded, size: 17),
                          const SizedBox(width: FiraSpacing.sm),
                          Text(
                            pluginText(
                              ctx,
                              en: 'Settings',
                              zhHans: '设置与权限',
                              zhHant: '設定與權限',
                              ja: '設定と権限',
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (p.runtime == 'rule')
                      PopupMenuItem<String>(
                        value: 'export',
                        child: Row(
                          children: [
                            const Icon(Icons.share_rounded, size: 17),
                            const SizedBox(width: FiraSpacing.sm),
                            Text(l10n.pluginsExportCode),
                          ],
                        ),
                      ),
                    PopupMenuItem<String>(
                      value: 'uninstall',
                      enabled: !busy,
                      child: Row(
                        children: [
                          Icon(
                            Icons.delete_outline_rounded,
                            size: 17,
                            color: colors.danger,
                          ),
                          const SizedBox(width: FiraSpacing.sm),
                          Text(
                            l10n.pluginsUninstall,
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
  late final TextEditingController _paramsCtrl;
  bool _running = false;
  String? _output;

  static String defaultParamsForCapability(String cap) => switch (cap) {
    'browse' => '{"path":"","limit":20}',
    'stream' => '{"id":"demo","quality":"high"}',
    'subtitle' => '{"action":"search","title":"Dune","language":"zh-Hans"}',
    'danmaku' => '{"title":"Frieren","episodeNo":1}',
    'metadata' => '{"query":"Interstellar","year":2014,"mediaKind":"movie"}',
    'video' => '{"url":"https://archive.org/details/night_of_the_living_dead"}',
    'lyrics' => '{"title":"Sample","artist":"Artist"}',
    _ => '{"query":"Dune","limit":10}',
  };

  @override
  void initState() {
    super.initState();
    _capability = widget.plugin.capabilities.isNotEmpty
        ? widget.plugin.capabilities.first
        : '';
    _paramsCtrl = TextEditingController(
      text: defaultParamsForCapability(_capability),
    );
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
      final firstLine = '$e'.trim().split('\n').first.trim().replaceFirst(
        RegExp(
          r'^(?:StateError|Bad state|FormatException|Exception|PlatformException|AnyhowException):\s*',
        ),
        '',
      );
      if (mounted) {
        setState(
          () => _output = firstLine.length > 200
              ? '${firstLine.substring(0, 200)}…'
              : firstLine,
        );
      }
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
                    if (v != null) {
                      setState(() {
                        _capability = v;
                        _paramsCtrl.text = defaultParamsForCapability(v);
                      });
                    }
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
                    color: context.firaColors.surfaceVariant,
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