// Phase 2 Cinema UI/UX Elevation verification tests (UX-1 through UX-6).

import 'dart:async';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_media_extra_metadata.dart';
import 'package:fira_player/src/features/home/home_hero_banner.dart';
import 'package:fira_player/src/features/home/home_hero_extras.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/backdrop_wall_card.dart';
import 'package:fira_player/src/features/library/media_detail_episode_card.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/media_detail_sections.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/features/settings/poster_card_appearance_card.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _UxFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = <String, String>{};
  final List<String> calls = <String>[];
  FiraPlaybackTarget? target;
  Future<String?> Function(String key)? onGetSetting;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async =>
      onGetSetting != null ? onGetSetting!(key) : settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<void> setFavorite(int itemId, bool favorite) async {
    calls.add('setFavorite:$itemId:$favorite');
  }

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async {
    calls.add('resolvePlayback:$itemId');
    return target ??
        const FiraPlaybackTarget(
          itemId: 701,
          itemUid: 'tmdb:movie:693134',
          uri: '/movies/dune2.mkv',
          title: 'Dune: Part Two',
          container: 'mkv',
          durationMs: 9960000,
          resumePositionMs: 6000000,
          sizeBytes: 4096,
          viaProxy: false,
        );
  }

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async => const [];

  @override
  Future<List<FiraMediaItem>> listSimilarItems(
    int itemId, {
    int limit = 10,
  }) async => const [];

  @override
  Future<List<FiraMediaVersion>> listItemVersions(int itemId) async => const [];

  @override
  Future<List<FiraItemCredit>> listItemCredits(int itemId) async => const [];
}

Widget _wrapUxApp(
  Widget child, {
  _UxFakeCore? core,
  ThemeData? theme,
  Locale locale = const Locale('en'),
  TargetPlatform platform = TargetPlatform.windows,
}) {
  final effectiveTheme = (theme ?? firaDarkTheme()).copyWith(
    platform: platform,
  );
  return ProviderScope(
    overrides: [if (core != null) firaCoreProvider.overrideWithValue(core)],
    child: MaterialApp(
      locale: locale,
      theme: effectiveTheme,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: Scaffold(body: child),
    ),
  );
}

