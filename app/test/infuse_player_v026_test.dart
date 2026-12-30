import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/android_brightness.dart';
import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_settings_sheet.dart';
import 'package:fira_player/src/features/player/player_track_selection.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/android_pip.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(Widget child, {Locale locale = const Locale('en')}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      theme: firaDarkTheme(),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('1. Unified SubtitleStyleConfig & SubtitleStyleSheet (P0)', () {
    test('SubtitleStyleConfig maps font, shadow, ASS override and omits per-file delay', () {
      const def = SubtitleStyleConfig();
      expect(def.toMpvProperties().containsKey('sub-font'), isFalse);
      expect(def.toMpvProperties()['sub-ass-override'], 'no');
      expect(def.toMpvProperties()['sub-shadow-offset'], '0.0');
      expect(def.toMpvProperties().containsKey('sub-delay'), isFalse);
      expect(def.toJson().containsKey('timeOffsetSec'), isFalse);

      final custom = def.copyWith(
        fontFamily: 'PingFang SC',
        shadowOffset: 3.5,
        assOverride: SubtitleAssOverrideMode.force,
      );
      final props = custom.toMpvProperties();
      expect(props['sub-font'], 'PingFang SC');
      expect(props['sub-shadow-offset'], '3.5');
      expect(props['sub-ass-override'], 'force');

      final rt = SubtitleStyleConfig.fromJson(custom.toJson());
      expect(rt.fontFamily, 'PingFang SC');
      expect(rt.shadowOffset, 3.5);
      expect(rt.assOverride, SubtitleAssOverrideMode.force);
    });

    test('SubtitleStyleConfigNotifier.ensureLoaded hydrates saved config', () async {
      final tmpDir = await Directory.systemTemp.createTemp('fira_sub_hydrate_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final store = SubtitleStyleStore(directoryProvider: () async => tmpDir);
      await store.save(
        const SubtitleStyleConfig(
          fontFamily: 'Roboto',
          fontSize: 58,
          shadowOffset: 2.5,
          assOverride: SubtitleAssOverrideMode.scale,
        ),
      );

      final container = ProviderContainer(
        overrides: [subtitleStyleStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      final loaded =
          await container.read(subtitleStyleConfigProvider.notifier).ensureLoaded();
      expect(loaded.fontFamily, 'Roboto');
      expect(loaded.fontSize, 58);
      expect(loaded.shadowOffset, 2.5);
      expect(loaded.assOverride, SubtitleAssOverrideMode.scale);
    });

    testWidgets('SubtitleStyleSheet updates font family and ASS override', (tester) async {
      var current = const SubtitleStyleConfig();
      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (_, setState) => SubtitleStyleSheet(
              config: current,
              onChanged: (next) => setState(() => current = next),
              onReset: () => setState(() => current = const SubtitleStyleConfig()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('subtitle_font_Roboto')));
      await tester.pump();
      expect(current.fontFamily, 'Roboto');

      final forceChip = find.byKey(const Key('subtitle_ass_override_force'));
      await tester.ensureVisible(forceChip);
      await tester.tap(forceChip);
      await tester.pump();
      expect(current.assOverride, SubtitleAssOverrideMode.force);
    });
  });

  group('2. VideoPlayerPage Pre-Selected Tracks & Start-Over Params (P0)', () {
    test('VideoPlayerPage exposes initialAudioIndex, initialSubtitleIndex, startFromBeginning', () {
      final page = VideoPlayerPage(
        target: FiraPlaybackTarget.directFile('/movies/dune.mkv'),
        initialAudioIndex: 1,
        initialSubtitleIndex: 2,
        startFromBeginning: true,
      );
      expect(page.initialAudioIndex, 1);
      expect(page.initialSubtitleIndex, 2);
      expect(page.startFromBeginning, isTrue);

      final defaultPage = VideoPlayerPage(
        target: FiraPlaybackTarget.directFile('/movies/dune.mkv'),
      );
      expect(defaultPage.initialAudioIndex, isNull);
      expect(defaultPage.initialSubtitleIndex, isNull);
      expect(defaultPage.startFromBeginning, isFalse);
    });

    test('resolveInitialTrackSelection maps selectable indices and -1 subtitle off', () {
      final tracks = Tracks(
        audio: [
          AudioTrack.auto(),
          AudioTrack.no(),
          const AudioTrack('1', 'Japanese', 'jpn'),
          const AudioTrack('2', 'English', 'eng'),
        ],
        subtitle: [
          SubtitleTrack.auto(),
          SubtitleTrack.no(),
          const SubtitleTrack('1', 'English', 'eng'),
          const SubtitleTrack('2', 'Chinese', 'chi'),
        ],
      );

      final pick = resolveInitialTrackSelection(
        tracks: tracks,
        initialAudioIndex: 1,
        initialSubtitleIndex: 0,
      );
      expect(pick.audio?.id, '2');
      expect(pick.subtitle?.id, '1');

      final subOff = resolveInitialTrackSelection(
        tracks: tracks,
        initialSubtitleIndex: -1,
      );
      expect(subOff.audio, isNull);
      expect(subOff.subtitle?.id, 'no');

      final outOfRange = resolveInitialTrackSelection(
        tracks: tracks,
        initialAudioIndex: 99,
        initialSubtitleIndex: 99,
      );
      expect(outOfRange.audio, isNull);
      expect(outOfRange.subtitle, isNull);
    });
  });

  group('3. Configurable Audio/Subtitle Language Auto-Selection (P0)', () {
    test('buildMpvProperties reflects language rules, Original audio, Off subs, Forced & appLocale', () {
      final enOriginal = const PlayerEngineSettings(
        preferredAudioLanguage: FiraAudioLanguagePref.original,
        preferredSubtitleLanguage: FiraSubtitleLanguagePref.off,
        autoSelectForcedSubtitles: false,
      ).buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(enOriginal['alang'], '');
      expect(enOriginal['slang'], '');
      expect(enOriginal['sid'], 'no');
      expect(enOriginal['subs-with-matching-audio'], 'no');

      final autoJa = const PlayerEngineSettings().buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        appLocale: 'ja',
      );
      expect(autoJa['alang'], startsWith('jpn,ja'));
      expect(autoJa['slang'], startsWith('jpn,ja'));
      expect(autoJa['subs-with-matching-audio'], 'forced');
    });

    test('selectPreferredExternalSubtitle honors language, off+forced, and SDH preference', () {
      const subs = [
        FiraExternalSubtitle(
          title: 'Movie.en.srt',
          language: 'en',
          format: 'srt',
          uri: '/tmp/en.srt',
        ),
        FiraExternalSubtitle(
          title: 'Movie.en.SDH.srt',
          language: 'en',
          format: 'srt',
          uri: '/tmp/en_sdh.srt',
        ),
        FiraExternalSubtitle(
          title: 'Movie.ja.forced.ass',
          language: 'ja',
          format: 'ass',
          uri: '/tmp/ja_forced.ass',
        ),
      ];

      final enNonSdh = selectPreferredExternalSubtitle(
        subs,
        const PlayerEngineSettings(
          preferredSubtitleLanguage: FiraSubtitleLanguagePref.en,
          preferSdhSubtitles: false,
        ),
      );
      expect(enNonSdh?.uri, '/tmp/en.srt');

      final enSdh = selectPreferredExternalSubtitle(
        subs,
        const PlayerEngineSettings(
          preferredSubtitleLanguage: FiraSubtitleLanguagePref.en,
          preferSdhSubtitles: true,
        ),
      );
      expect(enSdh?.uri, '/tmp/en_sdh.srt');

      final offNoForced = selectPreferredExternalSubtitle(
        subs,
        const PlayerEngineSettings(
          preferredSubtitleLanguage: FiraSubtitleLanguagePref.off,
          autoSelectForcedSubtitles: false,
        ),
      );
      expect(offNoForced, isNull);

      final offWithForced = selectPreferredExternalSubtitle(
        subs,
        const PlayerEngineSettings(
          preferredSubtitleLanguage: FiraSubtitleLanguagePref.off,
          autoSelectForcedSubtitles: true,
        ),
        appLocale: 'ja',
      );
      expect(offWithForced?.uri, '/tmp/ja_forced.ass');
    });

    test('selectAutoAudioTrack & selectAutoSubtitleTrack respect Original, Forced, SDH', () {
      const audioTracks = [
        AudioTrack('1', 'Japanese Original', 'jpn'),
        AudioTrack('2', 'English Dub', 'eng'),
      ];
      const subTracks = [
        SubtitleTrack('1', 'English', 'eng', codec: 'subrip'),
        SubtitleTrack('2', 'English Forced Signs', 'eng', codec: 'ass'),
        SubtitleTrack('3', 'English SDH', 'eng', codec: 'subrip'),
      ];

      final orig = selectAutoAudioTrack(
        audioTracks,
        const PlayerEngineSettings(
          preferredAudioLanguage: FiraAudioLanguagePref.original,
        ),
      );
      expect(orig?.id, '1');

      final forcedWhenMatching = selectAutoSubtitleTrack(
        subTracks,
        const PlayerEngineSettings(
          preferredSubtitleLanguage: FiraSubtitleLanguagePref.en,
          autoSelectForcedSubtitles: true,
        ),
        activeAudio: audioTracks[1],
      );
      expect(forcedWhenMatching?.id, '2');

      final sdhPick = selectAutoSubtitleTrack(
        subTracks,
        const PlayerEngineSettings(
          preferredSubtitleLanguage: FiraSubtitleLanguagePref.en,
          autoSelectForcedSubtitles: false,
          preferSdhSubtitles: true,
        ),
        activeAudio: audioTracks[0],
      );
      expect(sdhPick?.id, '3');
    });

    testWidgets('PlaybackEngineSettingsCard renders language, Forced, SDH & Remember Speed controls', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const SingleChildScrollView(child: PlaybackEngineSettingsCard()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_audio_lang_dropdown')), findsOneWidget);
      expect(find.byKey(const Key('settings_sub_lang_dropdown')), findsOneWidget);
      expect(find.byKey(const Key('settings_auto_forced_sub_switch')), findsOneWidget);
      expect(find.byKey(const Key('settings_prefer_sdh_sub_switch')), findsOneWidget);
      expect(find.byKey(const Key('settings_remember_speed_switch')), findsOneWidget);
    });
  });

  group('4. TV D-Pad OSD Navigation & Hardware OS Media Keys (P0)', () {
    KeyEventResult dispatch(
      LogicalKeyboardKey key, {
      bool osdVisible = false,
      bool hasOsdButtonFocus = false,
      VoidCallback? onPlayOrPause,
      VoidCallback? onMediaPlay,
      VoidCallback? onMediaPause,
      ValueChanged<Duration>? onSeekRelative,
      ValueChanged<double>? onVolumeDelta,
      VoidCallback? onNextEpisode,
      VoidCallback? onPreviousEpisode,
      VoidCallback? onShowOsd,
      VoidCallback? onOsdInteraction,
    }) {
      return dispatchPlayerKeyShortcut(
        KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyA,
          logicalKey: key,
          timeStamp: Duration.zero,
        ),
        locked: false,
        osdVisible: osdVisible,
        hasOsdButtonFocus: hasOsdButtonFocus,
        onToggleStatsHud: () {},
        onToggleLock: () {},
        onExit: () {},
        onRevealLockHint: () {},
        onPlayOrPause: onPlayOrPause ?? () {},
        onMediaPlay: onMediaPlay,
        onMediaPause: onMediaPause,
        onSeekRelative: onSeekRelative ?? (_) {},
        onVolumeDelta: onVolumeDelta ?? (_) {},
        onToggleMute: () {},
        onToggleDanmaku: () {},
        onSkipActiveSegment: () {},
        onNextEpisode: onNextEpisode ?? () {},
        onPreviousEpisode: onPreviousEpisode ?? () {},
        onCaptureScreenshot: () {},
        onStepSpeed: (_) {},
        onStepFrame: (_) {},
        onShowOsd: onShowOsd,
        onOsdInteraction: onOsdInteraction,
      );
    }

    test('OSD visible yields arrows & focused Select/Enter to Flutter Focus traversal', () {
      var seeked = false;
      var volChanged = false;
      var playToggled = false;
      var interactions = 0;

      for (final arrow in [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
      ]) {
        final res = dispatch(
          arrow,
          osdVisible: true,
          onSeekRelative: (_) => seeked = true,
          onVolumeDelta: (_) => volChanged = true,
          onOsdInteraction: () => interactions++,
        );
        expect(res, KeyEventResult.ignored);
      }
      expect(seeked, isFalse);
      expect(volChanged, isFalse);
      expect(interactions, 4);

      // Select/Enter with button focused passes through to activate the focused widget
      expect(
        dispatch(
          LogicalKeyboardKey.select,
          osdVisible: true,
          hasOsdButtonFocus: true,
          onPlayOrPause: () => playToggled = true,
        ),
        KeyEventResult.ignored,
      );
      expect(playToggled, isFalse);

      // Select/Enter with no button focused toggles play/pause
      expect(
        dispatch(
          LogicalKeyboardKey.enter,
          osdVisible: true,
          hasOsdButtonFocus: false,
          onPlayOrPause: () => playToggled = true,
        ),
        KeyEventResult.handled,
      );
      expect(playToggled, isTrue);
    });

    test('OSD hidden keeps arrow seek/volume & Select reveals OSD', () {
      Duration? seekDelta;
      double? volDelta;
      var osdShown = false;

      expect(
        dispatch(
          LogicalKeyboardKey.arrowRight,
          osdVisible: false,
          onSeekRelative: (d) => seekDelta = d,
        ),
        KeyEventResult.handled,
      );
      expect(seekDelta, const Duration(seconds: 10));

      expect(
        dispatch(
          LogicalKeyboardKey.arrowUp,
          osdVisible: false,
          onVolumeDelta: (d) => volDelta = d,
        ),
        KeyEventResult.handled,
      );
      expect(volDelta, 5);

      expect(
        dispatch(
          LogicalKeyboardKey.select,
          osdVisible: false,
          onShowOsd: () => osdShown = true,
        ),
        KeyEventResult.handled,
      );
      expect(osdShown, isTrue);
    });

    test('Hardware OS media keys dispatch play/pause/ff/rew/next/prev', () {
      var toggles = 0;
      var plays = 0;
      var pauses = 0;
      var nexts = 0;
      var prevs = 0;
      final seeks = <Duration>[];

      expect(
        dispatch(LogicalKeyboardKey.mediaPlayPause, onPlayOrPause: () => toggles++),
        KeyEventResult.handled,
      );
      expect(
        dispatch(LogicalKeyboardKey.mediaPlay, onMediaPlay: () => plays++),
        KeyEventResult.handled,
      );
      expect(
        dispatch(LogicalKeyboardKey.mediaPause, onMediaPause: () => pauses++),
        KeyEventResult.handled,
      );
      expect(
        dispatch(LogicalKeyboardKey.mediaFastForward, onSeekRelative: seeks.add),
        KeyEventResult.handled,
      );
      expect(
        dispatch(LogicalKeyboardKey.mediaRewind, onSeekRelative: seeks.add),
        KeyEventResult.handled,
      );
      expect(
        dispatch(LogicalKeyboardKey.mediaTrackNext, onNextEpisode: () => nexts++),
        KeyEventResult.handled,
      );
      expect(
        dispatch(LogicalKeyboardKey.mediaTrackPrevious, onPreviousEpisode: () => prevs++),
        KeyEventResult.handled,
      );

      expect(toggles, 1);
      expect(plays, 1);
      expect(pauses, 1);
      expect(seeks, [const Duration(seconds: 30), const Duration(seconds: -10)]);
      expect(nexts, 1);
      expect(prevs, 1);
    });
  });

  group('5 & 6. Persisted Playback Preferences & Video EQ / Pinch Zoom (P1)', () {
    test('PlayerEngineSettings persists fit, autoSkipIntro, speed, shaders & audio enhance', () {
      const s = PlayerEngineSettings(
        defaultVideoFit: FiraVideoFit.cover,
        autoSkipIntro: true,
        rememberSpeed: true,
        lastPlaybackSpeed: 1.5,
        shaderPreset: FiraShaderPreset.anime4kBalanced,
        shaderOnlySub4k: false,
        audioGainPercent: 140.0,
        audioNightModeDrc: true,
        audioVoiceBoost: true,
      );
      final rt = PlayerEngineSettings.fromJson(s.toJson());
      expect(rt, equals(s));
      expect(rt.autoSkipIntro, isTrue);
      expect(rt.rememberSpeed, isTrue);
      expect(rt.lastPlaybackSpeed, 1.5);
      expect(rt.shaderPreset, FiraShaderPreset.anime4kBalanced);
      expect(rt.shaderOnlySub4k, isFalse);
      expect(rt.audioGainPercent, 140.0);
      expect(rt.audioNightModeDrc, isTrue);
      expect(rt.audioVoiceBoost, isTrue);
    });

    test('FiraVideoEqState clamps values, serializes and exports mpv properties', () {
      final eq = const FiraVideoEqState().copyWith(
        brightness: 15,
        contrast: -20,
        saturation: 120,
        gamma: -150,
        hue: 10,
      );
      expect(eq.isDefault, isFalse);
      expect(eq.toMpvProperties(), {
        'brightness': '15',
        'contrast': '-20',
        'saturation': '100',
        'gamma': '-100',
        'hue': '10',
      });
      expect(FiraVideoEqState.fromJson(eq.toJson()), equals(eq));
    });

    testWidgets('PlayerSettingsSheet renders Video EQ sliders + Reset + Reset Zoom chip', (
      tester,
    ) async {
      var eq = const FiraVideoEqState(brightness: 20);
      var zoomReset = false;

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (_, setState) => PlayerSettingsSheet(
              settings: const PlayerEngineSettings(),
              videoFit: FiraVideoFit.contain,
              audioDelaySec: 0,
              subDelaySec: 0,
              videoEq: eq,
              videoZoom: 1.35,
              onSettingsChanged: (_) {},
              onVideoFitChanged: (_) {},
              onAudioDelayChanged: (_) {},
              onSubDelayChanged: (_) {},
              onVideoEqChanged: (next) => setState(() => eq = next),
              onResetZoom: () => zoomReset = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final resetZoom = find.byKey(const Key('settings_reset_zoom_chip'));
      expect(resetZoom, findsOneWidget);
      await tester.ensureVisible(resetZoom);
      await tester.tap(resetZoom);
      await tester.pump();
      expect(zoomReset, isTrue);

      final resetEq = find.byKey(const Key('video_eq_reset_btn'));
      await tester.ensureVisible(resetEq);
      await tester.tap(resetEq);
      await tester.pump();
      expect(eq.isDefault, isTrue);
    });

    test('buildPlayerCenterFeedbackPill shows zoom percentage for zoom drag mode', () {
      final pill = buildPlayerCenterFeedbackPill(
        dragMode: FiraDragGestureMode.zoom,
        brightness: 1.0,
        volume: 100.0,
        seekOrigin: Duration.zero,
        zoomScale: 1.42,
      );
      expect(pill, isNotNull);
      expect(pill!.key, const ValueKey('gesture_hud_zoom'));
    });
  });

  group('8. Desktop OSD, Context-Aware +85s OP, Active Chapter & Enriched Track Labels (P1)', () {
    test('shouldShowQuickSkipOpButton hides on standalone movies and shows on episodes', () {
      final movie = FiraPlaybackTarget.directFile('/movies/Interstellar (2014).mkv');
      expect(shouldShowQuickSkipOpButton(target: movie), isFalse);

      final tvEp = FiraPlaybackTarget.directFile('/tv/Frieren S01E03.mkv');
      expect(shouldShowQuickSkipOpButton(target: tvEp), isTrue);

      final zhEp = const FiraPlaybackTarget(
        itemId: 1,
        itemUid: 'ep:1',
        title: '葬送的芙莉莲',
        subtitle: '第 1 集',
        uri: '/tv/1.mkv',
        viaProxy: false,
        container: 'mkv',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 1400000,
      );
      expect(shouldShowQuickSkipOpButton(target: zhEp), isTrue);
    });

    testWidgets('VideoPlayerBottomBar renders desktop volume slider, fullscreen, Fit/Crop & hides OP on movies', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final posVN = ValueNotifier<Duration>(const Duration(minutes: 2));
      final durVN = ValueNotifier<Duration>(const Duration(hours: 2));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 4));
      final volVN = ValueNotifier<double>(80);
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
        volVN.dispose();
      });

      var fullscreenTapped = false;
      var fitToggled = false;
      double? newVol;

      await tester.pumpWidget(
        _wrapApp(
          Align(
            alignment: Alignment.bottomCenter,
            child: VideoPlayerBottomBar(
              timelineListenable: posVN,
              positionVN: posVN,
              durationVN: durVN,
              bufferVN: bufVN,
              volumeListenable: volVN,
              playing: true,
              volume: 80,
              speed: 1.0,
              speedSteps: const [1.0, 2.0],
              showQuickSkipOp: false,
              showFullscreenButton: true,
              isFullScreen: false,
              onVolumeChanged: (v) => newVol = v,
              onToggleFitCrop: () => fitToggled = true,
              onToggleFullscreen: () => fullscreenTapped = true,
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

      expect(find.byKey(const Key('osd_quick_skip_op_btn')), findsNothing);
      expect(find.byKey(const Key('osd_desktop_volume_slider')), findsOneWidget);
      expect(find.byKey(const Key('osd_fit_crop_btn')), findsOneWidget);
      expect(find.byKey(const Key('osd_fullscreen_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('osd_fit_crop_btn')));
      await tester.tap(find.byKey(const Key('osd_fullscreen_btn')));
      await tester.tap(find.byKey(const Key('osd_desktop_volume_slider')));
      await tester.pump();
      expect(fitToggled, isTrue);
      expect(fullscreenTapped, isTrue);
      expect(newVol, isNotNull);
    });

    testWidgets('showPlayerChaptersModal highlights active chapter & track pickers show rich metadata', (
      tester,
    ) async {
      const chapters = [
        FiraPlayerChapter(index: 0, title: 'Opening', start: Duration.zero),
        FiraPlayerChapter(index: 1, title: 'Part A', start: Duration(minutes: 2)),
        FiraPlayerChapter(index: 2, title: 'Ending', start: Duration(minutes: 20)),
      ];
      expect(
        resolveActiveChapterIndex(chapters, const Duration(minutes: 5)),
        1,
      );

      final audioDesc = describeAudioTrackForPicker(
        const AudioTrack(
          '1',
          'Japanese Default',
          'jpn',
          codec: 'truehd',
          channelscount: 8,
        ),
      );
      expect(audioDesc.tags, containsAll(['JPN', 'TrueHD', '7.1', 'Default']));

      final subDesc = describeSubtitleTrackForPicker(
        const SubtitleTrack(
          '2',
          'English SDH Forced',
          'eng',
          codec: 'ass',
        ),
      );
      expect(subDesc.tags, containsAll(['ENG', 'ASS', 'Forced', 'SDH']));

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showPlayerChaptersModal(
                ctx,
                chapters: chapters,
                currentPosition: const Duration(minutes: 5),
                onSeek: (_) {},
              ),
              child: const Text('Chapters'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Chapters'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chapter_tile_active_1')), findsOneWidget);
    });
  });

  group('9. Android Screen Brightness & PiP Transport RemoteActions (P1)', () {
    test('AndroidScreenBrightnessController calls platform channel & resets cleanly', () async {
      const channel = MethodChannel('dev.fira.player/test_brightness');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (call.method == 'getScreenBrightness') return 0.65;
            if (call.method == 'setScreenBrightness') return true;
            if (call.method == 'resetScreenBrightness') return true;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final ctrl = AndroidScreenBrightnessController(
        channel: channel,
        isAndroidOverride: true,
      );
      final initial = await ctrl.initialize();
      expect(initial, closeTo(0.65, 0.001));
      expect(ctrl.isSupported, isTrue);

      expect(await ctrl.setBrightness(0.82), isTrue);
      expect(await ctrl.resetBrightness(), isTrue);
      expect(
        calls.map((c) => c.method).toList(),
        ['getScreenBrightness', 'setScreenBrightness', 'resetScreenBrightness'],
      );
    });

    test('AndroidPipController forwards onPipAction & updates playing state', () async {
      const channel = MethodChannel('dev.fira.player/test_pip_actions');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final received = <String>[];
      final pip = AndroidPipController(
        channel: channel,
        isAndroidOverride: true,
        onPipAction: received.add,
      );
      await pip.initialize();
      await pip.enterPip(aspectWidth: 16, aspectHeight: 9, playing: true);
      await pip.updatePlaybackState(playing: false);

      final codec = const StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            codec.encodeMethodCall(const MethodCall('onPipAction', 'rewind')),
            (_) {},
          );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            channel.name,
            codec.encodeMethodCall(const MethodCall('onPipAction', 'play_pause')),
            (_) {},
          );

      expect(received, ['rewind', 'play_pause']);
      expect(
        calls.any((c) => c.method == 'updatePipPlaybackState'),
        isTrue,
      );
      await pip.dispose();
    });

    test('Android native channels & PiP controller implement screenBrightness & PiP RemoteActions', () {
      const base = 'android/app/src/main/kotlin/dev/fira/fira_player';
      final mainKt = File('$base/MainActivity.kt').readAsStringSync();
      final channelsKt = File('$base/FiraMainActivityChannels.kt').readAsStringSync();
      final pipKt = File('$base/FiraPipController.kt').readAsStringSync();
      expect(mainKt, contains('FiraMainActivityChannels'));
      expect(mainKt, contains('FiraPipController'));
      expect(channelsKt, contains('"getScreenBrightness"'));
      expect(channelsKt, contains('"setScreenBrightness"'));
      expect(channelsKt, contains('"resetScreenBrightness"'));
      expect(channelsKt, contains('BRIGHTNESS_OVERRIDE_NONE'));
      expect(pipKt, contains('RemoteAction'));
      expect(pipKt, contains('ACTION_PIP_CONTROL'));
      expect(pipKt, contains('RECEIVER_NOT_EXPORTED'));
      expect(pipKt, contains('onPipAction'));
      expect(pipKt, contains('ic_media_rew'));
      expect(pipKt, contains('ic_media_ff'));
    });
  });
}
