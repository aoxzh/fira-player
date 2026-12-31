// Unit & widget tests for Infuse 8 Track 1:
// 1. Movie Post-Play Recommendation Summary Card & `evaluateMoviePostPlayTrigger`
// 2. Visual Chapter Thumbnail Strip & `ChapterThumbnailFetchCoordinator`

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/movie_post_play_overlay.dart';
import 'package:fira_player/src/features/player/player_chapters_strip_sheet.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_seek_preview.dart';
import 'package:fira_player/src/features/player/player_track_modals.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Minimal valid 1x1 transparent PNG bytes for thumbnail preview decoding tests.
final Uint8List _kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

FiraMediaItem _movieItem({
  required int id,
  required String title,
  int? year,
}) => FiraMediaItem(
  id: id,
  uid: 'movie:$id',
  kind: 'movie',
  title: title,
  year: year,
  durationMs: 7200000,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

FiraPlaybackTarget _target({
  int itemId = 42,
  String itemUid = 'movie:42',
  String uri = 'file:///movies/dune.mkv',
  String container = 'mkv',
  int durationMs = 7200000,
}) => FiraPlaybackTarget(
  itemId: itemId,
  itemUid: itemUid,
  title: 'Dune: Part Two',
  uri: uri,
  viaProxy: false,
  container: container,
  sizeBytes: 1024,
  resumePositionMs: 0,
  durationMs: durationMs,
);

Widget _wrapApp(
  Widget child, {
  ThemeData? theme,
  Locale locale = const Locale('en'),
  List<dynamic> overrides = const [],
}) => ProviderScope(
  overrides: overrides.cast(),
  child: MaterialApp(
    theme: theme ?? firaDarkTheme(),
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    home: Scaffold(body: child),
  ),
);

void main() {
  group('evaluateMoviePostPlayTrigger matrix', () {
    const dur = Duration(minutes: 120);

    test('triggers finalWindow within last 20 seconds and stays hidden at 21s', () {
      final before = evaluateMoviePostPlayTrigger(
        hasNextInQueue: false,
        playbackEnded: false,
        position: dur - const Duration(seconds: 21),
        duration: dur,
      );
      expect(before.shouldShow, isFalse);
      expect(before.reason, MoviePostPlayTriggerReason.none);

      final inside = evaluateMoviePostPlayTrigger(
        hasNextInQueue: false,
        playbackEnded: false,
        position: dur - const Duration(seconds: 20),
        duration: dur,
      );
      expect(inside.shouldShow, isTrue);
      expect(inside.reason, MoviePostPlayTriggerReason.finalWindow);
      expect(inside.remaining, const Duration(seconds: 20));
    });

    test('triggers outroSegment for explicit skip segment and detected Outro chapter', () {
      final explicit = evaluateMoviePostPlayTrigger(
        hasNextInQueue: false,
        playbackEnded: false,
        position: const Duration(minutes: 117),
        duration: dur,
        skipSegments: const [
          FiraSkipSegment(
            kind: FiraSkipSegmentKind.outro,
            title: 'Credits',
            start: Duration(minutes: 116),
            end: dur,
          ),
        ],
      );
      expect(explicit.shouldShow, isTrue);
      expect(explicit.reason, MoviePostPlayTriggerReason.outroSegment);

      final fromChapter = evaluateMoviePostPlayTrigger(
        hasNextInQueue: false,
        playbackEnded: false,
        position: const Duration(minutes: 118),
        duration: dur,
        chapters: const [
          FiraPlayerChapter(index: 0, title: 'Feature', start: Duration.zero),
          FiraPlayerChapter(
            index: 1,
            title: 'End Credits',
            start: Duration(minutes: 117),
          ),
        ],
      );
      expect(fromChapter.shouldShow, isTrue);
      expect(fromChapter.reason, MoviePostPlayTriggerReason.outroSegment);
    });

    test('triggers postCompletion when playback has ended', () {
      final ended = evaluateMoviePostPlayTrigger(
        hasNextInQueue: false,
        playbackEnded: true,
        position: dur,
        duration: dur,
      );
      expect(ended.shouldShow, isTrue);
      expect(ended.reason, MoviePostPlayTriggerReason.postCompletion);
    });

    test('suppresses overlay for episodic, live IPTV, PiP, locked, dismissed, or disc menu', () {
      for (final (label, state) in [
        (
          'episodic with next item',
          evaluateMoviePostPlayTrigger(
            hasNextInQueue: true,
            playbackEnded: true,
            position: dur,
            duration: dur,
          ),
        ),
        (
          'live IPTV',
          evaluateMoviePostPlayTrigger(
            hasNextInQueue: false,
            playbackEnded: true,
            position: dur,
            duration: dur,
            isLiveIptv: true,
          ),
        ),
        (
          'PiP mode',
          evaluateMoviePostPlayTrigger(
            hasNextInQueue: false,
            playbackEnded: false,
            position: dur - const Duration(seconds: 10),
            duration: dur,
            isInPipMode: true,
          ),
        ),
        (
          'locked screen',
          evaluateMoviePostPlayTrigger(
            hasNextInQueue: false,
            playbackEnded: true,
            position: dur,
            duration: dur,
            isLocked: true,
          ),
        ),
        (
          'dismissed',
          evaluateMoviePostPlayTrigger(
            hasNextInQueue: false,
            playbackEnded: true,
            position: dur,
            duration: dur,
            dismissed: true,
          ),
        ),
        (
          'optical disc menu',
          evaluateMoviePostPlayTrigger(
            hasNextInQueue: false,
            playbackEnded: false,
            position: dur - const Duration(seconds: 5),
            duration: dur,
            isDiscMenuActive: true,
          ),
        ),
      ]) {
        expect(state.shouldShow, isFalse, reason: label);
      }
    });

    test('isLiveIptvPlaybackTarget distinguishes live streams from VOD HLS', () {
      expect(
        isLiveIptvPlaybackTarget(
          target: _target(),
          hasChannelSwitchCallbacks: true,
        ),
        isTrue,
      );
      expect(
        isLiveIptvPlaybackTarget(
          target: _target(itemUid: 'iptv:cctv1'),
        ),
        isTrue,
      );
      expect(
        isLiveIptvPlaybackTarget(
          target: _target(container: 'iptv'),
        ),
        isTrue,
      );
      expect(
        isLiveIptvPlaybackTarget(
          target: _target(
            uri: 'http://example.com/live/channel.ts',
            durationMs: 0,
          ),
        ),
        isTrue,
      );
      expect(
        isLiveIptvPlaybackTarget(
          target: _target(
            uri: 'http://example.com/vod/movie.m3u8',
            container: 'm3u8',
            durationMs: 5400000,
          ),
          duration: const Duration(minutes: 90),
        ),
        isFalse,
      );
    });
  });

  group('MoviePostPlayOverlay widget interactions & responsiveness', () {
    testWidgets(
      'preserves player_end_overlay on completion, supports optimistic Favorite/Watched rollback, Similar tap, Replay, Dismiss, Exit',
      (tester) async {
        final favCompleter = Completer<void>();
        final watchedCompleter = Completer<void>();
        var replayCount = 0;
        var dismissCount = 0;
        var exitCount = 0;
        FiraMediaItem? selectedSimilar;

        final similar = [
          _movieItem(id: 101, title: 'Arrival', year: 2016),
          _movieItem(id: 102, title: 'Blade Runner 2049', year: 2017),
        ];

        await tester.pumpWidget(
          _wrapApp(
            Stack(
              children: [
                MoviePostPlayOverlay(
                  title: 'Dune: Part Two',
                  reason: MoviePostPlayTriggerReason.postCompletion,
                  itemId: 42,
                  itemUid: 'movie:42',
                  onToggleFavorite: (_) => favCompleter.future,
                  onToggleWatched: (_) => watchedCompleter.future,
                  onSelectSimilar: (item) => selectedSimilar = item,
                  onReplay: () => replayCount++,
                  onDismiss: () => dismissCount++,
                  onExit: () => exitCount++,
                ),
              ],
            ),
            overrides: [
              similarItemsProvider(42).overrideWith((_) async => similar),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('player_end_overlay')), findsOneWidget);
        expect(find.byKey(const Key('movie_post_play_overlay')), findsOneWidget);
        expect(find.text('Dune: Part Two'), findsOneWidget);
        expect(
          find.byKey(const Key('movie_post_play_similar_strip')),
          findsOneWidget,
        );

        // Tap a similar movie recommendation.
        await tester.tap(find.byKey(const Key('movie_post_play_similar_101')));
        expect(selectedSimilar?.id, 101);

        // Optimistic favorite toggle -> error -> rollback.
        expect(find.text('Favorite'), findsOneWidget);
        await tester.tap(find.byKey(const Key('movie_post_play_favorite_btn')));
        await tester.pump();
        expect(find.text('Favorited'), findsOneWidget);
        favCompleter.completeError(Exception('network error'));
        await tester.pumpAndSettle();
        expect(find.text('Favorite'), findsOneWidget);

        // Optimistic watched toggle -> error -> rollback.
        expect(find.text('Mark Watched'), findsOneWidget);
        await tester.tap(find.byKey(const Key('movie_post_play_watched_btn')));
        await tester.pump();
        expect(find.text('Watched'), findsOneWidget);
        watchedCompleter.completeError(Exception('db error'));
        await tester.pumpAndSettle();
        expect(find.text('Mark Watched'), findsOneWidget);

        await tester.tap(find.byKey(const Key('player_end_replay_btn')));
        await tester.tap(find.byKey(const Key('movie_post_play_dismiss_btn')));
        await tester.tap(find.byKey(const Key('player_end_exit_btn')));
        expect(replayCount, 1);
        expect(dismissCount, 1);
        expect(exitCount, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('skips similar recommendations for itemId <= 0 or isolated NSFW UID', (
      tester,
    ) async {
      var providerCalls = 0;
      await tester.pumpWidget(
        _wrapApp(
          Stack(
            children: [
              MoviePostPlayOverlay(
                title: 'Vault Clip',
                reason: MoviePostPlayTriggerReason.outroSegment,
                itemId: 77,
                itemUid: 'surfsave:abc',
                onReplay: () {},
                onDismiss: () {},
              ),
            ],
          ),
          overrides: [
            similarItemsProvider(77).overrideWith((_) async {
              providerCalls++;
              return [_movieItem(id: 200, title: 'Should Not Show')];
            }),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(providerCalls, 0);
      expect(find.byKey(const Key('player_end_overlay')), findsNothing);
      expect(find.byKey(const Key('movie_post_play_overlay')), findsOneWidget);
      expect(
        find.byKey(const Key('movie_post_play_similar_strip')),
        findsNothing,
      );

      await tester.pumpWidget(
        _wrapApp(
          Stack(
            children: [
              MoviePostPlayOverlay(
                title: 'Direct File',
                reason: MoviePostPlayTriggerReason.finalWindow,
                itemId: 0,
                itemUid: 'direct:/tmp/movie.mkv',
                onReplay: () {},
                onDismiss: () {},
              ),
            ],
          ),
          overrides: [
            similarItemsProvider(77).overrideWith((_) async {
              providerCalls++;
              return [_movieItem(id: 200, title: 'Should Not Show')];
            }),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('movie_post_play_similar_strip')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders localized 4-locale copy across en, zh-Hans, zh-Hant, ja', (
      tester,
    ) async {
      for (final (locale, expected) in [
        (const Locale('en'), 'Finished Watching'),
        (const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'), '观影完成'),
        (const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'), '觀影完成'),
        (const Locale('ja'), '視聴完了'),
      ]) {
        await tester.pumpWidget(
          _wrapApp(
            Stack(
              children: [
                MoviePostPlayOverlay(
                  title: 'Test Movie',
                  reason: MoviePostPlayTriggerReason.postCompletion,
                  onReplay: () {},
                  onDismiss: () {},
                ),
              ],
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(expected), findsOneWidget);
      }
    });

    testWidgets('zero overflow across viewports and Dark/OLED/Light themes', (
      tester,
    ) async {
      final similar = [
        _movieItem(id: 1, title: 'Interstellar', year: 2014),
        _movieItem(id: 2, title: 'Inception', year: 2010),
        _movieItem(id: 3, title: 'Tenet', year: 2020),
      ];
      for (final size in [
        const Size(360, 780),
        const Size(390, 844),
        const Size(720, 900),
        const Size(1440, 900),
      ]) {
        for (final (name, theme) in [
          ('dark', firaDarkTheme()),
          ('oled', firaDarkTheme(oled: true)),
          ('light', firaLightTheme()),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            _wrapApp(
              Stack(
                children: [
                  MoviePostPlayOverlay(
                    title: 'A Very Long Cinema Title for Layout Verification',
                    reason: MoviePostPlayTriggerReason.postCompletion,
                    itemId: 42,
                    itemUid: 'movie:42',
                    similarItems: similar,
                    onToggleFavorite: (_) async {},
                    onToggleWatched: (_) async {},
                    onSelectSimilar: (_) {},
                    onReplay: () {},
                    onDismiss: () {},
                    onExit: () {},
                  ),
                ],
              ),
              theme: theme,
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow or error at $size ($name)',
          );
        }
      }
    });
  });

  group('ChapterThumbnailFetchCoordinator & Visual Chapter Strip', () {
    test('enforces max 2 concurrent fetches, caches hits, swallows errors, and ignores post-dispose results', () async {
      final pending = <int, Completer<TrickplayPreviewFrame?>>{};
      final calls = <int>[];
      var active = 0;
      var maxObserved = 0;
      var notifications = 0;

      final coordinator = ChapterThumbnailFetchCoordinator(
        maxConcurrent: 2,
        onFrameUpdated: () => notifications++,
        loader: (pos) {
          final idx = pos.inMinutes;
          calls.add(idx);
          active++;
          if (active > maxObserved) maxObserved = active;
          final c = Completer<TrickplayPreviewFrame?>();
          pending[idx] = c;
          return c.future.whenComplete(() => active--);
        },
      );

      coordinator.request(0, Duration.zero);
      coordinator.request(1, const Duration(minutes: 1));
      coordinator.request(2, const Duration(minutes: 2));
      coordinator.request(3, const Duration(minutes: 3));

      expect(calls, [0, 1]);
      expect(coordinator.inFlightCount, 2);
      expect(maxObserved, 2);

      // Complete chapter 0 with image bytes; chapter 2 should start next.
      pending[0]!.complete(
        TrickplayPreviewFrame(position: Duration.zero, imageBytes: _kTinyPng),
      );
      await Future<void>.delayed(Duration.zero);
      expect(calls, [0, 1, 2]);
      expect(coordinator.frameFor(0)?.hasArtwork, isTrue);
      expect(notifications, 1);

      // Re-requesting cached index 0 must not re-invoke loader.
      coordinator.request(0, Duration.zero);
      expect(calls, [0, 1, 2]);

      // Complete chapter 1 with error; must be swallowed and chapter 3 starts.
      pending[1]!.completeError(StateError('decode failed'));
      await Future<void>.delayed(Duration.zero);
      expect(calls, [0, 1, 2, 3]);
      expect(coordinator.frameFor(1), isNull);

      // Dispose before chapters 2 & 3 resolve; late results must be ignored.
      coordinator.dispose();
      pending[2]!.complete(
        TrickplayPreviewFrame(
          position: const Duration(minutes: 2),
          imageBytes: _kTinyPng,
        ),
      );
      pending[3]!.completeError(StateError('cancelled'));
      await Future<void>.delayed(Duration.zero);
      expect(coordinator.frameFor(2), isNull);
      expect(notifications, 1);

      // Cached (0) and attempted-with-error (1) stay marked pending/attempted.
      expect(coordinator.isPendingOrAttempted(0), isTrue);
      expect(coordinator.isPendingOrAttempted(1), isTrue);
      expect(coordinator.isPendingOrAttempted(99), isFalse);
    });

    testWidgets(
      'showPlayerChaptersModal preserves active keys, displays thumbnails/fallbacks, toggles strip/grid, and seeks on tap',
      (tester) async {
        const chapters = [
          FiraPlayerChapter(index: 0, title: 'Opening', start: Duration.zero),
          FiraPlayerChapter(
            index: 1,
            title: 'Act I',
            start: Duration(minutes: 4),
          ),
          FiraPlayerChapter(
            index: 2,
            title: 'Finale',
            start: Duration(minutes: 18),
          ),
        ];
        Duration? sought;

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showPlayerChaptersModal(
                  ctx,
                  chapters: chapters,
                  currentPosition: const Duration(minutes: 6),
                  onSeek: (pos) => sought = pos,
                  onRequestThumbnail: (pos) async {
                    if (pos == const Duration(minutes: 4)) {
                      return TrickplayPreviewFrame(
                        position: pos,
                        imageBytes: _kTinyPng,
                      );
                    }
                    return null;
                  },
                ),
                child: const Text('Open Chapters'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Chapters'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('chapter_tile_0')), findsOneWidget);
        expect(find.byKey(const Key('chapter_tile_active_1')), findsOneWidget);
        expect(find.byKey(const Key('chapter_tile_2')), findsOneWidget);
        expect(find.byKey(const Key('chapter_active_pill_1')), findsOneWidget);
        expect(find.byType(Image), findsOneWidget);
        // Placeholder chapter number for missing thumbnails.
        expect(find.text('01'), findsOneWidget);
        expect(find.text('03'), findsOneWidget);

        // Toggle between strip and grid view.
        final toggleBtn = find.byKey(const Key('chapters_layout_toggle_btn'));
        expect(toggleBtn, findsOneWidget);
        await tester.tap(toggleBtn);
        await tester.pumpAndSettle();

        // Tap Finale chapter -> seeks and pops sheet.
        await tester.tap(find.byKey(const Key('chapter_tile_2')));
        await tester.pumpAndSettle();
        expect(sought, const Duration(minutes: 18));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('PlayerChaptersStripSheet zero overflow across viewports and themes', (
      tester,
    ) async {
      const chapters = [
        FiraPlayerChapter(index: 0, title: 'Opening Credits', start: Duration.zero),
        FiraPlayerChapter(
          index: 1,
          title: 'Desert Crossing',
          start: Duration(minutes: 12),
        ),
        FiraPlayerChapter(
          index: 2,
          title: 'Sandworm Ride',
          start: Duration(minutes: 45),
        ),
        FiraPlayerChapter(
          index: 3,
          title: 'Final Duel',
          start: Duration(minutes: 95),
        ),
      ];
      for (final size in [
        const Size(360, 780),
        const Size(390, 844),
        const Size(720, 900),
        const Size(1440, 900),
      ]) {
        for (final (name, theme) in [
          ('dark', firaDarkTheme()),
          ('oled', firaDarkTheme(oled: true)),
          ('light', firaLightTheme()),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            _wrapApp(
              PlayerChaptersStripSheet(
                chapters: chapters,
                currentPosition: const Duration(minutes: 15),
                onSeek: (_) {},
              ),
              theme: theme,
            ),
          );
          await tester.pumpAndSettle();
          expect(
            tester.takeException(),
            isNull,
            reason: 'Overflow or error at $size ($name)',
          );
        }
      }
    });

    test('resolveMoviePostPlayHostDecision covers episodic/locked/live EOF fallback and independent pre-end dismiss', () {
      const dur = Duration(minutes: 120);

      // Episodic / locked / live EOF falls back to PlayerEndOverlay.
      for (final (label, decision) in [
        (
          'episodic EOF',
          resolveMoviePostPlayHostDecision(
            hasNextInQueue: true,
            playbackEnded: true,
            position: dur,
            duration: dur,
            dismissedPreEnd: false,
            dismissedCompleted: false,
          ),
        ),
        (
          'locked EOF',
          resolveMoviePostPlayHostDecision(
            hasNextInQueue: false,
            playbackEnded: true,
            position: dur,
            duration: dur,
            dismissedPreEnd: false,
            dismissedCompleted: false,
            isLocked: true,
          ),
        ),
        (
          'live IPTV EOF',
          resolveMoviePostPlayHostDecision(
            hasNextInQueue: false,
            playbackEnded: true,
            position: dur,
            duration: dur,
            dismissedPreEnd: false,
            dismissedCompleted: false,
            isLiveIptv: true,
          ),
        ),
      ]) {
        expect(decision.showPostPlay, isFalse, reason: label);
        expect(decision.showFallbackEndOverlay, isTrue, reason: label);
      }

      // PiP and disc menu suppress even fallback end overlay.
      expect(
        resolveMoviePostPlayHostDecision(
          hasNextInQueue: true,
          playbackEnded: true,
          position: dur,
          duration: dur,
          dismissedPreEnd: false,
          dismissedCompleted: false,
          isInPipMode: true,
        ).showFallbackEndOverlay,
        isFalse,
      );

      // Pre-end dismissal does NOT suppress EOF completion card.
      final preEndDismissed = resolveMoviePostPlayHostDecision(
        hasNextInQueue: false,
        playbackEnded: false,
        position: dur - const Duration(seconds: 10),
        duration: dur,
        dismissedPreEnd: true,
        dismissedCompleted: false,
      );
      expect(preEndDismissed.showPostPlay, isFalse);
      expect(preEndDismissed.dismissedPreEnd, isTrue);

      final atEof = resolveMoviePostPlayHostDecision(
        hasNextInQueue: false,
        playbackEnded: true,
        position: dur,
        duration: dur,
        dismissedPreEnd: preEndDismissed.dismissedPreEnd,
        dismissedCompleted: preEndDismissed.dismissedCompleted,
      );
      expect(atEof.showPostPlay, isTrue);
      expect(atEof.reason, MoviePostPlayTriggerReason.postCompletion);
      expect(atEof.dismissedCompleted, isFalse);

      // Dismissing on completion hides it until playbackEnded resets to false.
      final dismissedAtEof = resolveMoviePostPlayHostDecision(
        hasNextInQueue: false,
        playbackEnded: true,
        position: dur,
        duration: dur,
        dismissedPreEnd: false,
        dismissedCompleted: true,
      );
      expect(dismissedAtEof.showPostPlay, isFalse);
      expect(dismissedAtEof.showFallbackEndOverlay, isFalse);

      final afterReplay = resolveMoviePostPlayHostDecision(
        hasNextInQueue: false,
        playbackEnded: false,
        position: Duration.zero,
        duration: dur,
        dismissedPreEnd: false,
        dismissedCompleted: dismissedAtEof.dismissedCompleted,
      );
      expect(afterReplay.dismissedCompleted, isFalse);
    });

    test('readableOnColor satisfies WCAG AA >= 4.5:1 on Dark and Light danger buttons', () {
      final darkFg = readableOnColor(FiraPalette.darkDanger);
      final lightFg = readableOnColor(FiraPalette.lightDanger);
      expect(
        wcagContrastRatio(darkFg, FiraPalette.darkDanger),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        wcagContrastRatio(lightFg, FiraPalette.lightDanger),
        greaterThanOrEqualTo(4.5),
      );
    });

    testWidgets('isSensitive skips similar recommendations even for normal movie UID', (
      tester,
    ) async {
      var calls = 0;
      await tester.pumpWidget(
        _wrapApp(
          Stack(
            children: [
              MoviePostPlayOverlay(
                title: 'Private Library Item',
                reason: MoviePostPlayTriggerReason.postCompletion,
                itemId: 88,
                itemUid: 'movie:88',
                isSensitive: true,
                onReplay: () {},
                onDismiss: () {},
              ),
            ],
          ),
          overrides: [
            similarItemsProvider(88).overrideWith((_) async {
              calls++;
              return [_movieItem(id: 300, title: 'Hidden')];
            }),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, 0);
      expect(
        find.byKey(const Key('movie_post_play_similar_strip')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
