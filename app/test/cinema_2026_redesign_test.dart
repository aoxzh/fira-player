import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/home/home_hero_banner.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/tech_badge.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(Widget child, {Locale locale = const Locale('en')}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      theme: firaDarkTheme(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('2026 Cinema Design Tokens & Monochrome Glass Badges', () {
    test('dark obsidian palette and high-contrast white CTA tokens are configured', () {
      expect(FiraPalette.darkBackground, const Color(0xFF07070A));
      expect(FiraPalette.darkSurface, const Color(0xFF101015));
      expect(FiraPalette.darkSurfaceVariant, const Color(0xFF181820));
      expect(FiraPalette.cinemaWhiteButton, const Color(0xFFF5F5F7));
      expect(FiraPalette.cinemaWhiteInk, const Color(0xFF07070A));
      expect(FiraSizes.desktopSidebarWidth, 212);
      expect(FiraSizes.desktopSidebarCompactWidth, 68);
    });

    testWidgets('TechBadge renders monochrome translucent glass pill cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const Row(
            children: [
              TechBadge(label: '4K', tone: TechBadgeTone.cyan),
              TechBadge(label: 'DOLBY VISION', tone: TechBadgeTone.gold),
              TechBadge(label: 'HEVC'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('4K'), findsOneWidget);
      expect(find.text('DOLBY VISION'), findsOneWidget);
      expect(find.text('HEVC'), findsOneWidget);
    });
  });

  group('2026 Floating Cinema Shell (5 Primary + Quiet Utility Cluster)', () {
    testWidgets('desktop rail toggles between 212px expanded and 68px compact cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme(),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: const FiraAppShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Pure Local & NAS Cinema default: Home, Library, Search, Settings visible;
      // optional Official Plugins (Online Anime & Live TV) hidden until enabled.
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Library'), findsOneWidget);
      expect(find.text('Anime'), findsNothing);
      expect(find.text('Live TV'), findsNothing);
      expect(find.text('Search'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);

      // Collapse rail to compact 68px
      await tester.tap(find.byKey(const Key('cinema_rail_collapse_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cinema_rail_expand_btn')), findsOneWidget);

      // Expand rail back to 212px
      await tester.tap(find.byKey(const Key('cinema_rail_expand_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cinema_rail_collapse_btn')), findsOneWidget);
    });
  });

  group('Edge-to-Edge Theatrical Home, Next Up Shelf & Frameless Posters', () {
    const sampleMovie = FiraMediaItem(
      id: 10,
      uid: 'movie:dune2',
      kind: 'movie',
      title: 'Dune: Part Two',
      year: 2024,
      rating: 8.8,
      overview: 'Paul Atreides unites with the Fremen on Arrakis.',
      durationMs: 9960000,
      resolutionBadge: '4K',
      hdrBadge: 'HDR10+',
      positionMs: 2400000,
      isWatched: false,
      isFavorite: true,
      childCount: 0,
    );
    const sampleSeries = FiraMediaItem(
      id: 11,
      uid: 'series:shogun',
      kind: 'series',
      title: 'Shogun',
      year: 2024,
      rating: 9.0,
      durationMs: 3600000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 10,
    );

    testWidgets('HomePage renders full-bleed Hero, 16:9 Continue Watching, Next Up & 2:3 Posters', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapApp(
          HomePage(
            onOpenSources: () {},
            initialContinueWatching: const [sampleMovie],
            initialNextUp: const [sampleSeries],
            initialRecent: const [sampleMovie, sampleSeries],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HomeHeroBanner), findsOneWidget);
      expect(find.byKey(const Key('hero_play_cta')), findsOneWidget);
      expect(find.byKey(const Key('hero_details_cta')), findsOneWidget);
      expect(find.text('Continue Watching'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Next Up'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Next Up'), findsOneWidget);
      expect(find.byType(ContinueWatchingCard), findsWidgets);

      await tester.scrollUntilVisible(
        find.text('Recently Added'),
        260,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(PosterCard), findsWidgets);
    });
  });

  group('Infuse/Jellyfin-Grade MediaDetailPage (Pre-Play Chips, Bulk Watched & More Like This)', () {
    testWidgets('renders white Play CTA, pre-play Audio/Sub chips, Mark Season Watched & More Like This', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const detail = FiraMediaDetail(
        summary: FiraMediaItem(
          id: 50,
          uid: 'series:andor',
          kind: 'series',
          title: 'Andor',
          year: 2022,
          rating: 8.6,
          durationMs: 2700000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 1,
        ),
        streams: [
          FiraMediaStream(
            index: 0,
            kind: 'audio',
            codec: 'truehd',
            language: 'eng',
            isDefault: true,
            isForced: false,
            isExternal: false,
          ),
          FiraMediaStream(
            index: 1,
            kind: 'audio',
            codec: 'aac',
            language: 'jpn',
            isDefault: false,
            isForced: false,
            isExternal: false,
          ),
          FiraMediaStream(
            index: 2,
            kind: 'subtitle',
            codec: 'ass',
            language: 'zho',
            isDefault: true,
            isForced: false,
            isExternal: false,
          ),
          FiraMediaStream(
            index: 3,
            kind: 'subtitle',
            codec: 'srt',
            language: 'eng',
            isDefault: false,
            isForced: false,
            isExternal: false,
          ),
        ],
        episodes: [
          FiraMediaItem(
            id: 51,
            uid: 'ep:andor-s01e01',
            kind: 'episode',
            parentId: 50,
            seasonNo: 1,
            episodeNo: 1,
            title: 'Kassa',
            overview: 'Cassian searches for his sister on Morlana One.',
            durationMs: 2500000,
            positionMs: 0,
            isWatched: false,
            isFavorite: false,
            childCount: 0,
          ),
        ],
      );
      const similar = [
        FiraMediaItem(
          id: 52,
          uid: 'series:expanse',
          kind: 'series',
          title: 'The Expanse',
          year: 2015,
          rating: 8.5,
          durationMs: 2700000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 62,
        ),
      ];

      await tester.pumpWidget(
        _wrapApp(
          MediaDetailPage(
            initialItem: detail.summary,
            initialDetail: detail,
            initialSimilarItems: similar,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('detail_primary_play_cta')), findsOneWidget);
      expect(find.byKey(const Key('preplay_audio_chip')), findsOneWidget);
      expect(find.byKey(const Key('preplay_sub_chip')), findsOneWidget);

      // Cycle pre-play audio chip from ENG -> JPN
      expect(find.text('Audio: ENG'), findsOneWidget);
      await tester.tap(find.byKey(const Key('preplay_audio_chip')));
      await tester.pumpAndSettle();
      expect(find.text('Audio: JPN'), findsOneWidget);

      // Scroll to Episodes + Mark Season Watched + More Like This
      await tester.scrollUntilVisible(
        find.byKey(const Key('mark_season_watched_btn')),
        260,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('mark_season_watched_btn')), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('More Like This'),
        260,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('More Like This'), findsOneWidget);
      expect(find.text('The Expanse'), findsWidgets);
    });
  });

  group('2026 Two-Pane Grouped Settings', () {
    testWidgets('uses two-pane category rail on desktop >= 840px and single-pane on mobile', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrapApp(const SettingsPage()));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_two_pane_layout')), findsOneWidget);
      expect(find.text('Appearance & TV'), findsOneWidget);
      expect(find.text('Playback & Engine'), findsOneWidget);
      expect(find.text('Library & Sources'), findsOneWidget);
      expect(find.text('Sync & Scrobbler'), findsOneWidget);

      // Resize to mobile (< 840px)
      tester.view.physicalSize = const Size(420, 820);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_two_pane_layout')), findsNothing);
    });
  });
}
