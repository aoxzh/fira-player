import 'dart:io';
import 'dart:ui' as ui;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/cast/cast_device_sheet.dart';
import 'package:fira_player/src/features/home/home_shelves_sheet.dart';
import 'package:fira_player/src/features/library/collection_picker_sheet.dart';
import 'package:fira_player/src/features/library/edit_metadata_dialog.dart';
import 'package:fira_player/src/features/library/enrich_review_sheet.dart';
import 'package:fira_player/src/features/library/fix_match_dialog.dart';
import 'package:fira_player/src/features/library/media_context_menu.dart';
import 'package:fira_player/src/features/library/media_info_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/shell/floating_nav_bar.dart';
import 'package:fira_player/src/shell/glass_sidebar.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

bool _screenshotFontsLoaded = false;

Future<void> _ensureScreenshotFontsLoaded() async {
  if (_screenshotFontsLoaded) return;
  final outDir = Platform.environment['FIRA_SCREENSHOT_DIR'];
  if (outDir == null || outDir.isEmpty) return;
  _screenshotFontsLoaded = true;

  Future<void> loadFont(String family, List<String> paths) async {
    final loader = FontLoader(family);
    var added = false;
    for (final path in paths) {
      final f = File(path);
      if (f.existsSync()) {
        final bytes = await f.readAsBytes();
        loader.addFont(Future.value(ByteData.view(bytes.buffer)));
        added = true;
      }
    }
    if (added) await loader.load();
  }

  final uiFonts = [
    r'C:\Windows\Fonts\segoeui.ttf',
    r'C:\Windows\Fonts\segoeuib.ttf',
  ];
  await loadFont('Segoe UI Variable Text', uiFonts);
  await loadFont('Segoe UI', uiFonts);
  await loadFont('Roboto', uiFonts);
  await loadFont('monospace', [r'C:\Windows\Fonts\consola.ttf']);

  final iconPaths = <String>[];
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null && flutterRoot.isNotEmpty) {
    iconPaths.add(
      '$flutterRoot${Platform.pathSeparator}bin${Platform.pathSeparator}cache${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts${Platform.pathSeparator}MaterialIcons-Regular.otf',
    );
  }
  final cacheMarker = '${Platform.pathSeparator}bin${Platform.pathSeparator}cache${Platform.pathSeparator}';
  final exe = Platform.resolvedExecutable;
  final cacheIdx = exe.toLowerCase().indexOf(cacheMarker.toLowerCase());
  if (cacheIdx > 0) {
    final sdkRoot = exe.substring(0, cacheIdx);
    iconPaths.add(
      '$sdkRoot${Platform.pathSeparator}bin${Platform.pathSeparator}cache${Platform.pathSeparator}artifacts${Platform.pathSeparator}material_fonts${Platform.pathSeparator}MaterialIcons-Regular.otf',
    );
  }
  await loadFont('MaterialIcons', iconPaths);
}

Future<void> _maybeSaveScreenshot(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String baseName,
) async {
  final outDir = Platform.environment['FIRA_SCREENSHOT_DIR'];
  if (outDir == null || outDir.isEmpty) return;
  final prefix = Platform.environment['FIRA_SCREENSHOT_PREFIX'] ?? '';
  final filename = '$prefix$baseName';
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) return;
    final dir = Directory(outDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}$filename');
    await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
  });
}

class _OverhaulFakeCore extends FiraCoreService {
  final List<FiraCollectionSummary> collections = [
    const FiraCollectionSummary(
      id: 1,
      uid: 'col:1',
      name: '4K Demo Discs',
      description: 'Reference UHD rips',
      isSmart: false,
      itemCount: 14,
      updatedAt: 1700000000,
    ),
    const FiraCollectionSummary(
      id: 2,
      uid: 'col:2',
      name: 'Weekend Watchlist',
      description: 'Queue with friends',
      isSmart: false,
      itemCount: 7,
      updatedAt: 1700000100,
    ),
    const FiraCollectionSummary(
      id: 3,
      uid: 'col:3',
      name: 'Top Rated HDR',
      description: 'Smart collection',
      isSmart: true,
      itemCount: 28,
      updatedAt: 1700000200,
    ),
  ];

  final Set<int> memberCollectionIds = {1};

