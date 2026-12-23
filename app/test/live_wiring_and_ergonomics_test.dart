import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/person_detail_page.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_session_helpers.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

/// 1x1 transparent PNG bytes for testing real `Image.memory` Trickplay rendering.
final Uint8List _samplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _FakeFiraCoreService extends FiraCoreService {
  List<FiraMediaItem> nextUpItems = const [];
  List<FiraMediaItem> similarItems = const [];
  List<FiraMediaVersion> versions = const [];
  List<FiraItemCredit> credits = const [];
  FiraPersonDetail? personDetail;
  FiraTrickplayFrame? trickplayFrame;
  List<FiraIntroSegment> introSegments = const [];

  int? lastMarkedSeriesId;
  int? lastMarkedSeasonNo;
  bool? lastMarkedWatched;
  int? lastPersonDetailId;
  int? lastTrickplayItemId;
  int? lastTrickplayPosMs;
  bool savedManualIntro = false;
  bool appliedSeasonIntro = false;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 20}) async =>
      const [];

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 100,
    int offset = 0,
  }) async => const [];

  @override
  Future<List<FiraMediaItem>> listNextUpEpisodes({int limit = 12}) async =>
      nextUpItems;

  @override
  Future<List<FiraMediaItem>> listSimilarItems(
    int itemId, {
    int limit = 10,
  }) async => similarItems;

  @override
  Future<int> markSeriesOrSeasonWatched({
    required int seriesId,
    int? seasonNo,
    required bool watched,
  }) async {
    lastMarkedSeriesId = seriesId;
    lastMarkedSeasonNo = seasonNo;
    lastMarkedWatched = watched;
    return 2;
  }

  @override
  Future<List<FiraMediaVersion>> listItemVersions(int itemId) async => versions;

  @override
  Future<List<FiraItemCredit>> listItemCredits(int itemId) async => credits;

  @override
  Future<FiraPersonDetail?> getPersonDetail(int personId) async {
    lastPersonDetailId = personId;
    return personDetail;
  }

  @override
  Future<FiraTrickplayFrame?> getTrickplayFrameForItem(
    int itemId,
    int positionMs,
  ) async {
    lastTrickplayItemId = itemId;
    lastTrickplayPosMs = positionMs;
    return trickplayFrame;
  }

  @override
  Future<List<FiraIntroSegment>> getIntroSegmentsForItem(int itemId) async =>
      introSegments;

  @override
  Future<FiraIntroSegment?> saveManualIntroSegment({
    required int itemId,
    required String kind,
    required int startMs,
    required int endMs,
  }) async {
    savedManualIntro = true;
    return FiraIntroSegment(
      id: 1,
      itemStableId: 'ep:$itemId',
      kind: kind,
      startMs: startMs,
      endMs: endMs,
      source: 'manual',
      confidence: 1.0,
      updatedAt: 0,
    );
  }

  @override
  Future<List<FiraIntroSegment>> applySeasonIntroSegment({
    required int itemId,
    required String kind,
    required int startMs,
    required int endMs,
  }) async {
    appliedSeasonIntro = true;
    return [
      FiraIntroSegment(
        id: 1,
        itemStableId: 'ep:$itemId',
        kind: kind,
        startMs: startMs,
        endMs: endMs,
        source: 'manual',
        confidence: 1.0,
        updatedAt: 0,
      ),
    ];
  }
}

class _FakeFullscreenAdapter implements DesktopFullscreenAdapter {
  bool _fs = false;

  @override
  bool get isSupported => true;

  @override
  Future<bool> getFullScreen() async => _fs;

  @override
  Future<void> setFullScreen(bool fullscreen) async => _fs = fullscreen;
}

