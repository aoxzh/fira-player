import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/kazumi_webview_sniffer.dart';
import 'package:fira_player/src/features/player/desktop_platform_bridge.dart';
import 'package:fira_player/src/platform/desktop_tray/desktop_tray_controller.dart';
import 'package:fira_player/src/platform/desktop_tray/desktop_tray_settings.dart';
import 'package:fira_player/src/platform/fira_deep_link.dart';
import 'package:fira_player/src/platform/wakelock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _kTestKazumiRule = KazumiRuleModel(
  name: 'MacSniffTest',
  baseURL: 'https://anime.example.invalid',
  searchURL: 'https://anime.example.invalid/search?q=@keyword',
  searchList: '//div',
  searchName: './/a',
  searchResult: './/a/@href',
  chapterRoads: '//ul',
  chapterResult: './/a/@href',
  useWebview: true,
  adBlocker: true,
  userAgent: 'TestDesktopUA/1.0',
  referer: 'https://anime.example.invalid/',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Desktop tray platform & icon helpers', () {
    test('enables desktop tray on Windows, macOS, and Linux only (never web/mobile)', () {
      expect(
        isDesktopTraySupportedForPlatform(
          isWeb: false,
          isWindows: true,
          isMacOS: false,
          isLinux: false,
        ),
        isTrue,
      );
      expect(
        isDesktopTraySupportedForPlatform(
          isWeb: false,
          isWindows: false,
          isMacOS: true,
          isLinux: false,
        ),
        isTrue,
      );
      expect(
        isDesktopTraySupportedForPlatform(
          isWeb: false,
          isWindows: false,
          isMacOS: false,
          isLinux: true,
        ),
        isTrue,
      );
      expect(
        isDesktopTraySupportedForPlatform(
          isWeb: true,
          isWindows: true,
          isMacOS: false,
          isLinux: false,
        ),
        isFalse,
      );
      expect(
        isDesktopTraySupportedForPlatform(
          isWeb: false,
          isWindows: false,
          isMacOS: false,
          isLinux: false,
        ),
        isFalse,
      );
    });

    test('selects .ico on Windows and .png on macOS/Linux', () {
      expect(
        desktopTrayIconAssetForPlatform(isWindows: true),
        'assets/brand/tray_icon.ico',
      );
      expect(
        desktopTrayIconAssetForPlatform(isWindows: false),
        'assets/brand/mark.png',
      );
    });

    test('DesktopTrayController.applySettings safely skips under FLUTTER_TEST', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final ctrl = container.read(desktopTrayControllerProvider);
      await expectLater(
        ctrl.applySettings(
          const DesktopTraySettings(trayEnabled: true, closeToTray: true),
        ),
        completes,
      );
      await expectLater(
        ctrl.applySettings(const DesktopTraySettings(trayEnabled: false)),
        completes,
      );
    });
  });

  group('Wakelock & DesktopPlatformBridge setKeepScreenOn', () {
    const channel = MethodChannel('test.fira/desktop_wakelock_parity');
    final calls = <MethodCall>[];
    var failWithPlatformError = false;

    setUp(() {
      calls.clear();
      failWithPlatformError = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            if (failWithPlatformError) {
              throw PlatformException(code: 'UNAVAILABLE', message: 'no dbus');
            }
            return true;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('deduplicates enable/disable and releases in restoreAll on macOS & Linux', () async {
      for (final platform in [TargetPlatform.macOS, TargetPlatform.linux]) {
        calls.clear();
        final bridge = DesktopPlatformBridge.forTesting(
          channel: channel,
          platformOverride: platform,
        );
        addTearDown(bridge.disposeForTesting);

        expect(bridge.isKeepScreenOnSupported, isTrue);
        // No-op when already false.
        expect(await bridge.setKeepScreenOn(false), isTrue);
        expect(calls, isEmpty);

        // First enable invokes channel.
        expect(await bridge.setKeepScreenOn(true), isTrue);
        expect(bridge.isKeepScreenOnActive, isTrue);
        expect(calls.length, 1);
        expect((calls.single.arguments as Map)['keepOn'], isTrue);

        // Repeated enable is deduplicated.
        expect(await bridge.setKeepScreenOn(true), isTrue);
        expect(calls.length, 1);

        // Handoff keeps wakelock active.
        await bridge.restoreAll(handoffToNextPlayer: true);
        expect(bridge.isKeepScreenOnActive, isTrue);
        expect(calls.length, 1);

        // Full restore releases wakelock.
        await bridge.restoreAll(handoffToNextPlayer: false);
        expect(bridge.isKeepScreenOnActive, isFalse);
        expect(
          calls.where((c) => c.method == 'setKeepScreenOn').map((c) => (c.arguments as Map)['keepOn']),
          [true, false],
        );

        // Repeated disable after restore is deduplicated.
        final countBefore = calls.length;
        expect(await bridge.setKeepScreenOn(false), isTrue);
        expect(calls.length, countBefore);
      }
    });

    test('degrades gracefully on PlatformException and MissingPluginException', () async {
      failWithPlatformError = true;
      final bridge = DesktopPlatformBridge.forTesting(
        channel: channel,
        platformOverride: TargetPlatform.linux,
      );
      addTearDown(bridge.disposeForTesting);

      expect(await bridge.setKeepScreenOn(true), isFalse);
      expect(bridge.isKeepScreenOnActive, isFalse);

      const unbound = MethodChannel('test.fira/desktop_wakelock_unbound');
      final unboundBridge = DesktopPlatformBridge.forTesting(
        channel: unbound,
        platformOverride: TargetPlatform.macOS,
      );
      addTearDown(unboundBridge.disposeForTesting);

      expect(await unboundBridge.setKeepScreenOn(true), isFalse);
      expect(unboundBridge.isKeepScreenOnActive, isFalse);
    });

    test('unsupported platforms (Windows, Android, iOS, Web) skip bridge wakelock', () async {
      for (final (platform, isWeb) in [
        (TargetPlatform.windows, false),
        (TargetPlatform.android, false),
        (TargetPlatform.iOS, false),
        (TargetPlatform.macOS, true),
        (TargetPlatform.linux, true),
      ]) {
        calls.clear();
        final bridge = DesktopPlatformBridge.forTesting(
          channel: channel,
          platformOverride: platform,
          isWebOverride: isWeb,
        );
        addTearDown(bridge.disposeForTesting);

        expect(bridge.isKeepScreenOnSupported, isFalse);
        expect(await bridge.setKeepScreenOn(true), isFalse);
        expect(calls, isEmpty);
      }

      // Public static helper stays safe under FLUTTER_TEST.
      expect(() => FiraWakelock.setKeepScreenOn(true), returnsNormally);
      expect(() => FiraWakelock.setKeepScreenOn(false), returnsNormally);
    });
  });

  group('Kazumi macOS native WKWebView sniffer channel routing', () {
    const macChannel = MethodChannel(kKazumiMacOsSnifferChannelName);
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(macChannel, (call) async {
            calls.add(call);
            if (call.method == 'sniffVideoUrl') {
              return <String, dynamic>{
                'streamUrl': 'https://cdn.example.invalid/hls/master.m3u8',
                'referer': 'https://player.example.invalid/',
                'userAgent': 'MacWkWebViewUA/1.0',
                'usedNativeWebView': true,
              };
            }
            if (call.method == 'cancelSniff') {
              return true;
            }
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(macChannel, null);
    });

    test('routes macOS sniffVideoUrl and cancelSniff over dev.fira.player/kazumi_sniffer', () async {
      expect(kKazumiMacOsSnifferChannelName, 'dev.fira.player/kazumi_sniffer');

      final sniffer = KazumiWebViewSniffer(
        isAndroidOverride: false,
        isWindowsOverride: false,
        isMacOSOverride: true,
        fetcher: (_, {bool usePost = false, Map<String, String> headers = const {}}) async =>
            '<html><body>no direct video tag</body></html>',
      );

      final result = await sniffer.sniff(
        rule: _kTestKazumiRule,
        pageUrl: 'https://anime.example.invalid/watch/42',
        timeout: const Duration(seconds: 12),
      );

      expect(result.isPlayable, isTrue);
      expect(result.streamUrl, 'https://cdn.example.invalid/hls/master.m3u8');
      expect(result.usedNativeWebView, isTrue);
      expect(result.httpHeaders['Referer'], 'https://player.example.invalid/');
      expect(result.httpHeaders['User-Agent'], 'MacWkWebViewUA/1.0');

      expect(calls.length, 1);
      expect(calls.single.method, 'sniffVideoUrl');
      final args = calls.single.arguments as Map;
      expect(args['url'], 'https://anime.example.invalid/watch/42');
      expect(args['adBlocker'], isTrue);
      expect(args['timeoutMs'], 12000);

      await sniffer.cancel();
      expect(calls.last.method, 'cancelSniff');
    });

    test('macOS sniffer handles MissingPluginException without throwing', () async {
      final sniffer = KazumiWebViewSniffer(
        macOsChannel: const MethodChannel('test.fira/kazumi_sniffer_missing'),
        isAndroidOverride: false,
        isWindowsOverride: false,
        isMacOSOverride: true,
        fetcher: (_, {bool usePost = false, Map<String, String> headers = const {}}) async =>
            '<html><body>empty</body></html>',
      );

      final result = await sniffer.sniff(
        rule: _kTestKazumiRule,
        pageUrl: 'https://anime.example.invalid/watch/99',
      );
      expect(result.isPlayable, isFalse);
      expect(result.error, 'CHANNEL_UNAVAILABLE');
    });
  });

  group('CLI fira:// deep link launch args capture', () {
    const channel = MethodChannel('test.fira/deep_link_cli');
    String? nativeInitial;

    setUp(() {
      nativeInitial = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == FiraDeepLinkListener.getInitialDeepLinkMethod) {
              return nativeInitial;
            }
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('captures first fira:// CLI arg and consumes it once when native channel returns null', () async {
      final listener = FiraDeepLinkListener.forTesting(channel);
      addTearDown(listener.dispose);

      final captured = listener.setInitialLaunchArgs(const [
        '--verbose',
        '/tmp/movie.mkv',
        '"fira://play?tmdb=693134"',
        'fira://item/99',
      ]);
      expect(captured, 'fira://play?tmdb=693134');
      expect(listener.pendingInitialLaunchDeepLink, 'fira://play?tmdb=693134');

      // First fetch returns the CLI deep link and consumes it.
      expect(await listener.fetchInitialDeepLink(), 'fira://play?tmdb=693134');
      expect(listener.pendingInitialLaunchDeepLink, isNull);

      // Second fetch returns null (consumed once).
      expect(await listener.fetchInitialDeepLink(), isNull);
    });

    test('prefers native channel initial deep link and clears CLI buffer', () async {
      nativeInitial = 'fira://search?q=Dune';
      final listener = FiraDeepLinkListener.forTesting(channel);
      addTearDown(listener.dispose);

      listener.setInitialLaunchArgs(const ['fira://item/12']);
      expect(await listener.fetchInitialDeepLink(), 'fira://search?q=Dune');
      expect(listener.pendingInitialLaunchDeepLink, isNull);
    });

    test('ignores args without any fira:// URI', () async {
      final listener = FiraDeepLinkListener.forTesting(channel);
      addTearDown(listener.dispose);

      expect(
        listener.setInitialLaunchArgs(const ['--profile', '/media/video.mp4']),
        isNull,
      );
      expect(await listener.fetchInitialDeepLink(), isNull);
    });
  });
}
