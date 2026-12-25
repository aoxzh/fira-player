// 2026 Liquid Glass + Android 16 响应式影院主外壳：
// - TV 10-Foot：保持 TvNavRail 遥控器导航不变；
// - Expanded+（>= 840dp）：FiraGlassSidebar 内嵌悬浮玻璃侧边栏（212dp / 68dp 可折叠）；
// - Medium（600–839dp 展开折叠屏 / 竖屏平板）：FiraMediumGlassRail 72dp 悬浮玻璃导航轨；
// - Compact（< 600dp 手机）：FiraFloatingNavBar 悬浮玻璃胶囊底栏 + 独立圆形 Search 球 + 滚动紧凑化。

import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/app_diagnostic_log.dart';
import '../bridge/fira_core_service.dart';
import '../features/anime/online_anime_page.dart';
import '../features/cast/connect_pairing_host.dart';
import '../features/cast/connect_runtime.dart';
import '../features/command_palette/command_palette.dart';
import '../features/home/home_page.dart';
import '../features/iptv/iptv_page.dart';
import '../features/library/downloads_page.dart';
import '../features/library/library_page.dart';
import '../features/player/video_player_page.dart';
import '../features/plugins/plugins_page.dart';
import '../features/search/search_page.dart';
import '../features/settings/app_update_dialog.dart';
import '../features/settings/app_updater.dart';
import '../features/settings/settings_page.dart';
import '../features/sources/bluray_folder_opener.dart';
import '../features/sources/open_url_dialog.dart';
import '../features/sources/sources_page.dart';
import '../l10n/generated/app_localizations.dart';
import '../layout/adaptive_layout.dart';
import '../layout/tv_focus.dart';
import '../platform/file_drop.dart';
import '../widgets/fira_mascot.dart';
import '../widgets/fira_motion.dart';
import 'floating_nav_bar.dart';
import 'glass_sidebar.dart';

/// 桌面端友好滚动行为：允许 Windows/macOS/Linux 鼠标左键拖拽横向滚动影院海报货架。
class FiraDesktopScrollBehavior extends MaterialScrollBehavior {
  const FiraDesktopScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
    PointerDeviceKind.unknown,
  };
}

class FiraAppShell extends ConsumerStatefulWidget {
  const FiraAppShell({super.key});

  @override
  ConsumerState<FiraAppShell> createState() => _FiraAppShellState();
}

class _FiraAppShellState extends ConsumerState<FiraAppShell> {
  static const List<int> _mobileBarIndices = [0, 1, 2, 3, 6];

  int _index = 0;
  int _lastMobileBarIndex = 0;
  bool _compactRail = false;
  final Set<int> _mountedTabs = <int>{0};
  final FiraScrollCollapseController _scrollCollapse =
      FiraScrollCollapseController();
  StreamSubscription<FiraDroppedPayload>? _dropSub;

