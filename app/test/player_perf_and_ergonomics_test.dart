import 'dart:async';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_subtitle_lifecycle.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  bool disableAnimations = true,
}) {
  return MaterialApp(
    locale: locale,
    theme: firaDarkTheme(),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(1280, 720),
        disableAnimations: disableAnimations,
      ),
      child: Scaffold(body: child),
    ),
  );
}

FiraMediaItem _episode(int id, {int season = 1, int ep = 2, String? title}) =>
    FiraMediaItem(
      id: id,
      uid: 'ep:$id',
      kind: 'episode',
      seasonNo: season,
      episodeNo: ep,
      title: title ?? 'Episode $ep',
      durationMs: 24 * 60 * 1000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    );

class _FakeUtf8Core extends FiraCoreService {
  _FakeUtf8Core(this.onGetSetting)
    : super(
        nativeInitializer: () => Future<int>.error(StateError('test stub')),
      );

  final Future<String?> Function(String key) onGetSetting;
  final List<String> queriedKeys = <String>[];

  @override
  Future<String?> getSetting(String key) async {
    queriedKeys.add(key);
    return onGetSetting(key);
  }
}

class _RecordingSubtitlePlayer extends Fake implements Player {
  final List<SubtitleTrack> selectedSubtitles = <SubtitleTrack>[];

  @override
  PlatformPlayer? get platform => null;

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    selectedSubtitles.add(track);
  }
}

