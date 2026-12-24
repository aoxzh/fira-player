// 全局命令面板（Ctrl+K / Cmd+K）：快速检索影片或一键跳转到各核心页面。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../library/collections_page.dart';
import '../library/downloads_page.dart';
import '../library/library_health_page.dart';
import '../library/media_detail_page.dart';
import '../plugins/plugins_page.dart';
import '../stats/viewing_stats_page.dart';

/// 打开全局命令面板。
Future<void> showCommandPalette(
  BuildContext context, {
  required void Function(int tabIndex) onNavigateTab,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => CommandPaletteDialog(onNavigateTab: onNavigateTab),
  );
}

class _QuickAction {
  const _QuickAction({
    required this.label,
    required this.icon,
    required this.onRun,
  });

  final String label;
  final IconData icon;
  final VoidCallback onRun;
}

class CommandPaletteDialog extends ConsumerStatefulWidget {
  const CommandPaletteDialog({super.key, required this.onNavigateTab});

  final void Function(int tabIndex) onNavigateTab;

  @override
  ConsumerState<CommandPaletteDialog> createState() =>
      _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends ConsumerState<CommandPaletteDialog> {
  final TextEditingController _queryCtrl = TextEditingController();
  Timer? _debounce;
  List<FiraMediaItem> _matches = const [];
  bool _searching = false;
  int _searchGen = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _queryCtrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String raw) {
    _debounce?.cancel();
    final q = raw.trim();
    if (q.isEmpty) {
      _searchGen++;
      setState(() {
        _matches = const [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 140), () async {
      final gen = ++_searchGen;
      try {
        final found = await ref.read(firaCoreProvider).searchMedia(q, limit: 12);
        if (!mounted || gen != _searchGen || _queryCtrl.text.trim() != q) {
          return;
        }
        setState(() {
          _matches = found;
          _searching = false;
        });
      } catch (_) {
        if (mounted && gen == _searchGen) setState(() => _searching = false);
      }
    });
  }

  List<_QuickAction> _actions(BuildContext context, AppLocalizations l10n) {
    void openPage(Widget page) {
      Navigator.of(context).pop();
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
    }

    void goTab(int idx) {
      Navigator.of(context).pop();
      widget.onNavigateTab(idx);
    }

    return [
      _QuickAction(
        label: l10n.navHome,
        icon: Icons.home_rounded,
        onRun: () => goTab(0),
      ),
      _QuickAction(
        label: l10n.navLibrary,
        icon: Icons.video_library_rounded,
        onRun: () => goTab(1),
      ),
      _QuickAction(
        label: l10n.navAnime,
        icon: Icons.live_tv_rounded,
        onRun: () => goTab(2),
      ),
      _QuickAction(
        label: l10n.navIptv,
        icon: Icons.tv_rounded,
        onRun: () => goTab(3),
      ),
      _QuickAction(
        label: l10n.navSources,
        icon: Icons.dns_rounded,
        onRun: () => goTab(5),
      ),
      _QuickAction(
        label: l10n.navSettings,
        icon: Icons.settings_rounded,
        onRun: () => goTab(6),
      ),
      _QuickAction(
        label: l10n.collectionsTitle,
        icon: Icons.video_collection_rounded,
        onRun: () => openPage(const CollectionsPage()),
      ),
      _QuickAction(
        label: l10n.offlineTitle,
        icon: Icons.download_for_offline_rounded,
        onRun: () => openPage(const DownloadsPage()),
      ),
      _QuickAction(
        label: l10n.healthTitle,
        icon: Icons.health_and_safety_outlined,
        onRun: () => openPage(const LibraryHealthPage()),
      ),
      _QuickAction(
        label: l10n.statsTitle,
        icon: Icons.bar_chart_rounded,
        onRun: () => openPage(const ViewingStatsPage()),
      ),
      _QuickAction(
        label: l10n.pluginsTitle,
        icon: Icons.extension_rounded,
        onRun: () => openPage(const PluginsPage()),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final query = _queryCtrl.text.trim().toLowerCase();
    final filteredActions = _actions(context, l10n)
        .where((a) => query.isEmpty || a.label.toLowerCase().contains(query))
        .toList();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _queryCtrl,
                autofocus: true,
                onChanged: _onQueryChanged,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: l10n.cmdPaletteHint,
                  border: const OutlineInputBorder(),
                  suffixIcon: _searching
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : null,
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              Flexible(
                child: filteredActions.isEmpty && _matches.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(FiraSpacing.xl),
                          child: Text(
                            l10n.cmdPaletteEmpty,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ),
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: [
                          if (_matches.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: FiraSpacing.xs,
                              ),
                              child: Text(
                                l10n.cmdPaletteMedia,
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ),
                            for (final item in _matches)
                              ListTile(
                                dense: true,
                                leading: Icon(
                                  item.kind == 'series'
                                      ? Icons.tv_rounded
                                      : Icons.movie_rounded,
                                  color: colors.flameGold,
                                ),
                                title: Text(item.title),
                                subtitle: item.year != null
                                    ? Text('${item.year}')
                                    : null,
                                onTap: () {
                                  Navigator.of(context).pop();
                                  Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          MediaDetailPage(initialItem: item),
                                    ),
                                  );
                                },
                              ),
                          ],
                          if (filteredActions.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: FiraSpacing.xs,
                              ),
                              child: Text(
                                l10n.cmdPaletteActions,
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ),
                            for (final action in filteredActions)
                              ListTile(
                                dense: true,
                                leading: Icon(
                                  action.icon,
                                  color: colors.cinemaCyan,
                                ),
                                title: Text(action.label),
                                onTap: action.onRun,
                              ),
                          ],
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}