import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/cast/connect_pairing_host.dart';
import 'package:fira_player/src/features/cast/connect_runtime.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/player/media_kit_lazy_init.dart';
import 'package:fira_player/src/features/sources/direct_item_detail_widgets.dart';
import 'package:fira_player/src/features/sources/direct_server_browser_widgets.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/memory_budget.dart';
import 'package:fira_player/src/shell/glass_sidebar.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/fira_motion.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _MemOptFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  int connectStartCalls = 0;
  int connectPollCalls = 0;
  int getActiveProfileCalls = 0;
  final List<int> listMediaLimits = [];
  final List<int> listMediaForProfileLimits = [];
  FiraUserProfile activeProfile = FiraUserProfile.defaultOwner;
  List<FiraConnectDevice> devices = const [];

  @override
  bool get nativeAvailable => false;

  @override
  Future<int> connectStart() async {
    connectStartCalls++;
    return 47655;
  }

  @override
  Future<FiraConnectSettings> connectSettings() async =>
      const FiraConnectSettings(
        deviceId: 'win-host',
        deviceName: 'Windows PC',
        allowControl: true,
        port: 47655,
        started: true,
      );

  @override
  Future<List<FiraConnectDevice>> connectDevices() async => devices;

  @override
  Future<List<FiraConnectEvent>> connectPollEvents() async {
    connectPollCalls++;
    return const [];
  }

  @override
  Future<List<FiraLocalCommand>> connectPollCommands() async => const [];

  @override
  Future<FiraUserProfile>? onGetActiveProfile() async {
    getActiveProfileCalls++;
    return activeProfile;
  }

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 12}) async =>
      const [];

  @override
  Future<List<FiraMediaItem>>? onListContinueWatchingForProfile({
    required int profileId,
    int limit = 30,
  }) async => const [];

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 100,
    int offset = 0,
  }) async {
    listMediaLimits.add(limit);
    return const [
      FiraMediaItem(
        id: 1,
        uid: 'movie:1',
        kind: 'movie',
        title: 'Dune',
        year: 2021,
        durationMs: 9300000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ];
  }

  @override
  Future<List<FiraMediaItem>>? onListMediaForProfile({
    required int profileId,
    String? kind,
    String? query,
    int limit = 100,
    int offset = 0,
  }) async {
    listMediaForProfileLimits.add(limit);
    return const [
      FiraMediaItem(
        id: 2,
        uid: 'movie:2',
        kind: 'movie',
        title: 'Totoro',
        year: 1988,
        durationMs: 5160000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ];
  }
}

Widget _wrapDesktopApp(Widget child, {FiraCoreService? core}) {
  return ProviderScope(
    overrides: [
      if (core != null) firaCoreProvider.overrideWithValue(core),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: child,
    ),
  );
}

void main() {
  group('Rank 1: Windows runner disables Impeller via official DartProject API', () {
    test('windows/runner/main.cpp disables Impeller and main.dart is lazy', () {
      final winMain = File('windows/runner/main.cpp').readAsStringSync();
      expect(
        winMain,
        contains('project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);'),
      );

      final dartMain = File('lib/main.dart').readAsStringSync();
      expect(dartMain, contains('FiraMemoryBudget.configureImageCache()'));
      expect(dartMain, isNot(contains('MediaKit.ensureInitialized')));
      expect(dartMain, isNot(contains('bootstrapBeforeMediaKit')));
    });
  });

  group('Rank 2: ImageCache budget, BackdropFilter trim, FiraEntrance & Direct cacheWidth', () {
    test('FiraMemoryBudget caps desktop & mobile ImageCache and trims cleanly', () {
      final cache = ImageCache();
      FiraMemoryBudget.configureImageCache(
        cache: cache,
        isDesktopOverride: true,
      );
      expect(cache.maximumSize, FiraMemoryBudget.desktopImageCacheMaxEntries);
      expect(cache.maximumSizeBytes, FiraMemoryBudget.desktopImageCacheMaxBytes);
      expect(cache.maximumSizeBytes, inInclusiveRange(40 << 20, 48 << 20));
      expect(cache.maximumSize, inInclusiveRange(150, 200));

      FiraMemoryBudget.configureImageCache(
        cache: cache,
        isDesktopOverride: false,
      );
      expect(cache.maximumSize, FiraMemoryBudget.mobileImageCacheMaxEntries);
      expect(cache.maximumSizeBytes, FiraMemoryBudget.mobileImageCacheMaxBytes);

      FiraMemoryBudget.trimImageCacheOnBackground(cache: cache);
      FiraMemoryBudget.handleMemoryPressure(cache: cache);
      expect(cache.currentSize, 0);
      expect(cache.currentSizeBytes, 0);
    });

    testWidgets(
      'FiraGlassSidebar and FiraMediumGlassRail omit redundant BackdropFilter on Windows',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        const dests = [
          FiraNavDestination(
            index: 0,
            icon: Icons.home_outlined,
            selectedIcon: Icons.home_rounded,
            label: 'Home',
          ),
        ];

        await tester.pumpWidget(
          _wrapDesktopApp(
            Scaffold(
              body: Row(
                children: [
                  FiraGlassSidebar(
                    appTitle: 'Fira',
                    primaryDestinations: dests,
                    selectedIndex: 0,
                    compact: false,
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
                  FiraMediumGlassRail(
                    primaryDestinations: dests,
                    selectedIndex: 0,
                    onSelectDestination: (_) {},
                    onOpenUrl: () {},
                    onOpenDownloads: () {},
                    onOpenPlugins: () {},
                    downloadsLabel: 'Downloads',
                    pluginsLabel: 'Plugins',
                    sourcesLabel: 'Sources',
                    settingsLabel: 'Settings',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(FiraGlassSidebar), findsOneWidget);
        expect(find.byType(FiraMediumGlassRail), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );

    testWidgets(
      'HomePage uses 250px scrollCacheExtent and avoids BackdropFilter on desktop',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
        });

        const sample = FiraMediaItem(
          id: 10,
          uid: 'movie:10',
          kind: 'movie',
          title: 'Interstellar',
          year: 2014,
          durationMs: 10140000,
          positionMs: 1200000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );

        await tester.pumpWidget(
          _wrapDesktopApp(
            Scaffold(
              body: HomePage(
                onOpenSources: () {},
                initialContinueWatching: const [sample],
                initialNextUp: const [sample],
                initialRecent: const [sample],
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        // Zero BackdropFilters on Home (top capsule, hero nav, shelf paddles).
        expect(find.byType(BackdropFilter), findsNothing);

        await tester.pumpAndSettle();
        final scrollView = tester.widget<CustomScrollView>(
          find.byType(CustomScrollView).first,
        );
        expect(
          scrollView.scrollCacheExtent,
          const ScrollCacheExtent.pixels(250),
        );
      },
    );

    testWidgets('FiraEntrance skips Opacity when fadeOpacity is false and drops it once settled', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapDesktopApp(
          const Scaffold(
            body: FiraEntrance(
              fadeOpacity: false,
              child: Text('No SaveLayer'),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.byType(Opacity), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('No SaveLayer'), findsOneWidget);

      await tester.pumpWidget(
        _wrapDesktopApp(
          const Scaffold(
            body: FiraEntrance(
              fadeOpacity: true,
              child: Text('Settled'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Opacity), findsNothing);
    });

    test('Direct network image helpers apply bounded cacheWidth and FilterQuality.low', () {
      final detailImg = directDetailNetImg(
        'https://example.invalid/poster.jpg',
        const SizedBox.shrink(),
        cacheWidth: 320,
      );
      expect(detailImg, isA<Image>());
      final dImg = detailImg as Image;
      expect(dImg.filterQuality, FilterQuality.low);
      expect(dImg.image, isA<ResizeImage>());
      expect((dImg.image as ResizeImage).width, 320);

      final browserImg = directNetImg(
        'https://example.invalid/thumb.jpg',
        const SizedBox.shrink(),
        cacheWidth: 360,
      );
      expect(browserImg, isA<Image>());
      final bImg = browserImg as Image;
      expect(bImg.filterQuality, FilterQuality.low);
      expect(bImg.image, isA<ResizeImage>());
      expect((bImg.image as ResizeImage).width, 360);
    });
  });

  group('Rank 3: Lazy idempotent MediaKit initialization', () {
    tearDown(resetMediaKitInitForTest);

    test('ensureMediaKitInitialized runs bootstrap & MediaKit init once lazily', () {
      var bootstrapCount = 0;
      final initArgs = <String?>[];
      resetMediaKitInitForTest(
        bootstrapper: () {
          bootstrapCount++;
          return 'C:/custom/libmpv-2.dll';
        },
        initializer: ({String? libmpv}) {
          initArgs.add(libmpv);
        },
      );

      expect(isMediaKitInitialized, isFalse);
      expect(resolvedLibmpvOverridePath, isNull);

      final first = ensureMediaKitInitialized();
      expect(first, 'C:/custom/libmpv-2.dll');
      expect(isMediaKitInitialized, isTrue);
      expect(resolvedLibmpvOverridePath, 'C:/custom/libmpv-2.dll');
      expect(bootstrapCount, 1);
      expect(initArgs, ['C:/custom/libmpv-2.dll']);

      // Subsequent calls must be zero-cost idempotent no-ops.
      final second = ensureMediaKitInitialized();
      expect(second, 'C:/custom/libmpv-2.dll');
      expect(bootstrapCount, 1);
      expect(initArgs.length, 1);
    });
  });

  group('Rank 5 Flutter side: ConnectRuntime deferral/backoff & Home startup load', () {
    testWidgets(
      'ConnectPairingHost defers ConnectRuntime startup when startupDelay > 0',
      (tester) async {
        final core = _MemOptFakeCore();
        await tester.pumpWidget(
          _wrapDesktopApp(
            const ConnectPairingHost(
              startupDelay: Duration(seconds: 3),
              child: Text('Shell Body'),
            ),
            core: core,
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(core.connectStartCalls, 0);

        // Advance past startupDelay: ConnectRuntime attaches and starts.
        await tester.pump(const Duration(seconds: 2));
        await tester.pump();
        expect(core.connectStartCalls, 1);
      },
    );

    testWidgets(
      'ConnectRuntimeNotifier backs off polling when idle/unpaired and pauses in background',
      (tester) async {
        final core = _MemOptFakeCore();
        late ProviderContainer container;
        await tester.pumpWidget(
          _wrapDesktopApp(
            Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context);
                ref.watch(connectRuntimeProvider);
                return const SizedBox.shrink();
              },
            ),
            core: core,
          ),
        );
        await tester.pump();
        final notifier = container.read(connectRuntimeProvider.notifier);
        expect(notifier.currentPollInterval, const Duration(milliseconds: 900));

        // 1st idle poll at 900ms -> backs off to 3s.
        await tester.pump(const Duration(milliseconds: 950));
        expect(core.connectPollCalls, 1);
        expect(notifier.currentPollInterval, const Duration(seconds: 3));

        // 2nd idle poll at +3s -> backs off to 8s.
        await tester.pump(const Duration(seconds: 3));
        expect(core.connectPollCalls, 2);
        expect(notifier.currentPollInterval, const Duration(seconds: 8));

        // Backgrounding cancels polling completely.
        notifier.setAppBackgrounded(true);
        await tester.pump(const Duration(seconds: 20));
        expect(core.connectPollCalls, 2);

        // Foregrounding resumes at active 900ms interval.
        notifier.setAppBackgrounded(false);
        expect(notifier.currentPollInterval, const Duration(milliseconds: 900));
        await tester.pump(const Duration(milliseconds: 950));
        expect(core.connectPollCalls, 3);
      },
    );

    test(
      'homeRecentMediaProvider caps limit to 36 and shares activeFamilyProfileProvider',
      () async {
        final core = _MemOptFakeCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(core)],
        );
        addTearDown(container.dispose);

        await container.read(activeFamilyProfileProvider.future);
        await container.read(continueWatchingProvider.future);
        final homeRecent = await container.read(homeRecentMediaProvider.future);
        await container.read(libraryMediaProvider(null).future);
        await container.read(
          filteredLibraryMediaProvider(const FiraLibraryFilter()).future,
        );

        expect(homeRecent.length, 1);
        expect(core.listMediaLimits.first, homeRecentMediaLimit);
        expect(homeRecentMediaLimit, inInclusiveRange(30, 36));
        // Only ONE getActiveProfile FFI call shared across all 5 providers!
        expect(core.getActiveProfileCalls, 1);
      },
    );
  });
}
