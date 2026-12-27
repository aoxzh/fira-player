import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/kazumi_source_sheet.dart';
import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/player/bluray_menu_overlay.dart';
import 'package:fira_player/src/features/player/disc_menu_interactive_layer.dart';
import 'package:fira_player/src/features/player/live_thumbnail_preview.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_format_badges.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/sources/bluray_folder_opener.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(Widget child, {Locale locale = const Locale('zh')}) {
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
  group('1. mpv Error Fix, 4K Pipeline & YaoPlayer Engine Presets', () {
    test('demuxer-lavf-o properly quotes protocol_whitelist with [...] to prevent mpv parse errors', () {
      const settings = PlayerEngineSettings();
      final props = settings.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        demuxerCacheDir: 'C:/tmp/cache',
        gpuShaderCacheDir: 'C:/tmp/shaders',
      );

      final lavf = props['demuxer-lavf-o']!;
      expect(lavf, contains('protocol_whitelist=['));
      expect(lavf, contains(']'));
      expect(lavf, contains('seg_max_retry=5'));
      expect(props['demuxer-cache-dir'], 'C:/tmp/cache');
      expect(props['gpu-shader-cache-dir'], 'C:/tmp/shaders');
      expect(props['dither'], 'fruit');
      expect(props['dither-depth'], 'auto');
      expect(props['fbo-format'], 'auto');
      expect(props['scale'], 'spline36');
      expect(props['hdr-compute-peak'], 'no');
      expect(props['target-colorspace-hint'], 'no');
      expect(props['deinterlace'], 'auto');
      expect(props['sub-codepage'], 'auto');
      expect(props['sub-file-paths'], 'subs;subtitles;字幕');
      expect(props['slang'], contains('zh-CN'));
      expect(props['alang'], contains('jpn'));
      expect(props['screenshot-high-bit-depth'], 'yes');

      final posixProps = settings.buildMpvProperties(
        isWindows: false,
        isAndroid: true,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(posixProps['sub-file-paths'], 'subs:subtitles:字幕');
    });

    test('Android selects gpu-next on API >= 29 (Android 10+ HDR/DV), gpu on API < 29, and disables Impeller', () {
      const autoSettings = PlayerEngineSettings();
      final cfgApi34 = MpvEngineConfigurator.createVideoControllerConfiguration(
        autoSettings,
        isAndroidOverride: true,
        androidSdkVersionOverride: 35,
      );
      expect(cfgApi34.vo, 'gpu-next');
      expect(cfgApi34.enableAndroidSurfaceProducer, isFalse);
      expect(cfgApi34.androidAttachSurfaceAfterVideoParameters, isFalse);
      expect(cfgApi34.hwdec, 'mediacodec,mediacodec-copy,auto-safe');

      final cfgApi31 = MpvEngineConfigurator.createVideoControllerConfiguration(
        autoSettings,
        isAndroidOverride: true,
        androidSdkVersionOverride: 31,
      );
      expect(cfgApi31.vo, 'gpu-next');

      final cfgApi28 = MpvEngineConfigurator.createVideoControllerConfiguration(
        autoSettings,
        isAndroidOverride: true,
        androidSdkVersionOverride: 28,
      );
      expect(cfgApi28.vo, 'gpu');

      // Dolby Vision Profile 5 hev1 stream with MediaCodec stripped colormatrix still detects DV badge.
      final dv5Badges = detectPlayerMediaFormatBadges(
        telemetry: const FiraLivePlaybackTelemetry(
          videoCodec: 'hevc',
          dolbyVisionProfile: 5,
          videoWidth: 3840,
          videoHeight: 1920,
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
      );
      expect(dv5Badges.any((b) => b.label == 'Dolby Vision'), isTrue);

      final embedSettings = autoSettings.copyWith(
        androidVideoRenderer: FiraAndroidVideoRenderer.mediacodecEmbed,
      );
      final cfgEmbed = MpvEngineConfigurator.createVideoControllerConfiguration(
        embedSettings,
        isAndroidOverride: true,
        androidSdkVersionOverride: 34,
      );
      expect(cfgEmbed.vo, 'mediacodec_embed');
      expect(cfgEmbed.hwdec, 'mediacodec');

      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('io.flutter.embedding.android.EnableImpeller'));
      expect(manifest, contains('android:value="false"'));
    });

    test('YaoPlayer 4-tier HDR brightness & 4-tier audio passthrough modes map accurately', () {
      final vividDolby = const PlayerEngineSettings().copyWith(
        hdrBrightnessPreset: FiraHdrBrightnessPreset.vivid,
        audioPassthroughMode: FiraAudioPassthroughMode.dolbyOnly,
      );
      final props = vividDolby.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(props['target-peak'], '150');
      expect(props['audio-spdif'], 'ac3,eac3,truehd');

      final rawDts = const PlayerEngineSettings().copyWith(
        hdrBrightnessPreset: FiraHdrBrightnessPreset.raw,
        audioPassthroughMode: FiraAudioPassthroughMode.dtsOnly,
      );
      final rawProps = rawDts.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(rawProps['tone-mapping'], 'clip');
      expect(rawProps['audio-spdif'], 'dts,dts-hd');

      expect(PlayerEngineSettings.fromJson(vividDolby.toJson()), vividDolby);
    });
  });

  group('2. Live Seekbar Thumbnail BMP Encoder & Frame Retention', () {
    test('encodeBgraToBmp24 produces valid 24-bit top-down BMP header & BGR pixels', () {
      // 2x2 BGRA image (row 0: blue, red; row 1: green, white)
      final bgra = Uint8List.fromList([
        0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF,
        0x00, 0xFF, 0x00, 0x80, 0xFF, 0xFF, 0xFF, 0xFF,
      ]);
      final bmp = encodeBgraToBmp24(
        bgraBytes: bgra,
        width: 2,
        height: 2,
        stride: 8,
      );
      expect(bmp, isNotNull);
      // 54 header + 2 rows * 8 padded bytes = 70 bytes
      expect(bmp!.length, 70);
      expect(bmp[0], 0x42); // 'B'
      expect(bmp[1], 0x4D); // 'M'
      final bd = ByteData.sublistView(bmp, 0, 54);
      expect(bd.getInt32(18, Endian.little), 2);
      expect(bd.getInt32(22, Endian.little), -2); // top-down
      expect(bd.getUint16(28, Endian.little), 24);
      // Pixel (0,0) BGR = (255, 0, 0)
      expect(bmp.sublist(54, 57), [0xFF, 0x00, 0x00]);
      // Pixel (1,0) BGR = (0, 0, 255)
      expect(bmp.sublist(57, 60), [0x00, 0x00, 0xFF]);
    });

    testWidgets('ChapterSeekbarTrack displays decoded BMP thumbnail frame during hover', (
      tester,
    ) async {
      final sampleBmp = encodeBgraToBmp24(
        bgraBytes: Uint8List(4 * 4 * 4)..fillRange(0, 64, 0x99),
        width: 4,
        height: 4,
        stride: 16,
      )!;

      await tester.pumpWidget(
        _wrapApp(
          Center(
            child: SizedBox(
              width: 480,
              height: 160,
              child: ChapterSeekbarTrack(
                valueMs: 10000,
                bufferMs: 30000,
                maxMs: 120000,
                chapters: const [],
                activeColor: FiraPalette.darkAccent,
                onRequestTrickplayFrame: (pos) async => TrickplayPreviewFrame(
                  position: pos,
                  imageBytes: sampleBmp,
                ),
                onChangeStart: () {},
                onChanged: (_) {},
                onChangeEnd: (_) {},
              ),
            ),
          ),
        ),
      );

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      await gesture.moveTo(tester.getCenter(find.byType(ChapterSeekbarTrack)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('seekbar_thumbnail_bubble')), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
    });
  });

  group('3. Interactive DVD & Blu-ray Disc Menus (HC-Player Parity)', () {
    test('mapViewportPointToVideoNormalized accurately handles 16:9 letterboxing and cover crop', () {
      // 1920x1080 video inside 1920x1480 viewport (200px top/bottom black bars)
      const viewport = Size(1920, 1480);
      // Click inside top black bar -> null
      expect(
        mapViewportPointToVideoNormalized(
          localPosition: const Offset(960, 100),
          viewportSize: viewport,
          videoWidth: 1920,
          videoHeight: 1080,
          fit: BoxFit.contain,
        ),
        isNull,
      );
      // Click exact center -> (0.5, 0.5)
      final center = mapViewportPointToVideoNormalized(
        localPosition: const Offset(960, 740),
        viewportSize: viewport,
        videoWidth: 1920,
        videoHeight: 1080,
        fit: BoxFit.contain,
      );
      expect(center, isNotNull);
      expect(center!.dx, closeTo(0.5, 0.001));
      expect(center.dy, closeTo(0.5, 0.001));

      // Top-left of active video rect -> (0.0, 0.0)
      final tl = mapViewportPointToVideoNormalized(
        localPosition: const Offset(0, 200),
        viewportSize: viewport,
        videoWidth: 1920,
        videoHeight: 1080,
        fit: BoxFit.contain,
      );
      expect(tl!.dx, closeTo(0.0, 0.001));
      expect(tl.dy, closeTo(0.0, 0.001));
    });

    test('detectLocalOpticalDisc detects BDMV, VIDEO_TS, and .iso disc images', () {
      final root = Directory.systemTemp.createTempSync('fira_disc_detect_');
      addTearDown(() => root.deleteSync(recursive: true));

      final dvdDir = Directory('${root.path}${Platform.pathSeparator}MyDvd');
      Directory('${dvdDir.path}${Platform.pathSeparator}VIDEO_TS')
          .createSync(recursive: true);
      final dvdHit = detectLocalOpticalDisc(dvdDir.path);
      expect(dvdHit, isNotNull);
      expect(dvdHit!.$2, OpticalDiscKind.dvd);

      final dvdSubHit = detectLocalOpticalDisc(
        '${dvdDir.path}${Platform.pathSeparator}VIDEO_TS',
      );
      expect(dvdSubHit?.$1, dvdDir.path);
      expect(dvdSubHit?.$2, OpticalDiscKind.dvd);

      final isoFile = File('${root.path}${Platform.pathSeparator}movie.iso')
        ..writeAsStringSync('UDF HEADER BDMV MARKER');
      final isoHit = detectLocalOpticalDisc(isoFile.path);
      expect(isoHit?.$2, OpticalDiscKind.bluray);

      const cfg = OpticalDiscLaunchConfig(
        discPath: 'D:/Disc',
        kind: OpticalDiscKind.dvd,
        interactiveMenu: true,
      );
      expect(cfg.mpvDeviceProperty, 'dvd-device');
      expect(cfg.mpvUri, 'dvd://menu');
    });

    testWidgets('DiscMenuInteractiveLayer dispatches normalized hover & tap clicks', (
      tester,
    ) async {
      final moves = <Offset>[];
      final clicks = <Offset>[];
      final navCmds = <BlurayDiscNavCommand>[];

      await tester.pumpWidget(
        _wrapApp(
          SizedBox(
            width: 800,
            height: 450,
            child: DiscMenuInteractiveLayer(
              active: true,
              discKind: OpticalDiscKind.bluray,
              videoFit: BoxFit.contain,
              videoWidth: 1920,
              videoHeight: 1080,
              topPad: 0,
              onMouseMove: moves.add,
              onMouseClick: clicks.add,
              onDiscNav: navCmds.add,
              onOpenTitleList: () {},
              onExitInteractive: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(400, 225));
      await tester.pump();
      expect(clicks.length, 1);
      expect(clicks.first.dx, closeTo(0.5, 0.01));
      expect(clicks.first.dy, closeTo(0.5, 0.01));

      await tester.tap(find.byKey(const Key('disc_menu_banner_popup_btn')));
      expect(navCmds, [BlurayDiscNavCommand.popup]);
    });
  });

  group('4. Ported Kazumi Engine, JSONPath Variables & Clean SourceSheet UI', () {
    test('KazumiPortedXPathParser & Kazumi API variables + episodePage execute cleanly', () {
      const apiRuleJson = '''
      {
        "api": "10",
        "type": "anime",
        "name": "ApiVarsRule",
        "version": "2.0",
        "baseURL": "https://api.example.invalid",
        "searchMode": "api",
        "chapterMode": "api",
        "searchApiConfig": {
          "request": {"method": "GET", "url": "https://api.example.invalid/search?q=@keyword"},
          "listPath": "\$.items[*]",
          "namePath": "\$.title",
          "sourcePath": "\$.id",
          "sourceTemplate": "https://api.example.invalid/detail/@source"
        },
        "chapterApiConfig": {
          "request": {"method": "GET", "url": "https://api.example.invalid/eps?id=@source"},
          "format": "nested",
          "variables": {"token": "\$.meta.token"},
          "roadsPath": "\$.roads[*]",
          "roadNamePath": "\$.label",
          "episodesPath": "\$.eps[*]",
          "episodeNamePath": "\$.name",
          "episodeUrlPath": "\$.slug",
          "episodePage": {
            "url": "/play/@source/@roadNumber-@episodeNumber",
            "query": {"slug": "@episodeUrl", "tk": "@token"}
          }
        }
      }
      ''';
      final rule = parseKazumiRulesJson(apiRuleJson).first;
      final roads = parseKazumiApiChapterResponse(
        rule: rule,
        config: rule.chapterApiConfig!,
        sourceId: '42',
        rawJson: jsonEncode({
          'meta': {'token': 'xyz99'},
          'roads': [
            {
              'label': 'Main Line',
              'eps': [
                {'name': 'EP 1', 'slug': 'ep-one'},
              ],
            },
          ],
        }),
      );
      expect(roads.length, 1);
      expect(roads.first.name, 'Main Line');
      expect(
        roads.first.episodes.first.url,
        'https://api.example.invalid/play/42/1-1?slug=ep-one&tk=xyz99',
      );
      expect(
        normalizeKazumiEpisodeUrl('https://site.example.invalid/sub/', '/watch/1'),
        'https://site.example.invalid/watch/1',
      );
    });

    testWidgets('KazumiLiveSearchPanel places hits first and collapses 0-hit/403 sources neatly', (
      tester,
    ) async {
      final hitRule = KazumiRuleModel.fromJson(const {
        'name': 'WorkingSource',
        'baseURL': 'https://ok.example.invalid',
        'searchURL': 'https://ok.example.invalid/?q=@keyword',
        'searchList': '//li',
        'searchName': './/a',
        'searchResult': './/a/@href',
      });
      final errRule = KazumiRuleModel.fromJson(const {
        'name': 'Blocked403Source',
        'baseURL': 'https://cf.example.invalid',
        'searchURL': 'https://cf.example.invalid/?q=@keyword',
        'searchList': '//li',
        'searchName': './/a',
        'searchResult': './/a/@href',
      });
      final emptyRule = KazumiRuleModel.fromJson(const {
        'name': 'EmptySource',
        'baseURL': 'https://empty.example.invalid',
        'searchURL': 'https://empty.example.invalid/?q=@keyword',
        'searchList': '//li',
        'searchName': './/a',
        'searchResult': './/a/@href',
      });

      await tester.pumpWidget(
        _wrapApp(
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: KazumiLiveSearchPanel(
              query: 'Test',
              totalSources: 3,
              completedSources: 3,
              groups: [
                KazumiRuleSearchGroup(
                  rule: errRule,
                  error: 'HTTP 403 Cloudflare anti-bot challenge',
                ),
                KazumiRuleSearchGroup(rule: emptyRule),
                KazumiRuleSearchGroup(
                  rule: hitRule,
                  items: const [
                    KazumiSearchItem(
                      ruleName: 'WorkingSource',
                      title: 'Avatar Seven Havens',
                      detailUrl: 'https://ok.example.invalid/watch/1',
                    ),
                  ],
                ),
              ],
              onItemTap: (_, _, _) {},
              onRetryRule: (_) {},
              onEditRuleKeyword: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hit item is immediately visible at top, while 403 & empty sources stay collapsed!
      expect(find.text('Avatar Seven Havens'), findsOneWidget);
      expect(
        find.byKey(const Key('kazumi_collapsed_unavailable_sources')),
        findsOneWidget,
      );
      expect(find.text('Blocked403Source'), findsNothing);
      expect(find.text('EmptySource'), findsNothing);

      // Expanding the collapsed disclosure reveals them cleanly
      await tester.tap(
        find.byKey(const Key('kazumi_collapsed_unavailable_sources')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Blocked403Source'), findsOneWidget);
      expect(find.text('EmptySource'), findsOneWidget);
    });
  });

  group('5. YaoPlayer Format Badges, Real Anime4K CNN Assets & Narrow Mobile OSD', () {
    test('detectPlayerMediaFormatBadges identifies Dolby Vision, HDR10, Atmos, DTS:X & Audio Vivid', () {
      final dvAtmos = detectPlayerMediaFormatBadges(
        telemetry: const FiraLivePlaybackTelemetry(
          colorMatrix: 'dolbyvision',
          videoCodec: 'hevc',
          audioCodec: 'truehd',
          audioCodecDesc: 'TrueHD Atmos',
          audioChannels: 8,
          videoWidth: 3840,
          videoHeight: 2160,
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
      );
      expect(dvAtmos.map((b) => b.label), contains('Dolby Vision'));
      expect(dvAtmos.map((b) => b.label), contains('4K UHD'));
      expect(dvAtmos.map((b) => b.label), contains('TrueHD Atmos 7.1'));

      final hdrDtsx = detectPlayerMediaFormatBadges(
        telemetry: const FiraLivePlaybackTelemetry(
          videoGamma: 'pq',
          videoPrimaries: 'bt.2020',
          audioCodecDesc: 'DTS-HD MA DTS:X',
          audioChannels: 6,
          videoWidth: 3840,
          videoHeight: 2160,
        ),
        videoParams: const VideoParams(),
        activeTrack: const Track(),
      );
      expect(hdrDtsx.map((b) => b.label), contains('HDR10'));
      expect(hdrDtsx.map((b) => b.label), contains('DTS:X 5.1'));
    });

    test('FiraShaderManager bundles real Kazumi Anime4K CNN shaders for desktop & Android', () {
      final desktopM = FiraShaderManager.assetFileNamesForPreset(
        FiraShaderPreset.anime4kBalanced,
        isAndroid: false,
      );
      expect(desktopM, [
        'Anime4K_Clamp_Highlights.glsl',
        'Anime4K_Restore_CNN_M_Compute.glsl',
      ]);
      for (final name in desktopM) {
        expect(File('assets/shaders/$name').existsSync(), isTrue);
      }

      final mobileS = FiraShaderManager.assetFileNamesForPreset(
        FiraShaderPreset.anime4kFast,
        isAndroid: true,
      );
      expect(mobileS, [
        'Anime4K_Clamp_Highlights.glsl',
        'Anime4K_Restore_CNN_S_Compute_Mobile.glsl',
      ]);
      for (final name in mobileS) {
        expect(File('assets/shaders/$name').existsSync(), isTrue);
      }
    });

    test('YaoPlayer shortcuts dispatch Backspace speed reset, Z/X sub delay, A/J tracks & Home menu', () {
      var resetCalled = false;
      var subDelta = 0.0;
      var audioCycled = false;
      var subCycled = false;
      var menuOpened = false;

      KeyEventResult send(LogicalKeyboardKey key) => dispatchPlayerKeyShortcut(
        KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyA,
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
        onResetSpeed: () => resetCalled = true,
        onSubDelayDelta: (d) => subDelta += d,
        onCycleAudioTrack: () => audioCycled = true,
        onCycleSubtitleTrack: () => subCycled = true,
        onOpenDiscTopMenu: () => menuOpened = true,
      );

      expect(send(LogicalKeyboardKey.backspace), KeyEventResult.handled);
      expect(resetCalled, isTrue);
      expect(send(LogicalKeyboardKey.keyZ), KeyEventResult.handled);
      expect(subDelta, closeTo(-0.1, 0.001));
      expect(send(LogicalKeyboardKey.keyX), KeyEventResult.handled);
      expect(subDelta, closeTo(0.0, 0.001));
      expect(send(LogicalKeyboardKey.keyA), KeyEventResult.handled);
      expect(audioCycled, isTrue);
      expect(send(LogicalKeyboardKey.keyJ), KeyEventResult.handled);
      expect(subCycled, isTrue);
      expect(send(LogicalKeyboardKey.home), KeyEventResult.handled);
      expect(menuOpened, isTrue);
    });

    testWidgets('VideoPlayerTopBar & VideoPlayerBottomBar render cleanly on narrow 360px phone without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final posVN = ValueNotifier<Duration>(const Duration(minutes: 5));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 45));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 8));
      final telemetryVN = ValueNotifier<FiraLivePlaybackTelemetry>(
        const FiraLivePlaybackTelemetry(
          hwdecCurrent: 'mediacodec',
          videoCodec: 'hevc',
          videoGamma: 'pq',
          actualFps: 24.0,
          videoWidth: 3840,
          videoHeight: 2160,
        ),
      );
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
        telemetryVN.dispose();
      });

      const target = FiraPlaybackTarget(
        itemId: 1,
        itemUid: 'v:1',
        title: 'Very Long 4K HDR Movie Title On A Narrow Mobile Screen',
        subtitle: '4K HDR10 · TrueHD',
        uri: 'file:///demo.mkv',
        viaProxy: false,
        container: 'mkv',
        sizeBytes: 1024,
        resumePositionMs: 0,
        durationMs: 2700000,
      );

      await tester.pumpWidget(
        _wrapApp(
          Column(
            children: [
              VideoPlayerTopBar(
                target: target,
                hasChapters: true,
                showStatsHud: false,
                hasBlurayMenu: true,
                onBack: () {},
                onOpenChapters: () {},
                onOpenBlurayMenu: () {},
                onOpenDanmaku: () {},
                onCaptureScreenshot: () {},
                onOpenEngineSettings: () {},
                onOpenCast: () {},
                onToggleStatsHud: () {},
                onToggleLock: () {},
              ),
              const Spacer(),
              VideoPlayerBottomBar(
                timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
                positionVN: posVN,
                durationVN: durVN,
                bufferVN: bufVN,
                playing: true,
                volume: 100,
                speed: 1.0,
                speedSteps: const [1.0, 1.5, 2.0],
                hasPreviousEpisode: true,
                hasNextEpisode: true,
                hasRouteSwitcher: true,
                liveSpecStrip: PlayerLiveSpecStrip(
                  telemetryListenable: telemetryVN,
                  videoWidth: 3840,
                  videoHeight: 2160,
                  videoParams: const VideoParams(),
                  activeTrack: const Track(),
                ),
                onPreviousEpisode: () {},
                onNextEpisode: () {},
                onOpenRoutes: () {},
                onOpenQuality: () {},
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
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Zero RenderFlex overflow exceptions + mobile overflow menu + live spec strip present!
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('osd_top_more_menu_btn')), findsOneWidget);
      expect(find.byKey(const Key('player_live_spec_strip')), findsOneWidget);
    });
  });
}
