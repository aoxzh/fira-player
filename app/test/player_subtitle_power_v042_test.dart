import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/player_dual_subtitle_helper.dart';
import 'package:fira_player/src/features/player/player_subtitle_nav.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  double width = 340,
}) {
  return MaterialApp(
    locale: locale,
    theme: firaDarkTheme(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          child: SingleChildScrollView(child: child),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('1. Subtitle Line Navigation (sub-seek & Media3)', () {
    test(
      'FiraSubtitleLineNavigator dispatches sub-seek -1 / 0 / 1 on libmpv',
      () async {
        final commands = <List<String>>[];
        final nav = FiraSubtitleLineNavigator(
          mpvCommandOverride: (args) async => commands.add(args),
        );

        expect(await nav.seekPrevious(), isTrue);
        expect(await nav.repeatCurrent(), isTrue);
        expect(await nav.seekNext(), isTrue);
        // Out-of-range deltas clamp safely to -1 / 1.
        expect(await nav.seekRelative(delta: -5), isTrue);
        expect(await nav.seekRelative(delta: 9), isTrue);

        expect(commands, [
          ['sub-seek', '-1'],
          ['sub-seek', '0'],
          ['sub-seek', '1'],
          ['sub-seek', '-1'],
          ['sub-seek', '1'],
        ]);
      },
    );

    test(
      'FiraSubtitleLineNavigator invokes seekToRelativeSubtitleCue over Media3 MethodChannel',
      () async {
        final calls = <MethodCall>[];
        const channel = MethodChannel(FiraSubtitleLineNavigator.media3ChannelName);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              return true;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        const nav = FiraSubtitleLineNavigator(media3Channel: channel);
        expect(await nav.seekPrevious(isMedia3: true), isTrue);
        expect(await nav.repeatCurrent(isMedia3: true), isTrue);
        expect(await nav.seekNext(isMedia3: true), isTrue);

        expect(calls.length, 3);
        expect(
          calls.map((c) => c.method),
          everyElement(FiraSubtitleLineNavigator.media3SeekMethod),
        );
        expect(
          calls.map((c) => (c.arguments as Map)['delta']),
          [-1, 0, 1],
        );
      },
    );

    test(
      'FiraSubtitleLineNavigator falls back cleanly to parsed SRT/VTT cue timestamps on Media3',
      () async {
        final seeks = <Duration>[];
        final nav = FiraSubtitleLineNavigator(
          media3CueSeekOverride: (_) async => false,
        );
        const cues = [1500, 5000, 9200, 14000];

        final okNext = await nav.seekNext(
          isMedia3: true,
          fallbackCueStartsMs: cues,
          currentPosition: const Duration(milliseconds: 5200),
          onFallbackSeek: (pos) async => seeks.add(pos),
        );
        final okRepeat = await nav.repeatCurrent(
          isMedia3: true,
          fallbackCueStartsMs: cues,
          currentPosition: const Duration(milliseconds: 6800),
          onFallbackSeek: (pos) async => seeks.add(pos),
        );
        final okPrev = await nav.seekPrevious(
          isMedia3: true,
          fallbackCueStartsMs: cues,
          currentPosition: const Duration(milliseconds: 5020),
          onFallbackSeek: (pos) async => seeks.add(pos),
        );

        expect(okNext, isTrue);
        expect(okRepeat, isTrue);
        expect(okPrev, isTrue);
        expect(seeks, const [
          Duration(milliseconds: 9200),
          Duration(milliseconds: 5000),
          Duration(milliseconds: 1500),
        ]);
      },
    );

    test(
      'parseCueStartsMs parses SRT and WebVTT while skipping NOTE/STYLE blocks and deduplicating',
      () {
        const srt = '''
\uFEFF1
00:00:01,500 --> 00:00:03,000
Hello world!

2
00:00:05,250 --> 00:00:07,000
Line two

3
00:00:05,250 --> 00:00:08,000
Simultaneous speaker
''';
        expect(FiraSubtitleLineNavigator.parseCueStartsMs(srt), [1500, 5250]);

        const vtt = '''
WEBVTT

NOTE
00:00:00.100 --> 00:00:00.900
Should be ignored

00:02.5 --> 00:04.000 align:start line:90%
Short VTT timestamp

cue-2
01:02:03.456 --> 01:02:06.789
Full VTT timestamp
''';
        expect(FiraSubtitleLineNavigator.parseCueStartsMs(vtt), [
          2500,
          3723456,
        ]);
      },
    );

    test(
      'findRelativeCuePositionMs handles boundary jitter, first/last bounds, and empty lists',
      () {
        const cues = [1000, 5000, 9000, 15000];

        // Exact seek landing 15ms early on 5000 should still treat 5000 as current.
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(cues, 4985, 0),
          5000,
        );
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(cues, 4985, 1),
          9000,
        );
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(cues, 4985, -1),
          1000,
        );

        // Before first cue
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(cues, 200, 1),
          1000,
        );
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(cues, 200, 0),
          isNull,
        );
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(cues, 200, -1),
          isNull,
        );

        // At first cue -> no previous cue
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(cues, 1050, -1),
          isNull,
        );

        // At/after last cue -> no next cue
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(cues, 16000, 1),
          isNull,
        );
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(cues, 16000, 0),
          15000,
        );
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(cues, 16000, -1),
          9000,
        );

        // Empty list
        expect(
          FiraSubtitleLineNavigator.findRelativeCuePositionMs(const [], 3000, 1),
          isNull,
        );
      },
    );

    testWidgets(
      'SubtitleLineNavBar renders < Sub / ↻ / Sub > and triggers callbacks cleanly',
      (tester) async {
        var prevCount = 0;
        var repeatCount = 0;
        var nextCount = 0;

        await tester.pumpWidget(
          _wrapApp(
            SubtitleLineNavBar(
              onPreviousLine: () => prevCount++,
              onRepeatLine: () => repeatCount++,
              onNextLine: () => nextCount++,
            ),
          ),
        );

        expect(find.text('< Sub'), findsOneWidget);
        expect(find.text('↻'), findsOneWidget);
        expect(find.text('Sub >'), findsOneWidget);

        await tester.tap(find.byKey(const Key('subtitle_line_nav_prev')));
        await tester.tap(find.byKey(const Key('subtitle_line_nav_repeat')));
        await tester.tap(find.byKey(const Key('subtitle_line_nav_next')));
        await tester.pumpAndSettle();

        expect(prevCount, 1);
        expect(repeatCount, 1);
        expect(nextCount, 1);

        // Disabled bar ignores taps.
        await tester.pumpWidget(
          _wrapApp(
            SubtitleLineNavBar(
              enabled: false,
              onPreviousLine: () => prevCount++,
              onRepeatLine: () => repeatCount++,
              onNextLine: () => nextCount++,
            ),
          ),
        );
        await tester.tap(find.byKey(const Key('subtitle_line_nav_next')));
        await tester.pumpAndSettle();
        expect(nextCount, 1);
      },
    );
  });

  group('2. Subtitle Character Encoding Override (sub-codepage)', () {
    test('FiraSubtitleEncoding exposes exact mpv sub-codepage mappings', () {
      expect(
        {for (final e in FiraSubtitleEncoding.values) e: e.mpvCodepage},
        {
          FiraSubtitleEncoding.auto: 'auto',
          FiraSubtitleEncoding.utf8: 'utf8',
          FiraSubtitleEncoding.gb18030: 'gb18030',
          FiraSubtitleEncoding.big5: 'big5',
          FiraSubtitleEncoding.shiftJis: 'cp932',
          FiraSubtitleEncoding.eucKr: 'cp949',
          FiraSubtitleEncoding.windows1252: 'cp1252',
          FiraSubtitleEncoding.windows1251: 'cp1251',
        },
      );

      expect(
        FiraSubtitleEncoding.fromCodepage('cp932'),
        FiraSubtitleEncoding.shiftJis,
      );
      expect(
        FiraSubtitleEncoding.fromCodepage('UTF-8'),
        FiraSubtitleEncoding.utf8,
      );
      expect(
        FiraSubtitleEncoding.fromCodepage('gbk'),
        FiraSubtitleEncoding.gb18030,
      );
      expect(
        FiraSubtitleEncoding.fromCodepage('cp949'),
        FiraSubtitleEncoding.eucKr,
      );
      expect(
        FiraSubtitleEncoding.fromCodepage('unknown_encoding'),
        FiraSubtitleEncoding.auto,
      );
    });

    test(
      'applyMpvSubtitleEncoding sets sub-codepage and triggers sub-reload only when active',
      () async {
        final props = <String, String>{};
        final cmds = <List<String>>[];

        final appliedActive = await applyMpvSubtitleEncoding(
          null,
          FiraSubtitleEncoding.shiftJis,
          hasActiveSubtitle: true,
          propertySetterOverride: (k, v) async => props[k] = v,
          commandRunnerOverride: (args) async => cmds.add(args),
        );
        expect(appliedActive, isTrue);
        expect(props['sub-codepage'], 'cp932');
        expect(cmds, [
          ['sub-reload'],
        ]);

        cmds.clear();
        final appliedInactive = await applyMpvSubtitleEncoding(
          null,
          FiraSubtitleEncoding.windows1251,
          hasActiveSubtitle: false,
          propertySetterOverride: (k, v) async => props[k] = v,
          commandRunnerOverride: (args) async => cmds.add(args),
        );
        expect(appliedInactive, isTrue);
        expect(props['sub-codepage'], 'cp1251');
        expect(cmds, isEmpty);
      },
    );

    testWidgets(
      'SubtitleEncodingSelectorRow selects encodings and guards Media3',
      (tester) async {
        var selected = FiraSubtitleEncoding.auto;
        var isMedia3 = false;
        late StateSetter rebuild;

        await tester.pumpWidget(
          _wrapApp(
            StatefulBuilder(
              builder: (_, setState) {
                rebuild = setState;
                return SubtitleEncodingSelectorRow(
                  selected: selected,
                  isMedia3Active: isMedia3,
                  onChanged: (enc) => setState(() => selected = enc),
                );
              },
            ),
          ),
        );

        for (final enc in FiraSubtitleEncoding.values) {
          expect(
            find.byKey(Key('subtitle_encoding_chip_${enc.name}')),
            findsOneWidget,
          );
        }

        await tester.tap(
          find.byKey(const Key('subtitle_encoding_chip_gb18030')),
        );
        await tester.pumpAndSettle();
        expect(selected, FiraSubtitleEncoding.gb18030);

        rebuild(() => isMedia3 = true);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('subtitle_encoding_media3_note')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('subtitle_encoding_chip_gb18030')),
          findsNothing,
        );
      },
    );
  });

  group('3. Dual Subtitle Polish (secondary-sub-ass-override & Media3 banner)', () {
    test(
      'FiraSecondarySubAssOverride maps cleanly to secondary-sub-ass-override',
      () async {
        final props = <String, String>{};

        for (final mode in FiraSecondarySubAssOverride.values) {
          await DualSubtitleMpvControls.setSecondaryAssOverride(
            null,
            mode,
            propertySetterOverride: (k, v) async => props[k] = v,
          );
          expect(props['secondary-sub-ass-override'], mode.mpvValue);
          expect(FiraSecondarySubAssOverride.fromMpvValue(mode.mpvValue), mode);
        }
        expect(
          FiraSecondarySubAssOverride.fromMpvValue('invalid'),
          FiraSecondarySubAssOverride.no,
        );
      },
    );

    testWidgets(
      'Media3DualSubtitleSwitchBanner shows 1-tap Switch to libmpv action',
      (tester) async {
        var switched = 0;
        await tester.pumpWidget(
          _wrapApp(
            Media3DualSubtitleSwitchBanner(
              onSwitchToLibmpv: () => switched++,
            ),
          ),
        );

        expect(
          find.text('Switch to libmpv for Dual Subtitles'),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('media3_dual_sub_switch_libmpv_btn')),
        );
        await tester.pumpAndSettle();
        expect(switched, 1);
      },
    );

    testWidgets(
      'SecondarySubtitleControlsSection exposes ASS override chips & Media3 1-tap switch banner',
      (tester) async {
        var overrideMode = FiraSecondarySubAssOverride.no;
        var isMedia3 = false;
        var switchTapped = 0;
        late StateSetter rebuild;

        await tester.pumpWidget(
          _wrapApp(
            StatefulBuilder(
              builder: (_, setState) {
                rebuild = setState;
                return SecondarySubtitleControlsSection(
                  selectableTracks: [
                    SubtitleTrack('1', 'English', 'en'),
                    SubtitleTrack('2', 'Chinese', 'zh'),
                  ],
                  externalSubtitles: const <FiraExternalSubtitle>[],
                  secondarySubId: '2',
                  onSecondarySubChanged: (_) {},
                  secondarySubAssOverride: overrideMode,
                  onSecondarySubAssOverrideChanged: (m) =>
                      setState(() => overrideMode = m),
                  isMedia3Active: isMedia3,
                  onSwitchToLibmpv: () => switchTapped++,
                );
              },
            ),
          ),
        );

        expect(
          find.byKey(const Key('secondary_sub_ass_override_row')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('secondary_sub_ass_override_force')),
        );
        await tester.pumpAndSettle();
        expect(overrideMode, FiraSecondarySubAssOverride.force);

        rebuild(() => isMedia3 = true);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('secondary_sub_media3_guard')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('media3_dual_sub_switch_libmpv_btn')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const Key('media3_dual_sub_switch_libmpv_btn')),
        );
        await tester.pumpAndSettle();
        expect(switchTapped, 1);
      },
    );
  });
}
