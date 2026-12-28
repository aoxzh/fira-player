import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fira_player/src/bridge/app_diagnostic_log.dart';
import 'package:fira_player/src/features/anime/kazumi_webview_sniffer.dart';
import 'package:fira_player/src/features/player/bluray_menu_overlay.dart';
import 'package:fira_player/src/features/player/live_thumbnail_preview.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_seekbar_track.dart';
import 'package:fira_player/src/features/player/player_settings_sheet.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/features/sources/bluray_folder_opener.dart';
import 'package:fira_player/src/features/sources/local_media_scanner.dart';
import 'package:fira_player/src/features/sources/open_url_dialog.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/rust/api.dart' as rust_api;
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

class _FakeThumbnailExtractor implements LiveThumbnailFrameExtractor {
  int openCount = 0;
  int disposeCount = 0;
  final List<Duration> extractedPositions = [];
  Duration artificialDelay = Duration.zero;

  @override
  Future<void> ensureOpened(
    String uri, {
    Map<String, String>? httpHeaders,
  }) async {
    openCount++;
  }

  @override
  Future<Uint8List?> extractFrame(Duration position) async {
    if (artificialDelay > Duration.zero) {
      await Future<void>.delayed(artificialDelay);
    }
    extractedPositions.add(position);
    return Uint8List.fromList([0xFF, 0xD8, position.inSeconds & 0xFF, 0xD9]);
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

void main() {
  group('MPV playlist fix, Windows tuning & custom mpv.conf', () {
    test(
      'buildMpvProperties enables load-unsafe-playlists, protocol whitelist, Windows d3d11va,auto-safe & custom mpv.conf',
      () {
        const settings = PlayerEngineSettings(
          hwdecMode: FiraHwdecMode.auto,
          renderProfile: FiraRenderProfile.smooth,
          deinterlaceMode: FiraDeinterlaceMode.auto,
          deband: true,
          aspectRatio: FiraAspectRatioPreset.r235x1,
          audioLoudnorm: true,
          customMpvConf: '''
# Comment line
sub-auto = all
audio-channels=stereo # inline comment
bad key=ignored
video-sync=display-resample
''',
        );

        final roundTrip = PlayerEngineSettings.fromJson(settings.toJson());
        expect(roundTrip, equals(settings));

        final winProps = settings.buildMpvProperties(
          isWindows: true,
          isAndroid: false,
          isMacOS: false,
          isIOS: false,
          isLinux: false,
        );

        expect(winProps['hwdec'], 'd3d11va,d3d11va-copy,auto-safe');
        expect(winProps['load-unsafe-playlists'], 'yes');
        expect(winProps['ytdl'], 'no');
        expect(
          winProps['demuxer-lavf-o'],
          contains('protocol_whitelist=[file,http,https,tcp,tls,crypto'),
        );
        expect(winProps['hls-bitrate'], 'max');
        expect(winProps['network-timeout'], '15');
        expect(winProps['interpolation'], 'no');
        expect(winProps['deinterlace'], 'auto');
        expect(winProps['deband'], 'yes');
        expect(winProps['video-aspect-override'], '2.35:1');
        expect(winProps['af'], contains('lavfi=[loudnorm]'));
        expect(winProps['sub-auto'], 'all');
        expect(winProps['audio-channels'], 'stereo');
        expect(winProps['video-sync'], 'display-resample');
        expect(winProps.containsKey('bad key'), isFalse);
      },
    );

    test(
      'selectBlurayPlaybackUri prefers playableUri (.m2ts/Concat) over bd:// nativeBdUri',
      () {
        final planWithPlayable = rust_api.BlurayPlaybackPlanDto(
          playlistId: 800,
          playlistName: '00800.mpls',
          discTitle: 'Sample Disc',
          playableUri: 'http://127.0.0.1:42000/stream/concat-800',
          viaProxy: true,
          nativeBdUri: 'bd://800/D:/Disc',
          segmentUrls: const ['http://127.0.0.1:42000/stream/concat-800'],
          chapters: const [],
          durationMs: BigInt.from(7200000),
        );
        expect(
          selectBlurayPlaybackUri(planWithPlayable, 'D:/Disc'),
          'http://127.0.0.1:42000/stream/concat-800',
        );

        final planFallback = rust_api.BlurayPlaybackPlanDto(
          playlistId: 800,
          playlistName: '00800.mpls',
          discTitle: 'Sample Disc',
          playableUri: '',
          viaProxy: false,
          nativeBdUri: 'bd://800/D:/Disc',
          segmentUrls: const [],
          chapters: const [],
          durationMs: BigInt.from(7200000),
        );
        expect(
          selectBlurayPlaybackUri(planFallback, 'D:/Disc'),
          'bd://800/D:/Disc',
        );
      },
    );
  });

  group('Real-time seekbar live thumbnail preview (thumbfast)', () {
    test(
      'lazy-initializes, debounces stale seeks, caches in 2s LRU (max 48) and disposes cleanly',
      () async {
        final extractor = _FakeThumbnailExtractor();
        final controller = LiveThumbnailPreviewController(
          uri: 'http://127.0.0.1:8080/video.mkv',
          extractor: extractor,
          bucketSeconds: 2,
          maxCacheEntries: 3,
          debounceDuration: const Duration(milliseconds: 25),
        );

        expect(extractor.openCount, 0);

        // Rapid scrub: first request is cancelled by the second within debounce window.
        final f1 = controller.requestFrame(const Duration(seconds: 10));
        final f2 = controller.requestFrame(const Duration(seconds: 21));
        expect(await f1, isNull);
        final frame2 = await f2;
        expect(frame2, isNotNull);
        expect(frame2!.imageBytes, isNotEmpty);
        expect(extractor.openCount, 1);
        expect(extractor.extractedPositions, [const Duration(seconds: 20)]);

        // Same 2s bucket hits LRU cache immediately without invoking extractor.
        final hit = await controller.requestFrame(const Duration(seconds: 20));
        expect(hit?.imageBytes, equals(frame2.imageBytes));
        expect(extractor.extractedPositions.length, 1);

        // Fill beyond maxCacheEntries=3 and confirm LRU eviction.
        await controller.requestFrame(const Duration(seconds: 30));
        await controller.requestFrame(const Duration(seconds: 40));
        await controller.requestFrame(const Duration(seconds: 50));
        expect(controller.cacheLength, 3);

        // Composed loader checks primary Trickplay first, then falls back to live preview.
        final composed = controller.composeWithPrimary(
          (_) async => null,
        );
        final fallbackHit = await composed(const Duration(seconds: 50));
        expect(fallbackHit?.hasArtwork, isTrue);

        await controller.dispose();
        expect(controller.isDisposed, isTrue);
        expect(extractor.disposeCount, 1);
        expect(await controller.requestFrame(const Duration(seconds: 60)), isNull);
      },
    );

    testWidgets(
      'ChapterSeekbarTrack shows floating thumbnail bubble on mouse hover without throwing',
      (tester) async {
        await tester.pumpWidget(
          _wrapApp(
            Center(
              child: SizedBox(
                width: 480,
                height: 160,
                child: ChapterSeekbarTrack(
                  valueMs: 30000,
                  bufferMs: 60000,
                  maxMs: 120000,
                  chapters: const [
                    FiraPlayerChapter(
                      index: 0,
                      title: 'Opening',
                      start: Duration.zero,
                    ),
                  ],
                  activeColor: FiraPalette.darkAccent,
                  onChangeStart: () {},
                  onChanged: (_) {},
                  onChangeEnd: (_) {},
                ),
              ),
            ),
          ),
        );

        final gesture = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await gesture.addPointer(location: Offset.zero);
        addTearDown(gesture.removePointer);

        final center = tester.getCenter(find.byType(ChapterSeekbarTrack));
        await gesture.moveTo(center);
        await tester.pump();
        expect(find.byKey(const Key('seekbar_thumbnail_bubble')), findsOneWidget);

        await gesture.moveTo(const Offset(1, 1));
        await tester.pump();
      },
    );
  });

  group('VLC-style Open URL, Auto Local Scan & Diagnostic Logging', () {
    test(
      'resolvePastedUrlForPlayback plays direct streams immediately and extracts webpage URLs',
      () async {
        final direct = await resolvePastedUrlForPlayback(
          rawUrl: 'https://cdn.example.com/movie/index.m3u8',
          referer: 'https://site.example.com/',
        );
        expect(direct.extractedFromWebPage, isFalse);
        expect(direct.target.container, 'm3u8');
        expect(direct.httpHeaders?['Referer'], 'https://site.example.com/');

        var calledWeb = false;
        final fromPage = await resolvePastedUrlForPlayback(
          rawUrl: 'https://anime.example.com/watch/ep1',
          webExtractor: (uri, {headers}) async {
            calledWeb = true;
            return const ExtractedWebStream(
              streamUrl: 'https://media.example.com/ep1/stream.mp4',
              httpHeaders: {'Referer': 'https://anime.example.com/'},
            );
          },
        );
        expect(calledWeb, isTrue);
        expect(fromPage.extractedFromWebPage, isTrue);
        expect(fromPage.target.uri, 'https://media.example.com/ep1/stream.mp4');
        expect(
          fromPage.httpHeaders?['Referer'],
          'https://anime.example.com/',
        );
      },
    );

    testWidgets(
      'showOpenUrlPlaybackDialog submits pasted URL and invokes playback callback',
      (tester) async {
        ResolvedUrlPlayback? launched;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (ctx) => FilledButton(
                onPressed: () => unawaited(
                  showOpenUrlPlaybackDialog(
                    ctx,
                    onResolvedPlayback: (r) async => launched = r,
                  ),
                ),
                child: const Text('Launch URL'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Launch URL'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('open_url_dialog')), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('open_url_input')),
          'https://stream.example.com/demo.mkv',
        );
        await tester.tap(find.byKey(const Key('open_url_play_btn')));
        await tester.pumpAndSettle();

        expect(launched?.target.uri, 'https://stream.example.com/demo.mkv');
        expect(launched?.target.container, 'mkv');
      },
    );

    test(
      'discoverLocalMediaFolders finds video files and BDMV folders quickly with bounded depth',
      () async {
        final root = await Directory.systemTemp.createTemp('fira_scan_test_');
        addTearDown(() => root.deleteSync(recursive: true));
        final movies = Directory('${root.path}${Platform.pathSeparator}Movies')
          ..createSync();
        File('${movies.path}${Platform.pathSeparator}demo.mkv').writeAsBytesSync(
          const [0, 1, 2],
        );
        final bd = Directory(
          '${movies.path}${Platform.pathSeparator}Disc1${Platform.pathSeparator}BDMV',
        )..createSync(recursive: true);
        File('${bd.path}${Platform.pathSeparator}index.bdmv').writeAsBytesSync(
          const [0],
        );

        final found = await discoverLocalMediaFolders(
          candidatesOverride: [
            ('Movies', movies.path),
            ('Missing', '${root.path}${Platform.pathSeparator}Nope'),
          ],
        );
        expect(found.length, 1);
        expect(found.first.label, 'Movies');
        expect(found.first.videoCount, 2);
      },
    );

    test(
      'AppDiagnosticLog writes fira-app.log, reads tail, and exports diagnostic bundle',
      () async {
        final logDir = await Directory.systemTemp.createTemp('fira_log_test_');
        addTearDown(() {
          AppDiagnosticLog.instance.setLogDirectoryOverride(null);
          if (logDir.existsSync()) logDir.deleteSync(recursive: true);
        });
        AppDiagnosticLog.instance.setLogDirectoryOverride(logDir);

        await AppDiagnosticLog.instance.info('Test', 'App booted');
        await AppDiagnosticLog.instance.error('Player', 'Sample playback error');
        final tail = await AppDiagnosticLog.instance.readCombinedTail();
        expect(tail, contains('App booted'));
        expect(tail, contains('Sample playback error'));

        final bundlePath = await AppDiagnosticLog.instance
            .exportDiagnosticSnapshot(appVersion: '0.2.1');
        expect(bundlePath, isNotNull);
        expect(File(bundlePath!).existsSync(), isTrue);
        expect(File(bundlePath).readAsStringSync(), contains('Sample playback error'));
      },
    );

    testWidgets(
      'PlayerSettingsSheet, PlaybackEngineSettingsCard & SettingsPage expose MPV power suite and diagnostic log actions',
      (tester) async {
        bool? steppedForward;
        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              child: Column(
                children: [
                  PlayerSettingsSheet(
                    settings: const PlayerEngineSettings(),
                    videoFit: FiraVideoFit.contain,
                    audioDelaySec: 0,
                    subDelaySec: 0,
                    onSettingsChanged: (_) {},
                    onVideoFitChanged: (_) {},
                    onAudioDelayChanged: (_) {},
                    onSubDelayChanged: (_) {},
                    onStepFrame: (fwd) => steppedForward = fwd,
                  ),
                  const PlaybackEngineSettingsCard(),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('osd_frame_step_fwd_btn')), findsOneWidget);
        await tester.ensureVisible(find.byKey(const Key('osd_frame_step_fwd_btn')));
        await tester.tap(find.byKey(const Key('osd_frame_step_fwd_btn')));
        expect(steppedForward, isTrue);

        expect(
          find.byKey(const Key('playback_engine_advanced_tile')),
          findsOneWidget,
        );
        await tester.ensureVisible(
          find.byKey(const Key('playback_engine_advanced_tile')),
        );
        await tester.tap(
          find.byKey(const Key('playback_engine_advanced_tile')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('settings_custom_mpv_conf_input')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('settings_custom_mpv_conf_save_btn')),
          findsOneWidget,
        );

        await tester.pumpWidget(_wrapApp(const SettingsPage()));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('settings_open_logs_btn')), findsOneWidget);
        expect(
          find.byKey(const Key('settings_export_logs_btn')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'BlurayMenuOverlay fires onSelectPlaylist when user taps another title',
      (tester) async {
        BlurayPlaylistItem? switched;
        const menu = BlurayDiscMenuData(
          discTitle: 'Cinema Disc',
          playlists: [
            BlurayPlaylistItem(
              playlistId: 800,
              title: 'Main Feature',
              duration: Duration(hours: 2),
              isMainFeature: true,
            ),
            BlurayPlaylistItem(
              playlistId: 801,
              title: 'Director Cut',
              duration: Duration(hours: 2, minutes: 15),
            ),
          ],
          activePlaylistId: 800,
        );
        await tester.pumpWidget(
          _wrapApp(
            BlurayMenuOverlay(
              data: menu,
              onSelectPlaylist: (pl) => switched = pl,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Director Cut'));
        await tester.pump();
        expect(switched?.playlistId, 801);
      },
    );
  });
}
