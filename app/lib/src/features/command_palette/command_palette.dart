// 全局命令面板（Ctrl+K / Cmd+K）：快速检索影片（带海报缩略图）或一键跳转核心页面，
// 支持 ArrowDown / ArrowUp / Enter 全键盘导航高亮。

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/tv_focus.dart';
import '../../platform/fira_deep_link.dart';
import '../../shell/glass_sidebar.dart';
import '../../shell/profile_switcher_sheet.dart';
import '../../theme/theme.dart';
import '../../theme/theme_settings.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_motion.dart';
import '../anime/community_sources_consent.dart';
import '../library/bookmarks_hub_page.dart';
import '../library/collections_page.dart';
import '../library/downloads_page.dart';
import '../library/library_health_page.dart';
import '../library/library_state.dart';
import '../library/media_detail_page.dart';
import '../plugins/plugins_page.dart';
import '../search/search_profile_helper.dart';
import '../sources/local_playlist_opener.dart';
import '../sources/open_url_dialog.dart';
import '../stats/viewing_stats_page.dart';

/// 打开全局命令面板（铰链安全 Liquid Glass 对话框）。
Future<void> showCommandPalette(
  BuildContext context, {
  required void Function(int tabIndex) onNavigateTab,
}) {
  return showFiraAdaptiveDialog<void>(
    context: context,
    builder: (_) => CommandPaletteDialog(onNavigateTab: onNavigateTab),
  );
}

class _QuickAction {
  const _QuickAction({
    required this.label,
    required this.icon,
    required this.onRun,
    this.shortcutHint,
  });

  final String label;
  final IconData icon;
  final VoidCallback onRun;
  final String? shortcutHint;
}

class _PaletteEntry {
  const _PaletteEntry({this.deepLink, this.media, this.action});

  final FiraDeepLink? deepLink;
  final FiraMediaItem? media;
  final _QuickAction? action;
}

class CommandPaletteDialog extends ConsumerStatefulWidget {
  const CommandPaletteDialog({
    super.key,
    required this.onNavigateTab,
    @visibleForTesting this.onDispatchDeepLinkForTest,
  });

  final void Function(int tabIndex) onNavigateTab;
  @visibleForTesting
  final void Function(FiraDeepLink link)? onDispatchDeepLinkForTest;

  @override
  ConsumerState<CommandPaletteDialog> createState() =>
      _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends ConsumerState<CommandPaletteDialog> {
  final TextEditingController _queryCtrl = TextEditingController();
  late final FocusNode _inputFocusNode;
  final Map<int, GlobalKey> _rowKeys = <int, GlobalKey>{};
  Timer? _debounce;
  List<FiraMediaItem> _matches = const [];
  bool _searching = false;
  int _searchGen = 0;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();
    _inputFocusNode = FocusNode(onKeyEvent: _handleKeyEvent);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _inputFocusNode.dispose();
    _queryCtrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String raw) {
    _debounce?.cancel();
    final q = raw.trim();
    if (q.isEmpty || looksLikeFiraDeepLink(q)) {
      _searchGen++;
      setState(() {
        _matches = const [];
        _searching = false;
        _selectedIndex = 0;
      });
      return;
    }
    setState(() {
      _searching = true;
      _selectedIndex = 0;
    });
    _debounce = Timer(const Duration(milliseconds: 140), () async {
      final gen = ++_searchGen;
      try {
        final core = ref.read(firaCoreProvider);
        FiraUserProfile? activeProfile;
        try {
          activeProfile =
              ref.read(activeFamilyProfileProvider).asData?.value ??
              await core.getActiveProfile();
        } catch (_) {}
        final scope = classifySearchProfileScope(activeProfile);
        final found = scope.isProfileScoped && activeProfile != null
            ? await core.listMediaForProfile(
                profileId: activeProfile.id,
                query: q,
                limit: 12,
              )
            : await core.searchMedia(q, limit: 12);
        if (!mounted || gen != _searchGen || _queryCtrl.text.trim() != q) {
          return;
        }
        setState(() {
          _matches = found;
          _searching = false;
          _selectedIndex = 0;
        });
      } catch (_) {
        if (mounted && gen == _searchGen) setState(() => _searching = false);
      }
    });
  }