const FiraMediaItem _inProgressMovie = FiraMediaItem(
  id: 701,
  uid: 'tmdb:movie:693134',
  kind: 'movie',
  title: 'Dune: Part Two',
  originalTitle: 'Dune: Part Two',
  year: 2024,
  overview: 'Paul Atreides unites with Chani and the Fremen.',
  rating: 8.6,
  durationMs: 9960000, // 166 min
  resolutionBadge: '4K',
  hdrBadge: 'DV',
  videoCodec: 'hevc',
  positionMs: 6000000, // 100 min watched -> 66 min left (1h 6m left)
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

const FiraMediaDetail _multiTrackMovieDetail = FiraMediaDetail(
  summary: _inProgressMovie,
  container: 'mkv',
  fileSize: 42949672960,
  streams: [
    FiraMediaStream(
      index: 0,
      kind: 'video',
      codec: 'hevc',
      width: 3840,
      height: 2160,
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 1,
      kind: 'audio',
      codec: 'truehd',
      language: 'eng',
      title: 'English Atmos',
      channels: 8,
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 2,
      kind: 'audio',
      codec: 'eac3',
      language: 'jpn',
      title: 'Japanese Dub',
      channels: 6,
      isDefault: false,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 3,
      kind: 'audio',
      codec: 'aac',
      language: 'zho',
      title: 'Mandarin',
      channels: 2,
      isDefault: false,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 4,
      kind: 'subtitle',
      codec: 'ass',
      language: 'zho',
      title: 'Simplified Chinese',
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 5,
      kind: 'subtitle',
      codec: 'srt',
      language: 'eng',
      title: 'English SDH',
      isDefault: false,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 6,
      kind: 'subtitle',
      codec: 'pgs',
      language: 'jpn',
      title: 'Japanese',
      isDefault: false,
      isForced: false,
      isExternal: true,
    ),
  ],
);

void main() {
  group('UX-1: Poster Card Display Customizer & Hover Quick-Play', () {
    test('PosterCardDisplayPrefs serializes, parses, and falls back safely', () {
      expect(PosterCardDisplayPrefs.fromJsonString(null), PosterCardDisplayPrefs.defaults);
      expect(PosterCardDisplayPrefs.fromJsonString('not-json'), PosterCardDisplayPrefs.defaults);

      const custom = PosterCardDisplayPrefs(
        showRatingBadge: true,
        showWatchedBadge: false,
        showFormatBadge: false,
        showCardTitles: false,
      );
      expect(custom.isDefault, isFalse);
      expect(
        PosterCardDisplayPrefs.fromJsonString(custom.toJsonString()),
        custom,
      );
    });

    testWidgets(
      'PosterCardAppearanceCard previews toggles live, persists to SQLite, and resets cleanly',
      (tester) async {
        final core = _UxFakeCore();
        tester.view.physicalSize = const Size(1000, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapUxApp(
            const SingleChildScrollView(child: PosterCardAppearanceCard()),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('poster_appearance_live_preview')), findsOneWidget);
        expect(find.byKey(const Key('preview_rating_badge')), findsNothing);
        expect(find.byKey(const Key('preview_watched_badge')), findsOneWidget);
        expect(find.byKey(const Key('preview_format_badge')), findsOneWidget);
        expect(find.byKey(const Key('preview_card_title_area')), findsOneWidget);

        // Enable rating badge — strictly <= 2 corner badges (no 3rd bottom-left badge)
        await tester.tap(find.byKey(const Key('poster_pref_rating_switch')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preview_rating_badge')), findsOneWidget);
        expect(find.byKey(const Key('preview_format_badge')), findsOneWidget);
        expect(find.byKey(const Key('preview_watched_bottom_badge')), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const Key('poster_appearance_live_preview')),
            matching: find.byType(FiraCinemaOverlayBadge),
          ),
          findsNWidgets(2),
        );
        expect(core.settings[kPosterCardDisplaySettingKey], contains('"showRatingBadge":true'));

        // Disable card titles (Clean Poster Wall)
        await tester.tap(find.byKey(const Key('poster_pref_titles_switch')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preview_card_title_area')), findsNothing);

        // Reset restores defaults
        await tester.tap(find.byKey(const Key('poster_pref_reset_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preview_rating_badge')), findsNothing);
        expect(find.byKey(const Key('preview_card_title_area')), findsOneWidget);
      },
    );

    testWidgets(
      'PosterCard obeys prefs (rating badge, clean wall, <=2 badges) and hover quick-play triggers onQuickPlay',
      (tester) async {
        var cardTaps = 0;
        var quickPlays = 0;

        await tester.pumpWidget(
          _wrapUxApp(
            Center(
              child: SizedBox(
                width: 172,
                height: 280,
                child: PosterCard(
                  item: _inProgressMovie,
                  displayPrefs: const PosterCardDisplayPrefs(
                    showRatingBadge: true,
                    showWatchedBadge: true,
                    showFormatBadge: true,
                    showCardTitles: false,
                  ),
                  onTap: () => cardTaps++,
                  onQuickPlay: () => quickPlays++,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Rating badge + Format badge = 2 corner badges max; title & subtitle below frame hidden in Clean Wall mode
        expect(find.byKey(const Key('poster_rating_badge_701')), findsOneWidget);
        expect(find.byKey(const Key('poster_corner_badge_701')), findsOneWidget);
        expect(find.byKey(const Key('poster_card_title_701')), findsNothing);
        expect(find.byKey(const Key('poster_card_subtitle_701')), findsNothing);

        // Hover reveals clickable quick-play circle
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(find.byType(PosterCard)));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('poster_hover_play_cue_701')));
        await tester.pumpAndSettle();
        expect(quickPlays, 1);
        expect(cardTaps, 0);
      },
    );

    testWidgets(
      'LibraryBackdropCard honors clean wall and badge visibility toggles with zero Glass/MetaTag',
      (tester) async {
        await tester.pumpWidget(
          _wrapUxApp(
            Center(
              child: SizedBox(
                width: 320,
                height: 180,
                child: LibraryBackdropCard(
                  item: _inProgressMovie,
                  displayPrefs: const PosterCardDisplayPrefs(
                    showRatingBadge: true,
                    showWatchedBadge: false,
                    showFormatBadge: false,
                    showCardTitles: false,
                  ),
                  onTap: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('backdrop_rating_badge_701')), findsOneWidget);
        expect(find.byKey(const Key('backdrop_badge_701_0')), findsNothing);
        expect(find.text('Dune: Part Two'), findsNothing);
        expect(
          find.descendant(
            of: find.byType(LibraryBackdropCard),
            matching: find.byType(FiraGlassSurface),
          ),
          findsNothing,
        );
      },
    );

    test('PosterCardDisplayPrefsNotifier ignores stale reload() after update()', () async {
      final slowLoad = Completer<String?>();
      final core = _UxFakeCore()
        ..onGetSetting = (_) => slowLoad.future;
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(core)],
      );
      addTearDown(container.dispose);

      // Trigger build -> starts unawaited reload()
      expect(container.read(posterCardDisplayPrefsProvider), PosterCardDisplayPrefs.defaults);

      // User toggles before initial getSetting finishes
      const userChoice = PosterCardDisplayPrefs(
        showRatingBadge: true,
        showCardTitles: false,
      );
      await container
          .read(posterCardDisplayPrefsProvider.notifier)
          .update(userChoice);

      // Stale reload completes with old defaults -> must NOT overwrite userChoice
      slowLoad.complete(PosterCardDisplayPrefs.defaults.toJsonString());
      await Future<void>.delayed(Duration.zero);

      expect(container.read(posterCardDisplayPrefsProvider), userChoice);
    });

    testWidgets('SettingsPage renders exactly one PosterCardAppearanceCard under Appearance', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrapUxApp(const SettingsPage(), core: _UxFakeCore()));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings_poster_card_appearance_card')),
        findsOneWidget,
      );
    });
  });

  group('UX-2: Home Hero Elevation & Continue Watching Remaining Time', () {
    test('formatRemainingPlaybackLabel & buildContinueWatchingSubtitle localize cleanly in 4 locales', () {
      expect(
        formatRemainingPlaybackLabel(_inProgressMovie, const Locale('en')),
        '1h 6m left',
      );
      expect(
        formatRemainingPlaybackLabel(_inProgressMovie, const Locale('zh')),
        '剩余 1 小时 6 分钟',
      );
      expect(
        formatRemainingPlaybackLabel(
          _inProgressMovie,
          const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        ),
        '剩餘 1 小時 6 分鐘',
      );
      expect(
        formatRemainingPlaybackLabel(_inProgressMovie, const Locale('ja')),
        '残り 1時間6分',
      );
      expect(
        buildContinueWatchingSubtitle(_inProgressMovie, const Locale('en')),
        '1h 6m left · 60%',
      );
    });

    testWidgets(
      'HomeHeroBanner renders resume progress strip & quick-favorite CTA; HomePage wires CW remaining time & quick info',
      (tester) async {
        final core = _UxFakeCore();
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var favToggled = false;
        await tester.pumpWidget(
          _wrapUxApp(
            HomeHeroBanner(
              items: const [_inProgressMovie],
              onPlay: (_) {},
              onOpenDetail: (_) {},
              onToggleFavorite: (_) => favToggled = true,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('home_hero_resume_progress')), findsOneWidget);
        expect(find.text('1h 6m left · 60%'), findsOneWidget);
        expect(find.byKey(const Key('hero_favorite_cta')), findsOneWidget);
        await tester.tap(find.byKey(const Key('hero_favorite_cta')));
        await tester.pumpAndSettle();
        expect(favToggled, isTrue);

        // Verify HomePage ContinueWatchingCard displays remaining time & hover Quick Info button
        await tester.pumpWidget(
          _wrapUxApp(
            HomePage(
              onOpenSources: () {},
              initialContinueWatching: const [_inProgressMovie],
              initialNextUp: const [],
              initialRecent: const [_inProgressMovie],
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('1h 6m left · 60%'), findsAtLeastNWidgets(1));

        final cwCard = find.byType(ContinueWatchingCard).first;
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(cwCard));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('cw_quick_info_btn_701')), findsOneWidget);
      },
    );
  });

  group('UX-3, UX-4, UX-5: MediaDetail Rich Metadata, Track Pickers & Portrait Cast', () {
    testWidgets(
      'MediaDetailPage renders content rating, tagline, studios/set, resume bar, portrait cast, and 3+ track picker sheets',
      (tester) async {
        final core = _UxFakeCore();
        final launched = <VideoPlayerPage>[];
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        const extra = FiraMediaExtraMetadata(
          tagline: 'Long live the fighters.',
          contentRating: 'PG-13',
          studios: ['Legendary Pictures', 'Warner Bros.'],
          setName: 'Dune Collection',
          premiered: '2024-03-01',
          tags: ['Sci-Fi', 'IMAX'],
        );
        const credits = [
          MediaCreditPerson(
            personId: 1,
            name: 'Denis Villeneuve',
            character: null,
          ),
          MediaCreditPerson(
            personId: 2,
            name: 'Timothée Chalamet',
            character: 'Paul Atreides',
          ),
        ];

        await tester.pumpWidget(
          _wrapUxApp(
            MediaDetailPage(
              initialItem: _inProgressMovie,
              initialDetail: _multiTrackMovieDetail,
              initialExtraMetadata: extra,
              initialCredits: credits,
              onLaunchPlayerForTest: launched.add,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // UX-3: Rich metadata & resume progress strip
        expect(find.byKey(const Key('media_detail_content_rating_pill')), findsOneWidget);
        expect(find.text('PG-13'), findsOneWidget);
        expect(find.byKey(const Key('media_detail_resume_progress')), findsOneWidget);
        expect(find.byKey(const Key('media_detail_tagline')), findsOneWidget);
        expect(find.byKey(const Key('media_detail_studios_set_row')), findsOneWidget);
        expect(find.byKey(const Key('media_detail_set_tag')), findsOneWidget);
        expect(find.text('Dune Collection'), findsOneWidget);

        // UX-5: Portrait Cast shelf
        expect(find.byKey(const Key('media_detail_cast_shelf')), findsOneWidget);
        expect(find.byKey(const Key('cast_portrait_card_0')), findsOneWidget);
        expect(find.byKey(const Key('cast_portrait_card_1')), findsOneWidget);

        // UX-4: Pre-play Audio picker sheet (3 audio tracks -> opens sheet)
        await tester.tap(find.byKey(const Key('preplay_audio_chip')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preplay_audio_picker_sheet')), findsOneWidget);
        await tester.tap(find.byKey(const Key('preplay_audio_option_2')));
        await tester.pumpAndSettle();
        expect(find.text('Audio: ZHO'), findsOneWidget);

        // UX-4: Pre-play Subtitle picker sheet (3 sub tracks -> opens sheet -> Off)
        await tester.tap(find.byKey(const Key('preplay_sub_chip')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preplay_subtitle_picker_sheet')), findsOneWidget);
        await tester.tap(find.byKey(const Key('preplay_sub_option_off')));
        await tester.pumpAndSettle();
        expect(find.text('Sub: Off'), findsOneWidget);

        // UX-4: Unified Tracks picker chip works at any track count
        await tester.tap(find.byKey(const Key('preplay_track_picker_chip')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preplay_tracks_unified_sheet')), findsOneWidget);
        await tester.tap(find.byKey(const Key('preplay_unified_sub_1')));
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.byKey(const Key('preplay_tracks_unified_sheet')))).pop();
        await tester.pumpAndSettle();

        // Play forwards selected audio=2, sub=1
        await tester.tap(find.byKey(const Key('detail_primary_play_cta')));
        await tester.pumpAndSettle();
        expect(launched, hasLength(1));
        expect(launched.last.initialAudioIndex, 2);
        expect(launched.last.initialSubtitleIndex, 1);
      },
    );

    testWidgets(
      'MediaDetailPage renders UX-3 rich metadata even when plot overview is empty (desktop & mobile)',
      (tester) async {
        const noOverviewMovie = FiraMediaItem(
          id: 702,
          uid: 'tmdb:movie:702',
          kind: 'movie',
          title: 'Blade Runner 2049',
          year: 2017,
          overview: null,
          rating: 8.1,
          durationMs: 9840000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
        const noOverviewDetail = FiraMediaDetail(
          summary: noOverviewMovie,
          container: 'mkv',
          fileSize: 20000000000,
        );
        const extra = FiraMediaExtraMetadata(
          tagline: 'The key to the future is finally unearthed.',
          contentRating: 'R',
          studios: ['Alcon Entertainment'],
          setName: 'Blade Runner Collection',
          premiered: '2017-10-06',
          tags: ['Neo-Noir'],
        );

        for (final size in const [Size(1280, 900), Size(390, 844)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            _wrapUxApp(
              const MediaDetailPage(
                initialItem: noOverviewMovie,
                initialDetail: noOverviewDetail,
                initialExtraMetadata: extra,
              ),
              core: _UxFakeCore(),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('media_detail_tagline')), findsOneWidget);
          expect(find.byKey(const Key('media_detail_studios_set_row')), findsOneWidget);
          expect(find.byKey(const Key('media_detail_set_tag')), findsOneWidget);
          expect(find.text('Blade Runner Collection'), findsOneWidget);
          expect(find.text('Show more'), findsNothing);
        }
      },
    );

    testWidgets('MediaDetailEpisodeCard formats Japanese remaining time natively', (
      tester,
    ) async {
      const ep = FiraMediaItem(
        id: 802,
        uid: 'ep:802',
        kind: 'episode',
        seasonNo: 1,
        episodeNo: 2,
        title: '第二話',
        durationMs: 1440000, // 24m
        positionMs: 300000, // 5m watched -> 19m left
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );

      await tester.pumpWidget(
        _wrapUxApp(
          Center(
            child: SizedBox(
              width: 320,
              child: MediaDetailEpisodeCard(
                episode: ep,
                fallbackIndex: 2,
                zh: false,
                onTap: () {},
              ),
            ),
          ),
          locale: const Locale('ja'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('episode_remaining_badge_802')), findsOneWidget);
      expect(find.text('残り 19分'), findsOneWidget);
    });
  });

  group('UX-6: Player OSD Active Speed Accent & Chapter Step Chevrons', () {
    testWidgets(
      'highlights non-1x speed in accent color and steps prev/next chapters cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final posVN = ValueNotifier(const Duration(minutes: 12));
        final durVN = ValueNotifier(const Duration(minutes: 60));
        final bufVN = ValueNotifier(const Duration(minutes: 20));
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
        });
        final timeline = Listenable.merge([posVN, durVN, bufVN]);
        final chapters = const [
          FiraPlayerChapter(index: 0, title: 'Prologue', start: Duration.zero),
          FiraPlayerChapter(
            index: 1,
            title: 'Act I',
            start: Duration(minutes: 10),
          ),
          FiraPlayerChapter(
            index: 2,
            title: 'Act II',
            start: Duration(minutes: 30),
          ),
        ];
        final soughtMs = <double>[];

        await tester.pumpWidget(
          _wrapUxApp(
            Align(
              alignment: Alignment.bottomCenter,
              child: VideoPlayerBottomBar(
                timelineListenable: timeline,
                positionVN: posVN,
                durationVN: durVN,
                bufferVN: bufVN,
                playing: true,
                volume: 80,
                speed: 1.5,
                speedSteps: const [0.5, 1.0, 1.5, 2.0],
                chapters: chapters,
                onSliderStart: () {},
                onSliderChange: (_) {},
                onSliderEnd: soughtMs.add,
                onSeekRelative: (_) {},
                onPlayOrPause: () {},
                onToggleMute: () {},
                onSelectSpeed: (_) {},
                onOpenAudioTracks: () {},
                onOpenSubtitleTracks: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Active speed 1.5x highlighted in accent color
        final speedText = tester.widget<Text>(
          find.byKey(const Key('osd_speed_label')),
        );
        expect(speedText.style?.color, firaDarkTheme().extension<FiraColors>()!.accent);

        // Next chapter chevron seeks to Act II (30m)
        await tester.tap(find.byKey(const Key('osd_next_chapter_btn')));
        await tester.pumpAndSettle();
        expect(soughtMs.last, const Duration(minutes: 30).inMilliseconds.toDouble());

        // Prev chapter chevron seeks to Prologue (0m)
        await tester.tap(find.byKey(const Key('osd_prev_chapter_btn')));
        await tester.pumpAndSettle();
        expect(soughtMs.last, 0.0);
      },
    );
  });
}
