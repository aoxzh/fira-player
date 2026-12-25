// 2026 影院响应式主外壳：
// - 桌面端（>= expanded）：212dp / 68dp 可折叠悬浮影院导航轨（顶部 5 项核心观影入口 + 底部低噪工具栏）
// - 中屏（medium）：极简 NavigationRail
// - 手机端：5 项核心底部导航栏（零音乐 App 式冗长菜单）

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
import '../layout/tv_focus.dart';
import '../layout/window_size.dart';
import '../platform/file_drop.dart';
import '../theme/theme.dart';
import '../widgets/fira_mascot.dart';
import '../widgets/fira_motion.dart';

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
  StreamSubscription<FiraDroppedPayload>? _dropSub;

  @override
  void initState() {
    super.initState();
    AppDiagnosticLog.instance.installErrorHooks();
    unawaited(AppDiagnosticLog.instance.info('AppShell', 'FiraAppShell initialized'));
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

  void _goTo(int idx) => setState(() {
    _index = idx;
    _mountedTabs.add(idx);
    if (_mobileBarIndices.contains(idx)) {
      _lastMobileBarIndex = idx;
    }
  });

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
    final widthClass = context.widthClass;
    final colors = context.firaColors;

    // 5 primary cinema destinations (Discover/Home, Library, Anime, Live TV, Search)
    final primaryDestinations = [
      (0, Icons.explore_outlined, Icons.explore_rounded, l10n.navHome),
      (
        1,
        Icons.video_library_outlined,
        Icons.video_library_rounded,
        l10n.navLibrary,
      ),
      (2, Icons.live_tv_outlined, Icons.live_tv_rounded, l10n.navAnime),
      (3, Icons.tv_outlined, Icons.tv_rounded, l10n.navIptv),
      (4, Icons.search_rounded, Icons.search_rounded, l10n.navSearch),
    ];

    final allDestinations = [
      ...primaryDestinations,
      (5, Icons.dns_outlined, Icons.dns_rounded, l10n.navSources),
      (6, Icons.settings_outlined, Icons.settings_rounded, l10n.navSettings),
    ];

    final isCompactMobile =
        !context.uiProfile.isTv && widthClass < WindowWidthClass.medium;

    final body = _AnimatedDestinationStage(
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
            for (final d in allDestinations)
              TvNavDestination(icon: d.$2, selectedIcon: d.$3, label: d.$4),
          ],
          child: SafeArea(left: false, child: body),
        ),
      );
    }

    if (widthClass >= WindowWidthClass.expanded) {
      final railWidth = _compactRail
          ? FiraSizes.desktopSidebarCompactWidth
          : FiraSizes.desktopSidebarWidth;

      return Scaffold(
        body: Row(
          children: [
            AnimatedContainer(
              duration: FiraMotion.resolveDuration(
                context,
                FiraDurations.normal,
              ),
              curve: FiraCurves.cinema,
              width: railWidth,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(
                  right: BorderSide(color: colors.hairlineBorder, width: 0.75),
                ),
              ),
              child: SafeArea(
                child: LayoutBuilder(
                  builder: (ctx, railConstraints) {
                    final showCompact =
                        _compactRail || railConstraints.maxWidth < 150;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Minimal cinema brand header + rail collapse toggle
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            showCompact ? FiraSpacing.sm : FiraSpacing.md + 2,
                            FiraSpacing.lg,
                            showCompact ? FiraSpacing.sm : FiraSpacing.sm,
                            FiraSpacing.lg,
                          ),
                          child: Row(
                            mainAxisAlignment: showCompact
                                ? MainAxisAlignment.center
                                : MainAxisAlignment.start,
                            children: [
                              const FiraBrandMark(size: 30),
                              if (!showCompact) ...[
                                const SizedBox(width: FiraSpacing.sm + 2),
                                Expanded(
                                  child: Text(
                                    l10n.appTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.titleSmall
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -0.2,
                                        ),
                                  ),
                                ),
                                IconButton(
                                  key: const Key('cinema_rail_collapse_btn'),
                                  visualDensity: VisualDensity.compact,
                                  tooltip: 'Compact Rail',
                                  onPressed: () =>
                                      setState(() => _compactRail = !_compactRail),
                                  icon: Icon(
                                    Icons.keyboard_double_arrow_left_rounded,
                                    size: 17,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (showCompact)
                          Center(
                            child: IconButton(
                              key: const Key('cinema_rail_expand_btn'),
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Expand Rail',
                              onPressed: () =>
                                  setState(() => _compactRail = false),
                              icon: Icon(
                                Icons.keyboard_double_arrow_right_rounded,
                                size: 17,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        const SizedBox(height: FiraSpacing.xs),

                        // 5 Primary Cinema Destinations
                        for (final d in primaryDestinations)
                          _CinemaRailItem(
                            icon: d.$2,
                            selectedIcon: d.$3,
                            label: d.$4,
                            selected: _index == d.$1,
                            compact: showCompact,
                            onTap: () => _goTo(d.$1),
                          ),

                        const Spacer(),

                        // Quiet Bottom Utility Cluster (Downloads / Plugins / Sources / Settings)
                        Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal:
                                showCompact ? FiraSpacing.xs : FiraSpacing.md,
                            vertical: FiraSpacing.xs,
                          ),
                          child: Divider(
                            height: 1,
                            color: colors.hairlineBorder,
                          ),
                        ),
                        if (showCompact) ...[
                          _CinemaUtilityIcon(
                            icon: Icons.link_rounded,
                            tooltip: 'Open URL (Ctrl+U)',
                            onTap: () => unawaited(showOpenUrlPlaybackDialog(context)),
                          ),
                          _CinemaUtilityIcon(
                            icon: Icons.download_for_offline_outlined,
                            tooltip: l10n.offlineTitle,
                            onTap: () => _openRoute(const DownloadsPage()),
                          ),
                          _CinemaUtilityIcon(
                            icon: Icons.extension_outlined,
                            tooltip: l10n.pluginsTitle,
                            onTap: () => _openRoute(const PluginsPage()),
                          ),
                          _CinemaUtilityIcon(
                            icon: Icons.dns_outlined,
                            tooltip: l10n.navSources,
                            selected: _index == 5,
                            onTap: () => _goTo(5),
                          ),
                          _CinemaUtilityIcon(
                            icon: Icons.settings_outlined,
                            tooltip: l10n.navSettings,
                            selected: _index == 6,
                            onTap: () => _goTo(6),
                          ),
                          const SizedBox(height: FiraSpacing.sm),
                        ] else ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              FiraSpacing.sm,
                              FiraSpacing.xs,
                              FiraSpacing.sm,
                              FiraSpacing.xs,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _CinemaUtilityIcon(
                                  icon: Icons.link_rounded,
                                  tooltip: 'Open URL (Ctrl+U)',
                                  onTap: () => unawaited(showOpenUrlPlaybackDialog(context)),
                                ),
                                _CinemaUtilityIcon(
                                  icon: Icons.download_for_offline_outlined,
                                  tooltip: l10n.offlineTitle,
                                  onTap: () => _openRoute(const DownloadsPage()),
                                ),
                                _CinemaUtilityIcon(
                                  icon: Icons.extension_outlined,
                                  tooltip: l10n.pluginsTitle,
                                  onTap: () => _openRoute(const PluginsPage()),
                                ),
                                _CinemaUtilityIcon(
                                  icon: Icons.dns_outlined,
                                  tooltip: l10n.navSources,
                                  selected: _index == 5,
                                  onTap: () => _goTo(5),
                                ),
                              ],
                            ),
                          ),
                          _CinemaRailItem(
                            icon: Icons.settings_outlined,
                            selectedIcon: Icons.settings_rounded,
                            label: l10n.navSettings,
                            selected: _index == 6,
                            compact: false,
                            quiet: true,
                            onTap: () => _goTo(6),
                          ),
                          const SizedBox(height: FiraSpacing.sm),
                        ],
                      ],
                    );
                  },
                ),
              ),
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
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: _goTo,
              backgroundColor: Theme.of(context).colorScheme.surface,
              indicatorColor: colors.accentSoft,
              indicatorShape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(FiraRadius.md),
              ),
              selectedIconTheme: IconThemeData(color: colors.accent, size: 22),
              unselectedIconTheme: IconThemeData(
                color: colors.onSurfaceVariant,
                size: 21,
              ),
              selectedLabelTextStyle: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
              unselectedLabelTextStyle: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: colors.onSurfaceVariant),
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: FiraSpacing.md),
                child: FiraBrandMark(size: 32),
              ),
              destinations: [
                for (final d in allDestinations)
                  NavigationRailDestination(
                    icon: Icon(d.$2),
                    selectedIcon: Icon(d.$3),
                    label: Text(d.$4),
                  ),
              ],
            ),
            VerticalDivider(width: 1, color: colors.hairlineBorder),
            Expanded(child: SafeArea(child: body)),
          ],
        ),
      );
    }

    // Compact mobile bottom bar: 5 clean cinema destinations (Home, Library, Anime, Live TV, Settings)
    // plus sleek top quick-access chrome for Search (4) and Sources (5) with clean non-bar active state.
    final mobileBarPos = _mobileBarIndices.indexOf(_index);
    final isMobileBarTab = mobileBarPos >= 0;
    final mobileSelected = isMobileBarTab
        ? mobileBarPos
        : _mobileBarIndices.indexOf(_lastMobileBarIndex).clamp(0, 4);
    final mobileDestinations = [
      (Icons.explore_outlined, Icons.explore_rounded, l10n.navHome),
      (
        Icons.video_library_outlined,
        Icons.video_library_rounded,
        l10n.navLibrary,
      ),
      (Icons.live_tv_outlined, Icons.live_tv_rounded, l10n.navAnime),
      (Icons.tv_outlined, Icons.tv_rounded, l10n.navIptv),
      (Icons.settings_outlined, Icons.settings_rounded, l10n.navSettings),
    ];

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _MobileCinemaTopBar(
              activeIndex: _index,
              isSubDestination: !isMobileBarTab,
              appTitle: l10n.appTitle,
              searchLabel: l10n.navSearch,
              sourcesLabel: l10n.navSources,
              onBack: () => _goTo(_lastMobileBarIndex),
              onOpenSearch: () => _goTo(4),
              onOpenSources: () => _goTo(5),
            ),
            Expanded(child: body),
          ],
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: colors.hairlineBorder, width: 0.75),
          ),
        ),
        child: NavigationBarTheme(
          data: NavigationBarThemeData(
            labelTextStyle: WidgetStateProperty.resolveWith((states) {
              final selected =
                  isMobileBarTab && states.contains(WidgetState.selected);
              return Theme.of(context).textTheme.labelSmall?.copyWith(
                color: selected ? colors.onSurface : colors.onSurfaceVariant,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              );
            }),
          ),
          child: NavigationBar(
            key: const Key('mobile_bottom_nav_bar'),
            height: 66,
            backgroundColor: Theme.of(context).colorScheme.surface,
            surfaceTintColor: Colors.transparent,
            indicatorColor:
                isMobileBarTab ? colors.accentSoft : Colors.transparent,
            indicatorShape: const StadiumBorder(),
            animationDuration: FiraMotion.resolveDuration(
              context,
              FiraDurations.normal,
            ),
            selectedIndex: mobileSelected,
            onDestinationSelected: (i) => _goTo(_mobileBarIndices[i]),
            destinations: [
              for (final d in mobileDestinations)
                NavigationDestination(
                  icon: Icon(d.$1, color: colors.onSurfaceVariant),
                  selectedIcon: Icon(
                    isMobileBarTab ? d.$2 : d.$1,
                    color: isMobileBarTab
                        ? colors.accent
                        : colors.onSurfaceVariant,
                  ),
                  label: d.$3,
                ),
            ],
          ),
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

/// 保留 `IndexedStack` 页面状态的同时，为目的地切换增加柔和的淡入 + 方向微滑过渡。
class _AnimatedDestinationStage extends StatefulWidget {
  const _AnimatedDestinationStage({
    required this.index,
    required this.horizontal,
    required this.child,
  });

  final int index;
  final bool horizontal;
  final Widget child;

  @override
  State<_AnimatedDestinationStage> createState() =>
      _AnimatedDestinationStageState();
}

class _AnimatedDestinationStageState extends State<_AnimatedDestinationStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: FiraDurations.fast,
    value: 1.0,
  );
  late final Animation<double> _curved = CurvedAnimation(
    parent: _controller,
    curve: FiraCurves.cinema,
  );
  int _direction = 1;

  @override
  void didUpdateWidget(covariant _AnimatedDestinationStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _direction = widget.index >= oldWidget.index ? 1 : -1;
      if (FiraMotion.reduceMotionOf(context)) {
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (FiraMotion.reduceMotionOf(context)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _curved,
      child: widget.child,
      builder: (context, child) {
        final t = _curved.value.clamp(0.0, 1.0);
        final inv = 1.0 - t;
        final shift = 10.0 * _direction * inv;
        return Opacity(
          opacity: 0.25 + 0.75 * t,
          child: Transform.translate(
            offset: widget.horizontal ? Offset(shift, 0) : Offset(0, shift),
            child: child,
          ),
        );
      },
    );
  }
}