  final List<FiraCastDevice> castDevices = const [
    FiraCastDevice(
      id: 'cc-living-room',
      name: 'Living Room OLED TV',
      kind: 'chromecast',
      host: '192.168.1.42',
      port: 8009,
      model: 'LG OLED C4',
    ),
    FiraCastDevice(
      id: 'dlna-bedroom',
      name: 'Bedroom Apple TV',
      kind: 'dlna',
      host: '192.168.1.55',
      port: 49152,
      model: 'DLNA Renderer',
    ),
  ];

  final List<FiraEnrichCandidate> pendingCandidates = const [
    FiraEnrichCandidate(
      id: 901,
      mediaItemId: 42,
      mediaTitle: 'Dune.Part.Two.2024.2160p.REMUX.mkv',
      provider: 'tmdb',
      providerId: '693134',
      mediaKind: 'movie',
      title: 'Dune: Part Two',
      originalTitle: 'Dune: Part Two',
      year: 2024,
      overview:
          'Follow the mythic journey of Paul Atreides as he unites with Chani and the Fremen.',
      rating: 8.4,
      confidence: 0.94,
      status: 'pending',
    ),
  ];

  @override
  Future<List<FiraCollectionSummary>> listCollections() async => collections;

  @override
  Future<void> addToCollection({
    required int collectionId,
    required int itemId,
  }) async {
    memberCollectionIds.add(collectionId);
  }

  @override
  Future<void> removeFromCollection({
    required int collectionId,
    required int itemId,
  }) async {
    memberCollectionIds.remove(collectionId);
  }

  @override
  Future<List<FiraCastDevice>> castDiscover({int timeoutMs = 3000}) async =>
      castDevices;

  @override
  Future<FiraCastPlaybackState?> castStatus() async => null;

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 100,
  }) async => pendingCandidates;

  @override
  Future<String?> getSetting(String key) async => null;

  @override
  Future<void> setSetting(String key, String value) async {}
}

const _sampleItem = FiraMediaItem(
  id: 42,
  uid: 'movie:dune2',
  kind: 'movie',
  title: 'Dune: Part Two',
  originalTitle: 'Dune: Part Two',
  year: 2024,
  rating: 8.6,
  overview:
      'Paul Atreides unites with Chani and the Fremen while on a warpath of revenge against the conspirators who destroyed his family.',
  durationMs: 9960000,
  resolutionBadge: '4K',
  hdrBadge: 'DV',
  videoCodec: 'hevc',
  positionMs: 1840000,
  isWatched: false,
  isFavorite: true,
  childCount: 0,
);

const _sampleDetail = FiraMediaDetail(
  summary: _sampleItem,
  container: 'mkv',
  fileSize: 64800000000,
  streams: [
    FiraMediaStream(
      index: 0,
      kind: 'video',
      codec: 'hevc',
      width: 3840,
      height: 2160,
      title: '4K Dolby Vision Profile 7',
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 1,
      kind: 'audio',
      codec: 'truehd',
      language: 'eng',
      channels: 8,
      title: 'English TrueHD Atmos 7.1',
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 2,
      kind: 'subtitle',
      codec: 'ass',
      language: 'zho',
      title: 'Simplified Chinese (Bilingual)',
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
  ],
);

const _sampleVersions = <FiraMediaVersion>[
  FiraMediaVersion(
    itemId: 42,
    fileId: 1001,
    sourceId: 1,
    sourceName: 'Synology NAS · Movies',
    sourceKind: 'smb',
    isLocal: false,
    isLanDirect: true,
    path: '/Movies/Dune Part Two (2024)/Dune.Part.Two.2024.2160p.UHD.REMUX.mkv',
    versionLabel: '4K Remux · Dolby Vision',
    qualityScore: 98,
    sizeBytes: 64800000000,
    container: 'mkv',
    videoCodec: 'hevc',
    resolution: '4K',
    width: 3840,
    height: 2160,
    hdrType: 'DV',
    bitrateBps: 52400000,
    durationMs: 9960000,
  ),
];

const _primaryDestinations = <FiraNavDestination>[
  FiraNavDestination(
    index: FiraNavDestination.homeIndex,
    icon: Icons.explore_outlined,
    selectedIcon: Icons.explore_rounded,
    label: 'Home',
    itemKey: Key('nav_dest_home'),
  ),
  FiraNavDestination(
    index: FiraNavDestination.libraryIndex,
    icon: Icons.video_library_outlined,
    selectedIcon: Icons.video_library_rounded,
    label: 'Library',
    itemKey: Key('nav_dest_library'),
  ),
  FiraNavDestination(
    index: FiraNavDestination.onlineAnimeIndex,
    icon: Icons.live_tv_outlined,
    selectedIcon: Icons.live_tv_rounded,
    label: 'Online Anime',
    itemKey: Key('nav_dest_online_anime'),
  ),
  FiraNavDestination(
    index: FiraNavDestination.iptvIndex,
    icon: Icons.tv_outlined,
    selectedIcon: Icons.tv_rounded,
    label: 'IPTV',
    itemKey: Key('nav_dest_iptv'),
  ),
  FiraNavDestination(
    index: FiraNavDestination.nsfwIndex,
    icon: Icons.lock_outline_rounded,
    selectedIcon: Icons.lock_open_rounded,
    label: 'NSFW',
    itemKey: Key('nav_dest_nsfw'),
  ),
  FiraNavDestination(
    index: FiraNavDestination.searchIndex,
    icon: Icons.search_rounded,
    selectedIcon: Icons.search_rounded,
    label: 'Search',
    itemKey: Key('nav_dest_search'),
  ),
];

Widget _wrapShellTest(
  Widget child, {
  required GlobalKey boundaryKey,
  ThemeData? theme,
  _OverhaulFakeCore? core,
  TargetPlatform platform = TargetPlatform.windows,
}) {
  final fakeCore = core ?? _OverhaulFakeCore();
  return ProviderScope(
    overrides: [
      firaCoreProvider.overrideWithValue(fakeCore),
      collectionsProvider.overrideWith((_) async => fakeCore.collections),
      itemCollectionIdsProvider.overrideWith(
        (_, id) async => fakeCore.memberCollectionIds.toList(),
      ),
      enrichCandidatesProvider.overrideWith(
        (_) async => fakeCore.pendingCandidates,
      ),
    ],
    child: RepaintBoundary(
      key: boundaryKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: (theme ?? firaDarkTheme()).copyWith(platform: platform),
        home: child,
      ),
    ),
  );
}

