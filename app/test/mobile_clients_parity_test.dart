import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fira_player/src/app.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_engine.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_mobile_webview.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _HtmlStubAdapter implements HttpClientAdapter {
  _HtmlStubAdapter(this._htmlByUrl);

  final Map<String, String> _htmlByUrl;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final html = _htmlByUrl[options.uri.toString()] ?? '';
    return ResponseBody.fromBytes(
      utf8.encode(html),
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _mockHtmlDio(Map<String, String> htmlByUrl) {
  final dio = Dio(
    BaseOptions(followRedirects: false, validateStatus: (_) => true),
  );
  dio.httpClientAdapter = _HtmlStubAdapter(htmlByUrl);
  return dio;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Android TV Auto-Detection Wiring', () {
    test('AndroidTvDeviceDetector queries frozen channel on Android and safely falls back', () async {
      const channel = MethodChannel(AndroidTvDeviceDetector.channelName);
      var callCount = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            callCount++;
            if (call.method == AndroidTvDeviceDetector.isAndroidTvMethod) {
              return true;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      // Non-Android platforms skip the MethodChannel completely.
      expect(
        await AndroidTvDeviceDetector.isAndroidTv(
          channel: channel,
          platform: TargetPlatform.windows,
          isWeb: false,
        ),
        isFalse,
      );
      expect(callCount, 0);

      // Android queries 'fira.player/android_device_controls' -> 'isAndroidTv'.
      expect(
        await AndroidTvDeviceDetector.isAndroidTv(
          channel: channel,
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isTrue,
      );
      expect(callCount, 1);

      // MissingPluginException / unregistered channel returns false safely.
      const missingChannel = MethodChannel('fira.player/unregistered_test');
      expect(
        await AndroidTvDeviceDetector.isAndroidTv(
          channel: missingChannel,
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isFalse,
      );
    });

    test('UiProfileResolver maps Android TV hint to UiProfile.tv instead of tablet', () {
      expect(
        UiProfileResolver.resolve(
          viewportSize: const Size(1280, 720),
          platform: TargetPlatform.android,
          isTelevisionHint: true,
          hasTouchScreen: false,
        ),
        UiProfile.tv,
      );
      expect(
        UiProfileResolver.resolve(
          viewportSize: const Size(1280, 720),
          platform: TargetPlatform.android,
          isTelevisionHint: false,
          hasTouchScreen: true,
        ),
        UiProfile.tablet,
      );
      // Explicit user override still takes precedence.
      expect(
        UiProfileResolver.resolve(
          viewportSize: const Size(1280, 720),
          platform: TargetPlatform.android,
          userOverride: UiProfile.mobile,
          isTelevisionHint: true,
          hasTouchScreen: false,
        ),
        UiProfile.mobile,
      );
    });

    testWidgets('FiraApp wires Android TV channel into UiProfileScope -> UiProfile.tv', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;

      const channel = MethodChannel(AndroidTvDeviceDetector.channelName);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == AndroidTvDeviceDetector.isAndroidTvMethod) {
              return true;
            }
            return null;
          });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      await tester.pumpWidget(const ProviderScope(child: FiraApp()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final scope = tester.widget<UiProfileScope>(find.byType(UiProfileScope));
      expect(scope.profile, UiProfile.tv);
    });
  });

  group('Android NSFW SurfSave Multi-Candidate Sniff & <10s Ad Fallback', () {
    test('sniffPage falls back to Android sniffCandidates when HTTP HTML only yields a <10s ad', () async {
      const snifferChannel = MethodChannel('dev.fira.player/sniffer_test_multi');
      final invokedMethods = <String>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(snifferChannel, (call) async {
            invokedMethods.add(call.method);
            if (call.method == 'sniffCandidates') {
              return <Map<String, Object?>>[
                {
                  'url': 'https://cdn.example/main_1080p.mp4',
                  'mimeType': 'video/mp4',
                  'cookie': 'cdn_session=ok1080',
                  'referer': 'https://video.example/watch/42',
                  'contentLength': 240 * 1024 * 1024,
                  'durationSeconds': 1800.0,
                },
                {
                  'url': 'https://cdn.example/main_720p.mp4',
                  'mimeType': 'video/mp4',
                  'cookie': 'cdn_session=ok720',
                  'referer': 'https://video.example/watch/42',
                  'contentLength': 110 * 1024 * 1024,
                  'durationSeconds': 1800.0,
                },
                // Loopback URL must be filtered out by SSRF guard.
                {
                  'url': 'http://127.0.0.1:8080/internal.mp4',
                  'mimeType': 'video/mp4',
                  'contentLength': 999 * 1024 * 1024,
                  'durationSeconds': 120.0,
                },
              ];
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(snifferChannel, null);
      });

      final dio = _mockHtmlDio({
        'https://video.example/watch/42':
            '<html><head><title>Feature Clip</title></head>'
            '<body><video src="https://ads.example/preroll_3s.mp4"></video></body></html>',
      });

      final result = await SurfSaveMediaSniffer.sniffPage(
        pageUrl: 'https://video.example/watch/42',
        dio: dio,
        useAndroidWebViewFallbackOverride: true,
        androidSnifferChannelOverride: snifferChannel,
        probeCandidateOverride: (candidate) async {
          if (candidate.url.contains('preroll_3s')) {
            return const SurfSaveProbeResult(
              contentLengthBytes: 800 * 1024,
              durationSeconds: 3.5,
            );
          }
          return const SurfSaveProbeResult();
        },
      );

      expect(invokedMethods, ['sniffCandidates']);
      expect(result.usedNativeWebView, isTrue);

      // Feed into SurfSaveCandidateSession to verify <10s ad filtering & size-desc order.
      final session = SurfSaveCandidateSession();
      final gen = session.beginNavigation(result.pageUrl);
      for (final c in result.candidates) {
        session.upsertCandidate(c, generation: gen, reportedPageUrl: result.pageUrl);
      }
      expect(session.hiddenShortAdCount, 1);
      expect(session.visibleCandidates.map((e) => e.url).toList(), [
        'https://cdn.example/main_1080p.mp4',
        'https://cdn.example/main_720p.mp4',
      ]);
      expect(session.visibleCandidates.first.cookie, 'cdn_session=ok1080');
      session.dispose();
    });

    test('sniffPage falls back gracefully from sniffCandidates to sniffUrl when unavailable', () async {
      const snifferChannel = MethodChannel('dev.fira.player/sniffer_test_fallback');
      final invokedMethods = <String>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(snifferChannel, (call) async {
            invokedMethods.add(call.method);
            if (call.method == 'sniffCandidates' || call.method == 'sniffVideoUrl') {
              throw MissingPluginException('not implemented');
            }
            if (call.method == 'sniffUrl') {
              return <String, Object?>{
                'streamUrl': 'https://video.example/streams/episode.m3u8',
                'referer': 'https://video.example/watch/99',
              };
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(snifferChannel, null);
      });

      final dio = _mockHtmlDio({
        'https://video.example/watch/99': '<html><title>JS Only</title><body></body></html>',
      });

      final result = await SurfSaveMediaSniffer.sniffPage(
        pageUrl: 'https://video.example/watch/99',
        cookie: 'sid=origin_only',
        dio: dio,
        useAndroidWebViewFallbackOverride: true,
        androidSnifferChannelOverride: snifferChannel,
      );

      expect(invokedMethods, ['sniffCandidates', 'sniffVideoUrl', 'sniffUrl']);
      expect(result.usedNativeWebView, isTrue);
      expect(result.candidates, hasLength(1));
      expect(result.candidates.first.url, 'https://video.example/streams/episode.m3u8');
      expect(result.candidates.first.cookie, 'sid=origin_only');
    });

    test('buildWebViewSnifferJs & parseSurfSaveWebMessage support mobile webview_flutter bridge', () {
      final js = SurfSaveMediaSniffer.buildWebViewSnifferJs();
      expect(js, contains('window.chrome.webview.postMessage'));
      expect(js, contains('window.FiraSurfSaveBridge.postMessage'));

      final msg = parseSurfSaveWebMessage(
        jsonEncode({
          'type': 'surfsave_media',
          'url': 'https://cdn.example/video.m3u8',
          'title': 'Mobile Sniffed',
          'pageUrl': 'https://site.example/watch/7',
          'cookie': 'token=abc',
          'duration': 420.5,
          'width': 1920,
          'height': 1080,
        }),
      );
      expect(msg, isNotNull);
      expect(msg!.url, 'https://cdn.example/video.m3u8');
      expect(msg.durationSeconds, closeTo(420.5, 0.01));
      expect(msg.width, 1920);
      expect(msg.height, 1080);

      expect(
        SurfSaveMobileWebViewBridge.isBlockedAdUrl('https://doubleclick.net/ad.mp4'),
        isTrue,
      );
      expect(
        SurfSaveMobileWebViewBridge.isBlockedAdUrl('https://cdn.example/movie.mp4'),
        isFalse,
      );
    });
  });

  group('macOS & Linux Client Parity Contracts', () {
    test('macOS Info.plist registers video document types and fira:// URL scheme', () {
      final plist = File('macos/Runner/Info.plist').readAsStringSync();
      expect(plist, contains('CFBundleDocumentTypes'));
      expect(plist, contains('CFBundleURLTypes'));
      expect(plist, contains('<string>fira</string>'));
      for (final ext in const [
        'mp4',
        'mkv',
        'mov',
        'webm',
        'avi',
        'ts',
        'm2ts',
        'iso',
        'm3u8',
      ]) {
        expect(plist, contains('<string>$ext</string>'));
      }
    });

    test('macOS MainFlutterWindow & AppDelegate wire transparent titlebar, artwork SSRF guard, cold-start buffering & open URLs', () {
      final win = File('macos/Runner/MainFlutterWindow.swift').readAsStringSync();
      final appDelegate = File('macos/Runner/AppDelegate.swift').readAsStringSync();
      final sidebar = File('lib/src/shell/glass_sidebar.dart').readAsStringSync();
      final mobileWvShim = File('lib/src/features/nsfw/nsfw_surfsave_mobile_webview.dart').readAsStringSync();
      final sharedWv = File('lib/src/features/downloads/web_sniffer_webview_bridge.dart').readAsStringSync();
      expect(win, contains('.fullSizeContentView'));
      expect(win, contains('titlebarAppearsTransparent = true'));
      expect(win, contains('MPMediaItemPropertyArtwork'));
      expect(win, contains('dev.fira.player/deep_link'));
      expect(win, contains('dev.fira.player/file_drop'));
      expect(win, contains('launchChannelsReady'));
      expect(win, contains('isAllowedArtworkUrl'));
      expect(win, contains('willPerformHTTPRedirection'));
      expect(win, contains('expectedContentLength'));
      expect(win, contains('invalidateArtworkSession'));
      expect(appDelegate, contains('application(_ application: NSApplication, open urls: [URL])'));
      expect(sidebar, contains('_macOsTitlebarTopClearance'));
      expect(mobileWvShim, contains('web_sniffer_webview_bridge.dart'));
      expect(sharedWv, contains('_initFuture ??='));
    });

    test('Linux runner sets Fira Player title, MPRIS artUrl, and Wayland-safe PiP drag', () {
      final myApp = File('linux/runner/my_application.cc').readAsStringSync();
      final desktop = File('linux/runner/desktop_platform_linux.cc').readAsStringSync();
      expect(myApp, contains('gtk_window_set_title(window, "Fira Player")'));
      expect(myApp, isNot(contains('gtk_window_set_title(window, "fira_player")')));
      expect(desktop, contains('"mpris:artUrl"'));
      expect(desktop, contains('button-press-event'));
      expect(desktop, contains('IsWaylandDisplay'));
      expect(desktop, contains('gdk_window_begin_move_drag_for_device'));
    });
  });
}