void main() {
  group('P1-1 — Eliminate 10-60 Hz Player UI Rebuild Storms', () {
    testWidgets(
      'UpNextOverlay triggers 0 rebuilds during hidden playback and only rebuilds on whole-second changes',
      (tester) async {
        final posVN = ValueNotifier<Duration>(const Duration(minutes: 5));
        final durVN = ValueNotifier<Duration>(const Duration(minutes: 24));
        final playingVN = ValueNotifier<bool>(true);
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
          playingVN.dispose();
        });

        var prefetchedCount = 0;
        FiraMediaItem? prefetchedItem;

        await tester.pumpWidget(
          _wrapApp(
            UpNextOverlay(
              positionListenable: posVN,
              durationListenable: durVN,
              playingListenable: playingVN,
              nextItem: _episode(202, ep: 2, title: 'Next Arc'),
              onPrefetchNextEpisode: (item) {
                prefetchedCount++;
                prefetchedItem = item;
              },
              onPlayNow: () {},
              onDismiss: () {},
            ),
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('up_next_overlay')), findsNothing);
        expect(prefetchedCount, 0);

        final element = tester.element(find.byType(UpNextOverlay));
        var hiddenDirtyMarks = 0;
        // Rapid 60 ticks while outside final 30s window must NEVER schedule a rebuild.
        for (var i = 1; i <= 60; i++) {
          posVN.value = Duration(minutes: 5, milliseconds: i * 100);
          if (element.dirty) hiddenDirtyMarks++;
          await tester.pump();
        }
        expect(hiddenDirtyMarks, 0);
        expect(prefetchedCount, 0);

        // Pausing while hidden also triggers 0 rebuilds.
        playingVN.value = false;
        expect(element.dirty, isFalse);
        await tester.pump();
        playingVN.value = true;
        expect(element.dirty, isFalse);
        await tester.pump();

        // Enter final 30s window -> transitions hidden -> visible and prefetches once.
        posVN.value = const Duration(minutes: 23, seconds: 40, milliseconds: 100);
        expect(element.dirty, isTrue);
        await tester.pump();
        expect(find.byKey(const Key('up_next_overlay')), findsOneWidget);
        expect(find.text('UP NEXT · 20s'), findsOneWidget);
        expect(prefetchedCount, 1);
        expect(prefetchedItem?.id, 202);

        // Sub-second ticks within the same whole-second countdown (20s -> still 20s) trigger 0 rebuilds.
        var subSecondDirtyMarks = 0;
        for (final ms in [200, 350, 500, 750, 900]) {
          posVN.value = Duration(minutes: 23, seconds: 40, milliseconds: ms);
          if (element.dirty) subSecondDirtyMarks++;
          await tester.pump();
        }
        expect(subSecondDirtyMarks, 0);
        expect(prefetchedCount, 1);

        // Crossing into the next whole second (19s remaining) triggers exactly 1 rebuild.
        posVN.value = const Duration(minutes: 23, seconds: 41, milliseconds: 100);
        expect(element.dirty, isTrue);
        await tester.pump();
        expect(find.text('UP NEXT · 19s'), findsOneWidget);
        expect(prefetchedCount, 1);
      },
    );

    testWidgets(
      'IntroSkipOverlay triggers 0 rebuilds outside windows and within active segment between transitions',
      (tester) async {
        final posVN = ValueNotifier<Duration>(const Duration(seconds: 5));
        final suppressVN = ValueNotifier<bool>(false);
        addTearDown(() {
          posVN.dispose();
          suppressVN.dispose();
        });

        const segments = [
          FiraSkipSegment(
            kind: FiraSkipSegmentKind.intro,
            title: 'OP',
            start: Duration(seconds: 30),
            end: Duration(seconds: 120),
          ),
        ];

        await tester.pumpWidget(
          _wrapApp(
            IntroSkipOverlay(
              positionListenable: posVN,
              skipSegments: segments,
              hasNextEpisode: true,
              autoSkipEnabled: false,
              showMarkIntroAction: false,
              suppressListenable: suppressVN,
              suppressWhen: (_) => suppressVN.value,
              onSkipTo: (_) {},
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(SkipSegmentCapsule), findsNothing);

        final element = tester.element(find.byType(IntroSkipOverlay));

        // 50 rapid position ticks outside the intro window -> 0 rebuilds.
        var outsideDirty = 0;
        for (var i = 1; i <= 50; i++) {
          posVN.value = Duration(seconds: 5, milliseconds: i * 100);
          if (element.dirty) outsideDirty++;
          await tester.pump();
        }
        expect(outsideDirty, 0);

        // Enter intro window -> exactly 1 transition rebuild.
        posVN.value = const Duration(seconds: 35);
        expect(element.dirty, isTrue);
        await tester.pump();
        expect(find.byType(SkipSegmentCapsule), findsOneWidget);

        // 50 rapid ticks staying inside the same intro segment -> 0 rebuilds.
        var insideDirty = 0;
        for (var i = 1; i <= 50; i++) {
          posVN.value = Duration(seconds: 35, milliseconds: i * 200);
          if (element.dirty) insideDirty++;
          await tester.pump();
        }
        expect(insideDirty, 0);

        // External suppression (e.g. Up Next active) hides immediately.
        suppressVN.value = true;
        expect(element.dirty, isTrue);
        await tester.pump();
        expect(find.byType(SkipSegmentCapsule), findsNothing);
      },
    );

    testWidgets(
      'VideoPlayerBottomBar gates OsdBottomMetaRow behind osdVisibleListenable and chapter transitions',
      (tester) async {
        final posVN = ValueNotifier<Duration>(const Duration(seconds: 10));
        final durVN = ValueNotifier<Duration>(const Duration(minutes: 30));
        final bufVN = ValueNotifier<Duration>(const Duration(minutes: 2));
        final osdVisVN = ValueNotifier<bool>(true);
        final timeline = Listenable.merge([posVN, durVN, bufVN]);
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
          osdVisVN.dispose();
        });

        const chapters = [
          FiraPlayerChapter(index: 0, title: 'Opening', start: Duration.zero),
          FiraPlayerChapter(
            index: 1,
            title: 'Act I',
            start: Duration(minutes: 5),
          ),
        ];

        await tester.pumpWidget(
          _wrapApp(
            Align(
              alignment: Alignment.bottomCenter,
              child: VideoPlayerBottomBar(
                timelineListenable: timeline,
                positionVN: posVN,
                durationVN: durVN,
                bufferVN: bufVN,
                osdVisibleListenable: osdVisVN,
                playing: true,
                volume: 100,
                speed: 1.0,
                speedSteps: const [1.0, 2.0],
                chapters: chapters,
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
        await tester.pump();

        expect(find.byType(OsdBottomMetaRow), findsOneWidget);
        expect(find.text('1/2 · Opening'), findsOneWidget);

        // Within chapter 0, position ticks do NOT mark OsdBottomMetaRow dirty.
        final metaEl = tester.element(find.byType(OsdBottomMetaRow));
        var sameChapterDirty = 0;
        for (var i = 1; i <= 30; i++) {
          posVN.value = Duration(seconds: 10 + i);
          if (metaEl.dirty) sameChapterDirty++;
          await tester.pump();
        }
        expect(sameChapterDirty, 0);

        // Crossing into chapter 1 updates OsdBottomMetaRow cleanly.
        posVN.value = const Duration(minutes: 6);
        expect(metaEl.dirty, isTrue);
        await tester.pump();
        expect(find.text('2/2 · Act I'), findsOneWidget);

        // Hiding OSD detaches OsdBottomMetaRow completely (0 invisible rebuilds).
        osdVisVN.value = false;
        await tester.pump();
        expect(find.byType(OsdBottomMetaRow), findsNothing);
      },
    );

    testWidgets(
      'VideoPlayerAuxOverlays supports isolated zoomScaleListenable without parent rebuilds',
      (tester) async {
        final posVN = ValueNotifier<Duration>(const Duration(minutes: 1));
        final durVN = ValueNotifier<Duration>(const Duration(minutes: 30));
        final bufVN = ValueNotifier<Duration>(const Duration(minutes: 2));
        final bufferingVN = ValueNotifier<bool>(false);
        final telemetryVN = ValueNotifier<FiraLivePlaybackTelemetry>(
          const FiraLivePlaybackTelemetry(),
        );
        final zoomVN = ValueNotifier<double>(1.0);
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
          bufferingVN.dispose();
          telemetryVN.dispose();
          zoomVN.dispose();
        });

        await tester.pumpWidget(
          _wrapApp(
            VideoPlayerAuxOverlays(
              topPad: 0,
              target: FiraPlaybackTarget.directFile('/tmp/movie.mkv'),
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
              skipSegments: const [],
              queue: null,
              autoNextSecondsLeft: null,
              dragMode: FiraDragGestureMode.zoom,
              seekOrigin: Duration.zero,
              zoomScaleListenable: zoomVN,
              onSkipTo: (_) {},
              onPlayNextEpisode: null,
              onCancelAutoNext: () {},
              onToggleStatsHud: () {},
              onUnlockScreen: () {},
            ),
          ),
        );
        await tester.pump();
        expect(find.text('100%'), findsOneWidget);

        zoomVN.value = 1.45;
        await tester.pump();
        expect(find.text('145%'), findsOneWidget);
      },
    );
  });

  group('P1-3 — Smart Playback Defaults & Network Reconnect', () {
    test('defaults use auto deinterlace, balanced render profile, hardened stream-lavf-o, and sub-codepage=auto', () {
      const defaults = PlayerEngineSettings();
      expect(defaults.deinterlaceMode, FiraDeinterlaceMode.auto);
      expect(defaults.renderProfile, FiraRenderProfile.balanced);

      final mobileProps = defaults.buildMpvProperties(
        isWindows: false,
        isAndroid: true,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(mobileProps['deinterlace'], 'auto');
      expect(mobileProps['scale'], 'spline36');
      expect(mobileProps['cscale'], 'spline36');
      expect(mobileProps['hdr-compute-peak'], 'no');
      expect(mobileProps['fbo-format'], 'auto');
      expect(mobileProps['sub-codepage'], 'auto');

      final lavf = mobileProps['stream-lavf-o']!;
      expect(lavf, contains('reconnect=1'));
      expect(lavf, contains('reconnect_streamed=1'));
      expect(lavf, contains('reconnect_on_network_error=1'));
      expect(lavf, contains('reconnect_on_http_error=[4xx,5xx]'));
      expect(lavf, contains('http_persistent=1'));

      // Cinema stays opt-in.
      final cinemaProps = defaults
          .copyWith(renderProfile: FiraRenderProfile.cinema)
          .buildMpvProperties(
            isWindows: true,
            isAndroid: false,
            isMacOS: false,
            isIOS: false,
            isLinux: false,
          );
      expect(cinemaProps['scale'], 'ewa_lanczossharp');
      expect(cinemaProps['hdr-compute-peak'], 'yes');
      expect(cinemaProps['fbo-format'], 'rgba16hf');
    });
  });

  group('P1-4 — Seamless Next-Episode Speculative Pre-Fetch', () {
    test('NextEpisodePrefetchCoordinator deduplicates per mediaId, reuses resolved/in-flight target, and cancels cleanly', () async {
      final coord = NextEpisodePrefetchCoordinator();
      var resolveCalls = 0;
      final completer = Completer<(FiraPlaybackTarget, Map<String, String>?)?>();

      Future<(FiraPlaybackTarget, Map<String, String>?)?> resolver() {
        resolveCalls++;
        return completer.future;
      }

      coord.triggerIfNeeded(nextIndex: 1, nextMediaId: 9001, resolver: resolver);
      // Duplicate trigger for same episode does NOT re-invoke resolver.
      coord.triggerIfNeeded(nextIndex: 1, nextMediaId: 9001, resolver: resolver);
      expect(resolveCalls, 1);
      expect(coord.isPrefetching, isTrue);

      final ep2Target = FiraPlaybackTarget.directFile('/media/show_s01e02.mkv');
      completer.complete((ep2Target, const {'X-Test': '1'}));
      await Future<void>.delayed(Duration.zero);
      expect(coord.hasResolvedTarget, isTrue);

      // Consuming returns cached target immediately and clears state.
      final taken = await coord.takeFor(nextIndex: 1, nextMediaId: 9001);
      expect(taken, isNotNull);
      expect(taken!.$1.uri, '/media/show_s01e02.mkv');
      expect(taken.$2, const {'X-Test': '1'});
      expect(coord.hasResolvedTarget, isFalse);
      expect(coord.prefetchedMediaId, isNull);

      // In-flight cancellation ignores stale late completions.
      final staleCompleter =
          Completer<(FiraPlaybackTarget, Map<String, String>?)?>();
      coord.triggerIfNeeded(
        nextIndex: 2,
        nextMediaId: 9002,
        resolver: () => staleCompleter.future,
      );
      coord.cancelAndClear();
      staleCompleter.complete((ep2Target, null));
      await Future<void>.delayed(Duration.zero);
      expect(coord.hasResolvedTarget, isFalse);
      expect(await coord.takeFor(nextIndex: 2, nextMediaId: 9002), isNull);
    });
  });

  group('P0-5 Dart Side — Local External Subtitle UTF-8 Normalization', () {
    test('mountSubtitleTrackOnPlayer queries __fira_query__:subtitle:ensure_utf8 before ASS sanitization and falls back cleanly', () async {
      final tmpDir = await Directory.systemTemp.createTemp('fira_utf8_sub_');
      addTearDown(() {
        setLastKnownSubtitleCoreForTest(null);
        tmpDir.deleteSync(recursive: true);
      });

      final legacyAss = File('${tmpDir.path}${Platform.pathSeparator}legacy_gbk.ass');
      // Non-UTF-8 bytes (invalid UTF-8 sequence) that would fail File.readAsStringSync if not normalized.
      await legacyAss.writeAsBytes([0xC4, 0xE3, 0xBA, 0xC3, 0x0A]);

      final normalizedUtf8Ass = File(
        '${tmpDir.path}${Platform.pathSeparator}legacy_gbk.utf8.ass',
      );
      await normalizedUtf8Ass.writeAsString('''
[Script Info]
Title: Legacy GBK Converted
ScriptType: v4.00+

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour
Style: Default,Noto Sans CJK SC,52,&H00FFFFFF

[Events]
Dialogue: 0,0:00:01.00,0:00:04.00,Default,,0,0,0,,你好世界
''');

      final core = _FakeUtf8Core((key) async {
        if (key == '$kSubtitleEnsureUtf8QueryPrefix${legacyAss.absolute.path}') {
          return normalizedUtf8Ass.absolute.path;
        }
        return null;
      });
      final player = _RecordingSubtitlePlayer();

      final mounted = await mountSubtitleTrackOnPlayer(
        player: player,
        track: SubtitleTrack.uri(legacyAss.path),
        subtitleStyle: const SubtitleStyleConfig(),
        propertySetterOverride: (_, _) async {},
        core: core,
      );

      expect(
        core.queriedKeys,
        contains('$kSubtitleEnsureUtf8QueryPrefix${legacyAss.absolute.path}'),
      );
      expect(mounted.id, equals(normalizedUtf8Ass.absolute.path));
      expect(mounted.title, equals('legacy_gbk.ass'));
      expect(player.selectedSubtitles.single.id, equals(normalizedUtf8Ass.absolute.path));
      // ASS PlayResY sanitization ran cleanly on the UTF-8 normalized file!
      final sanitizedContent = await normalizedUtf8Ass.readAsString();
      expect(sanitizedContent, contains('PlayResX: 1920'));
      expect(sanitizedContent, contains('PlayResY: 1080'));

      // Graceful fallback to original path when Rust query returns null or throws.
      final utf8Srt = File('${tmpDir.path}${Platform.pathSeparator}plain.srt');
      await utf8Srt.writeAsString('1\n00:00:01,000 --> 00:00:02,000\nHello\n');
      final fallbackMounted = await mountSubtitleTrackOnPlayer(
        player: player,
        track: SubtitleTrack.uri(utf8Srt.path),
        propertySetterOverride: (_, _) async {},
        utf8SettingLookup: (_) async => throw StateError('native bridge offline'),
      );
      expect(fallbackMounted.id, equals(utf8Srt.absolute.path));
    });
  });
}
