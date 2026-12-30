// End-to-end integration & wiring verification tests for v0.4.2 (WS-1..WS-5).

import 'dart:io';

import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/player/player_audio_devices.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_gesture_helpers.dart';
import 'package:fira_player/src/features/player/player_hotkey_bindings.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_subtitle_nav.dart';
import 'package:fira_player/src/features/player/player_unified_drawer.dart';
import 'package:fira_player/src/features/player/player_video_dsp.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapTestApp(Widget child) => MaterialApp(
  theme: firaDarkTheme(),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  group('v0.4.2 Hotkeys (zero default conflicts & dispatch)', () {
    test('all PlayerHotkeyAction defaults are unique and non-empty', () {
      final seen = <String, PlayerHotkeyAction>{};
      for (final action in PlayerHotkeyAction.values) {
        final norm = normalizeKeySpec(action.defaultKeySpec);
        expect(norm, isNotEmpty, reason: '${action.name} has empty default');
        expect(
          seen.containsKey(norm),
          isFalse,
          reason:
              'Conflict: ${action.name} and ${seen[norm]?.name} both use $norm',
        );
        seen[norm] = action;
        expect(action.localizedLabel(const Locale('en')), isNotEmpty);
        expect(action.localizedLabel(const Locale('zh')), isNotEmpty);
        expect(
          action.localizedLabel(
            const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
          ),
          isNotEmpty,
        );
        expect(action.localizedLabel(const Locale('ja')), isNotEmpty);
      }
    });

    test('new v0.4.2 hotkey actions resolve cleanly via PlayerHotkeyBindings', () {
      const bindings = PlayerHotkeyBindings();
      expect(
        bindings.keySpecFor(PlayerHotkeyAction.abLoop),
        'Shift+KeyL',
      );
      expect(
        bindings.keySpecFor(PlayerHotkeyAction.bookmarks),
        'Ctrl+KeyB',
      );
      expect(
        bindings.keySpecFor(PlayerHotkeyAction.toggleAlwaysOnTop),
        'Ctrl+KeyT',
      );
      expect(
        bindings.keySpecFor(PlayerHotkeyAction.subSeekPrev),
        'Ctrl+ArrowLeft',
      );
      expect(
        bindings.keySpecFor(PlayerHotkeyAction.subSeekNext),
        'Ctrl+ArrowRight',
      );
      expect(
        bindings.keySpecFor(PlayerHotkeyAction.subSeekRepeat),
        'Ctrl+ArrowDown',
      );
      expect(
        bindings.keySpecFor(PlayerHotkeyAction.rotateVideo),
        'KeyR',
      );
      expect(
        bindings.keySpecFor(PlayerHotkeyAction.panReset),
        'Alt+Digit0',
      );
      expect(
        bindings.keySpecFor(PlayerHotkeyAction.audioDelayMinus),
        'Ctrl+KeyZ',
      );
      expect(
        bindings.keySpecFor(PlayerHotkeyAction.audioDelayPlus),
        'Ctrl+KeyX',
      );
    });

    test('dispatchPlayerKeyShortcut dispatches Rotate hotkey', () {
      var rotated = 0;
      const event = KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyR,
        logicalKey: LogicalKeyboardKey.keyR,
        timeStamp: Duration.zero,
      );
      final res = dispatchPlayerKeyShortcut(
        event,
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
        onRotateVideo: () => rotated++,
      );
      expect(res, KeyEventResult.handled);
      expect(rotated, 1);
    });
  });

  group('v0.4.2 WS-4 Audio Output Wiring (mpv + channelMode + pitch)', () {
    test('buildAudioOutputProperties includes channelMode pan and pitch toggle', () {
      final props = MpvEngineConfigurator.buildAudioOutputProperties(
        passthroughMode: FiraAudioPassthroughMode.off,
        channelMode: FiraAudioChannelMode.reverseStereo,
        enhance: const PlayerAudioEnhanceState(nightModeDrc: true),
        loudnorm: false,
        audioPitchCorrection: false,
      );
      expect(props['audio-pitch-correction'], 'no');
      expect(props['af'], contains('dynaudnorm'));
      expect(props['af'], contains('pan=stereo'));
    });

    test('composeMpvAudioFilter merges channelMode when supplied', () {
      final af = MpvProControls.composeMpvAudioFilter(
        const PlayerAudioEnhanceState(),
        channelMode: FiraAudioChannelMode.leftOnly,
      );
      expect(af, contains('pan=stereo|c0=c0|c1=c0'));
      expect(af, contains('scaletempo2=max-speed=8'));
    });
  });

  group('v0.4.2 Unified Drawer Shared-Hub Wiring', () {
    testWidgets('VideoDrawerTab embeds VideoDspQuickControlsSection', (
      tester,
    ) async {
      FiraVideoEqState? lastEq;
      FiraVideoCropPreset? lastCrop;
      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (ctx) => VideoDrawerTab(
              copy: PlayerDrawerCopy.of(ctx),
              settings: const PlayerEngineSettings(),
              videoZoom: 1.0,
              videoFit: FiraVideoFit.contain,
              shaderPreset: FiraShaderPreset.off,
              shaderOnlySub4k: true,
              videoEq: const FiraVideoEqState(),
              onVideoZoomChanged: (_) {},
              onVideoFitChanged: (_) {},
              onSettingsChanged: (_) {},
              onShaderPresetChanged: (_) {},
              onShaderOnlySub4kChanged: (_) {},
              onVideoEqChanged: (eq) => lastEq = eq,
              onSharpenChanged: (_) {},
              onCropPresetChanged: (c) => lastCrop = c,
              onVideoTransformChanged: (_) {},
              onDeinterlaceModeChanged: (_) {},
            ),
          ),
        ),
      );

      expect(find.byType(VideoDspQuickControlsSection), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('dsp_eq_preset_cinema')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('dsp_eq_preset_cinema')));
      await tester.pump();
      expect(lastEq, FiraVideoEqPreset.cinema.eqState);

      await tester.ensureVisible(find.byKey(const Key('dsp_crop_ratio21x9')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('dsp_crop_ratio21x9')));
      await tester.pump();
      expect(lastCrop, FiraVideoCropPreset.ratio21x9);
    });

    testWidgets('SubtitlesDrawerTab embeds LineNav, Encoding & Dual-Sub Switch', (
      tester,
    ) async {
      var prevTapped = 0;
      FiraSubtitleEncoding? pickedEnc;
      var switchLibmpvTapped = 0;
      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (ctx) => SubtitlesDrawerTab(
              copy: PlayerDrawerCopy.of(ctx),
              tracks: const Tracks(),
              activeTrack: const Track(),
              externalSubtitles: const [],
              subDelaySec: 0.0,
              subtitleStyle: const SubtitleStyleConfig(),
              onSelectSubtitleTrack: (_) {},
              onSubDelayChanged: (_) {},
              onSubtitleStyleChanged: (_) {},
              onPreviousSubtitleLine: () => prevTapped++,
              onRepeatSubtitleLine: () {},
              onNextSubtitleLine: () {},
              subtitleEncoding: FiraSubtitleEncoding.auto,
              onSubtitleEncodingChanged: (enc) => pickedEnc = enc,
              isMedia3Active: false,
              onSwitchToLibmpv: () => switchLibmpvTapped++,
            ),
          ),
        ),
      );

      expect(find.byType(SubtitleLineNavBar), findsOneWidget);
      expect(find.byType(SubtitleEncodingSelectorRow), findsOneWidget);

      await tester.tap(find.byKey(const Key('subtitle_line_nav_prev')));
      await tester.pump();
      expect(prevTapped, 1);

      await tester.tap(find.byKey(const Key('subtitle_encoding_chip_gb18030')));
      await tester.pump();
      expect(pickedEnc, FiraSubtitleEncoding.gb18030);
      expect(switchLibmpvTapped, 0);
    });

    testWidgets('AudioDrawerTab renders desktop audio output devices when wired', (
      tester,
    ) async {
      String? pickedDevice;
      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (ctx) => AudioDrawerTab(
              copy: PlayerDrawerCopy.of(ctx),
              tracks: const Tracks(),
              activeTrack: const Track(),
              settings: const PlayerEngineSettings(),
              audioDelaySec: 0.0,
              audioEnhance: const PlayerAudioEnhanceState(),
              onSelectAudioTrack: (_) {},
              onAudioDelayChanged: (_) {},
              onSettingsChanged: (_) {},
              onAudioEnhanceChanged: (_) {},
              audioOutputDevices: const [
                FiraAudioDevice(name: 'auto', description: 'Autoselect device'),
                FiraAudioDevice(
                  name: 'wasapi/hdmi',
                  description: 'HDMI Receiver',
                ),
              ],
              activeAudioOutputDevice: 'auto',
              onSelectAudioOutputDevice: (name) => pickedDevice = name,
            ),
          ),
        ),
      );

      expect(find.byType(AudioOutputDeviceSection), findsOneWidget);
      await tester.tap(find.text('HDMI Receiver'));
      await tester.pump();
      expect(pickedDevice, 'wasapi/hdmi');
    });
  });

  group('v0.4.2 Native & Surface Integration Contracts', () {
    test('video_player_page_platform.dart removes Flutter VideoTransformWrapper', () {
      final src = File(
        'lib/src/features/player/video_player_page_platform.dart',
      ).readAsStringSync();
      expect(src, isNot(contains('VideoTransformWrapper(')));
    });

    test('FiraMedia3Controller modules wire WS-3 & WS-4 MethodChannel hooks', () {
      const base = 'android/app/src/main/kotlin/dev/fira/fira_player';
      final kt = File('$base/FiraMedia3Controller.kt').readAsStringSync();
      final routerKt = File('$base/FiraMedia3MethodRouter.kt').readAsStringSync();
      final audioPipelineKt = File('$base/FiraMedia3AudioPipeline.kt').readAsStringSync();
      final telemetryKt = File('$base/FiraMedia3TelemetryCollector.kt').readAsStringSync();
      expect(routerKt, contains('"seekToRelativeSubtitleCue"'));
      expect(kt, contains('findRelativeCuePositionMs('));
      expect(kt, contains('SeekParameters.EXACT'));
      expect(kt, contains('onCueStartMs'));
      expect(kt, contains('clearCueIndex = true'));
      expect(telemetryKt, contains('loadExternalSubtitleCues('));
      expect(audioPipelineKt, contains('FiraMedia3ChannelModeHelper.createChannelMixingProcessor()'));
      expect(audioPipelineKt, contains('arrayOf(audioDelayProcessor, channelMixingProcessor)'));
      expect(routerKt, contains('"setAudioChannelMode"'));
      expect(routerKt, contains('"setAudioPitchCorrection"'));
      expect(audioPipelineKt, contains('FiraMedia3ChannelModeHelper.requiresPcmChannelMixing(audioChannelMode)'));
      expect(audioPipelineKt, contains('FiraMedia3ChannelModeHelper.buildPlaybackParameters('));
    });

    testWidgets('VideoPlayerGestureLayer forwards 1-finger pan when zoomed', (
      tester,
    ) async {
      Offset? panDelta;
      final posVN = ValueNotifier<Duration>(const Duration(seconds: 30));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 10));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 300,
              child: VideoPlayerGestureLayer(
                volume: 100,
                brightness: 1.0,
                speed: 1.0,
                zoomScale: 1.5,
                positionVN: posVN,
                durationVN: durVN,
                onHover: () {},
                onTapToggleOsd: () {},
                onRevealLockHint: () {},
                onSeekRelative: (_) {},
                onSeekCommit: (_) {},
                onDoubleTapPlayPause: () {},
                onBrightnessChanged: (_) {},
                onVolumeChanged: (_) {},
                onDragStateChanged: (_, _, _) {},
                onSpeedBoostChanged: (_, _) {},
                onPanDelta: (delta, _) => panDelta = delta,
                child: const ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.byType(VideoPlayerGestureLayer), const Offset(30, 20));
      await tester.pump(const Duration(milliseconds: 500));
      expect(panDelta, isNotNull);
    });
  });
}