Widget _wrapWithCore(Widget child, _FakeFiraCoreService core) {
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(core)],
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
  group('Wave 7 Live FRB Wiring (Home & MediaDetail)', () {
    const sampleSeries = FiraMediaItem(
      id: 42,
      uid: 'series:frieren',
      kind: 'series',
      title: 'Frieren',
      year: 2023,
      overview: 'An elven mage reflects on time and friendship.',
      durationMs: 0,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 2,
    );

    const ep1 = FiraMediaItem(
      id: 4201,
      uid: 'ep:4201',
      kind: 'episode',
      title: 'The Journey Ends',
      seasonNo: 1,
      episodeNo: 1,
      durationMs: 1440000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    );

    const ep2 = FiraMediaItem(
      id: 4202,
      uid: 'ep:4202',
      kind: 'episode',
      title: 'It Did Not Have to Be Magic',
      seasonNo: 1,
      episodeNo: 2,
      durationMs: 1440000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    );

    const similarShow = FiraMediaItem(
      id: 88,
      uid: 'series:mushishi',
      kind: 'series',
      title: 'Mushishi',
      year: 2005,
      durationMs: 0,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 26,
    );

    testWidgets('HomePage wires live listNextUpEpisodes into Next Up shelf', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final core = _FakeFiraCoreService()..nextUpItems = const [ep2];
      await tester.pumpWidget(
        _wrapWithCore(
          Scaffold(
            body: HomePage(
              onOpenSources: () {},
              initialContinueWatching: const [],
              initialRecent: const [sampleSeries],
            ),
          ),
          core,
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Next Up'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Next Up'), findsOneWidget);
      expect(find.text('It Did Not Have to Be Magic'), findsWidgets);
      expect(find.text('S01E02'), findsOneWidget);
    });

    testWidgets(
      'MediaDetailPage wires live Versions, Similar Items, Mark Season Watched & Credits -> PersonDetailPage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final core = _FakeFiraCoreService()
          ..similarItems = const [similarShow]
          ..versions = const [
            FiraMediaVersion(
              itemId: 4201,
              fileId: 1,
              sourceId: 1,
              sourceName: 'Local NAS',
              sourceKind: 'smb',
              isLocal: false,
              isLanDirect: true,
              path: '/anime/frieren_4k_remux.mkv',
              versionLabel: '4K Remux',
              qualityScore: 980,
              container: 'mkv',
              resolution: '4K',
              hdrType: 'DV',
              videoCodec: 'hevc',
              sizeBytes: 18 * 1024 * 1024 * 1024,
              durationMs: 1440000,
            ),
            FiraMediaVersion(
              itemId: 4201,
              fileId: 2,
              sourceId: 1,
              sourceName: 'Local NAS',
              sourceKind: 'smb',
              isLocal: false,
              isLanDirect: true,
              path: '/anime/frieren_1080p.mkv',
              versionLabel: '1080p WEB-DL',
              qualityScore: 720,
              container: 'mkv',
              resolution: '1080p',
              hdrType: 'SDR',
              videoCodec: 'h264',
              sizeBytes: 2 * 1024 * 1024 * 1024,
              durationMs: 1440000,
            ),
          ]
          ..credits = const [
            FiraItemCredit(
              personId: 501,
              name: 'Keiichiro Saito',
              role: 'director',
              position: 0,
            ),
          ]
          ..personDetail = const FiraPersonDetail(
            id: 501,
            name: 'Keiichiro Saito',
            biography: 'Acclaimed anime director.',
            roles: ['director'],
            credits: [
              FiraPersonCreditItem(item: sampleSeries, role: 'director'),
            ],
          );

        await tester.pumpWidget(
          _wrapWithCore(
            const MediaDetailPage(
              initialItem: sampleSeries,
              initialDetail: FiraMediaDetail(
                summary: sampleSeries,
                episodes: [ep1, ep2],
              ),
            ),
            core,
          ),
        );
        await tester.pumpAndSettle();

        // 1. Multi-version picker chip rendered & interactive
        expect(find.byKey(const Key('preplay_version_chip')), findsOneWidget);
        expect(find.text('Version: 4K Remux'), findsOneWidget);
        await tester.tap(find.byKey(const Key('preplay_version_chip')));
        await tester.pumpAndSettle();
        expect(find.text('1080p WEB-DL'), findsOneWidget);
        await tester.tap(find.byKey(const Key('version_option_1')));
        await tester.pumpAndSettle();
        expect(find.text('Version: 1080p WEB-DL'), findsOneWidget);

        // 2. Mark Season Watched invokes live markSeriesOrSeasonWatched
        await tester.scrollUntilVisible(
          find.byKey(const Key('mark_season_watched_btn')),
          260,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byKey(const Key('mark_season_watched_btn')));
        await tester.pumpAndSettle();
        expect(core.lastMarkedSeriesId, 42);
        expect(core.lastMarkedSeasonNo, 1);
        expect(core.lastMarkedWatched, isTrue);

        // 3. More Like This renders live listSimilarItems
        await tester.scrollUntilVisible(
          find.text('More Like This'),
          260,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Mushishi'), findsWidgets);

        // 4. Cast & Crew live listItemCredits -> getPersonDetail -> PersonDetailPage
        await tester.scrollUntilVisible(
          find.text('Keiichiro Saito'),
          -260,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Keiichiro Saito'));
        await tester.pumpAndSettle();
        expect(core.lastPersonDetailId, 501);
        expect(find.byType(PersonDetailPage), findsOneWidget);
        expect(find.text('Acclaimed anime director.'), findsOneWidget);
      },
    );
  });

  group('Wave 7 Player Live Trickplay & Intro Persistence', () {
    test('createLiveTrickplayLoader maps BIF JPEG and WebVTT sprite frames', () async {
      final core = _FakeFiraCoreService()
        ..trickplayFrame = FiraTrickplayFrame(
          kind: 'bif',
          timestampMs: 42000,
          jpegBytes: _samplePngBytes,
        );
      final loader = createLiveTrickplayLoader(core: core, itemId: 77);
      final bif = await loader(const Duration(seconds: 42));
      expect(core.lastTrickplayItemId, 77);
      expect(core.lastTrickplayPosMs, 42000);
      expect(bif?.imageBytes, _samplePngBytes);

      core.trickplayFrame = const FiraTrickplayFrame(
        kind: 'sprite',
        timestampMs: 60000,
        imageUrl: 'http://127.0.0.1/sprite.jpg',
        x: 320,
        y: 180,
        w: 160,
        h: 90,
      );
      final sprite = await loader(const Duration(seconds: 60));
      expect(sprite?.hasSpriteCrop, isTrue);
      expect(sprite?.spriteX, 320);
      expect(sprite?.spriteW, 160);
    });

    testWidgets('SeekbarThumbnailBubble renders real MemoryImage bytes', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: Center(
              child: SeekbarThumbnailBubble(
                position: const Duration(minutes: 1, seconds: 23),
                frame: TrickplayPreviewFrame(
                  position: const Duration(minutes: 1, seconds: 23),
                  imageBytes: _samplePngBytes,
                  chapterTitle: 'Opening',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('01:23'), findsOneWidget);
      expect(find.text('Opening'), findsOneWidget);
    });

    test('loadMergedIntroSegments & persistManualIntroSegment wire Rust intro APIs', () async {
      final core = _FakeFiraCoreService()
        ..introSegments = const [
          FiraIntroSegment(
            id: 9,
            itemStableId: 'ep:101',
            kind: 'intro',
            startMs: 30000,
            endMs: 120000,
            source: 'manual',
            confidence: 1.0,
            updatedAt: 1,
          ),
        ];

      final merged = await loadMergedIntroSegments(
        core: core,
        itemId: 101,
        chapters: const [
          FiraPlayerChapter(index: 0, title: 'OP', start: Duration(seconds: 10)),
          FiraPlayerChapter(index: 1, title: 'Part A', start: Duration(seconds: 100)),
          FiraPlayerChapter(index: 2, title: 'ED', start: Duration(minutes: 22)),
        ],
        totalDuration: const Duration(minutes: 24),
      );
      // Persisted intro overrides chapter OP, while chapter ED is preserved
      final intro = merged.firstWhere((s) => s.kind == FiraSkipSegmentKind.intro);
      final outro = merged.firstWhere((s) => s.kind == FiraSkipSegmentKind.outro);
      expect(intro.start, const Duration(seconds: 30));
      expect(intro.end, const Duration(seconds: 120));
      expect(outro.start, const Duration(minutes: 22));

      await persistManualIntroSegment(
        core: core,
        itemId: 101,
        segment: const FiraSkipSegment(
          kind: FiraSkipSegmentKind.intro,
          title: 'OP (Manual)',
          start: Duration(seconds: 15),
          end: Duration(seconds: 105),
        ),
      );
      expect(core.savedManualIntro, isTrue);
      expect(core.appliedSeasonIntro, isTrue);
    });
  });

  group('Wave 7 Desktop Cinema Player Ergonomics', () {
    testWidgets(
      'Mouse wheel adjusts volume ±5% and mouse double-click toggles fullscreen without breaking touch',
      (tester) async {
        final wheelDeltas = <double>[];
        var fullscreenToggles = 0;
        var doubleTapPlayPause = 0;
        var singleTaps = 0;

        final posVN = ValueNotifier<Duration>(Duration.zero);
        final durVN = ValueNotifier<Duration>(const Duration(minutes: 10));
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: firaDarkTheme(),
            home: Scaffold(
              body: VideoPlayerGestureLayer(
                locked: false,
                volume: 50,
                brightness: 1.0,
                speed: 1.0,
                positionVN: posVN,
                durationVN: durVN,
                onHover: () {},
                onTapToggleOsd: () => singleTaps++,
                onRevealLockHint: () {},
                onSeekRelative: (_) {},
                onSeekCommit: (_) {},
                onDoubleTapPlayPause: () => doubleTapPlayPause++,
                onMouseWheelVolumeDelta: wheelDeltas.add,
                onDoubleClickToggleFullscreen: () => fullscreenToggles++,
                onBrightnessChanged: (_) {},
                onVolumeChanged: (_) {},
                onDragStateChanged: (_, _, _) {},
                onSpeedBoostChanged: (_, _) {},
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );

        final center = tester.getCenter(find.byType(VideoPlayerGestureLayer));

        // 1. Mouse wheel scroll up -> +5%, scroll down -> -5%
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, -120),
          ),
        );
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, 120),
          ),
        );
        await tester.pump();
        expect(wheelDeltas, [5.0, -5.0]);

        // 2. Mouse double-click toggles fullscreen (does NOT trigger play/pause)
        await tester.tapAt(center, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(center, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 350));
        expect(fullscreenToggles, 1);
        expect(doubleTapPlayPause, 0);

        // 3. Single mouse click still toggles OSD cleanly
        await tester.tapAt(center, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 350));
        expect(singleTaps, 1);

        // 4. Touch center double-tap still triggers play/pause
        await tester.tapAt(center, kind: PointerDeviceKind.touch);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(center, kind: PointerDeviceKind.touch);
        await tester.pump(const Duration(milliseconds: 350));
        expect(doubleTapPlayPause, 1);
      },
    );

    test('DesktopFullscreenController Esc exits fullscreen first and pops only when windowed', () async {
      final adapter = _FakeFullscreenAdapter();
      final ctrl = DesktopFullscreenController(adapter: adapter);

      expect(ctrl.isFullScreen, isFalse);
      expect(await ctrl.handleEscapeKey(), isFalse);

      expect(await ctrl.toggleFullScreen(), isTrue);
      expect(ctrl.isFullScreen, isTrue);

      // First Esc exits fullscreen and consumes the event
      expect(await ctrl.handleEscapeKey(), isTrue);
      expect(ctrl.isFullScreen, isFalse);

      // Second Esc when already windowed returns false -> page pops
      expect(await ctrl.handleEscapeKey(), isFalse);
    });

    test('PageUp/PageDown zap Live TV channels and F toggles fullscreen', () {
      var prevCh = 0;
      var nextCh = 0;
      var fsToggles = 0;

      void sendKey(LogicalKeyboardKey key) {
        final res = dispatchPlayerKeyShortcut(
          KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.pageUp,
            logicalKey: key,
            timeStamp: Duration.zero,
          ),
          locked: false,
          onToggleStatsHud: () {},
          onToggleLock: () {},
          onExit: () {},
          onRevealLockHint: () {},
          onPlayOrPause: () {},
          onSeekRelative: (_) {},
          onVolumeDelta: (_) {},
          onToggleMute: () {},
          onToggleDanmaku: () {},
          onSkipActiveSegment: () {},
          onNextEpisode: () {},
          onPreviousEpisode: () {},
          onCaptureScreenshot: () {},
          onStepSpeed: (_) {},
          onStepFrame: (_) {},
          onPreviousChannel: () => prevCh++,
          onNextChannel: () => nextCh++,
          onToggleFullscreen: () => fsToggles++,
        );
        expect(res, KeyEventResult.handled);
      }

      sendKey(LogicalKeyboardKey.pageUp);
      sendKey(LogicalKeyboardKey.pageDown);
      sendKey(LogicalKeyboardKey.keyF);
      sendKey(LogicalKeyboardKey.f11);

      expect(prevCh, 1);
      expect(nextCh, 1);
      expect(fsToggles, 2);
    });

    testWidgets('Transient HUD toast updates via ValueNotifier without parent rebuild', (
      tester,
    ) async {
      var parentBuilds = 0;
      final feedbackVN = ValueNotifier<FiraTransientFeedback?>(null);
      final posVN = ValueNotifier<Duration>(Duration.zero);
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 5));
      final bufVN = ValueNotifier<Duration>(Duration.zero);
      final bufferingVN = ValueNotifier<bool>(false);
      final telemetryVN = ValueNotifier<FiraLivePlaybackTelemetry>(
        const FiraLivePlaybackTelemetry(),
      );
      addTearDown(() {
        feedbackVN.dispose();
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
        bufferingVN.dispose();
        telemetryVN.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: Builder(
              builder: (_) {
                parentBuilds++;
                return VideoPlayerAuxOverlays(
                  topPad: 0,
                  target: FiraPlaybackTarget.directFile('/opt/demo.mp4'),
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
                  volume: 55,
                  brightness: 1.0,
                  videoWidth: 1920,
                  videoHeight: 1080,
                  videoParams: const VideoParams(),
                  activeTrack: const Track(),
                  skipSegments: const [],
                  queue: null,
                  autoNextSecondsLeft: null,
                  dragMode: FiraDragGestureMode.none,
                  seekOrigin: Duration.zero,
                  scrubPreviewPos: null,
                  transientFeedback: null,
                  transientFeedbackListenable: feedbackVN,
                  onSkipTo: (_) {},
                  onPlayNextEpisode: null,
                  onCancelAutoNext: () {},
                  onToggleStatsHud: () {},
                  onUnlockScreen: () {},
                );
              },
            ),
          ),
        ),
      );
      expect(parentBuilds, 1);
      expect(find.text('55%'), findsNothing);

      feedbackVN.value = buildVolumeFeedback(55);
      await tester.pump();
      expect(find.text('55%'), findsOneWidget);
      expect(parentBuilds, 1);
    });
  });
}
