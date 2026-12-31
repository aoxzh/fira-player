import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/bridge/fira_yt_download_rpc_ext.dart';
import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/downloads/downloads_l10n.dart';
import 'package:fira_player/src/features/downloads/offline_web_download_manager.dart';
import 'package:fira_player/src/features/downloads/web_sniffer_store.dart';
import 'package:fira_player/src/features/downloads/web_ssrf_guard.dart';
import 'package:fira_player/src/features/downloads/web_video_sniffer_engine.dart';
import 'package:fira_player/src/features/downloads/web_video_sniffer_session.dart';
import 'package:fira_player/src/features/library/downloads_page.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_store.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_store.dart';
import 'package:fira_player/src/features/player/player_platform_session.dart';
import 'package:fira_player/src/features/plugins/official_plugins_hub_card.dart';
import 'package:fira_player/src/features/settings/app_data_maintenance_actions.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _YtAndDownloadsFakeCore extends FiraCoreService {
  final Map<String, String> settings = <String, String>{};
  final Map<String, String> rpcResults = <String, String>{};
  final List<String> calls = <String>[];
  final List<String> getSettingKeys = <String>[];
  bool failYtRetryWithMetered = false;
  Completer<String?>? delayedYtPluginHydrateGate;

  List<FiraOfflineDownload> libraryDownloads = const [];
  List<Map<String, dynamic>> ytTasksJson = [];

  Map<String, dynamic> ytStatusJson = {
    'pluginId': kOfficialYtDownloadPluginId,
    'enabled': true,
    'channelAllowed': true,
    'platformSupported': true,
    'platform': 'windows',
    'unsupportedReason': null,
    'fallbackHint': null,
    'binaryFound': true,
    'binaryPath': 'C:\\tools\\yt-dlp.exe',
    'binaryVersion': '2026.03.01',
    'isManagedBinary': true,
    'ffmpegAvailable': true,
    'ffmpegPath': 'C:\\tools\\ffmpeg.exe',
    'effectiveOutputDir': 'C:\\downloads\\yt',
    'config': {
      'binaryPath': null,
      'ffmpegPath': null,
      'defaultFormat': 'best_mp4',
      'embedSubtitles': true,
      'subtitleLangs': 'zh-Hans,zh-Hant,en,ja',
      'cookiesFromBrowser': null,
      'outputDir': null,
    },
  };

  @override
  Future<List<FiraOfflineDownload>> offlineList() async => libraryDownloads;

  @override
  Future<FiraOfflineStorage> offlineStorage() async => FiraOfflineStorage(
    usedBytes: libraryDownloads
        .where((d) => d.status == 'completed')
        .fold(0, (a, b) => a + b.bytesDone),
    quotaMb: 20480,
    completedCount:
        libraryDownloads.where((d) => d.status == 'completed').length,
    activeCount: libraryDownloads.where((d) => d.isActive).length,
  );

  @override
  Future<void> offlineRemove(int itemId) async {
    calls.add('offlineRemove:$itemId');
    libraryDownloads = libraryDownloads
        .where((d) => d.itemId != itemId)
        .toList(growable: false);
  }

  @override
  Future<String?> getSetting(String key) async {
    getSettingKeys.add(key);
    if (key == kOfficialYtDownloadPluginSettingKey &&
        delayedYtPluginHydrateGate != null) {
      return delayedYtPluginHydrateGate!.future;
    }
    if (key == kQueryYtDownloadStatus) {
      return jsonEncode(ytStatusJson);
    }
    if (key == kQueryYtDownloadList) {
      return jsonEncode(ytTasksJson);
    }
    if (key.startsWith(kCmdResultYtDownloadPrefix)) {
      return rpcResults.remove(key.substring(kCmdResultYtDownloadPrefix.length));
    }
    return settings[key];
  }

  @override
  Future<void> setSetting(String key, String value) async {
    calls.add('setSetting:$key');
    if (key == kCmdYtDownloadConfig) {
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final reqId = cmd['reqId'] as String;
      final cfg = Map<String, dynamic>.from(
        ytStatusJson['config'] as Map<String, dynamic>,
      );
      for (final field in const [
        'binaryPath',
        'ffmpegPath',
        'defaultFormat',
        'embedSubtitles',
        'subtitleLangs',
        'cookiesFromBrowser',
        'outputDir',
      ]) {
        if (cmd.containsKey(field)) {
          cfg[field] = cmd[field];
        }
      }
      ytStatusJson['config'] = cfg;
      rpcResults[reqId] = jsonEncode(ytStatusJson);
      return;
    }
    if (key == kCmdYtDownloadInstallBinary) {
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final reqId = cmd['reqId'] as String;
      ytStatusJson['binaryFound'] = true;
      ytStatusJson['isManagedBinary'] = true;
      ytStatusJson['binaryVersion'] = '2026.04.01';
      rpcResults[reqId] = jsonEncode(ytStatusJson);
      return;
    }
    if (key == kCmdYtDownloadProbe) {
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final reqId = cmd['reqId'] as String;
      final url = cmd['url'] as String;
      rpcResults[reqId] = jsonEncode({
        'url': url,
        'webpageUrl': url,
        'title': 'Big Buck Bunny 4K',
        'uploader': 'Blender Foundation',
        'durationSec': 634.0,
        'extractor': 'youtube',
        'ffmpegAvailable': ytStatusJson['ffmpegAvailable'] == true,
        'presets': [
          {
            'id': 'best_mp4',
            'label': 'Best MP4 (1080p)',
            'formatSelector': 'bestvideo[ext=mp4]+bestaudio[ext=m4a]/best',
            'audioOnly': false,
            'needsFfmpeg': true,
            'estimatedBytes': 120 * 1024 * 1024,
          },
          {
            'id': 'audio_m4a',
            'label': 'Audio Only (M4A)',
            'formatSelector': 'bestaudio[ext=m4a]/bestaudio',
            'audioOnly': true,
            'needsFfmpeg': false,
            'estimatedBytes': 12 * 1024 * 1024,
          },
        ],
        'formats': [
          {
            'formatId': '137',
            'ext': 'mp4',
            'resolution': '1080p',
            'width': 1920,
            'height': 1080,
            'filesizeBytes': 110 * 1024 * 1024,
            'isAudioOnly': false,
            'hasAudio': false,
            'hasVideo': true,
            'needsMerge': true,
          },
        ],
        'subtitles': [
          {'lang': 'en', 'name': 'English', 'isAuto': false, 'exts': ['vtt']},
          {'lang': 'ja', 'name': 'Japanese', 'isAuto': true, 'exts': ['vtt']},
        ],
      });
      return;
    }
    if (key == kCmdYtDownloadEnqueue) {
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final reqId = cmd['reqId'] as String;
      final task = {
        'id': 'yt_task_1',
        'url': cmd['url'],
        'title': cmd['title'] ?? 'Probed Video',
        'uploader': cmd['uploader'],
        'formatSelector': cmd['formatSelector'] ?? 'best',
        'qualityLabel': cmd['qualityLabel'] ?? '1080p',
        'audioOnly': cmd['audioOnly'] == true,
        'subtitleLangs': cmd['subtitleLangs'] ?? const <String>[],
        'embedSubtitles': cmd['embedSubtitles'] ?? true,
        'status': 'downloading',
        'progress': 0.42,
        'bytesDone': 42 * 1024 * 1024,
        'bytesTotal': 100 * 1024 * 1024,
        'speedBps': 5 * 1024 * 1024,
        'etaSeconds': 12,
        'localPath': 'C:\\downloads\\yt\\bbb.mp4',
        'container': 'mp4',
        'subtitlePaths': const <String>[],
        'createdAt': 5000,
        'updatedAt': 5001,
      };
      ytTasksJson = [task, ...ytTasksJson];
      rpcResults[reqId] = jsonEncode(task);
      return;
    }
    if (key == kCmdYtDownloadCancel) {
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final reqId = cmd['reqId'] as String;
      final id = cmd['taskId'] as String;
      for (final t in ytTasksJson) {
        if (t['id'] == id) t['status'] = 'cancelled';
      }
      final hit = ytTasksJson.firstWhere((t) => t['id'] == id);
      rpcResults[reqId] = jsonEncode(hit);
      return;
    }
    if (key == kCmdYtDownloadRetry) {
      if (failYtRetryWithMetered) {
        throw StateError('wifi_only_metered: Wi-Fi only download policy');
      }
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final reqId = cmd['reqId'] as String;
      final id = cmd['taskId'] as String;
      for (final t in ytTasksJson) {
        if (t['id'] == id) {
          t['status'] = 'queued';
          t['error'] = null;
        }
      }
      final hit = ytTasksJson.firstWhere((t) => t['id'] == id);
      rpcResults[reqId] = jsonEncode(hit);
      return;
    }
    if (key == kCmdYtDownloadRemove) {
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final reqId = cmd['reqId'] as String;
      final id = cmd['taskId'] as String;
      ytTasksJson = ytTasksJson.where((t) => t['id'] != id).toList();
      rpcResults[reqId] = jsonEncode({'removed': true});
      return;
    }
    settings[key] = value;
  }
}