  List<_QuickAction> _actions(BuildContext context, AppLocalizations l10n) {
    final nav = Navigator.of(context);
    final hostContext = nav.context;
    final container = ProviderScope.containerOf(hostContext, listen: false);
    final hostL10n = AppLocalizations.of(context);
    void openPage(Widget page) {
      if (nav.canPop()) nav.pop();
      nav.push(FiraCinemaPageRoute<void>(builder: (_) => page));
    }

    void goTab(int idx) {
      if (nav.canPop()) nav.pop();
      widget.onNavigateTab(idx);
    }

    void closeAndRun(VoidCallback fn) {
      if (nav.canPop()) nav.pop();
      fn();
    }

    final onlineAnimeEnabled = ref.watch(officialOnlineAnimePluginProvider);
    final iptvEnabled = ref.watch(officialIptvPluginProvider);
    final podcastsEnabled = ref.watch(officialPodcastsPluginProvider);
    final discoverEnabled = ref.watch(officialDiscoverPluginProvider);
    final isAppStore = ref.watch(communityAppStoreChannelProvider);
    final isKids =
        ref.watch(activeFamilyProfileProvider).asData?.value.isKids ?? false;
    final nsfwEnabled =
        !isAppStore &&
        !isKids &&
        ref.watch(officialNsfwPluginConfigProvider).enabled;
    final isMac = Theme.of(context).platform == TargetPlatform.macOS;
    final modKey = isMac ? '⌘' : 'Ctrl+';

    return [
      _QuickAction(
        label: l10n.navHome,
        icon: Icons.home_rounded,
        onRun: () => goTab(FiraNavDestination.homeIndex),
      ),
      _QuickAction(
        label: l10n.navLibrary,
        icon: Icons.video_library_rounded,
        onRun: () => goTab(FiraNavDestination.libraryIndex),
      ),
      if (onlineAnimeEnabled)
        _QuickAction(
          label: l10n.navAnime,
          icon: Icons.live_tv_rounded,
          onRun: () => goTab(FiraNavDestination.onlineAnimeIndex),
        ),
      if (iptvEnabled)
        _QuickAction(
          label: l10n.navIptv,
          icon: Icons.tv_rounded,
          onRun: () => goTab(FiraNavDestination.iptvIndex),
        ),
      if (podcastsEnabled)
        _QuickAction(
          label: l10n.navPodcasts,
          icon: Icons.podcasts_rounded,
          onRun: () => goTab(FiraNavDestination.podcastsIndex),
        ),
      if (discoverEnabled)
        _QuickAction(
          label: l10n.navDiscover,
          icon: Icons.local_movies_rounded,
          onRun: () => goTab(FiraNavDestination.discoverIndex),
        ),
      if (nsfwEnabled)
        _QuickAction(
          label: l10n.navNsfw,
          icon: Icons.lock_open_rounded,
          onRun: () => goTab(FiraNavDestination.nsfwIndex),
        ),
      _QuickAction(
        label: l10n.navSources,
        icon: Icons.dns_rounded,
        onRun: () => goTab(FiraNavDestination.sourcesIndex),
      ),
      _QuickAction(
        label: l10n.navSettings,
        icon: Icons.settings_rounded,
        onRun: () => goTab(FiraNavDestination.settingsIndex),
      ),
      _QuickAction(
        label: l10n.cmdPaletteOpenUrl,
        icon: Icons.link_rounded,
        shortcutHint: '${modKey}U',
        onRun: () => closeAndRun(
          () => unawaited(showOpenUrlPlaybackDialog(hostContext)),
        ),
      ),
      _QuickAction(
        label: l10n.openLocalPlaylistLabel,
        icon: Icons.playlist_play_rounded,
        onRun: () => closeAndRun(
          () => unawaited(
            pickAndOpenLocalPlaylistInContainer(hostContext, container),
          ),
        ),
      ),
      _QuickAction(
        label: l10n.bookmarksHubTitle,
        icon: Icons.bookmarks_rounded,
        onRun: () => openPage(const BookmarksHubPage()),
      ),
      _QuickAction(
        label: l10n.cmdPaletteSwitchProfile,
        icon: Icons.switch_account_rounded,
        onRun: () => closeAndRun(
          () => unawaited(
            showProfileSwitcherSheet(
              hostContext,
              null,
              onManageProfiles: () =>
                  widget.onNavigateTab(FiraNavDestination.settingsIndex),
            ),
          ),
        ),
      ),
      _QuickAction(
        label: l10n.cmdPaletteScanAll,
        icon: Icons.sync_rounded,
        onRun: () => closeAndRun(
          () => unawaited(
            _scanAllSources(
              hostContext: hostContext,
              container: container,
              l10n: hostL10n,
            ),
          ),
        ),
      ),
      _QuickAction(
        label: l10n.cmdPaletteToggleTheme,
        icon: Icons.brightness_6_rounded,
        onRun: () => closeAndRun(() {
          final current = container.read(themeModeProvider);
          final next = switch (current) {
            ThemeMode.dark => ThemeMode.light,
            ThemeMode.light => ThemeMode.system,
            ThemeMode.system => ThemeMode.dark,
          };
          container.read(themeModeProvider.notifier).set(next);
        }),
      ),
      _QuickAction(
        label: l10n.cmdPaletteToggleTvMode,
        icon: Icons.tv_rounded,
        onRun: () => closeAndRun(() {
          container.read(uiProfileOverrideProvider.notifier).toggleTvMode();
        }),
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

  static Future<void> _scanAllSources({
    required BuildContext hostContext,
    required ProviderContainer container,
    required AppLocalizations l10n,
  }) async {
    var totalAdded = 0;
    var totalUpdated = 0;
    var failed = 0;
    try {
      final core = container.read(firaCoreProvider);
      final sources = await core.listSources();
      for (final src in sources.where(
        (s) => s.enabled && s.scanMode != 'direct',
      )) {
        try {
          final (added, updated) = await core.scanSource(src.id);
          totalAdded += added;
          totalUpdated += updated;
        } catch (_) {
          failed++;
        }
      }
      invalidateAllLibraryProvidersInContainer(container);
      if (hostContext.mounted) {
        final msg = failed > 0
            ? l10n.sourcesScanAllWithErrors(totalAdded, totalUpdated, failed)
            : l10n.sourcesScanAllSummary(totalAdded, totalUpdated);
        ScaffoldMessenger.maybeOf(hostContext)?.showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    } catch (e) {
      if (hostContext.mounted) {
        ScaffoldMessenger.maybeOf(hostContext)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    }
  }

  List<_PaletteEntry> _buildEntries(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    final raw = _queryCtrl.text.trim();
    if (looksLikeFiraDeepLink(raw)) {
      final validation = validateFiraDeepLink(raw);
      return [
        if (validation.link != null) _PaletteEntry(deepLink: validation.link),
      ];
    }
    final query = raw.toLowerCase();
    final filteredActions = _actions(context, l10n)
        .where((a) => query.isEmpty || a.label.toLowerCase().contains(query))
        .toList();
    return [
      for (final m in _matches) _PaletteEntry(media: m),
      for (final a in filteredActions) _PaletteEntry(action: a),
    ];
  }

  void _openMedia(FiraMediaItem item) {
    final nav = Navigator.of(context);
    if (nav.canPop()) nav.pop();
    nav.push(
      FiraCinemaPageRoute<void>(
        builder: (_) => MediaDetailPage(initialItem: item),
      ),
    );
  }

  void _runDeepLink(FiraDeepLink link) {
    final nav = Navigator.of(context);
    final hostContext = nav.context;
    final container = ProviderScope.containerOf(hostContext, listen: false);
    if (nav.canPop()) nav.pop();
    if (widget.onDispatchDeepLinkForTest != null) {
      widget.onDispatchDeepLinkForTest!(link);
      return;
    }
    unawaited(
      dispatchFiraDeepLinkInContainer(
        hostContext,
        container,
        link,
        onNavigateTab: widget.onNavigateTab,
      ),
    );
  }

  void _activateEntry(_PaletteEntry entry) {
    if (entry.deepLink != null) {
      _runDeepLink(entry.deepLink!);
    } else if (entry.media != null) {
      _openMedia(entry.media!);
    } else if (entry.action != null) {
      entry.action!.onRun();
    }
  }

  IconData _deepLinkIcon(FiraDeepLink link) => switch (link) {
    FiraDeepLinkPlayTmdb() => Icons.play_circle_filled_rounded,
    FiraDeepLinkItem() => Icons.movie_outlined,
    FiraDeepLinkSearch() => Icons.search_rounded,
    FiraDeepLinkOpenUrl() => Icons.link_rounded,
    FiraDeepLinkRuleImport() => Icons.code_rounded,
  };

  void _ensureSelectedVisible(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _rowKeys[index]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.5,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : FiraDurations.fast,
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final l10n = AppLocalizations.of(context);
    final entries = _buildEntries(context, l10n);
    if (entries.isEmpty) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      final next = (_selectedIndex + 1) % entries.length;
      setState(() => _selectedIndex = next);
      _ensureSelectedVisible(next);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      final next = (_selectedIndex - 1 + entries.length) % entries.length;
      setState(() => _selectedIndex = next);
      _ensureSelectedVisible(next);
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.numpadEnter)) {
      final safeIdx = _selectedIndex.clamp(0, entries.length - 1);
      _activateEntry(entries[safeIdx]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  GlobalKey _keyForIndex(int index) =>
      _rowKeys.putIfAbsent(index, GlobalKey.new);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final raw = _queryCtrl.text.trim();
    final isDeepLinkInput = looksLikeFiraDeepLink(raw);
    final deepLinkValidation = isDeepLinkInput
        ? validateFiraDeepLink(raw)
        : null;
    final deepLinkMatch = deepLinkValidation?.link;
    final query = raw.toLowerCase();
    final filteredActions = isDeepLinkInput
        ? const <_QuickAction>[]
        : _actions(context, l10n)
              .where(
                (a) => query.isEmpty || a.label.toLowerCase().contains(query),
              )
              .toList();
    final totalEntries =
        (deepLinkMatch != null ? 1 : 0) +
        _matches.length +
        filteredActions.length;
    final activeIndex = totalEntries == 0
        ? -1
        : _selectedIndex.clamp(0, totalEntries - 1);

    return FiraAdaptiveDialog(
      key: const Key('cmd_palette_adaptive_dialog'),
      maxWidth: 560,
      maxHeight: 540,
      padding: const EdgeInsets.all(FiraSpacing.md),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('cmd_palette_input'),
            controller: _queryCtrl,
            focusNode: _inputFocusNode,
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
                  : raw.isNotEmpty
                  ? IconButton(
                      tooltip: l10n.commonClear,
                      onPressed: () {
                        _queryCtrl.clear();
                        _onQueryChanged('');
                      },
                      icon: const Icon(Icons.close_rounded, size: 18),
                    )
                  : const Padding(
                      padding: EdgeInsets.only(right: FiraSpacing.sm),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [FiraMetaTag(label: 'ESC')],
                      ),
                    ),
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Flexible(
                child: isDeepLinkInput
                    ? ListView(
                        shrinkWrap: true,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: FiraSpacing.xs,
                            ),
                            child: Text(
                              deepLinkLocalized(
                                locale,
                                en: 'fira:// Deep Link',
                                zhHans: 'fira:// 深度链接',
                                zhHant: 'fira:// 深度連結',
                                ja: 'fira:// ディープリンク',
                              ),
                              style: Theme.of(context).textTheme.labelMedium
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ),
                          if (deepLinkMatch != null)
                            _PaletteRowShell(
                              key: _keyForIndex(0),
                              rowKey: const Key('cmd_palette_deeplink_row'),
                              selected: activeIndex == 0,
                              onHover: () {
                                if (_selectedIndex != 0) {
                                  setState(() => _selectedIndex = 0);
                                }
                              },
                              child: ListTile(
                                dense: true,
                                selected: activeIndex == 0,
                                leading: Icon(
                                  _deepLinkIcon(deepLinkMatch),
                                  color: colors.accent,
                                ),
                                title: Text(
                                  describeFiraDeepLink(locale, deepLinkMatch),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  raw,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onTap: () => _runDeepLink(deepLinkMatch),
                              ),
                            )
                          else if (deepLinkValidation?.rejection != null)
                            Padding(
                              key: const Key('cmd_palette_deeplink_error'),
                              padding: const EdgeInsets.symmetric(
                                vertical: FiraSpacing.md,
                                horizontal: FiraSpacing.sm,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.gpp_bad_outlined,
                                    color: colors.danger,
                                    size: 20,
                                  ),
                                  const SizedBox(width: FiraSpacing.sm),
                                  Expanded(
                                    child: Text(
                                      describeFiraDeepLinkRejection(
                                        locale,
                                        deepLinkValidation!.rejection!,
                                      ),
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(color: colors.danger),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      )
                    : filteredActions.isEmpty && _matches.isEmpty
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
                            for (var i = 0; i < _matches.length; i++)
                              _PaletteRowShell(
                                key: _keyForIndex(i),
                                rowKey: Key('cmd_palette_row_$i'),
                                selected: activeIndex == i,
                                onHover: () {
                                  if (_selectedIndex != i) {
                                    setState(() => _selectedIndex = i);
                                  }
                                },
                                child: ListTile(
                                  dense: true,
                                  selected: activeIndex == i,
                                  leading: _PalettePosterThumb(
                                    item: _matches[i],
                                  ),
                                  title: Text(
                                    _matches[i].title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: _mediaSubtitle(_matches[i]) != null
                                      ? Text(_mediaSubtitle(_matches[i])!)
                                      : null,
                                  onTap: () => _openMedia(_matches[i]),
                                ),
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
                            for (var i = 0; i < filteredActions.length; i++)
                              Builder(
                                builder: (context) {
                                  final entryIdx = _matches.length + i;
                                  final action = filteredActions[i];
                                  return _PaletteRowShell(
                                    key: _keyForIndex(entryIdx),
                                    rowKey: Key('cmd_palette_row_$entryIdx'),
                                    selected: activeIndex == entryIdx,
                                    onHover: () {
                                      if (_selectedIndex != entryIdx) {
                                        setState(
                                          () => _selectedIndex = entryIdx,
                                        );
                                      }
                                    },
                                    child: ListTile(
                                      dense: true,
                                      selected: activeIndex == entryIdx,
                                      leading: Icon(
                                        action.icon,
                                        color: activeIndex == entryIdx
                                            ? colors.accent
                                            : colors.onSurfaceVariant,
                                      ),
                                      title: Text(action.label),
                                      trailing: action.shortcutHint != null
                                          ? FiraMetaTag(
                                              label: action.shortcutHint!,
                                            )
                                          : null,
                                      onTap: action.onRun,
                                    ),
                                  );
                                },
                              ),
                          ],
                        ],
                      ),
              ),
            ],
          ),
    );
  }

  String? _mediaSubtitle(FiraMediaItem item) {
    final parts = <String>[
      if (item.year != null) '${item.year}',
      if (item.rating != null && item.rating! > 0)
        '★ ${item.rating!.toStringAsFixed(1)}',
      if (item.resolutionBadge != null) item.resolutionBadge!,
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

class _PaletteRowShell extends StatelessWidget {
  const _PaletteRowShell({
    super.key,
    required this.rowKey,
    required this.selected,
    required this.onHover,
    required this.child,
  });

  final Key rowKey;
  final bool selected;
  final VoidCallback onHover;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return MouseRegion(
      onEnter: (_) => onHover(),
      child: Padding(
        key: rowKey,
        padding: const EdgeInsets.only(bottom: 2),
        child: Material(
          color: selected ? colors.accentSoft : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FiraRadius.control),
            side: BorderSide(
              color: selected
                  ? colors.accent.withValues(alpha: 0.55)
                  : Colors.transparent,
              width: 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      ),
    );
  }
}

class _PalettePosterThumb extends StatelessWidget {
  const _PalettePosterThumb({required this.item});

  final FiraMediaItem item;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final path = (item.posterPath ?? item.backdropPath)?.trim() ?? '';
    Widget fallback() => DecoratedBox(
      decoration: BoxDecoration(color: colors.surfaceElevated),
      child: Center(
        child: Icon(
          item.kind == 'series' || item.kind == 'anime'
              ? Icons.tv_rounded
              : Icons.movie_rounded,
          color: colors.onSurfaceVariant,
          size: 18,
        ),
      ),
    );

    Widget content;
    if (path.startsWith('http://') || path.startsWith('https://')) {
      content = Image.network(
        path,
        fit: BoxFit.cover,
        cacheWidth: 96,
        errorBuilder: (_, _, _) => fallback(),
      );
    } else if (path.isNotEmpty) {
      content = Image.file(
        File(path),
        fit: BoxFit.cover,
        cacheWidth: 96,
        errorBuilder: (_, _, _) => fallback(),
      );
    } else {
      content = fallback();
    }

    return ClipRRect(
      key: Key('cmd_palette_thumb_${item.id}'),
      borderRadius: BorderRadius.circular(FiraRadius.xs),
      child: SizedBox(width: 30, height: 42, child: content),
    );
  }
}