  @override
  void initState() {
    super.initState();
    AppDiagnosticLog.instance.installErrorHooks();
    unawaited(
      AppDiagnosticLog.instance.info('AppShell', 'FiraAppShell initialized'),
    );
    _dropSub = FileDropListener.instance.listen(_handleDroppedPayload);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_checkStartupUpdate());
    });
  }

  Future<void> _checkStartupUpdate() async {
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
    _scrollCollapse.dispose();
    unawaited(_dropSub?.cancel());
    super.dispose();
  }

  Future<void> _handleDroppedPayload(FiraDroppedPayload payload) async {
    if (!mounted || payload.isEmpty) return;
    if (payload.videoFiles.isNotEmpty) {
      final firstFile = payload.videoFiles.first;
      if (detectLocalOpticalDisc(firstFile) != null) {
        await openLocalOpticalDisc(context, firstFile);
        return;
      }
      await Navigator.of(context).push(
        FiraCinemaPageRoute<void>(
          builder: (_) => VideoPlayerPage(
            target: FiraPlaybackTarget.directFile(firstFile),
          ),
        ),
      );
      return;
    }
    if (payload.directories.isNotEmpty) {
      final dirPath = payload.directories.first;
      if (detectLocalOpticalDisc(dirPath) != null) {
        await openLocalOpticalDisc(context, dirPath);
        return;
      }
      final isZh =
          Localizations.localeOf(context).languageCode.startsWith('zh');
      final folderName =
          dirPath
              .split(RegExp(r'[/\\]'))
              .where((s) => s.isNotEmpty)
              .lastOrNull ??
          'Local Folder';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            isZh ? '添加拖拽文件夹到片库？' : 'Add dropped folder to library?',
          ),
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
      try {
        final sourceId = await core.addSource(
          kind: 'local',
          name: folderName,
          address: dirPath,
        );
        if (sourceId != null && mounted) {
          final (added, updated) = await core.scanSource(sourceId);
          if (!mounted) return;
          ref.read(libraryRefreshTickProvider.notifier).bump();
          _goTo(1);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isZh
                    ? '已导入「$folderName」：新增 $added，更新 $updated'
                    : 'Imported "$folderName": $added added, $updated updated',
              ),
            ),
          );
          if (ref.read(autoEnrichAfterScanProvider)) {
            unawaited(
              core.enrichLibrary().then((_) {
                if (mounted) {
                  ref.read(libraryRefreshTickProvider.notifier).bump();
                }
              }),
            );
          }
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isZh ? '导入文件夹失败：$e' : 'Failed to import folder: $e',
              ),
            ),
          );
        }
      }
    }
  }

  void _goTo(int idx) {
    _scrollCollapse.expand();
    setState(() {
      _index = idx;
      _mountedTabs.add(idx);
      if (_mobileBarIndices.contains(idx)) {
        _lastMobileBarIndex = idx;
      }
    });
  }

  void _openRoute(Widget page) {
    Navigator.of(context).push(FiraCinemaPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
            showCommandPalette(context, onNavigateTab: _goTo),
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
            showCommandPalette(context, onNavigateTab: _goTo),
        const SingleActivator(LogicalKeyboardKey.keyU, control: true): () =>
            unawaited(showOpenUrlPlaybackDialog(context)),
        const SingleActivator(LogicalKeyboardKey.keyU, meta: true): () =>
            unawaited(showOpenUrlPlaybackDialog(context)),
      },
      child: ScrollConfiguration(
        behavior: const FiraDesktopScrollBehavior(),
        child: Focus(
          autofocus: false,
          child: ConnectPairingHost(
            child: Stack(
              children: [
                _buildShell(context),
                const _ConnectRuntimeBootstrap(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShell(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final widthClass = adaptive.widthClass;

    final primaryDestinations = [
      FiraNavDestination(
        index: 0,
        icon: Icons.explore_outlined,
        selectedIcon: Icons.explore_rounded,
        label: l10n.navHome,
      ),
      FiraNavDestination(
        index: 1,
        icon: Icons.video_library_outlined,
        selectedIcon: Icons.video_library_rounded,
        label: l10n.navLibrary,
      ),
      FiraNavDestination(
        index: 2,
        icon: Icons.live_tv_outlined,
        selectedIcon: Icons.live_tv_rounded,
        label: l10n.navAnime,
      ),
      FiraNavDestination(
        index: 3,
        icon: Icons.tv_outlined,
        selectedIcon: Icons.tv_rounded,
        label: l10n.navIptv,
      ),
      FiraNavDestination(
        index: 4,
        icon: Icons.search_rounded,
        selectedIcon: Icons.search_rounded,
        label: l10n.navSearch,
      ),
    ];

    final allTvDestinations = [
      ...primaryDestinations,
      FiraNavDestination(
        index: 5,
        icon: Icons.dns_outlined,
        selectedIcon: Icons.dns_rounded,
        label: l10n.navSources,
      ),
      FiraNavDestination(
        index: 6,
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings_rounded,
        label: l10n.navSettings,
      ),
    ];

    final isCompactMobile =
        !context.uiProfile.isTv && widthClass < WindowWidthClass.medium;

    final body = FiraDestinationStage(
      index: _index,
      horizontal: isCompactMobile,
      child: IndexedStack(
        index: _index,
        children: [
          RepaintBoundary(
            child: HomePage(
              onOpenSources: () => _goTo(5),
              onOpenAnime: () => _goTo(2),
              onOpenIptv: () => _goTo(3),
            ),
          ),
          _mountedTabs.contains(1)
              ? RepaintBoundary(
                  child: LibraryPage(onOpenSources: () => _goTo(5)),
                )
              : const SizedBox.shrink(),
          _mountedTabs.contains(2)
              ? const RepaintBoundary(child: OnlineAnimePage())
              : const SizedBox.shrink(),
          _mountedTabs.contains(3)
              ? const RepaintBoundary(child: IptvPage())
              : const SizedBox.shrink(),
          _mountedTabs.contains(4)
              ? const RepaintBoundary(child: SearchPage())
              : const SizedBox.shrink(),
          _mountedTabs.contains(5)
              ? const RepaintBoundary(child: SourcesPage())
              : const SizedBox.shrink(),
          _mountedTabs.contains(6)
              ? const RepaintBoundary(child: SettingsPage())
              : const SizedBox.shrink(),
        ],
      ),
    );

    if (context.uiProfile.isTv) {
      return Scaffold(
        body: TvNavRail(
          selectedIndex: _index,
          onDestinationSelected: _goTo,
          header: const FiraBrandMark(size: 38),
          destinations: [
            for (final d in allTvDestinations)
              TvNavDestination(
                icon: d.icon,
                selectedIcon: d.selectedIcon,
                label: d.label,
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
            FiraGlassSidebar(
              appTitle: l10n.appTitle,
              primaryDestinations: primaryDestinations,
              selectedIndex: _index,
              compact: _compactRail,
              onToggleCompact: () =>
                  setState(() => _compactRail = !_compactRail),
              onSelectDestination: _goTo,
              onOpenUrl: () => unawaited(showOpenUrlPlaybackDialog(context)),
              onOpenDownloads: () => _openRoute(const DownloadsPage()),
              onOpenPlugins: () => _openRoute(const PluginsPage()),
              downloadsLabel: l10n.offlineTitle,
              pluginsLabel: l10n.pluginsTitle,
              sourcesLabel: l10n.navSources,
              settingsLabel: l10n.navSettings,
            ),
            Expanded(child: SafeArea(left: false, child: body)),
          ],
        ),
      );
    }

    if (widthClass == WindowWidthClass.medium) {
      return Scaffold(
        body: Row(
          children: [
            FiraMediumGlassRail(
              primaryDestinations: primaryDestinations,
              selectedIndex: _index,
              onSelectDestination: _goTo,
              onOpenUrl: () => unawaited(showOpenUrlPlaybackDialog(context)),
              onOpenDownloads: () => _openRoute(const DownloadsPage()),
              onOpenPlugins: () => _openRoute(const PluginsPage()),
              downloadsLabel: l10n.offlineTitle,
              pluginsLabel: l10n.pluginsTitle,
              sourcesLabel: l10n.navSources,
              settingsLabel: l10n.navSettings,
            ),
            Expanded(child: SafeArea(left: false, child: body)),
          ],
        ),
      );
    }

    // Compact mobile (<600dp): edge-to-edge body + floating Liquid Glass capsule bar + detached Search orb
    final mobileBarPos = _mobileBarIndices.indexOf(_index);
    final isMobileBarTab = mobileBarPos >= 0;
    final mobileSelected = isMobileBarTab
        ? mobileBarPos
        : _mobileBarIndices.indexOf(_lastMobileBarIndex).clamp(0, 4);
    final mobileDestinations = [
      FiraFloatingNavDestination(
        icon: Icons.explore_outlined,
        selectedIcon: Icons.explore_rounded,
        label: l10n.navHome,
      ),
      FiraFloatingNavDestination(
        icon: Icons.video_library_outlined,
        selectedIcon: Icons.video_library_rounded,
        label: l10n.navLibrary,
      ),
      FiraFloatingNavDestination(
        icon: Icons.live_tv_outlined,
        selectedIcon: Icons.live_tv_rounded,
        label: l10n.navAnime,
      ),
      FiraFloatingNavDestination(
        icon: Icons.tv_outlined,
        selectedIcon: Icons.tv_rounded,
        label: l10n.navIptv,
      ),
      FiraFloatingNavDestination(
        icon: Icons.settings_outlined,
        selectedIcon: Icons.settings_rounded,
        label: l10n.navSettings,
      ),
    ];

    return Scaffold(
      extendBody: true,
      body: NotificationListener<ScrollNotification>(
        onNotification: _scrollCollapse.handleScrollNotification,
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              if (!isMobileBarTab)
                FiraMobileSubDestBar(
                  activeIndex: _index,
                  title: _index == 4 ? l10n.navSearch : l10n.navSources,
                  sourcesLabel: l10n.navSources,
                  onBack: () => _goTo(_lastMobileBarIndex),
                  onOpenSources: () => _goTo(5),
                ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: _scrollCollapse,
        builder: (context, _) => FiraFloatingNavBar(
          destinations: mobileDestinations,
          selectedIndex: mobileSelected,
          isBarDestinationActive: isMobileBarTab,
          onDestinationSelected: (i) => _goTo(_mobileBarIndices[i]),
          onOpenSearch: () => _goTo(4),
          searchLabel: l10n.navSearch,
          isSearchActive: _index == 4,
          collapsed: _scrollCollapse.isCollapsed,
        ),
      ),
    );
  }
}

class _ConnectRuntimeBootstrap extends ConsumerWidget {
  const _ConnectRuntimeBootstrap();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(connectRuntimeProvider);
    return const SizedBox.shrink();
  }
}
