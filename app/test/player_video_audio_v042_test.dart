import 'dart:io';

import 'package:fira_player/src/features/player/player_audio_devices.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_unified_drawer_audio_sub.dart';
import 'package:fira_player/src/features/player/player_unified_drawer_copy.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: child,
      ),
    ),
  );
}

void main() {
  group('1. Desktop Audio Output Device Switcher (player_audio_devices.dart)', () {
    test('parseMpvAudioDeviceList parses JSON string, List, dedupes, and handles edge cases', () {
      const rawJson = '''
      [
        {"name": "auto", "description": "Autoselect device"},
        {"name": "wasapi/{1111}", "description": "Speakers (Realtek Audio)"},
        {"name": "wasapi/{2222}", "description": "LG TV HDMI (NVIDIA High Definition Audio)"},
        {"name": "wasapi/{3333}", "description": "Sony WH-1000XM5 (Bluetooth)"},
        {"name": "wasapi/{1111}", "description": "Duplicate should be skipped"},
        {"name": "   ", "description": "Empty name skipped"},
        {"name": "pulse/usb_dac", "description": ""}
      ]
      ''';

      final parsed = parseMpvAudioDeviceList(rawJson);
      expect(parsed.length, 5);
      expect(parsed[0].isAuto, isTrue);
      expect(parsed[0].kind, FiraAudioDeviceKind.auto);
      expect(parsed[1].kind, FiraAudioDeviceKind.speakers);
      expect(parsed[2].kind, FiraAudioDeviceKind.hdmi);
      expect(parsed[3].kind, FiraAudioDeviceKind.bluetooth);
      expect(parsed[4].name, 'pulse/usb_dac');
      expect(parsed[4].displayLabel, 'pulse/usb_dac');

      // Already-decoded List input works identically.
      final fromList = parseMpvAudioDeviceList([
        {'name': 'auto', 'description': 'Autoselect device'},
        {'name': 'coreaudio/BuiltInHeadphones', 'description': 'External Headphones'},
        const FiraAudioDevice(name: 'coreaudio/HDMI', description: 'Apple TV HDMI'),
      ]);
      expect(fromList.length, 3);
      expect(fromList[1].kind, FiraAudioDeviceKind.headphones);
      expect(fromList[2].kind, FiraAudioDeviceKind.hdmi);

      // Invalid / empty inputs safely return empty list.
      expect(parseMpvAudioDeviceList(null), isEmpty);
      expect(parseMpvAudioDeviceList(''), isEmpty);
      expect(parseMpvAudioDeviceList('{bad json'), isEmpty);
      expect(parseMpvAudioDeviceList({'not': 'a list'}), isEmpty);
    });

    test('MpvAudioDeviceController queries devices and switches live via audio-device property', () async {
      final props = <String, String>{
        'audio-device-list':
            '[{"name":"auto","description":"Autoselect device"},'
            '{"name":"wasapi/{tv}","description":"Living Room HDMI TV"},'
            '{"name":"wasapi/{bt}","description":"AirPods Pro Bluetooth"}]',
        'audio-device': 'wasapi/{tv}',
      };

      final snapshot = await MpvAudioDeviceController.queryDevicesFromReader(
        (key) async => props[key],
      );
      expect(snapshot.devices.length, 3);
      expect(snapshot.activeDeviceName, 'wasapi/{tv}');
      expect(snapshot.activeDevice?.description, 'Living Room HDMI TV');

      final switched = await MpvAudioDeviceController.setAudioDeviceWithWriter(
        'wasapi/{bt}',
        (key, value) async => props[key] = value,
      );
      expect(switched, isTrue);
      expect(props['audio-device'], 'wasapi/{bt}');

      // Blank device name normalizes back to 'auto'.
      final resetAuto = await MpvAudioDeviceController.setAudioDeviceWithWriter(
        '   ',
        (key, value) async => props[key] = value,
      );
      expect(resetAuto, isTrue);
      expect(props['audio-device'], 'auto');

      // Rejects unsafe control characters.
      final rejected = await MpvAudioDeviceController.setAudioDeviceWithWriter(
        'wasapi/{bt}\nquit',
        (key, value) async => props[key] = value,
      );
      expect(rejected, isFalse);
      expect(props['audio-device'], 'auto');
    });

    testWidgets('AudioOutputDeviceSection renders devices, fires select & refresh callbacks', (
      tester,
    ) async {
      String selected = 'auto';
      var refreshed = 0;
      const devices = [
        FiraAudioDevice.auto,
        FiraAudioDevice(name: 'wasapi/{spk}', description: 'Desktop Speakers'),
        FiraAudioDevice(name: 'wasapi/{tv}', description: 'OLED TV HDMI'),
        FiraAudioDevice(name: 'wasapi/{bt}', description: 'WH-1000XM5 Bluetooth'),
      ];

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (context, setState) => AudioOutputDeviceSection(
              devices: devices,
              activeDeviceName: selected,
              onSelectDevice: (name) => setState(() => selected = name),
              onRefreshDevices: () => refreshed++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('drawer_audio_device_section')), findsOneWidget);
      expect(find.text('System Default (Auto)'), findsOneWidget);
      expect(find.text('OLED TV HDMI'), findsOneWidget);

      await tester.tap(find.byKey(const Key('drawer_audio_device_wasapi/{tv}')));
      await tester.pumpAndSettle();
      expect(selected, 'wasapi/{tv}');

      await tester.tap(find.byKey(const Key('drawer_audio_device_refresh')));
      await tester.pumpAndSettle();
      expect(refreshed, 1);
    });
  });

  group('2. Video Track Stereo Channel Fix (player_engine_types.dart + Media3)', () {
    test('buildMpvChannelModeSpec builds LGPL-safe properties and pan filters for all 7 modes', () {
      final autoSpec = buildMpvChannelModeSpec(FiraAudioChannelMode.auto);
      expect(autoSpec.audioChannels, 'auto-safe');
      expect(autoSpec.normalizeDownmix, 'no');
      expect(autoSpec.lavfiFilter, isNull);
      expect(autoSpec.mpvAfEntry, isNull);

      final downmixSpec = buildMpvChannelModeSpec(
        FiraAudioChannelMode.stereoDownmix,
      );
      expect(downmixSpec.audioChannels, 'stereo');
      expect(downmixSpec.normalizeDownmix, 'yes');
      expect(downmixSpec.lavfiFilter, isNull);

      final s51Spec = buildMpvChannelModeSpec(FiraAudioChannelMode.surround51);
      expect(s51Spec.audioChannels, '5.1');
      expect(s51Spec.normalizeDownmix, 'no');
      expect(s51Spec.lavfiFilter, isNull);

      final monoSpec = buildMpvChannelModeSpec(FiraAudioChannelMode.mono);
      expect(monoSpec.audioChannels, 'mono');
      expect(monoSpec.normalizeDownmix, 'yes');
      expect(monoSpec.lavfiFilter, isNull);

      final leftSpec = buildMpvChannelModeSpec(FiraAudioChannelMode.leftOnly);
      expect(leftSpec.audioChannels, 'stereo');
      expect(leftSpec.lavfiFilter, 'pan=stereo|c0=c0|c1=c0');
      expect(leftSpec.mpvAfEntry, 'lavfi=[pan=stereo|c0=c0|c1=c0]');

      final rightSpec = buildMpvChannelModeSpec(FiraAudioChannelMode.rightOnly);
      expect(rightSpec.audioChannels, 'stereo');
      expect(rightSpec.lavfiFilter, 'pan=stereo|c0=c1|c1=c1');
      expect(rightSpec.mpvAfEntry, 'lavfi=[pan=stereo|c0=c1|c1=c1]');

      final swapSpec = buildMpvChannelModeSpec(
        FiraAudioChannelMode.reverseStereo,
      );
      expect(swapSpec.audioChannels, 'stereo');
      expect(swapSpec.lavfiFilter, 'pan=stereo|c0=c1|c1=c0');
      expect(swapSpec.mpvAfEntry, 'lavfi=[pan=stereo|c0=c1|c1=c0]');

      expect(FiraAudioChannelMode.auto.requiresPcmChannelMixing, isFalse);
      expect(FiraAudioChannelMode.surround51.requiresPcmChannelMixing, isFalse);
      expect(FiraAudioChannelMode.mono.requiresPcmChannelMixing, isTrue);
      expect(FiraAudioChannelMode.leftOnly.requiresPcmChannelMixing, isTrue);
      expect(FiraAudioChannelMode.rightOnly.requiresPcmChannelMixing, isTrue);
      expect(
        FiraAudioChannelMode.reverseStereo.requiresPcmChannelMixing,
        isTrue,
      );
    });

    test('mergeMpvAudioFilterWithChannelMode prepends pan cleanly without breaking DRC/loudnorm/scaletempo2', () {
      expect(
        mergeMpvAudioFilterWithChannelMode(
          'scaletempo2=max-speed=8',
          FiraAudioChannelMode.leftOnly,
        ),
        'lavfi=[pan=stereo|c0=c0|c1=c0],scaletempo2=max-speed=8',
      );
      expect(
        mergeMpvAudioFilterWithChannelMode(
          'lavfi=[loudnorm,dynaudnorm=f=150:g=15:p=0.95],scaletempo2=max-speed=8',
          FiraAudioChannelMode.rightOnly,
        ),
        'lavfi=[pan=stereo|c0=c1|c1=c1,loudnorm,dynaudnorm=f=150:g=15:p=0.95],scaletempo2=max-speed=8',
      );
      expect(
        mergeMpvAudioFilterWithChannelMode('', FiraAudioChannelMode.reverseStereo),
        'lavfi=[pan=stereo|c0=c1|c1=c0]',
      );
      expect(
        mergeMpvAudioFilterWithChannelMode(
          'scaletempo2=max-speed=8',
          FiraAudioChannelMode.mono,
        ),
        'scaletempo2=max-speed=8',
      );
    });

    test('FiraMedia3AudioEffects.kt wires ChannelMixingAudioProcessor + ChannelMixingMatrix for all modes', () {
      final fxKt = File(
        'android/app/src/main/kotlin/dev/fira/fira_player/FiraMedia3AudioEffects.kt',
      ).readAsStringSync();

      expect(
        fxKt,
        contains('androidx.media3.common.audio.ChannelMixingAudioProcessor'),
      );
      expect(
        fxKt,
        contains('androidx.media3.common.audio.ChannelMixingMatrix'),
      );
      expect(fxKt, contains('FiraMedia3ChannelModeHelper'));
      expect(fxKt, contains('MODE_AUTO'));
      expect(fxKt, contains('MODE_STEREO_DOWNMIX'));
      expect(fxKt, contains('MODE_SURROUND_51'));
      expect(fxKt, contains('MODE_MONO'));
      expect(fxKt, contains('MODE_LEFT_ONLY'));
      expect(fxKt, contains('MODE_RIGHT_ONLY'));
      expect(fxKt, contains('MODE_REVERSE_STEREO'));
      expect(fxKt, contains('putChannelMixingMatrix'));
      expect(fxKt, contains('buildPlaybackParameters'));
      expect(fxKt, contains('PlaybackParameters(clampedSpeed, pitch)'));
    });
  });

  group('3. Speed Pitch-Correction Toggle & AudioDrawerTab UI', () {
    test('PlayerEngineSettings persists audioPitchCorrection, updates ==/hashCode, and emits mpv props', () {
      const defaults = PlayerEngineSettings();
      expect(defaults.audioPitchCorrection, isTrue);

      final noPitch = defaults.copyWith(
        audioPitchCorrection: false,
        audioChannelMode: FiraAudioChannelMode.leftOnly,
      );
      expect(noPitch.audioPitchCorrection, isFalse);
      expect(noPitch, isNot(equals(defaults)));
      expect(noPitch.hashCode, isNot(equals(defaults.hashCode)));

      final roundTrip = PlayerEngineSettings.fromJson(noPitch.toJson());
      expect(roundTrip, equals(noPitch));
      expect(roundTrip.audioPitchCorrection, isFalse);
      expect(roundTrip.audioChannelMode, FiraAudioChannelMode.leftOnly);

      // Missing key in legacy persisted JSON defaults to true.
      expect(
        PlayerEngineSettings.fromJson(const {}).audioPitchCorrection,
        isTrue,
      );

      final props = noPitch.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(props['audio-pitch-correction'], 'no');
      expect(props['audio-channels'], 'stereo');
      expect(props['af'], contains('pan=stereo|c0=c0|c1=c0'));
      expect(props['af'], isNot(contains('scaletempo2')));

      final withPitchProps = defaults.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(withPitchProps['audio-pitch-correction'], 'yes');
      expect(withPitchProps['af'], contains('scaletempo2=max-speed=8'));
    });

    testWidgets('AudioDrawerTab exposes Mono/Left/Right/Swap L/R, pitch toggle, and optional desktop output device switcher', (
      tester,
    ) async {
      var settings = const PlayerEngineSettings();
      var enhance = const PlayerAudioEnhanceState();
      var activeDevice = 'auto';
      const devices = [
        FiraAudioDevice.auto,
        FiraAudioDevice(name: 'wasapi/{hdmi}', description: 'LG OLED HDMI'),
      ];

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (context, setState) => AudioDrawerTab(
              copy: PlayerDrawerCopy.of(context),
              tracks: const Tracks(
                audio: [
                  AudioTrack('1', 'Cantonese / Mandarin Dual-Ch', 'yue', channels: '2.0'),
                ],
              ),
              activeTrack: const Track(
                audio: AudioTrack('1', 'Cantonese / Mandarin Dual-Ch', 'yue', channels: '2.0'),
              ),
              settings: settings,
              audioDelaySec: 0,
              audioEnhance: enhance,
              audioOutputDevices: devices,
              activeAudioOutputDevice: activeDevice,
              onSelectAudioOutputDevice: (name) =>
                  setState(() => activeDevice = name),
              onSelectAudioTrack: (_) {},
              onAudioDelayChanged: (_) {},
              onSettingsChanged: (next) => setState(() => settings = next),
              onAudioEnhanceChanged: (next) => setState(() => enhance = next),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Desktop audio device switcher visible and interactive.
      expect(find.byKey(const Key('drawer_audio_device_section')), findsOneWidget);
      await tester.tap(find.byKey(const Key('drawer_audio_device_wasapi/{hdmi}')));
      await tester.pumpAndSettle();
      expect(activeDevice, 'wasapi/{hdmi}');

      // All new channel fix chips present and functional.
      for (final mode in const [
        FiraAudioChannelMode.mono,
        FiraAudioChannelMode.leftOnly,
        FiraAudioChannelMode.rightOnly,
        FiraAudioChannelMode.reverseStereo,
      ]) {
        final chip = find.byKey(Key('drawer_channel_${mode.name}'));
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(settings.audioChannelMode, mode);
      }

      // Speed pitch-correction switch defaults on and toggles off cleanly.
      final pitchSwitch = find.byKey(
        const Key('drawer_audio_pitch_correction_switch'),
      );
      await tester.ensureVisible(pitchSwitch);
      expect(settings.audioPitchCorrection, isTrue);
      await tester.tap(pitchSwitch);
      await tester.pumpAndSettle();
      expect(settings.audioPitchCorrection, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AudioDrawerTab hides desktop audio devices when callback is null and renders cleanly across 4 locales', (
      tester,
    ) async {
      for (final locale in const [
        Locale('en'),
        Locale('zh'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        Locale('ja'),
      ]) {
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (context) => AudioDrawerTab(
                copy: PlayerDrawerCopy.of(context),
                tracks: const Tracks(),
                activeTrack: const Track(),
                settings: const PlayerEngineSettings(),
                audioDelaySec: 0,
                audioEnhance: const PlayerAudioEnhanceState(),
                onSelectAudioTrack: (_) {},
                onAudioDelayChanged: (_) {},
                onSettingsChanged: (_) {},
                onAudioEnhanceChanged: (_) {},
              ),
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('drawer_audio_device_section')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('drawer_channel_leftOnly')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('drawer_audio_pitch_correction_switch')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
    });
  });
}
