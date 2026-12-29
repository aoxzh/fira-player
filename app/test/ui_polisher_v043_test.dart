import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_custom_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_nsfw_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/features/command_palette/command_palette.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_playback_helper.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_unified_drawer.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/features/settings/settings_search_index.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/shell/floating_nav_bar.dart';
import 'package:fira_player/src/shell/profile_switcher_sheet.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/theme/theme_settings.dart';
import 'package:fira_player/src/widgets/fira_adaptive_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _PolishFakeCore extends FiraCoreService
    with
        FiraLibraryBridgeHooks,
        FiraCustomLibraryBridgeHooks,
        FiraNsfwBridgeHooks {
  final Map<String, String> settings = <String, String>{};
  FiraUserProfile activeProfile = FiraUserProfile.defaultOwner;
  List<FiraUserProfile> profiles = const [FiraUserProfile.defaultOwner];
  List<FiraMediaItem> items = const [];
  List<FiraCustomLibrary> customLibraries = const [];
  List<FiraSource> sources = const [];
  final List<int> scannedSourceIds = <int>[];
  FiraNsfwPluginConfig nsfwConfig = const FiraNsfwPluginConfig();
  bool holdLoadingForever = false;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<List<FiraUserProfile>>? onListProfiles() async => profiles;

  @override
  Future<FiraUserProfile>? onGetActiveProfile() async => activeProfile;

  @override
  Future<FiraUserProfile>? onSetActiveProfile(int profileId) async {
    activeProfile = profiles.firstWhere(
      (p) => p.id == profileId,
      orElse: () => activeProfile,
    );
    return activeProfile;
  }

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async {
    if (holdLoadingForever) return Completer<List<FiraMediaItem>>().future;
    return items;
  }

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 12}) async {
    if (holdLoadingForever) return Completer<List<FiraMediaItem>>().future;
    return const [];
  }

  @override
  Future<List<FiraMediaItem>> listNextUpEpisodes({int limit = 12}) async =>
      const [];

  @override
  Future<List<FiraCollectionSummary>> listCollections() async => const [];

  @override
  Future<List<FiraSource>> listSources() async => sources;

  @override
  Future<(int, int)> scanSource(
    int sourceId, {
    bool probeHeaders = false,
  }) async {
    scannedSourceIds.add(sourceId);
    return (2, 1);
  }

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async => applyClientLibraryFilter(items, filter);

  @override
  Future<List<FiraGenreCount>>? onListGenres() async => const [];

  @override
  Future<List<FiraCustomLibrary>>? onListCustomLibraries({
    int? profileId,
  }) async => customLibraries;

  @override
  Future<FiraNsfwPluginConfig>? onGetNsfwPluginConfig() async => nsfwConfig;
}

Widget _wrapApp(
  Widget child, {
  ProviderContainer? container,
  Locale locale = const Locale('en'),
  ThemeData? theme,
  TargetPlatform platform = TargetPlatform.android,
  UiProfile? uiProfile,
  bool disableAnimations = false,
}) {
  final effectiveTheme = (theme ?? firaDarkTheme()).copyWith(
    platform: platform,
  );
  Widget app = MaterialApp(
    locale: locale,
    theme: effectiveTheme,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    builder: (context, inner) {
      Widget out = inner ?? const SizedBox.shrink();
      if (disableAnimations) {
        out = MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: out,
        );
      }
      if (uiProfile != null) {
        out = UiProfileScope(profile: uiProfile, child: out);
      }
      return out;
    },
    home: child,
  );
  if (container != null) {
    return UncontrolledProviderScope(container: container, child: app);
  }
  return ProviderScope(child: app);
}

