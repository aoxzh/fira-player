import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/home/home_hero_banner.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/features/stats/viewing_stats_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/fira_mascot.dart';
import 'package:fira_player/src/widgets/fira_motion.dart';
import 'package:fira_player/src/widgets/tech_badge.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  bool disableAnimations = false,
  TargetPlatform platform = TargetPlatform.windows,
  bool dark = true,
}) {
  final baseTheme = dark ? firaDarkTheme() : firaLightTheme();
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      theme: baseTheme.copyWith(platform: platform),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, widget) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: disableAnimations,
        ),
        child: widget!,
      ),
      home: child,
    ),
  );
}

List<FiraMediaItem> _sampleItems(int count) => [
  for (int i = 0; i < count; i++)
    FiraMediaItem(
      id: 100 + i,
      uid: 'media:$i',
      kind: i.isEven ? 'movie' : 'series',
      title: i == 0
          ? 'Dune: Part Two'
          : (i == 1 ? 'Shogun' : 'Cinema Showcase $i'),
      year: 2020 + (i % 5),
      rating: 8.2 + (i % 3) * 0.3,
      overview: 'A sweeping theatrical experience crafted for big screens.',
      durationMs: 7200000,
      resolutionBadge: i.isEven ? '4K' : '1080P',
      hdrBadge: i == 0 ? 'DOLBY VISION' : (i % 3 == 0 ? 'HDR10+' : null),
      positionMs: i == 0 ? 1800000 : 0,
      isWatched: i == 2,
      isFavorite: i == 0,
      childCount: i.isOdd ? 10 : 0,
    ),
];

