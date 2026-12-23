// 响应式主外壳：宽屏左侧边栏（248dp）、中屏 NavigationRail、手机底部导航栏。

import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/fira_core_service.dart';
import '../features/anime/online_anime_page.dart';
import '../features/cast/connect_pairing_host.dart';
import '../features/command_palette/command_palette.dart';
import '../features/cast/connect_runtime.dart';
import '../features/home/home_page.dart';
import '../features/iptv/iptv_page.dart';
import '../features/library/library_page.dart';
import '../features/player/video_player_page.dart';
import '../features/search/search_page.dart';
import '../features/settings/app_update_dialog.dart';
import '../features/settings/app_updater.dart';
import '../features/settings/settings_page.dart';
import '../features/sources/sources_page.dart';
import '../l10n/generated/app_localizations.dart';
import '../layout/tv_focus.dart';
import '../layout/window_size.dart';
import '../platform/file_drop.dart';
import '../theme/theme.dart';
import '../widgets/fira_mascot.dart';

class FiraAppShell extends ConsumerStatefulWidget {
  const FiraAppShell({super.key});

  @override
  ConsumerState<FiraAppShell> createState() => _FiraAppShellState();
}

class _FiraAppShellState extends ConsumerState<FiraAppShell> {
  int _index = 0;
  StreamSubscription<FiraDroppedPayload>? _dropSub;