FiraMediaItem _media(int id, String title) => FiraMediaItem(
  id: id,
  uid: 'movie:$id',
  kind: 'movie',
  title: title,
  year: 2024,
  rating: 8.5,
  resolutionBadge: '4K',
  hdrBadge: 'HDR10',
  durationMs: 7200000,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

void main() {
  group('U1 — TV Focus, Context Menu & Adaptive Shell', () {
    testWidgets(
      'TvNavRail moves single-step on D-Pad Left, handles ContextMenu/Escape, and reaches header via ArrowUp',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final headerNode = FocusNode(debugLabel: 'headerProfile');
        final card0 = FocusNode(debugLabel: 'card0');
        final card1 = FocusNode(debugLabel: 'card1');
        final card2 = FocusNode(debugLabel: 'card2');
        addTearDown(() {
          headerNode.dispose();
          card0.dispose();
          card1.dispose();
          card2.dispose();
        });

        var contextMenuCount = 0;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: TvNavRail(
                selectedIndex: 0,
                onDestinationSelected: (_) {},
                header: TvFocusableCard(
                  key: const Key('tv_header_profile'),
                  focusNode: headerNode,
                  onActivate: () {},
                  child: const SizedBox(width: 40, height: 40),
                ),
                destinations: const [
                  TvNavDestination(icon: Icons.home_rounded, label: 'Home'),
                  TvNavDestination(
                    icon: Icons.video_library_rounded,
                    label: 'Library',
                  ),
                ],
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Row(
                    children: [
                      TvFocusableCard(
                        focusNode: card0,
                        onActivate: () {},
                        child: const SizedBox(width: 120, height: 160),
                      ),
                      const SizedBox(width: 16),
                      TvFocusableCard(
                        focusNode: card1,
                        onActivate: () {},
                        onLongPress: () => contextMenuCount++,
                        child: const SizedBox(width: 120, height: 160),
                      ),
                      const SizedBox(width: 16),
                      TvFocusableCard(
                        focusNode: card2,
                        onActivate: () {},
                        child: const SizedBox(width: 120, height: 160),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            uiProfile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();

        // Start on rightmost card (card2) -> D-Pad Left must land on card1, NOT jump to card0.
        card2.requestFocus();
        await tester.pump();
        expect(card2.hasFocus, isTrue);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        expect(card1.hasFocus, isTrue);
        expect(card0.hasFocus, isFalse);

        // ContextMenu key triggers onLongPress on focused card.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.contextMenu);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.contextMenu);
        await tester.pump();
        expect(contextMenuCount, 1);

        // Escape from stage focuses selected rail item (index 0).
        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(card1.hasFocus, isFalse);

        // ArrowUp from rail item 0 focuses header profile pill.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(headerNode.hasFocus, isTrue);

        // ArrowDown from header returns to rail item 0.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(headerNode.hasFocus, isFalse);
      },
    );

    testWidgets(
      'FiraFloatingNavBar caps at 5 slots with More sheet and >=48dp collapsed touch height',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        int? selectedTab;
        final dests = const [
          FiraFloatingNavDestination(
            icon: Icons.explore_outlined,
            selectedIcon: Icons.explore_rounded,
            label: 'Home',
          ),
          FiraFloatingNavDestination(
            icon: Icons.video_library_outlined,
            selectedIcon: Icons.video_library_rounded,
            label: 'Library',
          ),
          FiraFloatingNavDestination(
            icon: Icons.live_tv_outlined,
            selectedIcon: Icons.live_tv_rounded,
            label: 'Anime',
          ),
          FiraFloatingNavDestination(
            icon: Icons.tv_outlined,
            selectedIcon: Icons.tv_rounded,
            label: 'Live TV',
          ),
          FiraFloatingNavDestination(
            icon: Icons.lock_outline_rounded,
            selectedIcon: Icons.lock_open_rounded,
            label: 'NSFW',
            itemKey: Key('nav_dest_nsfw'),
          ),
          FiraFloatingNavDestination(
            icon: Icons.settings_outlined,
            selectedIcon: Icons.settings_rounded,
            label: 'Settings',
          ),
        ];

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: const SizedBox.expand(),
              bottomNavigationBar: FiraFloatingNavBar(
                destinations: dests,
                selectedIndex: 0,
                isBarDestinationActive: true,
                collapsed: true,
                onDestinationSelected: (i) => selectedTab = i,
                onOpenSearch: () {},
                searchLabel: 'Search',
                isSearchActive: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bar = tester.widget<NavigationBar>(
          find.byKey(const Key('mobile_bottom_nav_bar')),
        );
        expect(bar.destinations.length, 5);
        expect(
          tester.getSize(find.byKey(const Key('fira_floating_nav_capsule'))).height,
          greaterThanOrEqualTo(48.0),
        );

        await tester.tap(find.byKey(const Key('mobile_nav_more_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('mobile_nav_more_sheet')), findsOneWidget);
        await tester.tap(find.byKey(const Key('nav_dest_nsfw')));
        await tester.pumpAndSettle();
        expect(selectedTab, 4);
      },
    );

    testWidgets(
      'FiraAppShell hides NSFW tab in Kids Mode and resets activeCustomLibraryIdProvider on profile switch',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const kidsProfile = FiraUserProfile(
          id: 2,
          uid: 'prof_kids',
          name: 'Mia',
          avatarColor: '#2EC4B6',
          isKids: true,
          maxRating: 'PG',
          hasPin: false,
        );
        final fake = _PolishFakeCore()
          ..activeProfile = kidsProfile
          ..profiles = const [FiraUserProfile.defaultOwner, kidsProfile]
          ..nsfwConfig = const FiraNsfwPluginConfig(
            enabled: true,
            disclaimerAcceptedVersion: kOfficialNsfwDisclaimerVersion,
          );
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);
        await container.read(officialNsfwPluginConfigProvider.notifier).refresh();

        await tester.pumpWidget(
          _wrapApp(
            const FiraAppShell(),
            container: container,
            platform: TargetPlatform.windows,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nav_dest_nsfw')), findsNothing);

        // Verify switchFamilyProfileWithPinGate resets activeCustomLibraryIdProvider.
        container.read(activeCustomLibraryIdProvider.notifier).setActive(42);
        expect(container.read(activeCustomLibraryIdProvider), 42);
        final ctx = tester.element(find.byType(FiraAppShell));
        final containerRef = ProviderScope.containerOf(ctx);
        expect(containerRef, same(container));
        // Direct Kids -> Owner switch has no PIN when neither has PIN.
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Consumer(
                builder: (c, r, _) => FilledButton(
                  key: const Key('do_switch_btn'),
                  onPressed: () {
                    switchFamilyProfileWithPinGate(
                      context: c,
                      ref: r,
                      current: kidsProfile,
                      target: FiraUserProfile.defaultOwner,
                      allProfiles: fake.profiles,
                    );
                  },
                  child: const Text('Switch'),
                ),
              ),
            ),
            container: container,
          ),
        );
        await tester.tap(find.byKey(const Key('do_switch_btn')));
        await tester.pumpAndSettle();
        expect(container.read(activeCustomLibraryIdProvider), isNull);
      },
    );
  });

  group('U2 — Player OSD Narrow-Screen Hardening & Unified Drawer', () {
    testWidgets(
      '360dp narrow portrait VideoPlayerBottomBar has zero overflow and localized TopBar menu',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final posVN = ValueNotifier(const Duration(minutes: 3));
        final durVN = ValueNotifier(const Duration(minutes: 24));
        final bufVN = ValueNotifier(const Duration(minutes: 6));
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
        });

        const target = FiraPlaybackTarget(
          itemId: 1,
          itemUid: 'movie:1',
          title: 'Very Long Movie Title That Truncates Cleanly',
          uri: 'file:///demo.mkv',
          viaProxy: false,
          container: 'mkv',
          sizeBytes: 1024,
          resumePositionMs: 0,
          durationMs: 1440000,
        );

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              backgroundColor: Colors.black,
              body: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  VideoPlayerTopBar(
                    target: target,
                    hasChapters: false,
                    showStatsHud: false,
                    showAlwaysOnTopButton: true,
                    onToggleAlwaysOnTop: () {},
                    onOpenBookmarks: () {},
                    onBack: () {},
                    onOpenChapters: () {},
                    onOpenDanmaku: () {},
                    onCaptureScreenshot: () {},
                    onOpenEngineSettings: () {},
                    onOpenCast: () {},
                    onToggleStatsHud: () {},
                    onToggleLock: () {},
                  ),
                  VideoPlayerBottomBar(
                    timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
                    positionVN: posVN,
                    durationVN: durVN,
                    bufferVN: bufVN,
                    playing: true,
                    volume: 80,
                    speed: 1.25,
                    speedSteps: const [0.5, 1.0, 1.25, 2.0],
                    showQuickSkipOp: true,
                    hasNextEpisode: true,
                    onNextEpisode: () {},
                    onToggleFitCrop: () {},
                    onSliderStart: () {},
                    onSliderChange: (_) {},
                    onSliderEnd: (_) {},
                    onSeekRelative: (_) {},
                    onPlayOrPause: () {},
                    onToggleMute: () {},
                    onSelectSpeed: (_) {},
                    onOpenAudioTracks: () {},
                    onOpenSubtitleTracks: () {},
                    onOpenUnifiedTracks: () {},
                  ),
                ],
              ),
            ),
            locale: const Locale('ja'),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('osd_tracks_btn')), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const Key('osd_tracks_btn'))).height,
          greaterThanOrEqualTo(48.0),
        );

        // Verify Japanese localized Top Bar overflow menu items.
        await tester.tap(find.byKey(const Key('osd_top_more_menu_btn')));
        await tester.pumpAndSettle();
        expect(find.text('常に最前面に表示'), findsOneWidget);
        expect(find.text('ブックマーク'), findsOneWidget);
      },
    );

    testWidgets(
      'PlayerUnifiedDrawer 340dp tabs render >=48dp tall with zero overflow in EN and JA',
      (tester) async {
        tester.view.physicalSize = const Size(340, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final locale in const [Locale('en'), Locale('ja')]) {
          await tester.pumpWidget(
            _wrapApp(
              Scaffold(
                body: SizedBox(
                  width: 340,
                  child: PlayerUnifiedDrawer(
                    settings: const PlayerEngineSettings(),
                    speed: 1.0,
                    onSettingsChanged: (_) {},
                    onSelectSpeed: (_) {},
                    onSetPointA: () {},
                    onSetPointB: () {},
                    onClearAb: () {},
                    onSeriesSkipChanged: (_) {},
                    onVideoZoomChanged: (_) {},
                    onVideoFitChanged: (_) {},
                    onShaderPresetChanged: (_) {},
                    onShaderOnlySub4kChanged: (_) {},
                    onSelectAudioTrack: (_) {},
                    onAudioDelayChanged: (_) {},
                    onAudioEnhanceChanged: (_) {},
                    onSelectSubtitleTrack: (_) {},
                    onSubDelayChanged: (_) {},
                    onSubtitleStyleChanged: (_) {},
                  ),
                ),
              ),
              locale: locale,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          for (final tab in PlayerDrawerTab.values) {
            final size = tester.getSize(find.byKey(Key('drawer_tab_${tab.name}')));
            expect(size.height, greaterThanOrEqualTo(48.0));
          }
        }
      },
    );
  });

  group('U3 — Library Sliver Viewport, PosterCard & Home Shimmer', () {
    testWidgets(
      'LibraryPage auto-collapses empty CustomLibrarySwitcherBar, scrolls header slivers, and localizes ASC/DESC',
      (tester) async {
        tester.view.physicalSize = const Size(390, 640);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fake = _PolishFakeCore()
          ..items = [for (var i = 1; i <= 24; i++) _media(i, 'Cinema Title $i')];
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(body: LibraryPage(onOpenSources: () {})),
            container: container,
            locale: const Locale('zh'),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('library_custom_switcher_bar')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('library_sliver_scroll_view')),
          findsOneWidget,
        );
        expect(find.text('降序'), findsOneWidget);

        // Scrolling down scrolls the header slivers out of the way.
        final beforeY =
            tester.getTopLeft(find.byKey(const Key('library_kind_segmented'))).dy;
        await tester.drag(
          find.byKey(const Key('library_sliver_scroll_view')),
          const Offset(0, -260),
        );
        await tester.pumpAndSettle();
        final scrollCtrl = tester
            .widget<CustomScrollView>(
              find.byKey(const Key('library_sliver_scroll_view')),
            )
            .controller!;
        expect(scrollCtrl.offset, greaterThan(0));
        expect(beforeY, greaterThan(0));
      },
    );

    testWidgets(
      'LibraryPage A-Z scrubber jump accounts for preceding headerSlivers extent',
      (tester) async {
        tester.view.physicalSize = const Size(420, 700);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fake = _PolishFakeCore()
          ..settings[librarySortBySettingKey] = 'title_asc'
          ..settings[libraryViewModeSettingKey] = 'list'
          ..items = [
            for (var i = 1; i <= 10; i++)
              _media(i, 'Alpha ${i.toString().padLeft(2, '0')}'),
            for (var i = 1; i <= 10; i++)
              _media(100 + i, 'Middle ${i.toString().padLeft(2, '0')}'),
            for (var i = 1; i <= 10; i++)
              _media(200 + i, 'Zulu ${i.toString().padLeft(2, '0')}'),
          ];
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(body: LibraryPage(onOpenSources: () {})),
            container: container,
          ),
        );
        await tester.pumpAndSettle();

        // Measure vertical distance from top of viewport to first item ('Alpha 01') — i.e., headerSlivers height.
        final headerExtentBefore =
            tester.getTopLeft(find.text('Alpha 01')).dy;
        expect(headerExtentBefore, greaterThan(100));

        await tester.tap(find.byKey(const Key('library_az_M')));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pumpAndSettle();

        final scrollCtrl = tester
            .widget<CustomScrollView>(
              find.byKey(const Key('library_sliver_scroll_view')),
            )
            .controller!;
        // Must include preceding headerSlivers extent (10 rows * 116 + headerExtent).
        expect(
          scrollCtrl.offset,
          greaterThan(10 * 116.0 + headerExtentBefore - 40),
        );
        expect(find.text('Middle 01'), findsOneWidget);
        expect(tester.getTopLeft(find.text('Middle 01')).dy, lessThan(80));
      },
    );

    testWidgets(
      'PosterCard keeps dark scrim contrast in Light mode and supports selectionMode toggle',
      (tester) async {
        var tapped = 0;
        var toggled = 0;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: SizedBox(
                width: 160,
                height: 290,
                child: PosterCard(
                  item: _media(7, 'Dune'),
                  selectionMode: true,
                  isSelected: true,
                  onTap: () => tapped++,
                  onSelectionToggle: () => toggled++,
                ),
              ),
            ),
            theme: firaLightTheme(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('poster_select_badge_7')), findsOneWidget);
        final cornerBadge = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byKey(const Key('poster_corner_badge_7')),
            matching: find.byType(DecoratedBox),
          ),
        );
        final deco = cornerBadge.decoration as BoxDecoration;
        expect(deco.color!.r, lessThan(0.1));

        await tester.tap(find.byType(PosterCard));
        await tester.pump();
        expect(toggled, 1);
        expect(tapped, 0);
      },
    );

    testWidgets(
      'HomePage renders reduced-motion HomeLoadingSkeleton while loading & MediaDetailProfileRestrictedView uses FiraPageHeader',
      (tester) async {
        final fake = _PolishFakeCore()..holdLoadingForever = true;
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(body: HomePage(onOpenSources: () {})),
            container: container,
            disableAnimations: true,
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('home_loading_skeleton')), findsOneWidget);

        await tester.pumpWidget(
          _wrapApp(
            MediaDetailProfileRestrictedView(onBack: () {}),
            locale: const Locale('ja'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AppBar), findsNothing);
        expect(find.byType(FiraPageHeader), findsOneWidget);
        expect(
          find.byKey(const Key('media_detail_profile_restricted')),
          findsOneWidget,
        );
        expect(find.text('視聴制限中'), findsOneWidget);
      },
    );
  });

  group('U4 — Settings Ergonomics & Command Palette v2', () {
    testWidgets(
      'SettingsPage fixes jump-after-search, scroll-spy, OLED Light guard, and JA/zh_Hant keywords',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        expect(
          matchesSettingsFilter(
            section: SettingsFilterSection.familyProfiles,
            query: 'プロフィール',
          ),
          isTrue,
        );
        expect(
          matchesSettingsFilter(
            section: SettingsFilterSection.keyboardShortcuts,
            query: '快捷鍵',
          ),
          isTrue,
        );
        expect(
          matchesSettingsFilter(
            section: SettingsFilterSection.backupRestore,
            query: 'バックアップ',
          ),
          isTrue,
        );

        final fake = _PolishFakeCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            const Scaffold(body: SettingsPage()),
            container: container,
            platform: TargetPlatform.windows,
            disableAnimations: true,
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Light mode -> OLED switch disabled with helper hint.
        container.read(themeModeProvider.notifier).set(ThemeMode.light);
        await tester.pumpAndSettle();
        final oledSwitch = tester.widget<SwitchListTile>(
          find.byKey(const Key('settings_oled_switch')),
        );
        expect(oledSwitch.onChanged, isNull);
        expect(find.byKey(const Key('settings_oled_light_hint')), findsOneWidget);

        // Filter to hide About section, then click About in left rail -> clears search AND scrolls!
        await tester.enterText(
          find.byKey(const Key('settings_quick_search_field')),
          'OLED',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings_nav_about')));
        await tester.pumpAndSettle();

        final scrollCtrl = tester
            .widget<SingleChildScrollView>(
              find.byKey(const Key('settings_detail_scroll_view')),
            )
            .controller!;
        expect(scrollCtrl.offset, greaterThan(0));
      },
    );

    testWidgets(
      'CommandPaletteDialog uses FiraAdaptiveDialog, hides NSFW in Kids Mode, and exposes quick actions',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const kidsProfile = FiraUserProfile(
          id: 2,
          uid: 'prof_kids',
          name: 'Mia',
          avatarColor: '#2EC4B6',
          isKids: true,
          maxRating: 'PG',
          hasPin: false,
        );
        final fake = _PolishFakeCore()
          ..activeProfile = kidsProfile
          ..nsfwConfig = const FiraNsfwPluginConfig(
            enabled: true,
            disclaimerAcceptedVersion: kOfficialNsfwDisclaimerVersion,
          );
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);
        await container.read(officialNsfwPluginConfigProvider.notifier).refresh();

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(body: CommandPaletteDialog(onNavigateTab: (_) {})),
            container: container,
            platform: TargetPlatform.windows,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(FiraAdaptiveDialog), findsOneWidget);
        expect(find.text('NSFW'), findsNothing);
        expect(find.text('Open Stream / URL'), findsOneWidget);
        expect(find.text('Ctrl+U'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('cmd_palette_input')),
          'TV',
        );
        await tester.pumpAndSettle();
        expect(find.text('Toggle 10-Foot TV Mode'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('cmd_palette_input')),
          'Profile',
        );
        await tester.pumpAndSettle();
        expect(find.text('Switch Family Profile'), findsOneWidget);
      },
    );

    testWidgets(
      'CommandPaletteDialog Scan All runs cleanly after dialog pop without disposed-WidgetRef error',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final fake = _PolishFakeCore()
          ..sources = const [
            FiraSource(
              id: 7,
              kind: 'local',
              name: 'Movies SSD',
              addresses: ['/movies'],
              rootPath: '',
              enabled: true,
              scanMode: 'all',
            ),
          ];
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => FilledButton(
                  key: const Key('open_palette_btn'),
                  onPressed: () =>
                      showCommandPalette(ctx, onNavigateTab: (_) {}),
                  child: const Text('Open'),
                ),
              ),
            ),
            container: container,
            platform: TargetPlatform.windows,
          ),
        );
        await tester.pumpAndSettle();

        final tickBefore = container.read(libraryRefreshTickProvider);
        await tester.tap(find.byKey(const Key('open_palette_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('cmd_palette_input')),
          'Scan All',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Scan All Media Sources'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(fake.scannedSourceIds, [7]);
        expect(
          container.read(libraryRefreshTickProvider),
          greaterThan(tickBefore),
        );
        expect(find.textContaining('Cannot use'), findsNothing);
      },
    );
  });

  group('U5 — 5-Locale ARB Parity & Full Design Token Sync', () {
    test('all 5 ARB files stay in exact key & placeholder parity with zero Simplified chars in zh_Hant/zh_TW', () {
      Map<String, dynamic> loadArb(String name) => jsonDecode(
        File('lib/l10n/$name').readAsStringSync(),
      ) as Map<String, dynamic>;

      final en = loadArb('app_en.arb');
      final enKeys = en.keys.where((k) => !k.startsWith('@')).toSet();
      final phRe = RegExp(r'\{(\w+)\}');
      const simplifiedOnly =
          '这为发关开动网设书剧频记视语简线扫滤键导录载连选隐显编错败备缓缩风车门问间义体务区单号图场头实对层属岁币广应张态总执扩据数无时来构标检气汉测济灵爱电画种节范获观规计认讨议讲许论访证评识译试说请读调谈质贴赞轨转轮软输逻遗钟长闪闭闲阅阴阶际陆陈险随难页顶顺须预领题飞饰验鱼鸟麦齐点热满极欢断杂报损';

      for (final file in const [
        'app_zh.arb',
        'app_zh_Hant.arb',
        'app_zh_TW.arb',
        'app_ja.arb',
      ]) {
        final data = loadArb(file);
        final keys = data.keys.where((k) => !k.startsWith('@')).toSet();
        expect(keys, enKeys, reason: '$file key mismatch');
        for (final k in enKeys) {
          final ePh = phRe.allMatches('${en[k]}').map((m) => m.group(1)).toSet();
          final vPh = phRe.allMatches('${data[k]}').map((m) => m.group(1)).toSet();
          expect(vPh, ePh, reason: '$file placeholder mismatch for $k');
          if (file == 'app_zh_Hant.arb' || file == 'app_zh_TW.arb') {
            final value = '${data[k]}';
            for (var i = 0; i < value.length; i++) {
              expect(
                simplifiedOnly.contains(value[i]),
                isFalse,
                reason: '$file key "$k" contains Simplified char "${value[i]}" in "$value"',
              );
            }
          }
        }
      }
    });

    test('design/tokens.json light/dark/oled glass and overlay colors match FiraPalette', () {
      final map = jsonDecode(
        File('../design/tokens.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      String hexOf(Color c) =>
          '#${c.toARGB32().toRadixString(16).toUpperCase().padLeft(8, '0')}';

      final color = map['color'] as Map<String, dynamic>;
      final light = color['light'] as Map<String, dynamic>;
      final dark = color['dark'] as Map<String, dynamic>;
      final oled = color['oledBlack'] as Map<String, dynamic>;

      expect(light['hairlineBorder'], hexOf(FiraPalette.lightHairlineBorder));
      expect(light['glassSpecularTop'], hexOf(FiraPalette.lightGlassSpecularTop));
      expect(
        light['glassSpecularBottom'],
        hexOf(FiraPalette.lightGlassSpecularBottom),
      );
      expect(light['glassSheen'], hexOf(FiraPalette.lightGlassSheen));
      expect(light['glassShadow'], hexOf(FiraPalette.lightGlassShadow));
      expect(light['snackBackground'], hexOf(FiraPalette.lightSnackBackground));
      expect(dark['snackBackground'], hexOf(FiraPalette.darkSnackBackground));
      expect(oled['snackBackground'], hexOf(FiraPalette.oledSnackBackground));
      expect(oled['hairlineBorder'], hexOf(FiraPalette.oledHairlineBorder));
      expect(FiraSizes.floatingNavCollapsedHeight, greaterThanOrEqualTo(48));
    });
  });
}