class _CinemaRailItem extends StatefulWidget {
  const _CinemaRailItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    required this.selected,
    required this.compact,
    required this.onTap,
    this.quiet = false,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback onTap;
  final bool quiet;

  @override
  State<_CinemaRailItem> createState() => _CinemaRailItemState();
}

class _CinemaRailItemState extends State<_CinemaRailItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.fast);
    final selected = widget.selected;
    final compact = widget.compact;
    final quiet = widget.quiet;
    final fg = selected
        ? Theme.of(context).colorScheme.onSurface
        : (_hovered
              ? Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.9)
              : colors.onSurfaceVariant);

    final bg = selected
        ? colors.surfaceVariant
        : (_hovered
              ? colors.surfaceVariant.withValues(alpha: 0.55)
              : Colors.transparent);

    final content = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: SystemMouseCursors.click,
      child: FiraPressScale(
        pressedScale: 0.975,
        hoverScale: 1.0,
        borderRadius: BorderRadius.circular(FiraRadius.md),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(FiraRadius.md),
          hoverColor: Colors.transparent,
          child: AnimatedContainer(
            duration: dur,
            curve: FiraCurves.standard,
            height: 40,
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 0 : FiraSpacing.sm + 4,
            ),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(FiraRadius.md),
              border: Border.all(
                color: selected
                    ? colors.hairlineBorder
                    : (_hovered
                          ? colors.hairlineBorder.withValues(alpha: 0.6)
                          : Colors.transparent),
                width: 0.75,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (compact)
                  Positioned(
                    left: 3,
                    child: AnimatedContainer(
                      duration: dur,
                      curve: FiraCurves.expressive,
                      width: 3,
                      height: selected ? 18 : 0,
                      decoration: BoxDecoration(
                        color: colors.accent,
                        borderRadius: BorderRadius.circular(FiraRadius.pill),
                      ),
                    ),
                  ),
                Row(
                  mainAxisAlignment: compact
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: [
                    // Focused ember indicator pill ONLY on the active nav item
                    if (!compact)
                      AnimatedContainer(
                        duration: dur,
                        curve: FiraCurves.expressive,
                        width: 3,
                        height: selected ? 18 : 0,
                        margin: const EdgeInsets.only(right: FiraSpacing.sm),
                        decoration: BoxDecoration(
                          color: colors.accent,
                          borderRadius: BorderRadius.circular(FiraRadius.pill),
                          boxShadow: selected
                              ? [
                                  BoxShadow(
                                    color: colors.accent.withValues(
                                      alpha: 0.45,
                                    ),
                                    blurRadius: 8,
                                  ),
                                ]
                              : const [],
                        ),
                      ),
                    AnimatedScale(
                      scale: selected ? 1.06 : 1.0,
                      duration: dur,
                      curve: FiraCurves.expressive,
                      child: Icon(
                        selected ? widget.selectedIcon : widget.icon,
                        size: quiet ? 18 : 20,
                        color: selected ? colors.accent : fg,
                      ),
                    ),
                    if (!compact) ...[
                      const SizedBox(width: FiraSpacing.sm + 2),
                      Expanded(
                        child: AnimatedDefaultTextStyle(
                          duration: dur,
                          style:
                              (Theme.of(context).textTheme.bodyMedium ??
                                      const TextStyle())
                                  .copyWith(
                                    fontSize: quiet ? 13 : 13.5,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: fg,
                                  ),
                          child: Text(
                            widget.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? FiraSpacing.sm : FiraSpacing.sm + 2,
        vertical: 2,
      ),
      child: compact ? Tooltip(message: widget.label, child: content) : content,
    );
  }
}

class _MobileCinemaTopBar extends StatelessWidget {
  const _MobileCinemaTopBar({
    required this.activeIndex,
    required this.isSubDestination,
    required this.appTitle,
    required this.searchLabel,
    required this.sourcesLabel,
    required this.onBack,
    required this.onOpenSearch,
    required this.onOpenSources,
  });

  final int activeIndex;
  final bool isSubDestination;
  final String appTitle;
  final String searchLabel;
  final String sourcesLabel;
  final VoidCallback onBack;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenSources;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final subTitle = activeIndex == 4 ? searchLabel : sourcesLabel;
    return Container(
      key: const Key('mobile_cinema_top_bar'),
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.sm + 2),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          bottom: BorderSide(color: colors.hairlineBorder, width: 0.75),
        ),
      ),
      child: Row(
        children: [
          if (isSubDestination) ...[
            IconButton(
              key: const Key('mobile_sub_dest_back_btn'),
              visualDensity: VisualDensity.compact,
              onPressed: onBack,
              icon: Icon(
                Icons.arrow_back_rounded,
                size: 20,
                color: colors.onSurface,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                subTitle,
                key: const Key('mobile_sub_dest_title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ] else ...[
            const FiraBrandMark(size: 22),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Text(
                appTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ],
          _CinemaUtilityIcon(
            key: const Key('mobile_nav_search_btn'),
            icon: Icons.search_rounded,
            tooltip: searchLabel,
            selected: activeIndex == 4,
            onTap: onOpenSearch,
          ),
          _CinemaUtilityIcon(
            key: const Key('mobile_nav_sources_btn'),
            icon: Icons.dns_outlined,
            tooltip: sourcesLabel,
            selected: activeIndex == 5,
            onTap: onOpenSources,
          ),
        ],
      ),
    );
  }
}

class _CinemaUtilityIcon extends StatelessWidget {
  const _CinemaUtilityIcon({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Tooltip(
      message: tooltip,
      child: FiraPressScale(
        pressedScale: 0.93,
        hoverScale: 1.06,
        borderRadius: BorderRadius.circular(FiraRadius.sm),
        child: IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: onTap,
          style: selected
              ? IconButton.styleFrom(
                  backgroundColor: colors.surfaceVariant,
                  side: BorderSide(color: colors.hairlineBorder, width: 0.75),
                )
              : null,
          icon: Icon(
            icon,
            size: 19,
            color: selected ? colors.accent : colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
