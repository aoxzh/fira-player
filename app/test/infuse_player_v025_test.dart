import 'dart:io';
import 'dart:typed_data';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/live_thumbnail_preview.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  bool disableAnimations = false,
  Size mediaSize = const Size(1280, 720),
}) {
  return MediaQuery(
    data: MediaQueryData(
      size: mediaSize,
      disableAnimations: disableAnimations,
    ),
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: Scaffold(body: child),
    ),
  );
}

FiraMediaItem _sampleEpisode({
  int id = 2,
  String uid = 'ep-2',
  int? seasonNo = 1,
  int? episodeNo = 2,
  String title = 'The Journey Continues',
  int durationMs = 24 * 60 * 1000,
  String? backdropPath,
}) => FiraMediaItem(
  id: id,
  uid: uid,
  kind: 'episode',
  seasonNo: seasonNo,
  episodeNo: episodeNo,
  title: title,
  durationMs: durationMs,
  backdropPath: backdropPath,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

Uint8List _validSampleBmp() => encodeBgraToBmp24(
  bgraBytes: Uint8List(4 * 4 * 4)..fillRange(0, 64, 0xCC),
  width: 4,
  height: 4,
  stride: 16,
)!;

void main() {
  group('UpNextOverlay — Pure Trigger & Formatting Logic', () {
    test('formatUpNextEpisodeLabel formats SxxExx, Exx, deduplicated, and plain titles', () {
      expect(
        formatUpNextEpisodeLabel(_sampleEpisode(seasonNo: 1, episodeNo: 2, title: 'Pilot Part 2')),
        'S01E02 · Pilot Part 2',
      );
      expect(
        formatUpNextEpisodeLabel(_sampleEpisode(seasonNo: null, episodeNo: 5, title: 'Finale')),
        'E05 · Finale',
      );
      expect(
        formatUpNextEpisodeLabel(_sampleEpisode(seasonNo: 2, episodeNo: 10, title: 'S02E10 Already Prefixed')),
        'S02E10 Already Prefixed',
      );
      expect(
        formatUpNextEpisodeLabel(_sampleEpisode(seasonNo: null, episodeNo: null, title: 'Special OVA')),
        'Special OVA',
      );
    });

    test('evaluateUpNextTrigger respects final 30s window, outro chapters, and suppression gates', () {
      final nextEp = _sampleEpisode();
      const total = Duration(minutes: 24);

      // Well before final 30s -> hidden
      expect(
        evaluateUpNextTrigger(
          nextItem: nextEp,
          position: const Duration(minutes: 10),
          duration: total,
        ).shouldShow,
        isFalse,
      );

      // Inside final 30s (18s left) -> visible with finalWindow reason
      final finalWin = evaluateUpNextTrigger(
        nextItem: nextEp,
        position: const Duration(minutes: 23, seconds: 42),
        duration: total,
      );
      expect(finalWin.shouldShow, isTrue);
      expect(finalWin.reason, UpNextTriggerReason.finalWindow);
      expect(finalWin.countdownSeconds, 18);
      expect(finalWin.progress, closeTo(18 / 30, 0.01));

      // Entering Outro chapter earlier than final 30s -> visible with outroSegment
      const chapters = [
        FiraPlayerChapter(index: 0, title: 'Episode', start: Duration.zero),
        FiraPlayerChapter(
          index: 1,
          title: 'Ending Credits',
          start: Duration(minutes: 22, seconds: 30),
        ),
      ];
      final outroState = evaluateUpNextTrigger(
        nextItem: nextEp,
        position: const Duration(minutes: 22, seconds: 40),
        duration: total,
        chapters: chapters,
      );
      expect(outroState.shouldShow, isTrue);
      expect(outroState.reason, UpNextTriggerReason.outroSegment);

      // Suppression gates: dismissed, PiP, disc menu, locked, null nextItem
      for (final state in [
        evaluateUpNextTrigger(
          nextItem: null,
          position: const Duration(minutes: 23, seconds: 50),
          duration: total,
        ),
        evaluateUpNextTrigger(
          nextItem: nextEp,
          position: const Duration(minutes: 23, seconds: 50),
          duration: total,
          dismissed: true,
        ),
        evaluateUpNextTrigger(
          nextItem: nextEp,
          position: const Duration(minutes: 23, seconds: 50),
          duration: total,
          isInPipMode: true,
        ),
        evaluateUpNextTrigger(
          nextItem: nextEp,
          position: const Duration(minutes: 23, seconds: 50),
          duration: total,
          isDiscMenuActive: true,
        ),
        evaluateUpNextTrigger(
          nextItem: nextEp,
          position: const Duration(minutes: 23, seconds: 50),
          duration: total,
          isLocked: true,
        ),
      ]) {
        expect(state.shouldShow, isFalse);
      }
    });
  });

  group('UpNextOverlay — Widget Behavior, Lifecycle & Reduced Motion', () {
    testWidgets('shows during final 30s, triggers Play Now, and supports Chinese locale', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(const Duration(minutes: 20));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 24));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
      });

      var played = 0;
      var dismissed = 0;

      await tester.pumpWidget(
        _wrapApp(
          Align(
            alignment: Alignment.bottomRight,
            child: UpNextOverlay(
              positionListenable: posVN,
              durationListenable: durVN,
              nextItem: _sampleEpisode(seasonNo: 1, episodeNo: 3, title: 'Into the Void'),
              onPlayNow: () => played++,
              onDismiss: () => dismissed++,
            ),
          ),
          locale: const Locale('zh'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('up_next_overlay')), findsNothing);

      // Advance into final 30s window (20s remaining)
      posVN.value = const Duration(minutes: 23, seconds: 40);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('up_next_overlay')), findsOneWidget);
      expect(find.text('S01E03 · Into the Void'), findsOneWidget);
      expect(find.textContaining('即将播放下一集'), findsOneWidget);
      expect(find.text('立即播放'), findsOneWidget);
      expect(find.text('取消'), findsOneWidget);
      expect(find.byKey(const Key('up_next_thumbnail')), findsOneWidget);
      expect(find.byKey(const Key('up_next_countdown_bar')), findsOneWidget);

      await tester.tap(find.byKey(const Key('up_next_play_now_btn')));
      await tester.pump();
      expect(played, 1);
      expect(dismissed, 0);
    });

    testWidgets('respects dismiss for rest of current episode and hides on seek-back', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(
        const Duration(minutes: 23, seconds: 45),
      );
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 24));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
      });

      var dismissedCount = 0;

      await tester.pumpWidget(
        _wrapApp(
          Align(
            alignment: Alignment.bottomRight,
            child: UpNextOverlay(
              positionListenable: posVN,
              durationListenable: durVN,
              nextItem: _sampleEpisode(),
              onPlayNow: () {},
              onDismiss: () => dismissedCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('up_next_overlay')), findsOneWidget);

      // Seek back before final 30s -> overlay hides immediately
      posVN.value = const Duration(minutes: 22);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('up_next_overlay')), findsNothing);

      // Re-enter final 30s -> overlay reappears since not dismissed yet
      posVN.value = const Duration(minutes: 23, seconds: 50);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('up_next_overlay')), findsOneWidget);

      // Dismiss -> hides and stays hidden even as playback advances further
      await tester.tap(find.byKey(const Key('up_next_dismiss_btn')));
      await tester.pumpAndSettle();
      expect(dismissedCount, 1);
      expect(find.byKey(const Key('up_next_overlay')), findsNothing);

      posVN.value = const Duration(minutes: 23, seconds: 55);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('up_next_overlay')), findsNothing);
    });

    testWidgets('hides in PiP mode and Blu-ray disc menu active, settles under reduced motion', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(
        const Duration(minutes: 23, seconds: 48),
      );
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 24));
      final pipVN = ValueNotifier<bool>(false);
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        pipVN.dispose();
      });

      await tester.pumpWidget(
        _wrapApp(
          Align(
            alignment: Alignment.bottomRight,
            child: UpNextOverlay(
              positionListenable: posVN,
              durationListenable: durVN,
              isInPipModeListenable: pipVN,
              nextItem: _sampleEpisode(),
              onPlayNow: () {},
              onDismiss: () {},
            ),
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('up_next_overlay')), findsOneWidget);

      // Enter PiP -> hides immediately
      pipVN.value = true;
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('up_next_overlay')), findsNothing);

      // Exit PiP but activate Blu-ray disc menu -> stays hidden
      pipVN.value = false;
      await tester.pumpWidget(
        _wrapApp(
          Align(
            alignment: Alignment.bottomRight,
            child: UpNextOverlay(
              positionListenable: posVN,
              durationListenable: durVN,
              isInPipModeListenable: pipVN,
              isDiscMenuActive: true,
              nextItem: _sampleEpisode(),
              onPlayNow: () {},
              onDismiss: () {},
            ),
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('up_next_overlay')), findsNothing);
    });

    testWidgets('auto-advance countdown timer pauses cleanly, cancels on seek-back, and triggers at 0', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(
        const Duration(minutes: 23, seconds: 57),
      );
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 24));
      final playingVN = ValueNotifier<bool>(true);
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        playingVN.dispose();
      });

      var played = 0;

      await tester.pumpWidget(
        _wrapApp(
          Align(
            alignment: Alignment.bottomRight,
            child: UpNextOverlay(
              positionListenable: posVN,
              durationListenable: durVN,
              playingListenable: playingVN,
              nextItem: _sampleEpisode(),
              autoAdvanceOnCountdown: true,
              onPlayNow: () => played++,
              onDismiss: () {},
            ),
          ),
          disableAnimations: true,
        ),
      );
      await tester.pump();
      expect(find.text('UP NEXT · 3s'), findsOneWidget);

      // Tick 1 second -> 2s left
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('UP NEXT · 2s'), findsOneWidget);

      // Pause playback -> countdown freezes and does NOT advance
      playingVN.value = false;
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('UP NEXT · PAUSED'), findsOneWidget);
      expect(played, 0);

      // Seek back out of trigger window -> hides & cancels timer cleanly
      posVN.value = const Duration(minutes: 10);
      await tester.pump();
      expect(find.byKey(const Key('up_next_overlay')), findsNothing);

      // Re-enter at 2s left & resume -> ticks to 0 and fires onPlayNow once
      posVN.value = const Duration(minutes: 23, seconds: 58);
      playingVN.value = true;
      await tester.pump();
      expect(find.text('UP NEXT · 2s'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      expect(played, 1);
    });
  });

  group('PlayerSeekPreview — Math, Chapter Lookup & Edge Clamping', () {
    test('formatSeekPreviewTimestamp formats HH:MM:SS and MM:SS accurately', () {
      expect(
        formatSeekPreviewTimestamp(
          const Duration(hours: 1, minutes: 12, seconds: 34),
        ),
        '01:12:34',
      );
      expect(
        formatSeekPreviewTimestamp(const Duration(minutes: 3, seconds: 15)),
        '03:15',
      );
      expect(formatSeekPreviewTimestamp(Duration.zero), '00:00');
    });

    test('computeChapterTickMarks filters endpoints and computes fractions/passed flags', () {
      const chapters = [
        FiraPlayerChapter(index: 0, title: 'Start', start: Duration.zero),
        FiraPlayerChapter(index: 1, title: 'Act I', start: Duration(minutes: 5)),
        FiraPlayerChapter(index: 2, title: 'Act II', start: Duration(minutes: 15)),
        FiraPlayerChapter(index: 3, title: 'End', start: Duration(minutes: 20)),
      ];
      final maxMs = const Duration(minutes: 20).inMilliseconds.toDouble();
      final currentMs = const Duration(minutes: 10).inMilliseconds.toDouble();

      final ticks = computeChapterTickMarks(
        chapters: chapters,
        maxMs: maxMs,
        trackStartX: 24.0,
        trackWidth: 400.0,
        currentMs: currentMs,
      );

      expect(ticks.length, 2);
      expect(ticks[0].title, 'Act I');
      expect(ticks[0].fraction, closeTo(0.25, 0.001));
      expect(ticks[0].x, closeTo(124.0, 0.01));
      expect(ticks[0].isPassed, isTrue);

      expect(ticks[1].title, 'Act II');
      expect(ticks[1].fraction, closeTo(0.75, 0.001));
      expect(ticks[1].x, closeTo(324.0, 0.01));
      expect(ticks[1].isPassed, isFalse);
    });

    test('findActiveChapterForPosition resolves chapter even for unsorted lists', () {
      const unsorted = [
        FiraPlayerChapter(index: 2, title: 'Climax', start: Duration(minutes: 18)),
        FiraPlayerChapter(index: 0, title: 'Prologue', start: Duration.zero),
        FiraPlayerChapter(index: 1, title: 'Opening', start: Duration(minutes: 2)),
      ];
      expect(
        findActiveChapterForPosition(unsorted, const Duration(minutes: 1))?.title,
        'Prologue',
      );
      expect(
        findActiveChapterForPosition(unsorted, const Duration(minutes: 5))?.title,
        'Opening',
      );
      expect(
        findActiveChapterForPosition(unsorted, const Duration(minutes: 18))?.title,
        'Climax',
      );
      expect(findActiveChapterForPosition(const [], const Duration(minutes: 1)), isNull);
    });

    test('computeClampedPreviewBubbleLeft safely clamps near left, center, right, and narrow viewports', () {
      // Far left thumb -> clamped to edgePadding (8.0)
      expect(
        computeClampedPreviewBubbleLeft(
          thumbCenterX: 12,
          bubbleWidth: 176,
          availableWidth: 600,
          edgePadding: 8,
        ),
        8.0,
      );
      // Center thumb -> centered cleanly
      expect(
        computeClampedPreviewBubbleLeft(
          thumbCenterX: 300,
          bubbleWidth: 176,
          availableWidth: 600,
          edgePadding: 8,
        ),
        212.0,
      );
      // Far right thumb -> clamped to 600 - 176 - 8 = 416.0
      expect(
        computeClampedPreviewBubbleLeft(
          thumbCenterX: 590,
          bubbleWidth: 176,
          availableWidth: 600,
          edgePadding: 8,
        ),
        416.0,
      );
      // Narrower than bubble -> non-negative safe clamp
      expect(
        computeClampedPreviewBubbleLeft(
          thumbCenterX: 50,
          bubbleWidth: 176,
          availableWidth: 140,
          edgePadding: 8,
        ),
        0.0,
      );
    });
  });

  group('PlayerSeekPreview — Widget Rendering & OSD Integration', () {
    testWidgets('PlayerSeekPreviewBubble renders BIF image bytes, HH:MM:SS timestamp, chapter title, and fallback', (
      tester,
    ) async {
      final bmp = _validSampleBmp();

      // With BIF / Trickplay image bytes
      await tester.pumpWidget(
        _wrapApp(
          Center(
            child: PlayerSeekPreviewBubble(
              position: const Duration(hours: 1, minutes: 12, seconds: 34),
              chapterTitle: 'Final Battle',
              frame: TrickplayPreviewFrame(
                position: const Duration(hours: 1, minutes: 12, seconds: 34),
                imageBytes: bmp,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('seek_preview_bif_image')), findsOneWidget);
      expect(find.text('01:12:34'), findsOneWidget);
      expect(find.text('Final Battle'), findsOneWidget);

      // Without BIF image -> crisp cinema fallback backdrop
      await tester.pumpWidget(
        _wrapApp(
          const Center(
            child: PlayerSeekPreviewBubble(
              position: Duration(minutes: 4, seconds: 5),
              chapterTitle: 'Prologue',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('seek_preview_fallback_backdrop')),
        findsOneWidget,
      );
      expect(find.text('04:05'), findsOneWidget);
      expect(find.text('Prologue'), findsOneWidget);
    });

    testWidgets('VideoPlayerBottomBar renders chapter ticks and clamped hover preview bubble', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(const Duration(minutes: 2));
      final durVN = ValueNotifier<Duration>(const Duration(hours: 1, minutes: 30));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 10));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
      });

      const chapters = [
        FiraPlayerChapter(index: 0, title: 'Intro', start: Duration.zero),
        FiraPlayerChapter(index: 1, title: 'Act I', start: Duration(minutes: 15)),
        FiraPlayerChapter(index: 2, title: 'Act II', start: Duration(minutes: 45)),
      ];

      await tester.pumpWidget(
        _wrapApp(
          Align(
            alignment: Alignment.bottomCenter,
            child: VideoPlayerBottomBar(
              timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
              positionVN: posVN,
              durationVN: durVN,
              bufferVN: bufVN,
              playing: true,
              volume: 100,
              speed: 1.0,
              speedSteps: const [1.0, 2.0],
              chapters: chapters,
              onRequestTrickplayFrame: (pos) async => TrickplayPreviewFrame(
                position: pos,
                imageBytes: _validSampleBmp(),
              ),
              onSliderStart: () {},
              onSliderChange: (_) {},
              onSliderEnd: (_) {},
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

      // ChapterNotchTicksPainter is active on the track
      final customPaints = tester.widgetList<CustomPaint>(
        find.descendant(
          of: find.byType(ChapterSeekbarTrack),
          matching: find.byType(CustomPaint),
        ),
      );
      expect(
        customPaints.any((cp) => cp.painter is ChapterNotchTicksPainter),
        isTrue,
      );

      // Hover near far-right edge -> preview bubble stays clamped inside track bounds
      final trackRect = tester.getRect(find.byType(ChapterSeekbarTrack));
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      await gesture.moveTo(Offset(trackRect.right - 6, trackRect.center.dy));
      await tester.pumpAndSettle();

      final bubbleFinder = find.byKey(const Key('seekbar_thumbnail_bubble'));
      expect(bubbleFinder, findsOneWidget);
      final bubbleRect = tester.getRect(bubbleFinder);
      expect(bubbleRect.left, greaterThanOrEqualTo(trackRect.left - 1));
      expect(bubbleRect.right, lessThanOrEqualTo(trackRect.right + 1));
      expect(find.text('Act II'), findsOneWidget);
    });

    testWidgets('VideoPlayerAuxOverlays coordinates UpNextOverlay cleanly without colliding with IntroSkipOverlay', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(
        const Duration(minutes: 23, seconds: 42),
      );
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 24));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 24));
      final bufferingVN = ValueNotifier<bool>(false);
      final telemetryVN = ValueNotifier<FiraLivePlaybackTelemetry>(
        const FiraLivePlaybackTelemetry(),
      );
      final pipVN = ValueNotifier<bool>(false);
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
        bufferingVN.dispose();
        telemetryVN.dispose();
        pipVN.dispose();
      });

      final queue = FiraPlaybackQueue(
        items: [
          _sampleEpisode(id: 1, uid: 'ep-1', episodeNo: 1, title: 'First'),
          _sampleEpisode(id: 2, uid: 'ep-2', episodeNo: 2, title: 'Second'),
        ],
        currentIndex: 0,
      );

      const skipSegments = [
        FiraSkipSegment(
          kind: FiraSkipSegmentKind.outro,
          title: 'Ending',
          start: Duration(minutes: 23),
          end: Duration(minutes: 24),
        ),
      ];

      var playedNext = 0;

      await tester.pumpWidget(
        _wrapApp(
          VideoPlayerAuxOverlays(
            topPad: 0,
            target: FiraPlaybackTarget.directFile('/opt/show_s01e01.mkv'),
            bufferingVN: bufferingVN,
            positionVN: posVN,
            durationVN: durVN,
            bufferVN: bufVN,
            timelineListenable: posVN,
            telemetryVN: telemetryVN,
            locked: false,
            showLockHint: false,
            showStatsHud: false,
            speedBoostActive: false,
            boostSpeed: 2.0,
            speed: 1.0,
            volume: 100,
            brightness: 1.0,
            videoWidth: 1920,
            videoHeight: 1080,
            videoParams: const VideoParams(),
            activeTrack: const Track(),
            skipSegments: skipSegments,
            queue: queue,
            autoNextSecondsLeft: null,
            dragMode: FiraDragGestureMode.none,
            seekOrigin: Duration.zero,
            isInPipModeListenable: pipVN,
            onSkipTo: (_) {},
            onPlayNextEpisode: () => playedNext++,
            onCancelAutoNext: () {},
            onToggleStatsHud: () {},
            onUnlockScreen: () {},
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      // UpNextOverlay is shown and IntroSkipOverlay yields (zero collision)
      expect(find.byKey(const Key('up_next_overlay')), findsOneWidget);
      expect(find.byType(SkipSegmentCapsule), findsNothing);
      expect(find.text('S01E02 · Second'), findsOneWidget);

      await tester.tap(find.byKey(const Key('up_next_play_now_btn')));
      await tester.pump();
      expect(playedNext, 1);

      // Entering PiP hides UpNextOverlay immediately
      pipVN.value = true;
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('up_next_overlay')), findsNothing);
    });
  });

  group('Architecture & Token Hygiene for v0.25 Player UX Modules', () {
    test('up_next_overlay.dart and player_seek_preview.dart have zero hardcoded hex colors and zero .repeat() loops', () {
      for (final relPath in [
        'lib/src/features/player/up_next_overlay.dart',
        'lib/src/features/player/player_seek_preview.dart',
        'lib/src/features/player/player_seekbar_track.dart',
      ]) {
        final content = File(relPath).readAsStringSync();
        expect(
          RegExp(r'Color\(\s*0x[0-9A-Fa-f]+\s*\)').hasMatch(content),
          isFalse,
          reason: '$relPath must use tokens.dart instead of hardcoded hex colors',
        );
        expect(
          content.contains('.repeat('),
          isFalse,
          reason: '$relPath must not contain infinite .repeat() animations',
        );
      }
    });
  });
}