Widget _wrapTestApp(
  Widget child, {
  required ProviderContainer container,
  Locale locale = const Locale('en'),
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: child,
    ),
  );
}

void main() {
  group('Shared Web Sniffer & General Offline Download Isolation', () {
    test('OfflineWebDownloadManager saves strictly in fira_offline_web with non-NSFW webdl: UID, isolated from NSFW stores', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_webdl_iso_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final webStore = OfflineWebLocalStore(overrideDir: tempDir);
      final nsfwStore = NsfwOnlineLocalStore(overrideDir: tempDir);

      final container = ProviderContainer(
        overrides: [
          offlineWebStoreProvider.overrideWithValue(webStore),
          nsfwOnlineStoreProvider.overrideWithValue(nsfwStore),
          webDownloadTransportProvider.overrideWithValue(({
            required Uri uri,
            required File partFile,
            required Map<String, String> headers,
            required bool allowLan,
            required cancelHandle,
            required void Function(int receivedBytes, int totalBytes) onProgress,
          }) async {
            partFile.writeAsBytesSync(List<int>.filled(2048, 7));
            onProgress(2048, 2048);
          }),
        ],
      );
      addTearDown(container.dispose);

      // Origin cookie jars & bookmark stores are strictly separate
      container
          .read(offlineWebOriginCookieJarProvider)
          .setCookieForUrl('https://public.example/watch', 'pub=1');
      expect(
        container
            .read(nsfwOriginCookieJarProvider)
            .cookieForUrl('https://public.example/watch'),
        isNull,
      );

      await container
          .read(offlineWebSnifferStoreProvider.notifier)
          .toggleBookmark(
            url: 'https://public.example/watch',
            title: 'Public Video',
          );
      expect(container.read(offlineWebSnifferStoreProvider).bookmarks, hasLength(1));
      expect(container.read(surfSaveStoreProvider).bookmarks, isEmpty);

      // Enqueue sniffed media -> lands in fira_offline_web/downloads/ with webdl: UID
      final media = WebDetectedMedia(
        url: 'https://cdn.public.example/video_1080p.mp4',
        title: 'Blender Open Film',
        kind: WebMediaKind.mp4,
        pageUrl: 'https://public.example/watch',
        qualityLabel: '1080p',
        detectedAtMs: 1000,
      );
      final task = await container
          .read(offlineWebDownloadManagerProvider.notifier)
          .enqueueSniffedMedia(media: media, headers: const {});
      await container
          .read(offlineWebDownloadManagerProvider.notifier)
          .waitForTask(task.id);

      final done = container.read(offlineWebDownloadManagerProvider).single;
      expect(done.status, WebDownloadStatus.completed);
      expect(done.localPath.replaceAll('\\', '/'), contains('/fira_offline_web/downloads/'));
      expect(done.localPath.replaceAll('\\', '/'), isNot(contains('fira_nsfw_online')));
      expect(File(done.localPath).existsSync(), isTrue);

      final target = OfflineWebDownloadManager.buildOfflinePlaybackTarget(done);
      expect(target.itemUid, startsWith('webdl:'));
      expect(isIsolatedNsfwItemUid(target.itemUid), isFalse);
      expect(isIsolatedNsfwItemUid('surfsave:abc'), isTrue);
      expect(isIsolatedNsfwItemUid('nsfw_offline:abc'), isTrue);

      // App data maintenance clears fira_offline_web cleanly
      await clearLocalDartAppData(supportDir: tempDir);
      expect(
        Directory('${tempDir.path}${Platform.pathSeparator}$kOfflineWebDataDirName')
            .existsSync(),
        isFalse,
      );
    });

    test('WebSsrfGuard blocks metadata/private hosts and WebVideoSniffer extracts HTML streams', () {
      expect(
        () => WebSsrfGuard.parseAndValidate('http://169.254.169.254/latest/meta-data'),
        throwsA(isA<WebRequestFailure>().having((e) => e.code, 'code', WebFailureCode.ssrfBlocked)),
      );
      expect(
        () => WebSsrfGuard.parseAndValidate('http://127.0.0.1/video.mp4', allowLan: false),
        throwsA(isA<WebRequestFailure>().having((e) => e.code, 'code', WebFailureCode.ssrfBlocked)),
      );

      final extracted = WebVideoSniffer.extractFromHtml(
        html: '<title>Demo</title><video src="https://cdn.example.org/movie_1080p.m3u8"></video>',
        pageUrl: 'https://example.org/watch/1',
      );
      expect(extracted.title, 'Demo');
      expect(extracted.media, hasLength(1));
      expect(extracted.media.first.kind, WebMediaKind.hls);
      expect(extracted.media.first.qualityLabel, '1080p');
    });

    test('DownloadsL10n resolves cleanly across en, zh-Hans, zh-Hant, and ja', () {
      expect(DownloadsL10n.fromLocale(const Locale('en')).tabWebSniffer, 'Web Sniffer');
      expect(DownloadsL10n.fromLocale(const Locale('zh')).tabWebSniffer, '网页嗅探');
      expect(
        DownloadsL10n.fromLocale(const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')).tabWebSniffer,
        '網頁嗅探',
      );
      expect(DownloadsL10n.fromLocale(const Locale('ja')).tabWebSniffer, 'ウェブ検出');
    });
  });

  group('OfficialPluginsHubCard yt-download Toggle & App Store Gating', () {
    testWidgets('yt-download is strictly OFF by default, hidden in app_store, and persists toggle + opens config sheet', (tester) async {
      tester.view.physicalSize = const Size(1200, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fake = _YtAndDownloadsFakeCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      // Default OFF
      expect(container.read(officialYtDownloadPluginProvider), isFalse);

      // App Store channel hides yt-download completely
      await tester.pumpWidget(
        _wrapTestApp(
          const Scaffold(
            body: SingleChildScrollView(
              child: OfficialPluginsHubCard(channel: 'app_store'),
            ),
          ),
          container: container,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('official_plugin_yt_download_row')), findsNothing);

      // Open Source channel shows yt-download row, default OFF
      await tester.pumpWidget(
        _wrapTestApp(
          const Scaffold(
            body: SingleChildScrollView(
              child: OfficialPluginsHubCard(channel: 'open_source'),
            ),
          ),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      final toggle = find.byKey(const Key('official_plugin_yt_download_switch'));
      expect(toggle, findsOneWidget);
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(find.byKey(const Key('official_plugin_yt_download_open_btn')), findsNothing);

      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(container.read(officialYtDownloadPluginProvider), isTrue);
      expect(fake.settings[kOfficialYtDownloadPluginSettingKey], 'true');
      expect(find.byKey(const Key('official_plugin_yt_download_open_btn')), findsOneWidget);

      // Open Configure & Check sheet -> save config
      final cfgBtn = find.byKey(const Key('official_plugin_yt_download_config_btn'));
      await tester.ensureVisible(cfgBtn);
      await tester.tap(cfgBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('yt_download_config_sheet_body')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('yt_config_save_btn')));
      await tester.tap(find.byKey(const Key('yt_config_save_btn')));
      await tester.pumpAndSettle();
      expect(fake.calls, contains('setSetting:$kCmdYtDownloadConfig'));
      expect(find.byKey(const Key('yt_config_status_msg')), findsOneWidget);
    });
  });

  group('DownloadsPage Tabs, yt-download Probing/Fallback & Queue UX Upgrades', () {
    testWidgets('hides yt-download tab when OFF, reveals when ON, probes & enqueues on desktop, and falls back to Web Sniffer on mobile', (tester) async {
      tester.view.physicalSize = const Size(1200, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fake = _YtAndDownloadsFakeCore();
      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(fake),
          communityAppStoreChannelProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapTestApp(const DownloadsPage(), container: container),
      );
      await tester.pumpAndSettle();

      // Default tab is Queue; Web Sniffer always visible; yt-download hidden when OFF
      expect(find.byKey(const Key('downloads_tab_queue')), findsOneWidget);
      expect(find.byKey(const Key('downloads_tab_web_sniffer')), findsOneWidget);
      expect(find.byKey(const Key('downloads_tab_yt_download')), findsNothing);

      // Switch to Web Sniffer tab
      await tester.tap(find.byKey(const Key('downloads_tab_web_sniffer')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('web_sniffer_tab')), findsOneWidget);

      // Enable yt-download plugin -> yt-download tab appears
      await container
          .read(officialYtDownloadPluginProvider.notifier)
          .setEnabled(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('downloads_tab_yt_download')), findsOneWidget);

      // Open yt-download tab -> probe URL -> select subtitle -> enqueue
      await tester.tap(find.byKey(const Key('downloads_tab_yt_download')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('yt_download_url_field')),
        'https://example.org/watch?v=bbb',
      );
      await tester.tap(find.byKey(const Key('yt_download_probe_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('yt_download_probe_card')), findsOneWidget);
      expect(find.text('Big Buck Bunny 4K'), findsOneWidget);
      expect(find.byKey(const Key('yt_preset_best_mp4')), findsOneWidget);

      await tester.tap(find.byKey(const Key('yt_sub_en')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('yt_download_enqueue_btn')));
      await tester.tap(find.byKey(const Key('yt_download_enqueue_btn')));
      await tester.pumpAndSettle();

      expect(fake.calls, contains('setSetting:$kCmdYtDownloadEnqueue'));
      expect(find.byKey(const Key('yt_download_card_yt_task_1')), findsOneWidget);

      // Mobile sandbox fallback -> "Open in Web Sniffer" carries pasted URL over
      fake.ytStatusJson = {
        ...fake.ytStatusJson,
        'platformSupported': false,
        'platform': 'android',
        'unsupportedReason': 'mobile_sandbox_restricted',
        'fallbackHint': 'web_sniffer',
        'binaryFound': false,
      };
      container.invalidate(ytDownloadStatusProvider);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('yt_download_mobile_fallback_card')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const Key('yt_download_url_field')),
        'https://mobile.example/video',
      );
      await tester.tap(find.byKey(const Key('yt_download_fallback_sniffer_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('web_sniffer_tab')), findsOneWidget);
      final snifferField = tester.widget<TextField>(
        find.byKey(const Key('web_sniffer_url_field')),
      );
      expect(snifferField.controller?.text, 'https://mobile.example/video');
    });

    testWidgets('Queue UX supports unified cards, search, sort (Title/Largest), Failed filter count, and confirmed context delete', (tester) async {
      tester.view.physicalSize = const Size(1200, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fake = _YtAndDownloadsFakeCore()
        ..libraryDownloads = const [
          FiraOfflineDownload(
            itemId: 1,
            itemUid: 'tmdb:movie:1',
            title: 'Zeta Small',
            container: 'mkv',
            localPath: '/offline/zeta.mkv',
            status: 'completed',
            bytesDone: 50 * 1024 * 1024,
            bytesTotal: 50 * 1024 * 1024,
            updatedAt: 100,
          ),
          FiraOfflineDownload(
            itemId: 2,
            itemUid: 'tmdb:movie:2',
            title: 'Alpha Large',
            container: 'mkv',
            localPath: '/offline/alpha.mkv',
            status: 'completed',
            bytesDone: 900 * 1024 * 1024,
            bytesTotal: 900 * 1024 * 1024,
            updatedAt: 300,
          ),
          FiraOfflineDownload(
            itemId: 3,
            itemUid: 'tmdb:movie:3',
            title: 'Broken Clip',
            container: 'mp4',
            localPath: '/offline/broken.mp4',
            status: 'failed',
            bytesDone: 0,
            bytesTotal: 100 * 1024 * 1024,
            error: 'network error',
            updatedAt: 200,
          ),
        ]
        ..ytTasksJson = [
          {
            'id': 'yt_done_1',
            'url': 'https://example.org/v',
            'title': 'Middle yt-dlp Video',
            'formatSelector': 'best',
            'qualityLabel': '1080p',
            'audioOnly': false,
            'subtitleLangs': const <String>[],
            'embedSubtitles': true,
            'status': 'completed',
            'progress': 1.0,
            'bytesDone': 300 * 1024 * 1024,
            'bytesTotal': 300 * 1024 * 1024,
            'localPath': '/offline/yt.mp4',
            'container': 'mp4',
            'subtitlePaths': const <String>[],
            'createdAt': 250,
            'updatedAt': 250,
          },
        ];

      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(fake),
          communityAppStoreChannelProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(officialYtDownloadPluginProvider.notifier)
          .setEnabled(true);

      await tester.pumpWidget(
        _wrapTestApp(const DownloadsPage(), container: container),
      );
      await tester.pumpAndSettle();

      // Unified cards show both Library & yt-dlp tasks
      expect(find.byKey(const Key('library_download_card_1')), findsOneWidget);
      expect(find.byKey(const Key('library_download_card_2')), findsOneWidget);
      expect(find.byKey(const Key('yt_download_card_yt_done_1')), findsOneWidget);

      // Failed filter chip displays live count and isolates failed item
      expect(find.text('Failed (1)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('downloads_filter_failed')));
      await tester.pumpAndSettle();
      expect(find.text('Broken Clip'), findsOneWidget);
      expect(find.text('Alpha Large'), findsNothing);

      // Return to All and test Sort by Title (A-Z)
      await tester.tap(find.byKey(const Key('downloads_filter_all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('downloads_sort_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('downloads_sort_title')));
      await tester.pumpAndSettle();

      final alphaY = tester.getTopLeft(find.text('Alpha Large')).dy;
      final zetaY = tester.getTopLeft(find.text('Zeta Small')).dy;
      expect(alphaY, lessThan(zetaY));

      // Toggle search box and filter live
      await tester.tap(find.byKey(const Key('downloads_search_toggle_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('downloads_search_field')),
        'yt-dlp',
      );
      await tester.pumpAndSettle();
      expect(find.text('Middle yt-dlp Video'), findsOneWidget);
      expect(find.text('Alpha Large'), findsNothing);

      // Clear search and test overflow menu -> Copy path & Confirmed Delete dialog
      await tester.enterText(find.byKey(const Key('downloads_search_field')), '');
      await tester.pumpAndSettle();
      final moreBtn = find.byKey(const Key('download_more_1'));
      await tester.ensureVisible(moreBtn);
      await tester.tap(moreBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('download_item_actions_sheet')), findsOneWidget);
      expect(find.byKey(const Key('download_action_copy_path')), findsOneWidget);

      await tester.tap(find.byKey(const Key('download_action_delete')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('downloads_confirm_delete_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('downloads_confirm_delete_btn')));
      await tester.pumpAndSettle();
      expect(fake.calls, contains('offlineRemove:1'));
    });

    testWidgets('audit regressions: metered retry error surfaces snackbar, poll timer skips yt_download when OFF, and plugin toggle wins hydration race', (tester) async {
      tester.view.physicalSize = const Size(1200, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 1. OfficialYtDownloadPluginNotifier hydration race + refresh tick bump
      final hydrateGate = Completer<String?>();
      final raceFake = _YtAndDownloadsFakeCore()
        ..delayedYtPluginHydrateGate = hydrateGate;
      final raceContainer = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(raceFake)],
      );
      addTearDown(raceContainer.dispose);

      expect(raceContainer.read(officialYtDownloadPluginProvider), isFalse);
      final tickBefore = raceContainer.read(libraryRefreshTickProvider);
      await raceContainer
          .read(officialYtDownloadPluginProvider.notifier)
          .setEnabled(true);
      expect(
        raceContainer.read(libraryRefreshTickProvider),
        greaterThan(tickBefore),
      );
      hydrateGate.complete('false');
      await tester.pump();
      expect(raceContainer.read(officialYtDownloadPluginProvider), isTrue);

      // 2. DownloadsPage 1s poll timer does NOT query yt_download:list when OFF
      final offFake = _YtAndDownloadsFakeCore();
      final offContainer = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(offFake),
          communityAppStoreChannelProvider.overrideWithValue(false),
        ],
      );
      addTearDown(offContainer.dispose);

      await tester.pumpWidget(
        _wrapTestApp(const DownloadsPage(), container: offContainer),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(offFake.getSettingKeys, isNot(contains(kQueryYtDownloadList)));

      // 3. Failed yt-download retry throwing wifi_only_metered is caught and shown via SnackBar
      offFake.failYtRetryWithMetered = true;
      offFake.ytTasksJson = [
        {
          'id': 'yt_fail_1',
          'url': 'https://example.org/v',
          'title': 'Metered Video',
          'formatSelector': 'best',
          'qualityLabel': '1080p',
          'audioOnly': false,
          'subtitleLangs': const <String>[],
          'embedSubtitles': true,
          'status': 'failed',
          'progress': 0.0,
          'bytesDone': 0,
          'bytesTotal': 1024,
          'container': 'mp4',
          'subtitlePaths': const <String>[],
          'error': 'network error',
          'createdAt': 100,
          'updatedAt': 100,
        },
      ];
      await offContainer
          .read(officialYtDownloadPluginProvider.notifier)
          .setEnabled(true);
      await tester.pumpAndSettle();

      final retryBtn = find.byKey(const Key('yt_retry_yt_fail_1'));
      await tester.ensureVisible(retryBtn);
      await tester.tap(retryBtn);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    test('OfflineWebDownloadManager handles rapid cancel->resume and prevents hydrate resurrection after clearAllDownloads', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_webdl_race_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final hydrateGate = Completer<void>();
      final delayedStore = _DelayedOfflineWebStore(tempDir, hydrateGate.future);
      // Pre-populate stale task on disk before clearAllDownloads(skipDisk: true)
      final stateDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}$kOfflineWebDataDirName',
      )..createSync(recursive: true);
      File(
        '${stateDir.path}${Platform.pathSeparator}web_downloads_state.json',
      ).writeAsStringSync(
        jsonEncode([
          const WebDownloadTask(
            id: 'stale_1',
            title: 'Stale Task',
            pageUrl: 'https://example.org',
            streamLabel: 'MP4_1080p',
            streamUrl: 'https://cdn.example.org/stale.mp4',
            localPath: '/tmp/stale.mp4',
            partPath: '/tmp/stale.mp4.part',
            status: WebDownloadStatus.completed,
            createdAtMs: 1,
            updatedAtMs: 1,
          ).toJson(),
        ]),
      );

      final resetContainer = ProviderContainer(
        overrides: [offlineWebStoreProvider.overrideWithValue(delayedStore)],
      );
      addTearDown(resetContainer.dispose);
      expect(resetContainer.read(offlineWebDownloadManagerProvider), isEmpty);
      await resetContainer
          .read(offlineWebDownloadManagerProvider.notifier)
          .clearAllDownloads(skipDisk: true);
      hydrateGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(resetContainer.read(offlineWebDownloadManagerProvider), isEmpty);

      // Rapid cancel -> resume restarts cleanly and completes
      var attempt = 0;
      final firstStarted = Completer<void>();
      final resumeContainer = ProviderContainer(
        overrides: [
          offlineWebStoreProvider.overrideWithValue(
            OfflineWebLocalStore(overrideDir: tempDir),
          ),
          webDownloadTransportProvider.overrideWithValue(({
            required Uri uri,
            required File partFile,
            required Map<String, String> headers,
            required bool allowLan,
            required cancelHandle,
            required void Function(int receivedBytes, int totalBytes) onProgress,
          }) async {
            attempt++;
            if (attempt == 1) {
              if (!firstStarted.isCompleted) firstStarted.complete();
              final stop = Completer<void>();
              cancelHandle.addListener(() {
                if (!stop.isCompleted) stop.complete();
              });
              await stop.future;
              return;
            }
            partFile.writeAsBytesSync(List<int>.filled(512, 9));
            onProgress(512, 512);
          }),
        ],
      );
      addTearDown(resumeContainer.dispose);

      final mgr = resumeContainer.read(
        offlineWebDownloadManagerProvider.notifier,
      );
      final task = await mgr.enqueueSniffedMedia(
        media: const WebDetectedMedia(
          url: 'https://cdn.example.org/retry_test.mp4',
          title: 'Retry Clip',
          kind: WebMediaKind.mp4,
          pageUrl: 'https://example.org/watch',
          detectedAtMs: 1000,
        ),
        headers: const {},
      );
      await firstStarted.future;
      await mgr.cancelDownload(task.id);
      await mgr.resumeDownload(task.id);
      await mgr.waitForTask(task.id);

      final settled = resumeContainer
          .read(offlineWebDownloadManagerProvider)
          .firstWhere((t) => t.id == task.id);
      expect(attempt, 2);
      expect(settled.status, WebDownloadStatus.completed);
    });
  });
}

class _DelayedOfflineWebStore extends OfflineWebLocalStore {
  const _DelayedOfflineWebStore(Directory dir, this._gate)
    : super(overrideDir: dir);

  final Future<void> _gate;

  @override
  Future<File?> stateFile(String name) async {
    await _gate;
    return super.stateFile(name);
  }
}
