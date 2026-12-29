import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_unified_drawer.dart';
import 'package:fira_player/src/features/player/series_skip_preferences.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _InMemorySettingsCore extends FiraCoreService {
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
}) {
  return ProviderScope(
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

const _sampleTarget = FiraPlaybackTarget(
  itemId: 101,
  itemUid: 'ep:frieren-s01e01',
  title: 'Frieren: Beyond Journey\'s End',
  subtitle: 'S01E01 · The Journey\'s End',
  uri: 'http://127.0.0.1:8080/frieren_s01e01.mkv',
  viaProxy: false,
  container: 'mkv',
  sizeBytes: 4_500_000_000,
  resumePositionMs: 0,
  durationMs: 1_440_000, // 24 min
);

const _sampleEp1 = FiraMediaItem(
  id: 101,
  uid: 'ep:frieren-s01e01',
  kind: 'episode',
  parentId: 77,
  seasonNo: 1,
  episodeNo: 1,
  title: 'The Journey\'s End',
  durationMs: 1_440_000,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

const _sampleEp2 = FiraMediaItem(
  id: 102,
  uid: 'ep:frieren-s01e02',
  kind: 'episode',
  parentId: 77,
  seasonNo: 1,
  episodeNo: 2,
  title: 'It Didn\'t Have to Be Magic...',
  durationMs: 1_440_000,
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

void main() {
  group('1. OSD Declutter per UI_DESIGN_SPEC.md', () {
    testWidgets('VideoPlayerTopBar removes QuickTracks and caps right pill at 3 icons + more', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var qualityOpened = 0;
      var routesOpened = 0;
      await tester.pumpWidget(
        _wrapApp(
          Align(
            alignment: Alignment.topCenter,
            child: VideoPlayerTopBar(
              target: _sampleTarget,
              hasChapters: true,
              showStatsHud: false,
              hasRouteSwitcher: true,
              qualityLabel: '1080p',
              onOpenQuickTracks: () {},
              onOpenRoutes: () => routesOpened++,
              onOpenQuality: () => qualityOpened++,
              onBack: () {},
              onOpenChapters: () {},
              onOpenDanmaku: () {},
              onCaptureScreenshot: () {},
              onOpenEngineSettings: () {},
              onOpenCast: () {},
              onToggleStatsHud: () {},
              onToggleLock: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Duplicated QuickTracks button is completely removed from top bar.
      expect(find.byKey(const Key('osd_top_quick_tracks_btn')), findsNothing);

      // Strictly max 3 primary icons + 1 PopupMenuButton (which renders 1 internal IconButton = 4 total).
      final rightPill = find.byKey(const Key('osd_top_right_pill'));
      final iconBtns = find.descendant(
        of: rightPill,
        matching: find.byType(IconButton),
      );
      expect(iconBtns.evaluate().length, 4);
      expect(find.byKey(const Key('osd_top_cast_btn')), findsOneWidget);
      expect(find.byKey(const Key('osd_top_settings_btn')), findsOneWidget);
      expect(find.byKey(const Key('osd_top_lock_btn')), findsOneWidget);
      expect(find.byKey(const Key('osd_top_more_menu_btn')), findsOneWidget);

      // Quality & Routes are cleanly reachable in the ••• overflow menu.
      await tester.tap(find.byKey(const Key('osd_top_more_menu_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('1080p'));
      await tester.pumpAndSettle();
      expect(qualityOpened, 1);

      await tester.tap(find.byKey(const Key('osd_top_more_menu_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.playlist_play_rounded));
      await tester.pumpAndSettle();
      expect(routesOpened, 1);
    });

    for (final cfg in [
      (label: 'desktop 1280x800', size: const Size(1280, 800), fullscreen: true),
      (label: 'mobile 390x844', size: const Size(390, 844), fullscreen: false),
    ]) {
      testWidgets('VideoPlayerBottomBar right side strictly caps at <= 4 controls on ${cfg.label}', (
        tester,
      ) async {
        tester.view.physicalSize = cfg.size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final posVN = ValueNotifier(const Duration(minutes: 4));
        final durVN = ValueNotifier(const Duration(minutes: 24));
        final bufVN = ValueNotifier(const Duration(minutes: 8));
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
        });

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
                volume: 80,
                speed: 1.0,
                speedSteps: const [0.5, 1.0, 1.5, 2.0],
                hasRouteSwitcher: true,
                qualityLabel: '1080p',
                showFullscreenButton: cfg.fullscreen,
                onOpenRoutes: () {},
                onOpenQuality: () {},
                onToggleFitCrop: () {},
                onToggleFullscreen: () {},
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

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('osd_quality_btn')), findsNothing);
        expect(find.byKey(const Key('osd_routes_btn')), findsNothing);

        final rightCluster = find.byKey(const Key('osd_bottom_right_actions'));
        expect(rightCluster, findsOneWidget);
        final row = tester.widget<Row>(rightCluster);
        expect(row.children.length, lessThanOrEqualTo(4));
      });
    }
  });

  group('2. GAP-02 Unified 4-Tab Cinema Drawer & GAP-08 Advanced Audio Output', () {
    test('PlayerEngineSettings & MpvEngineConfigurator emit GAP-08 audio output properties', () {
      const settings = PlayerEngineSettings(
        audioPassthroughMode: FiraAudioPassthroughMode.off,
        audioChannelMode: FiraAudioChannelMode.stereoDownmix,
        audioLoudnorm: true,
        audioNightModeDrc: true,
        audioVoiceBoost: true,
      );

      final roundTrip = PlayerEngineSettings.fromJson(settings.toJson());
      expect(roundTrip.audioChannelMode, FiraAudioChannelMode.stereoDownmix);
      expect(roundTrip.effectiveAudioPassthroughMode, FiraAudioPassthroughMode.off);

      final props = settings.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(props['audio-spdif'], '');
      expect(props['audio-channels'], 'stereo');
      expect(props['audio-normalize-downmix'], 'yes');
      expect(props['af'], contains('loudnorm'));
      expect(props['af'], contains('dynaudnorm'));
      expect(props['af'], contains('acompressor'));

      final passthroughSettings = settings.copyWith(
        audioPassthroughMode: FiraAudioPassthroughMode.dolbyOnly,
      );
      final passthroughProps = passthroughSettings.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(passthroughProps['audio-spdif'], 'ac3,eac3,truehd');
      expect(passthroughProps['af'], isEmpty);

      final liveProps = MpvEngineConfigurator.buildAudioOutputProperties(
        passthroughMode: FiraAudioPassthroughMode.dtsOnly,
        channelMode: FiraAudioChannelMode.surround51,
        enhance: const PlayerAudioEnhanceState(
          gainPercent: 140,
          nightModeDrc: true,
          voiceBoost: false,
        ),
        loudnorm: false,
      );
      expect(liveProps['audio-spdif'], 'dts,dts-hd');
      expect(liveProps['audio-channels'], '5.1');
      expect(liveProps['audio-normalize-downmix'], 'no');
      expect(liveProps['af'], isEmpty);
    });

    test('SubtitleStyleConfig persists and exports sub-scale & sub-pos', () {
      final cfg = const SubtitleStyleConfig().copyWith(
        verticalPos: 88,
        subScale: 1.35,
      );
      final props = cfg.toMpvProperties();
      expect(props['sub-pos'], '88');
      expect(props['sub-scale'], '1.35');

      final rt = SubtitleStyleConfig.fromJson(cfg.toJson());
      expect(rt.verticalPos, 88);
      expect(rt.subScale, closeTo(1.35, 0.001));
    });

    testWidgets('PlayerUnifiedDrawer switches all 4 tabs and fires live callbacks', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(440, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var settings = const PlayerEngineSettings();
      var speed = 1.0;
      var zoom = 1.0;
      var fit = FiraVideoFit.contain;
      var shader = FiraShaderPreset.off;
      var audioDelay = 0.0;
      var subDelay = 0.0;
      var enhance = const PlayerAudioEnhanceState();
      var subStyle = const SubtitleStyleConfig();
      var seriesSkip = const SeriesSkipPreference();
      var activeTrack = const Track(
        audio: AudioTrack('1', 'Japanese Original', 'jpn', codec: 'flac', channels: '5.1'),
        subtitle: SubtitleTrack('1', 'Chinese ASS', 'chi', codec: 'ass'),
      );
      final sleepTimer = PlayerSleepTimerController();
      addTearDown(sleepTimer.dispose);

      const tracks = Tracks(
        audio: [
          AudioTrack('1', 'Japanese Original', 'jpn', codec: 'flac', channels: '5.1'),
          AudioTrack('2', 'English Dub', 'eng', codec: 'eac3', channels: '5.1'),
        ],
        subtitle: [
          SubtitleTrack('1', 'Chinese ASS', 'chi', codec: 'ass'),
          SubtitleTrack('2', 'English SRT', 'eng', codec: 'subrip'),
        ],
      );

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (_, setState) => PlayerUnifiedDrawer(
              settings: settings,
              speed: speed,
              sleepTimer: sleepTimer,
              seriesSkip: seriesSkip,
              videoZoom: zoom,
              videoFit: fit,
              shaderPreset: shader,
              tracks: tracks,
              activeTrack: activeTrack,
              audioDelaySec: audioDelay,
              subDelaySec: subDelay,
              audioEnhance: enhance,
              subtitleStyle: subStyle,
              onSettingsChanged: (s) => setState(() => settings = s),
              onSelectSpeed: (v) => setState(() => speed = v),
              onSetPointA: () {},
              onSetPointB: () {},
              onClearAb: () {},
              onSeriesSkipChanged: (p) => setState(() => seriesSkip = p),
              onVideoZoomChanged: (z) => setState(() => zoom = z),
              onVideoFitChanged: (f) => setState(() => fit = f),
              onShaderPresetChanged: (sh) => setState(() => shader = sh),
              onShaderOnlySub4kChanged: (_) {},
              onSelectAudioTrack: (t) =>
                  setState(() => activeTrack = activeTrack.copyWith(audio: t)),
              onAudioDelayChanged: (d) => setState(() => audioDelay = d),
              onAudioEnhanceChanged: (e) => setState(() => enhance = e),
              onSelectSubtitleTrack: (t) =>
                  setState(() => activeTrack = activeTrack.copyWith(subtitle: t)),
              onSubDelayChanged: (d) => setState(() => subDelay = d),
              onSubtitleStyleChanged: (c) => setState(() => subStyle = c),
              onSearchOnlineSubtitles: () {},
              onAiTranslateBilingual: () {},
              onOpenSubtitleStyleSheet: () {},
              onOpenAdvancedEngine: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 1: Playback
      expect(find.byKey(const Key('drawer_engine_status_strip')), findsOneWidget);
      await tester.tap(find.byKey(const Key('drawer_speed_1.5x')));
      await tester.pumpAndSettle();
      expect(speed, 1.5);

      await tester.ensureVisible(find.byKey(const Key('drawer_series_auto_skip_switch')));
      await tester.tap(find.byKey(const Key('drawer_series_auto_skip_switch')));
      await tester.pumpAndSettle();
      expect(seriesSkip.autoSkip, isTrue);

      // Tab 2: Video
      await tester.tap(find.byKey(const Key('drawer_tab_video')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('drawer_video_zoom_slider')), findsOneWidget);
      await tester.tap(find.byKey(const Key('drawer_shader_anime4kBalanced')));
      await tester.pumpAndSettle();
      expect(shader, FiraShaderPreset.anime4kBalanced);

      // Tab 3: Audio (GAP-08)
      await tester.tap(find.byKey(const Key('drawer_tab_audio')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('English Dub'));
      await tester.pumpAndSettle();
      expect(activeTrack.audio.id, '2');

      await tester.tap(find.byKey(const Key('drawer_audio_delay_plus')));
      await tester.pumpAndSettle();
      expect(audioDelay, closeTo(0.05, 0.001));

      await tester.ensureVisible(find.byKey(const Key('drawer_channel_stereoDownmix')));
      await tester.tap(find.byKey(const Key('drawer_channel_stereoDownmix')));
      await tester.pumpAndSettle();
      expect(settings.audioChannelMode, FiraAudioChannelMode.stereoDownmix);

      await tester.ensureVisible(find.byKey(const Key('drawer_voice_boost_switch')));
      await tester.tap(find.byKey(const Key('drawer_voice_boost_switch')));
      await tester.pumpAndSettle();
      expect(enhance.voiceBoost, isTrue);

      // Tab 4: Subtitles
      await tester.tap(find.byKey(const Key('drawer_tab_subtitles')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('English SRT'));
      await tester.pumpAndSettle();
      expect(activeTrack.subtitle.id, '2');

      await tester.tap(find.byKey(const Key('drawer_sub_delay_minus')));
      await tester.pumpAndSettle();
      expect(subDelay, closeTo(-0.1, 0.001));

      expect(find.byKey(const Key('drawer_sub_pos_slider')), findsOneWidget);
      expect(find.byKey(const Key('drawer_sub_scale_slider')), findsOneWidget);
      expect(find.byKey(const Key('drawer_sub_online_btn')), findsOneWidget);
      expect(find.byKey(const Key('drawer_sub_ai_btn')), findsOneWidget);
      expect(find.byKey(const Key('drawer_sub_style_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PlayerUnifiedDrawer renders cleanly across 4 locales (en/zh/zh-Hant/ja)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final locale in const [
        Locale('en'),
        Locale('zh'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        Locale('ja'),
      ]) {
        await tester.pumpWidget(
          _wrapApp(
            PlayerUnifiedDrawer(
              settings: const PlayerEngineSettings(),
              speed: 1.0,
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
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('player_unified_drawer')), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('3. GAP-01 Per-Series Intro/Outro Skip & Auto-Next Runtime', () {
    test('persists at exact key series_skip.<seriesId> and synthesizes safe windows', () async {
      final core = _InMemorySettingsCore();
      const queue = FiraPlaybackQueue(
        items: [_sampleEp1, _sampleEp2],
        currentIndex: 0,
      );
      final seriesId = resolveSeriesSkipKey(target: _sampleTarget, queue: queue);
      expect(seriesId, '77');

      const pref = SeriesSkipPreference(
        introSec: 90,
        outroSec: 90,
        autoSkip: true,
        autoNext: true,
      );
      await pref.save(core, seriesId);

      expect(core.store.containsKey('series_skip.77'), isTrue);
      final rawJson = jsonDecode(core.store['series_skip.77']!) as Map<String, dynamic>;
      expect(rawJson['introSec'], 90);
      expect(rawJson['outroSec'], 90);
      expect(rawJson['autoSkip'], isTrue);

      final loaded = await SeriesSkipPreference.load(core, seriesId);
      expect(loaded, equals(pref));

      // Synthesize windows when episode has no detected chapters.
      final synth = synthesizeSeriesSkipSegments(
        pref: loaded,
        totalDuration: const Duration(minutes: 24),
      );
      expect(synth.length, 2);
      expect(synth[0].kind, FiraSkipSegmentKind.intro);
      expect(synth[0].start, Duration.zero);
      expect(synth[0].end, const Duration(seconds: 90));
      expect(synth[1].kind, FiraSkipSegmentKind.outro);
      expect(synth[1].start, const Duration(minutes: 22, seconds: 30));
      expect(synth[1].end, const Duration(minutes: 24));

      // Existing detected chapter intro takes precedence; custom outro still synthesizes.
      final withExistingIntro = synthesizeSeriesSkipSegments(
        pref: loaded,
        totalDuration: const Duration(minutes: 24),
        existing: const [
          FiraSkipSegment(
            kind: FiraSkipSegmentKind.intro,
            title: 'OP Chapter',
            start: Duration(seconds: 45),
            end: Duration(seconds: 135),
          ),
        ],
      );
      expect(withExistingIntro.length, 2);
      expect(withExistingIntro.first.start, const Duration(seconds: 45));
      expect(withExistingIntro.last.kind, FiraSkipSegmentKind.outro);

      // Short clip clamps intro cleanly without exceeding half duration.
      final shortClip = synthesizeSeriesSkipSegments(
        pref: loaded,
        totalDuration: const Duration(seconds: 60),
      );
      expect(shortClip.length, 1);
      expect(shortClip.first.end, const Duration(seconds: 30));
    });

    testWidgets('synthesized intro triggers IntroSkipOverlay auto-skip and outro triggers UpNext', (
      tester,
    ) async {
      final posVN = ValueNotifier(const Duration(seconds: 10));
      final durVN = ValueNotifier(const Duration(minutes: 24));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
      });

      final segments = synthesizeSeriesSkipSegments(
        pref: const SeriesSkipPreference(
          introSec: 90,
          outroSec: 90,
          autoSkip: true,
        ),
        totalDuration: const Duration(minutes: 24),
      );

      Duration? skippedTo;
      await tester.pumpWidget(
        _wrapApp(
          Center(
            child: IntroSkipOverlay(
              positionListenable: posVN,
              skipSegments: segments,
              hasNextEpisode: true,
              autoSkipEnabled: true,
              showMarkIntroAction: false,
              autoSkipCountdownSeconds: 2,
              onSkipTo: (d) => skippedTo = d,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(SkipSegmentCapsule), findsOneWidget);

      // Countdown auto-skips to end of custom 90s intro.
      await tester.pump(const Duration(seconds: 2));
      expect(skippedTo, const Duration(seconds: 90));

      // Entering custom outro window triggers UpNext trigger state cleanly.
      final upNext = evaluateUpNextTrigger(
        nextItem: _sampleEp2,
        position: const Duration(minutes: 22, seconds: 45),
        duration: const Duration(minutes: 24),
        skipSegments: segments,
      );
      expect(upNext.shouldShow, isTrue);
      expect(upNext.reason, UpNextTriggerReason.outroSegment);
    });
  });

  group('4. GAP-05 Per-Title / Per-Series Track Memory', () {
    test('persists at track_pref.<seriesOrItemKey> and restores across episodes', () async {
      final core = _InMemorySettingsCore();
      const queueEp1 = FiraPlaybackQueue(
        items: [_sampleEp1, _sampleEp2],
        currentIndex: 0,
      );
      const queueEp2 = FiraPlaybackQueue(
        items: [_sampleEp1, _sampleEp2],
        currentIndex: 1,
      );

      final keyEp1 = resolveTrackMemoryKey(target: _sampleTarget, queue: queueEp1);
      final keyEp2 = resolveTrackMemoryKey(target: _sampleTarget, queue: queueEp2);
      expect(keyEp1, 'series_77');
      expect(keyEp2, 'series_77');

      const saved = PlayerTrackMemory(
        audioId: '2',
        audioLang: 'jpn',
        audioTitle: 'Japanese Original',
        subtitleId: '3',
        subtitleLang: 'zh-Hans',
        subtitleTitle: 'Simplified Chinese ASS',
        audioDelaySec: -0.05,
        subDelaySec: 0.2,
      );
      await saved.save(core, keyEp1);
      expect(core.store.containsKey('track_pref.series_77'), isTrue);

      final loaded = await PlayerTrackMemory.load(core, keyEp2);
      expect(loaded, isNotNull);
      expect(loaded!.audioLang, 'jpn');
      expect(loaded.subtitleLang, 'zh-Hans');

      // Episode 2 has reordered track IDs and slightly different ISO codes (`ja` / `chi`).
      const ep2Audio = [
        AudioTrack('1', 'English Dub', 'eng'),
        AudioTrack('5', 'Japanese Original', 'ja'),
      ];
      const ep2Subs = [
        SubtitleTrack('1', 'English', 'eng'),
        SubtitleTrack('4', '简体中文', 'chi'),
      ];

      expect(matchRememberedAudioTrack(ep2Audio, loaded)?.id, '5');
      expect(matchRememberedSubtitleTrack(ep2Subs, loaded)?.id, '4');

      // Explicit "Subtitles Off" is preserved across episodes too.
      const subOff = PlayerTrackMemory(subtitleId: 'no');
      expect(matchRememberedSubtitleTrack(ep2Subs, subOff)?.id, 'no');
    });
  });
}
