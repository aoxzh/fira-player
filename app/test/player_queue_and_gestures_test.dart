import 'dart:convert';
import 'dart:math' as math;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/danmaku_engine.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_gesture_prefs.dart';
import 'package:fira_player/src/features/player/player_unified_drawer.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _MemorySettingsCore extends FiraCoreService {
  final Map<String, String> store = <String, String>{};

  @override
  Future<String?> getSetting(String key) async => store[key];

  @override
  Future<void> setSetting(String key, String value) async {
    store[key] = value;
  }
}

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  ThemeData? theme,
  FiraCoreService? core,
}) {
  return ProviderScope(
    overrides: [if (core != null) firaCoreProvider.overrideWithValue(core)],
    child: MaterialApp(
      locale: locale,
      theme: theme ?? firaDarkTheme(),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: Scaffold(backgroundColor: Colors.black, body: child),
    ),
  );
}

List<FiraMediaItem> _makeEpisodes(int count) => [
  for (var i = 1; i <= count; i++)
    FiraMediaItem(
      id: 200 + i,
      uid: 'ep:s01e0$i',
      kind: 'episode',
      parentId: 99,
      seasonNo: 1,
      episodeNo: i,
      title: 'Episode $i — Journey',
      durationMs: 1_440_000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    ),
];