Widget _demoBackdropContent(BuildContext context, String heading) {
  final colors = context.firaColors;
  final width = MediaQuery.sizeOf(context).width;
  final columns = width < 560 ? 1 : (width < 840 ? 2 : 3);
  return Padding(
    padding: EdgeInsets.all(width < 560 ? FiraSpacing.lg : FiraSpacing.xl),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FiraPageHeader(
          title: heading,
          subtitle: 'Obsidian Cinema · Liquid Glass Preview',
        ),
        const SizedBox(height: FiraSpacing.lg),
        Expanded(
          child: GridView.count(
            crossAxisCount: columns,
            mainAxisSpacing: FiraSpacing.md,
            crossAxisSpacing: FiraSpacing.md,
            childAspectRatio: width < 560 ? 2.4 : 1.5,
            children: [
              for (final title in const [
                'Dune: Part Two',
                'Blade Runner 2049',
                'Interstellar',
                'Frieren: Beyond Journey\'s End',
                'Arrival',
                'Spirited Away',
              ])
                FiraSurfaceCard(
                  padding: const EdgeInsets.all(FiraSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        '4K · Dolby Vision · Atmos',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

void main() {
  setUpAll(() async {
    await _ensureScreenshotFontsLoaded();
  });

  group('Sidebar, Medium Rail & Floating Nav Visual Regression', () {
    testWidgets(
      'FiraGlassSidebar expanded & compact across Dark, OLED, Light, and short 600px height',
      (tester) async {
        addTearDown(tester.view.reset);

        Future<void> pumpSidebar({
          required Size size,
          required ThemeData theme,
          required bool compact,
          required int selectedIndex,
          String? screenshotName,
        }) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          final boundary = GlobalKey();
          await tester.pumpWidget(
            _wrapShellTest(
              Scaffold(
                body: Row(
                  children: [
                    FiraGlassSidebar(
                      appTitle: 'Fira Player',
                      primaryDestinations: _primaryDestinations,
                      selectedIndex: selectedIndex,
                      compact: compact,
                      onToggleCompact: () {},
                      onSelectDestination: (_) {},
                      onOpenUrl: () {},
                      onOpenDownloads: () {},
                      onOpenPlugins: () {},
                      downloadsLabel: 'Downloads',
                      pluginsLabel: 'Plugins',
                      sourcesLabel: 'Sources',
                      settingsLabel: 'Settings',
                    ),
                    Expanded(
                      child: Builder(
                        builder: (ctx) => _demoBackdropContent(
                          ctx,
                          compact ? 'Library (Compact Rail)' : 'Library',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              boundaryKey: boundary,
              theme: theme,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (screenshotName != null) {
            await _maybeSaveScreenshot(tester, boundary, screenshotName);
          }
        }

        await pumpSidebar(
          size: const Size(1280, 820),
          theme: firaDarkTheme(),
          compact: false,
          selectedIndex: FiraNavDestination.libraryIndex,
          screenshotName: 'sidebar_expanded_dark.png',
        );
        // Verify dual-group structure with full-width labeled manage rows
        expect(find.byKey(const Key('sidebar_primary_group')), findsOneWidget);
        expect(find.byKey(const Key('sidebar_manage_group')), findsOneWidget);
        expect(find.byKey(const Key('nav_dest_sources')), findsOneWidget);
        expect(find.byKey(const Key('nav_dest_downloads')), findsOneWidget);
        expect(find.byKey(const Key('nav_dest_plugins')), findsOneWidget);
        expect(find.byKey(const Key('nav_dest_open_url')), findsOneWidget);
        expect(find.byKey(const Key('nav_dest_settings')), findsOneWidget);
        expect(find.text('Sources'), findsOneWidget);
        expect(find.text('Downloads'), findsOneWidget);
        expect(find.text('Plugins'), findsOneWidget);
        expect(find.text('Open URL'), findsOneWidget);
        expect(find.text('Settings'), findsOneWidget);

        await pumpSidebar(
          size: const Size(1280, 820),
          theme: firaLightTheme(),
          compact: false,
          selectedIndex: FiraNavDestination.sourcesIndex,
          screenshotName: 'sidebar_expanded_light.png',
        );
        await pumpSidebar(
          size: const Size(1280, 820),
          theme: firaDarkTheme(),
          compact: true,
          selectedIndex: FiraNavDestination.homeIndex,
          screenshotName: 'sidebar_compact_dark.png',
        );
        // Short 600px height window with all 6 primary destinations + 5 manage items: zero overflow!
        await pumpSidebar(
          size: const Size(1024, 600),
          theme: firaDarkTheme(oled: true),
          compact: false,
          selectedIndex: FiraNavDestination.settingsIndex,
        );
        await pumpSidebar(
          size: const Size(1024, 600),
          theme: firaLightTheme(),
          compact: true,
          selectedIndex: FiraNavDestination.sourcesIndex,
        );
      },
    );

    testWidgets(
      'FiraMediumGlassRail renders cleanly at 720x900 and short 680x560 foldable',
      (tester) async {
        addTearDown(tester.view.reset);

        tester.view.physicalSize = const Size(720, 900);
        tester.view.devicePixelRatio = 1.0;
        final boundary = GlobalKey();
        await tester.pumpWidget(
          _wrapShellTest(
            Scaffold(
              body: Row(
                children: [
                  FiraMediumGlassRail(
                    primaryDestinations: _primaryDestinations,
                    selectedIndex: FiraNavDestination.homeIndex,
                    onSelectDestination: (_) {},
                    onOpenUrl: () {},
                    onOpenDownloads: () {},
                    onOpenPlugins: () {},
                    downloadsLabel: 'Downloads',
                    pluginsLabel: 'Plugins',
                    sourcesLabel: 'Sources',
                    settingsLabel: 'Settings',
                  ),
                  Expanded(
                    child: Builder(
                      builder: (ctx) => _demoBackdropContent(ctx, 'Home'),
                    ),
                  ),
                ],
              ),
            ),
            boundaryKey: boundary,
            theme: firaDarkTheme(),
            platform: TargetPlatform.android,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _maybeSaveScreenshot(tester, boundary, 'medium_rail_720x900.png');

        // Open tools popup menu on medium rail
        await tester.tap(find.byKey(const Key('medium_rail_tools_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(PopupMenuItem<String>), findsNWidgets(3));
        await tester.tapAt(const Offset(500, 100));
        await tester.pumpAndSettle();

        // Short foldable viewport: zero overflow
        tester.view.physicalSize = const Size(680, 560);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'FiraFloatingNavBar & FiraMobileSubDestBar render cleanly across Dark, OLED, and Light at 360px',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final theme in [
          firaDarkTheme(),
          firaDarkTheme(oled: true),
          firaLightTheme(),
        ]) {
          final boundary = GlobalKey();
          await tester.pumpWidget(
            _wrapShellTest(
              Scaffold(
                extendBody: true,
                body: SafeArea(
                  child: Column(
                    children: [
                      FiraMobileSubDestBar(
                        activeIndex: FiraNavDestination.sourcesIndex,
                        title: 'Sources',
                        sourcesLabel: 'Sources',
                        onBack: () {},
                        onOpenSources: () {},
                      ),
                      const Expanded(child: SizedBox.shrink()),
                    ],
                  ),
                ),
                bottomNavigationBar: FiraFloatingNavBar(
                  destinations: const [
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
                      icon: Icons.settings_outlined,
                      selectedIcon: Icons.settings_rounded,
                      label: 'Settings',
                    ),
                  ],
                  selectedIndex: 0,
                  isBarDestinationActive: true,
                  onDestinationSelected: (_) {},
                  onOpenSearch: () {},
                  searchLabel: 'Search',
                  isSearchActive: false,
                ),
              ),
              boundaryKey: boundary,
              theme: theme,
              platform: TargetPlatform.android,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('Secondary Menus, Context Menus, Sheets & Dialogs', () {
    testWidgets('MediaContextMenu popup and quick actions sheet render cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final boundary = GlobalKey();
      await tester.pumpWidget(
        _wrapShellTest(
          Scaffold(
            body: Builder(
              builder: (ctx) => Stack(
                children: [
                  _demoBackdropContent(ctx, 'Library'),
                  Center(
                    child: FilledButton(
                      key: const Key('open_ctx_menu_btn'),
                      onPressed: () => showMediaContextMenuAt(
                        ctx,
                        globalPosition: const Offset(360, 180),
                        item: _sampleItem,
                      ),
                      child: const Text('Open Context Menu'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          boundaryKey: boundary,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open_ctx_menu_btn')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('media_ctx_playOrResume')), findsOneWidget);
      expect(find.byKey(const Key('media_ctx_mediaInfo')), findsOneWidget);
      // Grouped context menu renders section dividers between Playback / Organize / Metadata / Destructive
      expect(find.byType(PopupMenuDivider), findsNWidgets(3));
      await _maybeSaveScreenshot(tester, boundary, 'media_context_menu.png');

      // Dismiss popup and also verify mobile quick actions sheet uses FiraGroupedList + FiraListRow
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(360, 780);
      await tester.pumpWidget(
        _wrapShellTest(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  key: const Key('open_quick_sheet_btn'),
                  onPressed: () =>
                      showMediaQuickActionsSheet(ctx, item: _sampleItem),
                  child: const Text('Quick Sheet'),
                ),
              ),
            ),
          ),
          boundaryKey: GlobalKey(),
          platform: TargetPlatform.android,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open_quick_sheet_btn')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('fira_adaptive_bottom_sheet')), findsOneWidget);
      expect(find.byType(FiraGroupedList), findsWidgets);
      expect(find.byType(FiraListRow), findsWidgets);
      expect(find.byKey(const Key('media_sheet_playOrResume')), findsOneWidget);
    });

    testWidgets('HomeShelvesSheet renders on desktop and 360px mobile with zero overflow', (
      tester,
    ) async {
      addTearDown(tester.view.reset);

      for (final (size, shot) in const [
        (Size(1080, 760), 'home_shelves_sheet.png'),
        (Size(360, 780), null),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        final boundary = GlobalKey();
        await tester.pumpWidget(
          _wrapShellTest(
            Scaffold(
              body: Builder(
                builder: (ctx) => Stack(
                  children: [
                    _demoBackdropContent(ctx, 'Home'),
                    Center(
                      child: FilledButton(
                        key: const Key('open_shelves_btn'),
                        onPressed: () => showHomeShelvesSheet(ctx),
                        child: const Text('Customize Home'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            boundaryKey: boundary,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('open_shelves_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('home_shelves_reorder_list')), findsOneWidget);
        expect(
          find.byKey(
            size.width >= 840
                ? const Key('fira_adaptive_side_sheet')
                : const Key('fira_adaptive_bottom_sheet'),
          ),
          findsOneWidget,
        );
        if (shot != null) {
          await _maybeSaveScreenshot(tester, boundary, shot);
        }
      }
    });

    testWidgets('MediaInfoSheet renders on desktop and 360px mobile with zero overflow', (
      tester,
    ) async {
      addTearDown(tester.view.reset);

      for (final (size, shot) in const [
        (Size(1080, 760), 'media_info_sheet.png'),
        (Size(360, 780), null),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        final boundary = GlobalKey();
        await tester.pumpWidget(
          _wrapShellTest(
            Scaffold(
              body: Builder(
                builder: (ctx) => Stack(
                  children: [
                    _demoBackdropContent(ctx, 'Dune: Part Two'),
                    Center(
                      child: FilledButton(
                        key: const Key('open_media_info_btn'),
                        onPressed: () => showMediaInfoSheet(
                          ctx,
                          detail: _sampleDetail,
                          primaryPlayItem: _sampleItem,
                          versions: _sampleVersions,
                        ),
                        child: const Text('Media Info'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            boundaryKey: boundary,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('open_media_info_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('media_info_versions_section')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            size.width >= 840
                ? const Key('fira_adaptive_side_sheet')
                : const Key('fira_adaptive_bottom_sheet'),
          ),
          findsOneWidget,
        );
        if (shot != null) {
          await _maybeSaveScreenshot(tester, boundary, shot);
        }
      }
    });

    testWidgets(
      'CollectionPickerSheet, EnrichReviewSheet, CastDeviceSheet, EditMetadataDialog & FixMatchDialog render cleanly on desktop and 360px mobile',
      (tester) async {
        addTearDown(tester.view.reset);

        for (final size in const [Size(1080, 760), Size(360, 780)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          final boundary = GlobalKey();
          await tester.pumpWidget(
            _wrapShellTest(
              Scaffold(
                body: Builder(
                  builder: (ctx) => Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton(
                        key: const Key('btn_collection'),
                        onPressed: () =>
                            showCollectionPickerSheet(ctx, itemId: 42),
                        child: const Text('Collections'),
                      ),
                      FilledButton(
                        key: const Key('btn_enrich'),
                        onPressed: () => showEnrichReviewSheet(ctx),
                        child: const Text('Enrich'),
                      ),
                      FilledButton(
                        key: const Key('btn_cast'),
                        onPressed: () => showCastDeviceSheet(ctx, itemId: 42),
                        child: const Text('Cast'),
                      ),
                      FilledButton(
                        key: const Key('btn_edit'),
                        onPressed: () =>
                            showEditMetadataDialog(ctx, item: _sampleItem),
                        child: const Text('Edit'),
                      ),
                      FilledButton(
                        key: const Key('btn_fix'),
                        onPressed: () => showFixMatchDialog(
                          ctx,
                          item: _sampleItem,
                          initialCandidates: _OverhaulFakeCore().pendingCandidates,
                        ),
                        child: const Text('Fix'),
                      ),
                    ],
                  ),
                ),
              ),
              boundaryKey: boundary,
            ),
          );
          await tester.pumpAndSettle();

          for (final btnKey in const [
            Key('btn_collection'),
            Key('btn_enrich'),
            Key('btn_cast'),
            Key('btn_edit'),
            Key('btn_fix'),
          ]) {
            await tester.tap(find.byKey(btnKey));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            // Dismiss modal via Navigator.pop
            Navigator.of(
              tester.element(find.byKey(btnKey)),
              rootNavigator: true,
            ).pop();
            await tester.pumpAndSettle();
          }
        }
      },
    );

    test('Overhauled files obey UI_DESIGN_SPEC static hygiene (zero hardcoded Color, zero isZh, < 1000 lines)', () {
      const files = [
        'lib/src/shell/glass_sidebar.dart',
        'lib/src/shell/floating_nav_bar.dart',
        'lib/src/widgets/fira_adaptive_sheet.dart',
        'lib/src/features/library/media_context_menu.dart',
        'lib/src/features/home/home_shelves_sheet.dart',
        'lib/src/features/library/collection_picker_sheet.dart',
        'lib/src/features/library/media_info_sheet.dart',
        'lib/src/features/library/enrich_review_sheet.dart',
        'lib/src/features/library/edit_metadata_dialog.dart',
        'lib/src/features/library/fix_match_dialog.dart',
        'lib/src/features/library/fix_match_dialog_parts.dart',
        'lib/src/features/cast/cast_device_sheet.dart',
      ];
      final colorHex = RegExp(r'Color\s*\(\s*0x');
      final zhTernary = RegExp(r'\b(?:isZh|zh)\s*\?');
      for (final rel in files) {
        final f = File(rel);
        expect(f.existsSync(), isTrue, reason: 'Missing $rel');
        final content = f.readAsStringSync();
        expect(
          colorHex.hasMatch(content),
          isFalse,
          reason: 'Hardcoded Color(0x...) found in $rel',
        );
        expect(
          zhTernary.hasMatch(content),
          isFalse,
          reason: 'Hardcoded zh/isZh ternary found in $rel',
        );
        final lines = content.split('\n').length;
        expect(
          lines,
          lessThan(1000),
          reason: '$rel has $lines lines (must be < 1000)',
        );
      }
    });
  });
}