  @override
  void initState() {
    super.initState();
    _dropSub = FileDropListener.instance.listen(_handleDroppedPayload);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkStartupUpdate());
    });
  }

  Future<void> _checkStartupUpdate() async {
    // 跳过 Widget 测试环境，避免自动化测试触发外部网络请求或假时钟超时。
    final bindingName = WidgetsBinding.instance.runtimeType.toString();
    if (bindingName.contains('Test')) return;
    final res = await checkForFiraUpdate();
    if (!mounted || res is! AppUpdateAvailable) return;
    final skipped = await const UpdatePreferencesStore().isVersionSkipped(
      res.info.version,
    );
    if (!mounted || skipped) return;
    await showAppUpdateDialog(context, info: res.info, allowSkipVersion: true);
  }

  @override
  void dispose() {
    unawaited(_dropSub?.cancel());
    super.dispose();
  }

  Future<void> _handleDroppedPayload(FiraDroppedPayload payload) async {
    if (!mounted || payload.isEmpty) return;
    if (payload.videoFiles.isNotEmpty) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(
            target: FiraPlaybackTarget.directFile(payload.videoFiles.first),
          ),
        ),
      );
      return;
    }
    if (payload.directories.isNotEmpty) {
      final dirPath = payload.directories.first;
      final isZh =
          Localizations.localeOf(context).languageCode.startsWith('zh');
      final folderName = dirPath
          .split(RegExp(r'[/\\]'))
          .where((s) => s.isNotEmpty)
          .lastOrNull ??
          'Local Folder';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isZh ? '添加拖拽文件夹到片库？' : 'Add dropped folder to library?'),
          content: Text(dirPath),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(isZh ? '取消' : 'Cancel'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(ctx).pop(true),
              icon: const Icon(Icons.create_new_folder_rounded, size: 18),
              label: Text(isZh ? '添加并扫描' : 'Add & Scan'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final core = ref.read(firaCoreProvider);
      final sourceId = await core.addSource(
        kind: 'local',
        name: folderName,
        address: dirPath,
      );
      if (sourceId != null) {
        final (added, updated) = await core.scanSource(sourceId);
        ref.read(libraryRefreshTickProvider.notifier).bump();
        if (mounted) {
          setState(() => _index = 1);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isZh
                    ? '已导入「$folderName」：新增 $added，更新 $updated'
                    : 'Imported "$folderName": $added added, $updated updated',
              ),
            ),
          );
        }
        if (mounted && ref.read(autoEnrichAfterScanProvider)) {
          unawaited(
            core.enrichLibrary().then((_) {
              if (mounted) {
                ref.read(libraryRefreshTickProvider.notifier).bump();
              }
            }),
          );
        }
      }
    }
  }

  void _goTo(int idx) => setState(() => _index = idx);

  @override
  Widget build(BuildContext context) {
    ref.watch(connectRuntimeProvider);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
            showCommandPalette(context, onNavigateTab: _goTo),
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
            showCommandPalette(context, onNavigateTab: _goTo),
      },
      child: Focus(
        autofocus: false,
        child: ConnectPairingHost(child: _buildShell(context)),
      ),
    );
  }

  Widget _buildShell(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final widthClass = context.widthClass;
    final colors = context.firaColors;

    final destinations = [
      (Icons.home_outlined, Icons.home_rounded, l10n.navHome),
      (
        Icons.video_library_outlined,
        Icons.video_library_rounded,
        l10n.navLibrary,
      ),
      (Icons.live_tv_outlined, Icons.live_tv_rounded, l10n.navAnime),
      (Icons.tv_outlined, Icons.tv_rounded, l10n.navIptv),
      (Icons.search_rounded, Icons.search_rounded, l10n.navSearch),
      (Icons.dns_outlined, Icons.dns_rounded, l10n.navSources),
      (Icons.settings_outlined, Icons.settings_rounded, l10n.navSettings),
    ];

    final body = IndexedStack(
      index: _index,
      children: [
        HomePage(
          onOpenSources: () => _goTo(5),
          onOpenAnime: () => _goTo(2),
          onOpenIptv: () => _goTo(3),
        ),
        LibraryPage(onOpenSources: () => _goTo(5)),
        const OnlineAnimePage(),
        const IptvPage(),
        const SearchPage(),
        const SourcesPage(),
        const SettingsPage(),
      ],
    );

    if (context.uiProfile.isTv) {
      return Scaffold(
        body: TvNavRail(
          selectedIndex: _index,
          onDestinationSelected: _goTo,
          header: const FiraBrandMark(size: 38),
          destinations: [
            for (final d in destinations)
              TvNavDestination(
                icon: d.$1,
                selectedIcon: d.$2,
                label: d.$3,
              ),
          ],
          child: SafeArea(left: false, child: body),
        ),
      );
    }

    if (widthClass >= WindowWidthClass.expanded) {
      return Scaffold(
        body: Row(
          children: [
            SizedBox(
              width: FiraSizes.desktopSidebarWidth,
              child: Material(
                color: Theme.of(context).colorScheme.surface,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: Border(right: BorderSide(color: colors.outline)),
                  ),
                  child: SafeArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            FiraSpacing.lg,
                            FiraSpacing.xl,
                            FiraSpacing.lg,
                            FiraSpacing.lg,
                          ),
                          child: Row(
                            children: [
                              const FiraBrandMark(size: 38),
                              const SizedBox(width: FiraSpacing.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      l10n.appTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    Text(
                                      'Fira Player',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        for (int i = 0; i < destinations.length; i++)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.md,
                              vertical: 2,
                            ),
                            child: ListTile(
                              dense: true,
                              selected: _index == i,
                              selectedTileColor: colors.accentSoft,
                              selectedColor: colors.accent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  FiraRadius.md,
                                ),
                              ),
                              leading: Icon(
                                _index == i
                                    ? destinations[i].$2
                                    : destinations[i].$1,
                              ),
                              title: Text(
                                destinations[i].$3,
                                style: TextStyle(
                                  fontWeight: _index == i
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                              onTap: () => _goTo(i),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(child: SafeArea(child: body)),
          ],
        ),
      );
    }

    if (widthClass == WindowWidthClass.medium) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: _goTo,
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: FiraSpacing.md),
                child: FiraBrandMark(size: 34),
              ),
              destinations: [
                for (final d in destinations)
                  NavigationRailDestination(
                    icon: Icon(d.$1),
                    selectedIcon: Icon(d.$2),
                    label: Text(d.$3),
                  ),
              ],
            ),
            VerticalDivider(width: 1, color: colors.outline),
            Expanded(child: SafeArea(child: body)),
          ],
        ),
      );
    }

    return Scaffold(
      body: SafeArea(child: body),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _goTo,
        destinations: [
          for (final d in destinations)
            NavigationDestination(
              icon: Icon(d.$1),
              selectedIcon: Icon(d.$2),
              label: d.$3,
            ),
        ],
      ),
    );
  }
}