void main() {
  group('1. FiraPlaybackQueue Shuffle/Unshuffle, Loop Modes, Move & Jump (IINA 1.5 #6171)', () {
    test('shuffle pins current item and unshuffle restores exact original order', () {
      final eps = _makeEpisodes(6);
      final q = FiraPlaybackQueue(items: eps, currentIndex: 2);
      expect(q.loopMode, FiraQueueLoopMode.off);
      expect(q.isShuffled, isFalse);
      expect(q.currentItem?.uid, 'ep:s01e03');

      final shuffled = q.toggleShuffle(random: math.Random(42));
      expect(shuffled.isShuffled, isTrue);
      expect(shuffled.currentIndex, 0);
      expect(shuffled.currentItem?.uid, 'ep:s01e03');
      expect(shuffled.items.length, 6);
      expect(
        shuffled.items.map((e) => e.uid).toSet(),
        eps.map((e) => e.uid).toSet(),
      );

      // Jump to a different item while shuffled, then unshuffle -> exact original order + active item tracked!
      final jumped = shuffled.jumpToIndex(3);
      final activeUid = jumped.currentItem!.uid;
      final restored = jumped.toggleShuffle();
      expect(restored.isShuffled, isFalse);
      expect(
        restored.items.map((e) => e.uid).toList(),
        eps.map((e) => e.uid).toList(),
      );
      expect(restored.currentItem?.uid, activeUid);
    });

    test('loop modes cycle off -> one -> all -> off and wrap cleanly', () {
      final eps = _makeEpisodes(3);
      final atEnd = FiraPlaybackQueue(items: eps, currentIndex: 2);
      expect(atEnd.hasNext, isFalse);
      expect(atEnd.resolveAutoNextIndex(), isNull);

      final loopOne = atEnd.cycleLoopMode();
      expect(loopOne.loopMode, FiraQueueLoopMode.one);
      expect(loopOne.resolveAutoNextIndex(), 2);

      final loopAll = loopOne.cycleLoopMode();
      expect(loopAll.loopMode, FiraQueueLoopMode.all);
      expect(loopAll.hasNext, isTrue);
      expect(loopAll.nextIndex, 0);
      expect(loopAll.resolveAutoNextIndex(), 0);

      final atStartAll = loopAll.jumpToIndex(0);
      expect(atStartAll.hasPrevious, isTrue);
      expect(atStartAll.previousIndex, 2);

      expect(loopAll.cycleLoopMode().loopMode, FiraQueueLoopMode.off);
    });

    test('moveItem reorders queue while tracking current playing item', () {
      final eps = _makeEpisodes(4);
      final q = FiraPlaybackQueue(items: eps, currentIndex: 1); // ep2 active

      // Move active ep2 from index 1 to index 3
      final movedActive = q.moveItem(1, 3);
      expect(movedActive.currentIndex, 3);
      expect(movedActive.currentItem?.uid, 'ep:s01e02');

      // Move ep1 (index 0) past active ep2 (now index 2 after moving ep4)
      final movedBefore = q.moveItem(0, 2);
      expect(movedBefore.currentItem?.uid, 'ep:s01e02');
      expect(movedBefore.currentIndex, 0);
    });

    testWidgets('PlayerQueueDrawer toggles shuffle, cycles loop, and jumps on 1-tap', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(440, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var queue = FiraPlaybackQueue(items: _makeEpisodes(5), currentIndex: 1);
      int? jumpedTo;

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (_, setState) => PlayerQueueDrawer(
              queue: queue,
              onJumpToIndex: (i) {
                jumpedTo = i;
                setState(() => queue = queue.jumpToIndex(i));
              },
              onToggleShuffle: () =>
                  setState(() => queue = queue.toggleShuffle(random: math.Random(7))),
              onCycleLoopMode: () =>
                  setState(() => queue = queue.cycleLoopMode()),
              onMoveItem: (o, n) =>
                  setState(() => queue = queue.moveItem(o, n)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('player_queue_drawer')), findsOneWidget);
      expect(find.text('2 / 5'), findsOneWidget);

      // Toggle Shuffle on
      await tester.tap(find.byKey(const Key('queue_shuffle_btn')));
      await tester.pumpAndSettle();
      expect(queue.isShuffled, isTrue);
      expect(find.text('1 / 5'), findsOneWidget);

      // Cycle Loop: Off -> One -> All
      await tester.tap(find.byKey(const Key('queue_loop_btn')));
      await tester.pumpAndSettle();
      expect(queue.loopMode, FiraQueueLoopMode.one);
      expect(find.text('Loop: One'), findsOneWidget);

      await tester.tap(find.byKey(const Key('queue_loop_btn')));
      await tester.pumpAndSettle();
      expect(queue.loopMode, FiraQueueLoopMode.all);
      expect(find.text('Loop: All'), findsOneWidget);

      // 1-tap jump to item index 3
      await tester.tap(find.byKey(const Key('queue_item_3')));
      await tester.pumpAndSettle();
      expect(jumpedTo, 3);
      expect(queue.currentIndex, 3);
      expect(tester.takeException(), isNull);
    });
  });

  group('2. PlayerGesturePrefs persistence, Drawer UI & Gesture Layer (mpvKt 2026)', () {
    test('persists exact JSON keys at player.gesture_prefs and emits hr-seek property', () async {
      final core = _MemorySettingsCore();
      const prefs = PlayerGesturePrefs(
        doubleTapSeekSec: 15,
        holdBoostSpeed: 2.5,
        preciseSeek: false,
        swipeVolumeMax: 200,
        screenshotIncludeSubtitles: false,
      );

      expect(prefs.toMpvProperties()['hr-seek'], 'no');
      expect(
        const PlayerGesturePrefs().toMpvProperties()['hr-seek'],
        'yes',
      );

      await prefs.save(core);
      expect(core.store.containsKey('player.gesture_prefs'), isTrue);
      final map =
          jsonDecode(core.store['player.gesture_prefs']!)
              as Map<String, dynamic>;
      expect(map, {
        'doubleTapSeekSec': 15,
        'holdBoostSpeed': 2.5,
        'preciseSeek': false,
        'swipeVolumeMax': 200,
        'screenshotIncludeSubtitles': false,
      });

      final loaded = await PlayerGesturePrefs.load(core);
      expect(loaded, equals(prefs));
    });

    testWidgets('PlayerUnifiedDrawer Playback tab exposes gesture, seek & screenshot controls', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var prefs = const PlayerGesturePrefs();
      var queueOpened = 0;

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (_, setState) => PlayerUnifiedDrawer(
              settings: const PlayerEngineSettings(),
              speed: 1.0,
              hasQueue: true,
              gesturePrefs: prefs,
              onGesturePrefsChanged: (next) => setState(() => prefs = next),
              onOpenQueue: () => queueOpened++,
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
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('drawer_gesture_seek_15s')));
      await tester.tap(find.byKey(const Key('drawer_gesture_seek_15s')));
      await tester.pumpAndSettle();
      expect(prefs.doubleTapSeekSec, 15);

      await tester.ensureVisible(find.byKey(const Key('drawer_gesture_boost_2.5x')));
      await tester.tap(find.byKey(const Key('drawer_gesture_boost_2.5x')));
      await tester.pumpAndSettle();
      expect(prefs.holdBoostSpeed, 2.5);

      await tester.ensureVisible(find.byKey(const Key('drawer_gesture_volmax_200')));
      await tester.tap(find.byKey(const Key('drawer_gesture_volmax_200')));
      await tester.pumpAndSettle();
      expect(prefs.swipeVolumeMax, 200);

      await tester.ensureVisible(
        find.byKey(const Key('drawer_gesture_precise_seek_switch')),
      );
      await tester.tap(find.byKey(const Key('drawer_gesture_precise_seek_switch')));
      await tester.pumpAndSettle();
      expect(prefs.preciseSeek, isFalse);

      await tester.ensureVisible(
        find.byKey(const Key('drawer_gesture_shot_subs_switch')),
      );
      await tester.tap(find.byKey(const Key('drawer_gesture_shot_subs_switch')));
      await tester.pumpAndSettle();
      expect(prefs.screenshotIncludeSubtitles, isFalse);

      await tester.ensureVisible(find.byKey(const Key('drawer_open_queue_chip')));
      await tester.tap(find.byKey(const Key('drawer_open_queue_chip')));
      await tester.pumpAndSettle();
      expect(queueOpened, 1);
    });

    testWidgets('VideoPlayerGestureLayer respects doubleTapSeekSec, holdBoostSpeed & swipeVolumeMax > 100', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final posVN = ValueNotifier(const Duration(minutes: 5));
      final durVN = ValueNotifier(const Duration(minutes: 30));
      final volVN = ValueNotifier(95.0);
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        volVN.dispose();
      });

      Duration? doubleTapSeek;
      double? boostedRate;
      double maxReportedVol = 95.0;

      await tester.pumpWidget(
        _wrapApp(
          VideoPlayerGestureLayer(
            volume: 95.0,
            brightness: 1.0,
            volumeVN: volVN,
            speed: 1.0,
            doubleTapSeekSec: 15,
            holdBoostSpeed: 2.5,
            swipeVolumeMax: 200.0,
            positionVN: posVN,
            durationVN: durVN,
            onHover: () {},
            onTapToggleOsd: () {},
            onRevealLockHint: () {},
            onSeekRelative: (d) => doubleTapSeek = d,
            onSeekCommit: (_) {},
            onDoubleTapPlayPause: () {},
            onBrightnessChanged: (_) {},
            onVolumeChanged: (v) {
              volVN.value = v;
              if (v > maxReportedVol) maxReportedVol = v;
            },
            onDragStateChanged: (_, _, _) {},
            onSpeedBoostChanged: (active, rate) {
              if (active) boostedRate = rate;
            },
            child: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Double-tap on right edge -> +15s
      const rightTap = Offset(720, 300);
      await tester.tapAt(rightTap, kind: PointerDeviceKind.touch);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(rightTap, kind: PointerDeviceKind.touch);
      await tester.pump(const Duration(milliseconds: 350));
      expect(doubleTapSeek, const Duration(seconds: 15));

      // Long press -> 2.5x boost
      final hold = await tester.startGesture(
        const Offset(400, 300),
        kind: PointerDeviceKind.touch,
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(boostedRate, 2.5);
      await hold.up();
      await tester.pump();

      // Vertical swipe up on right half lifts volume smoothly past 100% up toward 200%.
      await tester.dragFrom(
        const Offset(650, 460),
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      expect(maxReportedVol, greaterThan(110.0));
      expect(maxReportedVol, lessThanOrEqualTo(200.0));
    });
  });

  group('3. Speed-Scaled Remaining + Finish Clock (mpvKt #323) & O-Key Time HUD Pill (IINA #5694)', () {
    test('scales remaining duration and wall-clock finish time by playback speed', () {
      const pos = Duration(minutes: 53, seconds: 55);
      const dur = Duration(hours: 1, minutes: 42, seconds: 10);
      // 48:15 remaining at 1.0x -> 24:08 at 2.0x!
      expect(formatSpeedScaledRemaining(pos, dur, speed: 1.0), '-48:15');
      expect(formatSpeedScaledRemaining(pos, dur, speed: 2.0), '-24:08');

      final fixedNow = DateTime(2026, 12, 25, 20, 0, 0);
      expect(
        formatPlayerFinishClock(
          pos,
          dur,
          speed: 2.0,
          now: fixedNow,
          locale: const Locale('en'),
        ),
        'Ends 20:24',
      );
      expect(
        formatPlayerFinishClock(
          pos,
          dur,
          speed: 2.0,
          now: fixedNow,
          locale: const Locale('zh'),
        ),
        '结束 20:24',
      );
      expect(
        formatPlayerFinishClock(
          pos,
          dur,
          speed: 2.0,
          now: fixedNow,
          locale: const Locale('ja'),
        ),
        '終了 20:24',
      );
    });

    testWidgets('OsdDurationToggleLabel cycles Total -> Speed-Scaled Remaining -> Ends HH:MM', (
      tester,
    ) async {
      final fixedClock = DateTime(2026, 12, 25, 20, 0, 0);
      await tester.pumpWidget(
        _wrapApp(
          Center(
            child: OsdDurationToggleLabel(
              position: const Duration(minutes: 53, seconds: 55),
              duration: const Duration(hours: 1, minutes: 42, seconds: 10),
              speed: 2.0,
              clock: () => fixedClock,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1:42:10'), findsOneWidget);

      await tester.tap(find.byKey(const Key('osd_duration_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.text('-24:08'), findsOneWidget);

      await tester.tap(find.byKey(const Key('osd_duration_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Ends 20:24'), findsOneWidget);

      await tester.tap(find.byKey(const Key('osd_duration_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.text('1:42:10'), findsOneWidget);
    });

    testWidgets('PlayerTimeHudFlashPill renders speed-scaled remaining, finish clock & active chapter', (
      tester,
    ) async {
      final fixedClock = DateTime(2026, 12, 25, 20, 0, 0);
      const chapters = [
        FiraPlayerChapter(index: 0, title: 'Opening', start: Duration.zero),
        FiraPlayerChapter(
          index: 1,
          title: 'Baseline Test',
          start: Duration(minutes: 20),
        ),
      ];
      await tester.pumpWidget(
        _wrapApp(
          Center(
            child: PlayerTimeHudFlashPill(
              position: const Duration(minutes: 53, seconds: 55),
              duration: const Duration(hours: 1, minutes: 42, seconds: 10),
              speed: 2.0,
              chapters: chapters,
              clock: () => fixedClock,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('player_time_hud_flash_pill')), findsOneWidget);
      expect(find.text('53:55'), findsOneWidget);
      expect(find.text('-24:08'), findsOneWidget);
      expect(find.text('Ends 20:24'), findsOneWidget);
      expect(find.text('2/2 · Baseline Test'), findsOneWidget);
      expect(find.text('2.0×'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('4. Speed-Aware Danmaku (Kazumi 2.5.0 parity)', () {
    test('scales media travel duration by playbackSpeed so real-time visual glide stays constant', () {
      expect(computeSpeedAwareDanmakuDurationSec(8.0, 1.0), closeTo(8.0, 0.001));
      expect(computeSpeedAwareDanmakuDurationSec(8.0, 1.5), closeTo(12.0, 0.001));
      expect(computeSpeedAwareDanmakuDurationSec(8.0, 2.0), closeTo(16.0, 0.001));

      // After 2 real wall-clock seconds:
      // - At 1.0x, media time advanced 2.0s -> progress = 2.0 / 8.0 = 0.25
      // - At 2.0x, media time advanced 4.0s -> progress = 4.0 / 16.0 = 0.25 (identical visual speed!)
      final prog1x = computeDanmakuRollingProgress(
        nowSec: 12.0,
        itemTimeSec: 10.0,
        baseDurationSec: 8.0,
        playbackSpeed: 1.0,
      );
      final prog2x = computeDanmakuRollingProgress(
        nowSec: 14.0,
        itemTimeSec: 10.0,
        baseDurationSec: 8.0,
        playbackSpeed: 2.0,
      );
      expect(prog1x, closeTo(0.25, 0.001));
      expect(prog2x, closeTo(prog1x, 0.001));
    });

    testWidgets('DanmakuOverlay paints cleanly at 2.0x playback speed', (
      tester,
    ) async {
      final posVN = ValueNotifier(const Duration(seconds: 14));
      addTearDown(posVN.dispose);

      await tester.pumpWidget(
        _wrapApp(
          DanmakuOverlay(
            items: const [
              DanmakuItem(
                timeSec: 10.0,
                text: 'Speed-aware danmaku test!',
                color: Colors.white,
              ),
            ],
            positionListenable: posVN,
            config: const DanmakuConfig(enabled: true, durationSec: 8.0),
            playbackSpeed: 2.0,
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(DanmakuOverlay), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
