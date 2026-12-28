import 'dart:async';
import 'dart:io';

import 'package:fira_player/src/features/anime/kazumi_webview_sniffer.dart';
import 'package:fira_player/src/features/player/player_gesture_helpers.dart';
import 'package:fira_player/src/features/player/player_gesture_prefs.dart';
import 'package:fira_player/src/features/sources/open_url_dialog.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/file_drop.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
  group('1. Cross-Platform File Drop, Subtitle/Playlist Classification & CLI Open-With', () {
    test('classifyDroppedPaths splits videos, subtitles, playlists, dirs & URLs while excluding .cue', () {
      final payload = classifyDroppedPaths(
        [
          '/media/Movie.4K.mkv',
          'file:///C:/Videos/Episode%2001.mp4',
          '/media/Movie.zh.srt',
          '/media/Movie.en.ASS',
          '/media/Movie.vtt',
          '/media/Movie.sup',
          '/media/Movie.sub',
          '/media/Movie.idx',
          '/media/queue.m3u8',
          '/media/cinema.xspf',
          '/media/series.pls',
          '/media/SeriesDir',
          'https://cdn.example.com/live/stream.m3u8',
          'rtsp://camera.local/h264',
          // Excluded non-video / audio CUE sheets:
          '/music/album.cue',
          '/music/track01.flac',
          'https://example.com/disc.cue',
          'file://evil-host/share/movie.mkv',
        ],
        isDirectory: (p) => p == '/media/SeriesDir',
      );

      expect(payload.videoFiles, [
        '/media/Movie.4K.mkv',
        'C:/Videos/Episode 01.mp4',
      ]);
      expect(payload.subtitleFiles, [
        '/media/Movie.zh.srt',
        '/media/Movie.en.ASS',
        '/media/Movie.vtt',
        '/media/Movie.sup',
        '/media/Movie.sub',
        '/media/Movie.idx',
      ]);
      expect(payload.playlistFiles, [
        '/media/queue.m3u8',
        '/media/cinema.xspf',
        '/media/series.pls',
      ]);
      expect(payload.directories, ['/media/SeriesDir']);
      expect(payload.networkUrls, [
        'https://cdn.example.com/live/stream.m3u8',
        'rtsp://camera.local/h264',
      ]);
      expect(payload.hasSubtitles, isTrue);
      expect(payload.hasPlaylists, isTrue);
      expect(payload.hasNetworkUrls, isTrue);
      expect(payload.isSubtitleOnly, isFalse);
    });

    test('FileDropListener routes subtitle drops to active player handler and broadcast stream', () async {
      final listener = FileDropListener.forTesting(
        const MethodChannel('dev.fira.player/file_drop_test_sub'),
      );
      addTearDown(listener.dispose);

      final shellPayloads = <FiraDroppedPayload>[];
      final subtitleEvents = <List<String>>[];
      final handledByPlayer = <String>[];

      final subMain = listener.stream.listen(shellPayloads.add);
      final subSubs = listener.subtitleDropStream.listen(subtitleEvents.add);
      addTearDown(() async {
        await subMain.cancel();
        await subSubs.cancel();
      });

      Future<bool> playerHandler(List<String> paths) async {
        handledByPlayer.addAll(paths);
        return true;
      }

      listener.registerActivePlayerSubtitleHandler(playerHandler);
      expect(listener.hasActivePlayerSubtitleHandler, isTrue);

      // Subtitle-only drop is handled directly by active player & subtitleDropStream
      // without disturbing the shell's main video-drop stream.
      await listener.handleMethodCall(
        const MethodCall(FileDropListener.onFilesDroppedMethod, [
          '/subs/episode1.ass',
          '/subs/episode1.srt',
        ]),
      );
      await Future<void>.delayed(Duration.zero);

      expect(handledByPlayer, ['/subs/episode1.ass', '/subs/episode1.srt']);
      expect(subtitleEvents, [
        ['/subs/episode1.ass', '/subs/episode1.srt'],
      ]);
      expect(shellPayloads, isEmpty);

      // Mixed video + subtitle drop triggers both active player subtitle hook and shell stream.
      await listener.handleMethodCall(
        const MethodCall(FileDropListener.onFilesDroppedMethod, [
          '/movies/clip.mkv',
          '/movies/clip.vtt',
        ]),
      );
      await Future<void>.delayed(Duration.zero);

      expect(shellPayloads.length, 1);
      expect(shellPayloads.first.videoFiles, ['/movies/clip.mkv']);
      expect(shellPayloads.first.subtitleFiles, ['/movies/clip.vtt']);
      expect(handledByPlayer.last, '/movies/clip.vtt');

      listener.unregisterActivePlayerSubtitleHandler(playerHandler);
      expect(listener.hasActivePlayerSubtitleHandler, isFalse);
    });

    test('FiraFileDropChannel buffers CLI launch args and delivers on first listen', () async {
      final channel = FiraFileDropChannel.forTesting(
        const MethodChannel('dev.fira.player/file_drop_test_cli'),
      );
      addTearDown(channel.dispose);

      final stored = channel.setInitialLaunchArgs([
        '--verbose',
        '-p',
        '/movies/launch.mkv',
        '/movies/watch.xspf',
        'https://stream.example.com/demo.mp4',
      ]);
      expect(stored, isNotNull);
      expect(stored!.videoFiles, ['/movies/launch.mkv']);
      expect(stored.playlistFiles, ['/movies/watch.xspf']);
      expect(stored.networkUrls, ['https://stream.example.com/demo.mp4']);
      expect(channel.pendingInitialLaunchPayload, equals(stored));

      final delivered = Completer<FiraDroppedPayload>();
      final sub = channel.listen((payload) {
        if (!delivered.isCompleted) delivered.complete(payload);
      });
      addTearDown(sub.cancel);

      final received = await delivered.future;
      expect(received, equals(stored));
      expect(channel.pendingInitialLaunchPayload, isNull);
    });

    test('native desktop runners and AndroidManifest wire drag-drop, CLI args & ACTION_VIEW', () {
      final macosSwift = File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();
      expect(macosSwift, contains('NSDraggingDestination'));
      expect(macosSwift, contains('registerForDraggedTypes([.fileURL])'));
      expect(macosSwift, contains('func performDragOperation'));
      expect(macosSwift, isNot(contains('override func draggingEntered')));
      expect(macosSwift, contains('dev.fira.player/file_drop'));

      final linuxCpp = File('linux/runner/my_application.cc').readAsStringSync();
      expect(linuxCpp, contains('drag-data-received'));
      expect(linuxCpp, contains('text/uri-list'));
      expect(linuxCpp, contains('dev.fira.player/file_drop'));
      expect(linuxCpp, contains('dart_entrypoint_arguments'));

      final winMain = File('windows/runner/main.cpp').readAsStringSync();
      expect(winMain, contains('GetCommandLineArguments'));
      expect(winMain, contains('set_dart_entrypoint_arguments'));

      final dartMain = File('lib/main.dart').readAsStringSync();
      expect(dartMain, contains('void main(List<String> args)'));
      expect(dartMain, contains('setInitialLaunchArgs(args)'));

      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android.intent.action.VIEW'));
      expect(manifest, contains('android:mimeType="video/*"'));
      expect(manifest, contains('android:scheme="file"'));
      expect(manifest, contains('android:scheme="content"'));
    });
  });

  group('2. Configurable Mouse Wheel & Middle-Click Bindings', () {
    test('PlayerGesturePrefs persists mouse wheel & middle-click prefs with safe defaults', () {
      const defaults = PlayerGesturePrefs();
      expect(defaults.mouseWheelAction, FiraMouseWheelAction.volume);
      expect(defaults.invertMouseWheel, isFalse);
      expect(defaults.ctrlWheelZoom, isTrue);
      expect(defaults.mouseMiddleClickAction, FiraMouseMiddleClickAction.playPause);

      // Backward compatibility: older JSON lacking mouse fields restores defaults.
      final legacy = PlayerGesturePrefs.fromJson(const {
        'doubleTapSeekSec': 15,
        'holdBoostSpeed': 2.5,
      });
      expect(legacy.doubleTapSeekSec, 15);
      expect(legacy.mouseWheelAction, FiraMouseWheelAction.volume);
      expect(legacy.invertMouseWheel, isFalse);
      expect(legacy.ctrlWheelZoom, isTrue);
      expect(legacy.mouseMiddleClickAction, FiraMouseMiddleClickAction.playPause);

      final custom = defaults.copyWith(
        mouseWheelAction: FiraMouseWheelAction.seek,
        invertMouseWheel: true,
        ctrlWheelZoom: false,
        mouseMiddleClickAction: FiraMouseMiddleClickAction.screenshot,
      );
      final roundTrip = PlayerGesturePrefs.fromJson(custom.toJson());
      expect(roundTrip, equals(custom));
    });

    test('resolveEffectiveMouseWheelAction and computeMouseWheelStepDirection handle Ctrl & inversion', () {
      expect(
        resolveEffectiveMouseWheelAction(
          configured: FiraMouseWheelAction.volume,
          ctrlWheelZoom: true,
          isControlPressed: true,
        ),
        FiraMouseWheelAction.zoom,
      );
      expect(
        resolveEffectiveMouseWheelAction(
          configured: FiraMouseWheelAction.seek,
          ctrlWheelZoom: false,
          isControlPressed: true,
        ),
        FiraMouseWheelAction.seek,
      );
      expect(
        computeMouseWheelStepDirection(scrollDeltaDy: -120, invertMouseWheel: false),
        1,
      );
      expect(
        computeMouseWheelStepDirection(scrollDeltaDy: -120, invertMouseWheel: true),
        -1,
      );
    });

    testWidgets('VideoPlayerGestureLayer dispatches configured wheel actions, Ctrl+wheel zoom & middle-click', (
      tester,
    ) async {
      final posVN = ValueNotifier(const Duration(minutes: 2));
      final durVN = ValueNotifier(const Duration(minutes: 20));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
      });

      var ctrlPressed = false;
      Duration? seekDelta;
      double? zoomDelta;
      double? speedDelta;
      var screenshotCount = 0;
      var muteCount = 0;

      Future<void> pumpLayer({
        required FiraMouseWheelAction wheelAction,
        bool invertWheel = false,
        bool ctrlZoom = true,
        FiraMouseMiddleClickAction middleClick = FiraMouseMiddleClickAction.screenshot,
      }) async {
        await tester.pumpWidget(
          _wrapApp(
            VideoPlayerGestureLayer(
              volume: 80,
              brightness: 1.0,
              speed: 1.0,
              zoomScale: 1.0,
              mouseWheelAction: wheelAction,
              invertMouseWheel: invertWheel,
              ctrlWheelZoom: ctrlZoom,
              mouseMiddleClickAction: middleClick,
              isControlPressedOverride: () => ctrlPressed,
              positionVN: posVN,
              durationVN: durVN,
              onHover: () {},
              onTapToggleOsd: () {},
              onRevealLockHint: () {},
              onSeekRelative: (d) => seekDelta = d,
              onSeekCommit: (_) {},
              onDoubleTapPlayPause: () {},
              onMouseWheelZoomDelta: (d) => zoomDelta = d,
              onMouseWheelSpeedDelta: (d) => speedDelta = d,
              onToggleMute: () => muteCount++,
              onTakeScreenshot: () => screenshotCount++,
              onBrightnessChanged: (_) {},
              onVolumeChanged: (_) {},
              onDragStateChanged: (_, _, _) {},
              onSpeedBoostChanged: (_, _) {},
              child: const SizedBox.expand(),
            ),
          ),
        );
        await tester.pump();
      }

      // 1. Seek action + inverted wheel: scroll up (-120) -> -5s
      await pumpLayer(
        wheelAction: FiraMouseWheelAction.seek,
        invertWheel: true,
        middleClick: FiraMouseMiddleClickAction.screenshot,
      );
      final center = tester.getCenter(find.byType(VideoPlayerGestureLayer));
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -120),
        ),
      );
      await tester.pump();
      expect(seekDelta, const Duration(seconds: -5));

      // 2. Ctrl + wheel overrides seek -> zoom!
      ctrlPressed = true;
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -120),
        ),
      );
      await tester.pump();
      expect(zoomDelta, closeTo(-0.1, 0.001));
      ctrlPressed = false;

      // 3. Speed wheel action
      await pumpLayer(
        wheelAction: FiraMouseWheelAction.speed,
        invertWheel: false,
        middleClick: FiraMouseMiddleClickAction.mute,
      );
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: center,
          scrollDelta: const Offset(0, -120),
        ),
      );
      await tester.pump();
      expect(speedDelta, closeTo(0.1, 0.001));

      // 4. Middle-click triggers mute
      await tester.tapAt(
        center,
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await tester.pump();
      expect(muteCount, 1);

      // 5. Middle-click triggers screenshot
      await pumpLayer(
        wheelAction: FiraMouseWheelAction.volume,
        middleClick: FiraMouseMiddleClickAction.screenshot,
      );
      await tester.tapAt(
        center,
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await tester.pump();
      expect(screenshotCount, 1);
    });
  });

  group('3. Direct URL Custom Headers & Cookie Support', () {
    test('parseCustomHttpHeaders parses multiline headers, dedupes case-insensitively & rejects malformed input', () {
      final parsed = parseCustomHttpHeaders('''
        # comment line
        Authorization: Bearer secret123
        x-custom-token: first
        X-Custom-Token: second
        Accept-Language: en-US,en;q=0.9
      ''');

      expect(parsed, {
        'Authorization': 'Bearer secret123',
        'X-Custom-Token': 'second',
        'Accept-Language': 'en-US,en;q=0.9',
      });

      expect(
        () => parseCustomHttpHeaders('MalformedLineWithoutColon'),
        throwsFormatException,
      );
      expect(
        () => parseCustomHttpHeaders('Bad Header Name: value'),
        throwsFormatException,
      );
    });

    test('resolvePastedUrlForPlayback merges Cookie, Referer, User-Agent & Custom Headers cleanly', () async {
      final direct = await resolvePastedUrlForPlayback(
        rawUrl: 'https://cdn.example.com/movie/index.m3u8',
        referer: 'https://origin.example.com/',
        userAgent: 'FiraCustomUA/1.0',
        cookie: 'session=abc; auth=xyz',
        customHeadersRaw: 'Authorization: Bearer tok\nreferer: https://old.example.com/\nX-Client: desktop',
      );
      expect(direct.httpHeaders, {
        'Authorization': 'Bearer tok',
        'X-Client': 'desktop',
        'Referer': 'https://origin.example.com/',
        'User-Agent': 'FiraCustomUA/1.0',
        'Cookie': 'session=abc; auth=xyz',
      });

      // Webpage extraction merges extracted headers with user overrides case-insensitively.
      final fromPage = await resolvePastedUrlForPlayback(
        rawUrl: 'https://watch.example.com/ep/1',
        cookie: 'user_cookie=1',
        customHeadersRaw: 'X-Extra: 42',
        webExtractor: (uri, {headers}) async => const ExtractedWebStream(
          streamUrl: 'https://media.example.com/ep1.mp4',
          httpHeaders: {
            'Referer': 'https://watch.example.com/',
            'cookie': 'default_cookie=0',
          },
        ),
      );
      expect(fromPage.httpHeaders?['Referer'], 'https://watch.example.com/');
      expect(fromPage.httpHeaders?['Cookie'], 'user_cookie=1');
      expect(fromPage.httpHeaders?['X-Extra'], '42');
      expect(fromPage.httpHeaders?.containsKey('cookie'), isFalse);
    });

    testWidgets('showOpenUrlPlaybackDialog accepts Cookie & Custom Headers inputs and forwards them', (
      tester,
    ) async {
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
              child: const Text('Open URL'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open URL'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('open_url_input')),
        'https://cdn.example.com/demo.mkv',
      );
      await tester.tap(find.byKey(const Key('open_url_headers_toggle_btn')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('open_url_referer_input')),
        'https://site.example.com/',
      );
      await tester.enterText(
        find.byKey(const Key('open_url_cookie_input')),
        'sid=98765',
      );
      await tester.enterText(
        find.byKey(const Key('open_url_custom_headers_input')),
        'Authorization: Bearer abc\nX-Region: JP',
      );

      await tester.tap(find.byKey(const Key('open_url_play_btn')));
      await tester.pumpAndSettle();

      expect(launched, isNotNull);
      expect(launched!.target.uri, 'https://cdn.example.com/demo.mkv');
      expect(launched!.httpHeaders, {
        'Authorization': 'Bearer abc',
        'X-Region': 'JP',
        'Referer': 'https://site.example.com/',
        'Cookie': 'sid=98765',
      });
    });
  });
}