void main() {
  group('Cinema Motion System (tokens.dart + fira_motion.dart)', () {
    test('FiraDurations.stagger bounds long lists and FiraColors preserves onSurface', () {
      expect(FiraDurations.stagger(0), Duration.zero);
      expect(FiraDurations.stagger(2), const Duration(milliseconds: 84));
      expect(
        FiraDurations.stagger(50, maxItems: 7),
        FiraDurations.stagger(7, maxItems: 7),
      );
      expect(FiraCurves.cinema.transform(0.0), closeTo(0.0, 0.001));
      expect(FiraCurves.cinema.transform(1.0), closeTo(1.0, 0.001));

      final lightCopy = FiraColors.light.copyWith(accent: FiraPalette.darkAccent);
      expect(lightCopy.onSurface, FiraPalette.lightOnSurface);

      final lerped = FiraColors.light.lerp(FiraColors.dark, 1.0);
      expect(lerped.onSurface, FiraPalette.darkOnSurface);
    });

    testWidgets('FiraEntrance settles finitely and respects disableAnimations', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: FiraEntrance(
              staggerIndex: 3,
              child: Text('Cinema Title'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cinema Title'), findsOneWidget);

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: FiraEntrance(
              staggerIndex: 3,
              child: Text('Reduced Motion Title'),
            ),
          ),
          disableAnimations: true,
        ),
      );
      await tester.pump();
      expect(find.text('Reduced Motion Title'), findsOneWidget);
    });

    testWidgets('FiraPressScale handles tap, press-down scale and reduced motion', (
      tester,
    ) async {
      var tapped = 0;
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Center(
              child: FiraPressScale(
                onTap: () => tapped++,
                showHoverGlow: true,
                child: const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Press Me'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Press Me')),
      );
      await tester.pump(const Duration(milliseconds: 60));
      final animatedScale = tester.widget<AnimatedScale>(
        find.byType(AnimatedScale).first,
      );
      expect(animatedScale.scale, closeTo(0.97, 0.001));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tapped, 1);

      // With disableAnimations: true, scale stays 1.0 even while pressed
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Center(
              child: FiraPressScale(
                onTap: () => tapped++,
                child: const Text('Static Press'),
              ),
            ),
          ),
          disableAnimations: true,
        ),
      );
      final staticGesture = await tester.startGesture(
        tester.getCenter(find.text('Static Press')),
      );
      await tester.pump();
      final staticScale = tester.widget<AnimatedScale>(
        find.byType(AnimatedScale).first,
      );
      expect(staticScale.scale, 1.0);
      await staticGesture.up();
      await tester.pumpAndSettle();
      expect(tapped, 2);
    });

    testWidgets('FiraCinemaPageRoute and FiraAnimatedSwitch settle cleanly', (
      tester,
    ) async {
      var showSecond = false;
      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Column(
                children: [
                  FiraAnimatedSwitch(
                    child: Text(
                      showSecond ? 'Second State' : 'First State',
                      key: ValueKey(showSecond),
                    ),
                  ),
                  FilledButton(
                    onPressed: () => setState(() => showSecond = !showSecond),
                    child: const Text('Toggle'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).push(
                      FiraCinemaPageRoute<void>(
                        builder: (_) => const Scaffold(
                          body: Center(child: Text('Cinema Route Destination')),
                        ),
                      ),
                    ),
                    child: const Text('Push Route'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('First State'), findsOneWidget);

      await tester.tap(find.text('Toggle'));
      await tester.pumpAndSettle();
      expect(find.text('Second State'), findsOneWidget);

      await tester.tap(find.text('Push Route'));
      await tester.pumpAndSettle();
      expect(find.text('Cinema Route Destination'), findsOneWidget);
    });
  });

  group('App Shell & BUG-SHL-1 Mobile Chrome', () {
    testWidgets('mobile shell provides Search/Sources access and clears Home active pill on non-bar tabs', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(420, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapApp(const FiraAppShell(), platform: TargetPlatform.android),
      );
      await tester.pumpAndSettle();

      // Initially on Home: bottom NavigationBar shows active pill
      var navBar = tester.widget<NavigationBar>(
        find.byKey(const Key('mobile_bottom_nav_bar')),
      );
      expect(navBar.indicatorColor, isNot(Colors.transparent));

      // Tap mobile Search quick button -> enters Search (index 4)
      await tester.tap(find.byKey(const Key('mobile_nav_search_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('mobile_sub_dest_back_btn')), findsOneWidget);
      expect(find.byKey(const Key('mobile_sub_dest_title')), findsOneWidget);
      navBar = tester.widget<NavigationBar>(
        find.byKey(const Key('mobile_bottom_nav_bar')),
      );
      // BUG-SHL-1: No bottom tab is falsely highlighted when viewing Search
      expect(navBar.indicatorColor, Colors.transparent);

      // Tap mobile Sources quick button -> switches to Sources (index 5)
      await tester.tap(find.byKey(const Key('mobile_nav_sources_btn')));
      await tester.pumpAndSettle();
      navBar = tester.widget<NavigationBar>(
        find.byKey(const Key('mobile_bottom_nav_bar')),
      );
      expect(navBar.indicatorColor, Colors.transparent);

      // Back button returns to previous bottom-bar tab (Home) and restores pill
      await tester.tap(find.byKey(const Key('mobile_sub_dest_back_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mobile_sub_dest_back_btn')), findsNothing);
      navBar = tester.widget<NavigationBar>(
        find.byKey(const Key('mobile_bottom_nav_bar')),
      );
      expect(navBar.indicatorColor, isNot(Colors.transparent));
    });
  });

  group('Home Showcase Polish & BUG-HOM-1', () {
    testWidgets('Hero banner switches featured items smoothly and keeps 360px mobile top actions in bounds', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final items = _sampleItems(3);
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: HomePage(
              onOpenSources: () {},
              initialContinueWatching: items,
              initialNextUp: items.take(2).toList(),
              initialRecent: items,
            ),
          ),
          platform: TargetPlatform.android,
        ),
      );
      await tester.pumpAndSettle();

      // BUG-HOM-1 + UI Spec 5.1: 2-button top-right glass capsule stays strictly within [0, 360]
      final quickPlayRect = tester.getRect(
        find.byKey(const Key('home_quick_play_btn')),
      );
      final customizeRect = tester.getRect(
        find.byKey(const Key('home_customize_shelves_btn')),
      );
      expect(quickPlayRect.left, greaterThanOrEqualTo(0));
      expect(quickPlayRect.right, lessThanOrEqualTo(360));
      expect(customizeRect.left, greaterThanOrEqualTo(0));
      expect(customizeRect.right, lessThanOrEqualTo(360));
      expect(tester.takeException(), isNull);

      // Opening Quick Play menu exposes Open URL and Open Disc actions cleanly
      await tester.tap(find.byKey(const Key('home_quick_play_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_hero_open_url_btn')), findsOneWidget);
      expect(find.byKey(const Key('home_hero_open_disc_btn')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const Key('home_hero_open_url_btn')))).pop();
      await tester.pumpAndSettle();

      // Tap second hero indicator pill to cross-fade to next featured item
      await tester.tap(find.byKey(const Key('hero_indicator_1')));
      await tester.pumpAndSettle();
      expect(find.byType(HomeHeroBanner), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Desktop HomePage renders section headers with counts and horizontal shelf scroll chevrons', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final items = _sampleItems(8);
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: HomePage(
              onOpenSources: () {},
              initialContinueWatching: items,
              initialNextUp: items.take(4).toList(),
              initialRecent: items,
            ),
          ),
          platform: TargetPlatform.windows,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FiraSectionHeader), findsWidgets);
      expect(find.byKey(const Key('cw_scroll_right')), findsOneWidget);

      // Tapping right scroll chevron scrolls the Continue Watching shelf
      await tester.tap(find.byKey(const Key('cw_scroll_right')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cw_scroll_left')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Widgets, Search & Viewing Stats Polish + BUG-STA-1', () {
    testWidgets('FiraEmptyState and TechBadge render with icon & light/dark themes', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: FiraEmptyState(
              pose: FiraMascotPose.happy,
              title: 'Empty Cinema',
              body: 'Add a media source to begin.',
              primaryAction: TechBadge(
                label: 'DOLBY VISION',
                tone: TechBadgeTone.gold,
                icon: Icons.hdr_on_rounded,
              ),
            ),
          ),
          dark: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Empty Cinema'), findsOneWidget);
      expect(find.text('DOLBY VISION'), findsOneWidget);
      expect(find.byIcon(Icons.hdr_on_rounded), findsOneWidget);
    });

    testWidgets('SearchPage filters results smoothly with animated filter chips', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1024, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final items = _sampleItems(4);
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: SearchPage(initialQuery: 'cinema', initialResults: items),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('search_chip_all')), findsOneWidget);
      expect(find.byKey(const Key('search_chip_movie')), findsOneWidget);
      expect(find.byKey(const Key('search_chip_series')), findsOneWidget);
      expect(find.byKey(const Key('search_chip_uhd')), findsOneWidget);

      // Switch to Movies chip -> shows movie items, hides series-only title
      await tester.tap(find.byKey(const Key('search_chip_movie')));
      await tester.pumpAndSettle();
      expect(find.text('Dune: Part Two'), findsWidgets);
      expect(find.text('Shogun'), findsNothing);

      // Switch to Series chip -> shows Shogun
      await tester.tap(find.byKey(const Key('search_chip_series')));
      await tester.pumpAndSettle();
      expect(find.text('Shogun'), findsWidgets);
    });

    testWidgets('BUG-STA-1: ViewingStatsPage uses responsive 2-col grid on 360px mobile with animated progress bars', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final items = _sampleItems(2);
      final stats = FiraViewingStats(
        totalWatchMs: 9000000,
        totalMovies: 12,
        totalSeries: 4,
        totalEpisodes: 40,
        watchedCount: 26,
        favoriteCount: 5,
        uhd4kCount: 20,
        hdrCount: 14,
        totalLibraryBytes: 420 * 1024 * 1024 * 1024,
        recentWatched: items,
      );

      await tester.pumpWidget(_wrapApp(ViewingStatsPage(initialStats: stats)));
      await tester.pumpAndSettle();

      expect(find.text('Cinema Library Overview'), findsOneWidget);
      expect(find.text('2h 30m'), findsOneWidget);
      expect(find.text('20 / 14'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Verify first two metric cards sit side-by-side in 2 columns (same top Y)
      final watchTimeRect = tester.getRect(find.text('2h 30m'));
      final moviesRect = tester.getRect(find.text('12'));
      expect((watchTimeRect.top - moviesRect.top).abs(), lessThan(4));
      expect(moviesRect.left, greaterThan(watchTimeRect.right));
    });
  });
}
