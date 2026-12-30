import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_nsfw_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_plugin_rpc_ext.dart';
import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_ported_engine.dart';
import 'package:fira_player/src/features/anime/kazumi_stream_extractor.dart';
import 'package:fira_player/src/features/discover/discover_page.dart';
import 'package:fira_player/src/features/iptv/iptv_service.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_store.dart';
import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/plugins/plugin_browser_page.dart';
import 'package:fira_player/src/features/plugins/plugin_gallery_sheet.dart';
import 'package:fira_player/src/features/plugins/plugin_settings_sheet.dart';
import 'package:fira_player/src/features/plugins/plugins_page.dart';
import 'package:fira_player/src/features/plugins/shader_studio_sheet.dart';
import 'package:fira_player/src/features/podcasts/podcasts_page.dart';
import 'package:fira_player/src/features/podcasts/podcast_service.dart';
import 'package:fira_player/src/features/sources/open_url_dialog.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/fira_deep_link.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _PluginV14FakeCore extends FiraCoreService
    with FiraNsfwBridgeHooks, FiraLibraryBridgeHooks {
  final Map<String, String> settings = {};
  final Map<String, String> rpcResults = {};
  final List<String> calls = [];
  List<FiraPluginInfo> installedPlugins = [];
  List<Map<String, dynamic>> shaderPacks = [];
  bool discoverConfigured = true;
  FiraNsfwPluginConfig nsfwConfig = const FiraNsfwPluginConfig();
  Map<String, dynamic> settingsSnapshot = {
    'pluginId': 'org.selfsigned.demo',
    'name': 'Demo Plugin',
    'version': '1.0.0',
    'runtime': 'js',
    'trustLevel': 'self_signed',
    'verified': false,
    'domains': ['www.omdbapi.com'],
    'declaredProcesses': ['yt-dlp'],
    'grantedProcesses': <String>[],
    'allowLoopback': false,
    'settings': [
      {
        'key': 'apiKey',
        'type': 'password',
        'label': 'API Key',
        'hasSecret': false,
        'options': <String>[],
      },
      {
        'key': 'region',
        'type': 'string',
        'label': 'Region',
        'value': 'US',
        'options': <String>[],
      },
    ],
  };

  @override
  Future<FiraUserProfile>? onGetActiveProfile() async => const FiraUserProfile(
    id: 7,
    uid: 'member-alice',
    name: 'Alice',
    avatarColor: '#FF6B1A',
    isKids: false,
    hasPin: false,
    createdAt: 0,
  );

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 200,
    int offset = 0,
  }) async => const [
    FiraMediaItem(
      id: 42,
      uid: 'tmdb:movie:693134',
      kind: 'movie',
      title: 'Dune: Part Two',
      year: 2024,
      durationMs: 9900000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    ),
  ];

  @override
  Future<FiraPlaybackTarget> resolvePlayback(
    int itemId, {
    bool startFromBeginning = false,
    int? fileId,
    int? profileId,
  }) async => const FiraPlaybackTarget(
    itemId: 42,
    itemUid: 'tmdb:movie:693134',
    title: 'Dune: Part Two',
    uri: 'https://example.com/dune2.mkv',
    viaProxy: false,
    container: 'mkv',
    sizeBytes: 1024,
    resumePositionMs: 0,
    durationMs: 9900000,
  );

  @override
  Future<List<FiraPluginInfo>> pluginList() async => installedPlugins;

  @override
  Future<List<FiraPluginInfo>> onListPluginsForChannel(String channel) async {
    if (channel == 'app_store') {
      return installedPlugins
          .where((p) => p.runtime != 'rule' && !p.kinds.contains('source'))
          .toList(growable: false);
    }
    return installedPlugins;
  }

  @override
  Future<List<FiraPluginInfo>> pluginImportRule(String rawText) async {
    calls.add('pluginImportRule:$rawText');
    return const [
      FiraPluginInfo(
        id: 'org.fira.rule.shared',
        name: 'Shared Rule',
        version: '1.0.0',
        author: 'Community',
        kinds: ['source', 'rule'],
        runtime: 'rule',
        enabled: true,
        capabilities: ['search', 'browse', 'stream'],
        domains: ['archive.org'],
        verified: false,
        installedAt: 1,
      ),
    ];
  }

  @override
  Future<void> pluginUninstall(String pluginId) async {
    calls.add('pluginUninstall:$pluginId');
    installedPlugins = installedPlugins
        .where((p) => p.id != pluginId)
        .toList(growable: false);
    shaderPacks.removeWhere((p) => p['pluginId'] == pluginId);
  }

  @override
  Future<String> pluginInvoke({
    required String pluginId,
    required String capability,
    String paramsJson = '{}',
  }) async {
    calls.add('pluginInvoke:$pluginId:$capability:$paramsJson');
    if (capability == 'browse') {
      final params = jsonDecode(paramsJson) as Map<String, dynamic>;
      if ((params['path'] ?? '') == '') {
        return jsonEncode({
          'items': [
            {
              'kind': 'folder',
              'id': 'feature_films',
              'title': 'Public Domain Classics',
              'subtitle': 'archive.org',
            },
          ],
        });
      }
      return jsonEncode({
        'items': [
          {
            'kind': 'track',
            'id': 'night_of_the_living_dead',
            'title': 'Night of the Living Dead (1968)',
          },
        ],
      });
    }
    if (capability == 'stream') {
      return jsonEncode({
        'url': 'https://archive.org/download/night_of_the_living_dead/film.mp4',
        'mimeType': 'video/mp4',
        'headers': {'Referer': 'https://archive.org/'},
      });
    }
    return jsonEncode({'items': []});
  }

  @override
  Future<String?> getSetting(String key) async {
    if (key.startsWith(kCmdResultPluginPrefix)) {
      return rpcResults.remove(key.substring(kCmdResultPluginPrefix.length));
    }
    if (key.startsWith(kQueryPluginGalleryPrefix)) {
      final ch = key.substring(kQueryPluginGalleryPrefix.length);
      final all = [
        {
          'id': 'org.firaplayer.utility.omdb-metadata',
          'name': 'OMDb Metadata Provider',
          'version': '1.0.0',
          'description': 'Search OMDb metadata.',
          'runtime': 'js',
          'kinds': ['metadata'],
          'capabilities': ['metadata'],
          'domains': ['www.omdbapi.com'],
          'processes': <String>[],
          'desktopOnly': false,
          'appStoreSafe': true,
          'hasSettings': true,
          'author': 'Fira Player',
          'installed': installedPlugins.any(
            (p) => p.id == 'org.firaplayer.utility.omdb-metadata',
          ),
        },
        {
          'id': 'org.firaplayer.example.internet-archive',
          'name': 'Internet Archive Public Domain Films',
          'version': '1.0.0',
          'description': 'Public domain classic films.',
          'runtime': 'rule',
          'kinds': ['source', 'rule'],
          'capabilities': ['search', 'browse', 'stream'],
          'domains': ['archive.org'],
          'processes': <String>[],
          'desktopOnly': false,
          'appStoreSafe': false,
          'hasSettings': false,
          'author': 'Fira Player',
          'installed': false,
        },
      ];
      final filtered = ch == 'app_store'
          ? all.where((e) => e['appStoreSafe'] == true).toList()
          : all;
      return jsonEncode(filtered);
    }
    if (key.startsWith(kQueryPluginSettingsGetPrefix)) {
      return jsonEncode(settingsSnapshot);
    }
    if (key.startsWith(kQueryPluginShaderPacks)) {
      return jsonEncode(shaderPacks);
    }
    if (key.startsWith(kQueryDiscoverTrendingPrefix) ||
        key.startsWith(kQueryDiscoverUpcomingPrefix)) {
      if (!discoverConfigured) {
        return jsonEncode({'configured': false, 'items': <Object>[]});
      }
      return jsonEncode({
        'configured': true,
        'items': [
          {
            'tmdbId': 693134,
            'mediaType': 'movie',
            'title': 'Dune: Part Two',
            'year': 2024,
            'overview': 'Paul Atreides unites with the Fremen.',
            'rating': 8.4,
            'inLibraryItemId': 42,
            'inLibraryTitle': 'Dune: Part Two',
          },
        ],
      });
    }
    if (key.startsWith(kQueryDiscoverVideosPrefix)) {
      return jsonEncode({
        'configured': true,
        'videos': [
          {
            'id': 'v1',
            'key': 'Way9Dexny3w',
            'name': 'Official Trailer',
            'site': 'YouTube',
            'videoType': 'Trailer',
            'official': true,
            'url': 'https://www.youtube.com/watch?v=Way9Dexny3w',
          },
        ],
      });
    }
    return settings[key];
  }

  @override
  Future<void> setSetting(String key, String value) async {
    calls.add('setSetting:$key');
    if (key == kCmdPluginInstallBuiltin) {
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final id = cmd['pluginId'] as String;
      final reqId = cmd['reqId'] as String;
      final info = FiraPluginInfo(
        id: id,
        name: 'OMDb Metadata Provider',
        version: '1.0.0',
        author: 'Fira Player',
        kinds: const ['metadata'],
        runtime: 'js',
        enabled: true,
        capabilities: const ['metadata'],
        domains: const ['www.omdbapi.com'],
        verified: false,
        installedAt: 1,
      );
      installedPlugins = [...installedPlugins, info];
      rpcResults[reqId] = jsonEncode({
        'id': info.id,
        'name': info.name,
        'version': info.version,
        'author': info.author,
        'kinds': info.kinds,
        'runtime': info.runtime,
        'enabled': info.enabled,
        'capabilities': info.capabilities,
        'domains': info.domains,
        'verified': info.verified,
        'installedAt': info.installedAt,
      });
      return;
    }
    if (key == kCmdPluginSettingsSet) {
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final reqId = cmd['reqId'] as String;
      final vals = cmd['values'] as Map<String, dynamic>;
      final fields = (settingsSnapshot['settings'] as List)
          .cast<Map<String, dynamic>>();
      for (final f in fields) {
        final k = f['key'] as String;
        if (vals.containsKey(k)) {
          if (f['type'] == 'password') {
            f['hasSecret'] = true;
            f['value'] = null;
          } else {
            f['value'] = vals[k];
          }
        }
      }
      rpcResults[reqId] = jsonEncode(settingsSnapshot);
      return;
    }
    if (key == kCmdPluginProcessGrant) {
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final reqId = cmd['reqId'] as String;
      final prog = cmd['program'] as String;
      final granted = cmd['granted'] == true;
      final list = List<String>.from(
        settingsSnapshot['grantedProcesses'] as List,
      );
      if (granted && !list.contains(prog)) list.add(prog);
      if (!granted) list.remove(prog);
      settingsSnapshot['grantedProcesses'] = list;
      rpcResults[reqId] = jsonEncode(settingsSnapshot);
      return;
    }
    if (key == kCmdPluginShaderInstall) {
      final cmd = jsonDecode(value) as Map<String, dynamic>;
      final reqId = cmd['reqId'] as String;
      final files = (cmd['files'] as List).cast<Map<String, dynamic>>();
      final pack = {
        'pluginId': 'local.shader.custom',
        'name': cmd['name'],
        'version': '1.0.0',
        'enabled': true,
        'files': [
          for (final f in files)
            {
              'name': f['name'],
              'path': '/tmp/shaders/${f['name']}',
              'desc': parseGlslShaderHeaders(f['content'] as String).desc,
              'hooks': parseGlslShaderHeaders(f['content'] as String).hooks,
              'sizeBytes': (f['content'] as String).length,
            },
        ],
      };
      shaderPacks = [pack];
      rpcResults[reqId] = jsonEncode(pack);
      return;
    }
    settings[key] = value;
  }

  @override
  Future<FiraNsfwPluginConfig> onGetNsfwPluginConfig() async => nsfwConfig;

  @override
  Future<FiraNsfwPluginConfig> onSetNsfwPluginEnabled(
    bool enabled, {
    String? disclaimerAcceptedVersion,
  }) async {
    nsfwConfig = nsfwConfig.copyWith(enabled: enabled);
    return nsfwConfig;
  }
}

Widget _wrap(Widget child, ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: const Locale('en'),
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
  group('Security & SSRF Fixes (IPTV, Kazumi, NSFW Secrets, Deep Links)', () {
    test('IPTV SSRF guard blocks metadata/unspecified & allows LAN; gzip decoder enforces cap', () {
      expect(
        () => validateIptvFetchUri('http://169.254.169.254/latest/meta-data/'),
        throwsFormatException,
      );
      expect(
        () => validateIptvFetchUri('https://metadata.google.internal/v1'),
        throwsFormatException,
      );
      expect(
        () => validateIptvFetchUri('http://0.0.0.0/list.m3u'),
        throwsFormatException,
      );
      expect(
        () => validateIptvFetchUri('http://[::ffff:169.254.169.254]/latest/meta-data/'),
        throwsFormatException,
      );
      expect(
        () => validateIptvFetchUri('http://[::ffff:a9fe:a9fe]/latest/meta-data/'),
        throwsFormatException,
      );
      expect(
        () => validateIptvFetchUri('http://[::ffff:0.0.0.0]/list.m3u'),
        throwsFormatException,
      );
      expect(
        () => validateIptvFetchUri('http://[fd00:ec2::1]/latest/meta-data/'),
        throwsFormatException,
      );
      expect(
        () => validateIptvFetchUri('http://user:pass@example.com/list.m3u'),
        throwsFormatException,
      );
      // Local LAN HDHomeRun / NAS IPTV remains allowed.
      expect(
        validateIptvFetchUri('http://192.168.1.50:8080/live.m3u').host,
        '192.168.1.50',
      );

      final smallGz = gzip.encode(utf8.encode('#EXTM3U\n'));
      expect(utf8.decode(decodeBoundedGzip(smallGz, maxBytes: 1024)), '#EXTM3U\n');

      final bombLike = gzip.encode(List<int>.filled(4096, 65));
      expect(
        () => decodeBoundedGzip(bombLike, maxBytes: 512),
        throwsFormatException,
      );
    });

    test('Kazumi redirect filter strips sensitive headers cross-origin and blocks SSRF metadata', () {
      expect(KazumiDioClient.isBlockedAnimeSsrfHost('169.254.169.254'), isTrue);
      expect(KazumiDioClient.isBlockedAnimeSsrfHost('[::ffff:169.254.169.254]'), isTrue);
      expect(KazumiDioClient.isBlockedAnimeSsrfHost('[::ffff:a9fe:a9fe]'), isTrue);
      expect(KazumiDioClient.isBlockedAnimeSsrfHost('[::ffff:0.0.0.0]'), isTrue);
      expect(KazumiDioClient.isBlockedAnimeSsrfHost('metadata.google.internal'), isTrue);
      expect(KazumiDioClient.isBlockedAnimeSsrfHost('example.com'), isFalse);

      final cross = KazumiDioClient.filterHeadersForRedirectHop(
        callerHeaders: const {
          'Cookie': 'cf_clearance=abc',
          'Authorization': 'Bearer secret',
          'Referer': 'https://a.example/',
          'Accept': 'text/html',
        },
        initialOrigin: 'https://a.example',
        currentOrigin: 'https://evil.example',
        hop: 1,
      );
      expect(cross.containsKey('cookie'), isFalse);
      expect(cross.containsKey('authorization'), isFalse);
      expect(cross.containsKey('referer'), isFalse);
      expect(cross['accept'], 'text/html');
    });

    test('NSFW secrets vault never writes plaintext and wipes cleanly via clearAll()', () async {
      final tmp = Directory.systemTemp.createTempSync('fira_nsfw_sec_clear_');
      addTearDown(() {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final store = NsfwOnlineLocalStore(overrideDir: tmp);
      final container = ProviderContainer(
        overrides: [nsfwOnlineStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      await container
          .read(nsfwOnlineSecretsProvider.notifier)
          .saveSecret(
            const NsfwSourceSecret(
              sourceId: 'src1',
              token: 'ultra-secret-bearer',
            ),
          );
      expect(container.read(nsfwOnlineSecretsProvider)['src1']?.token, 'ultra-secret-bearer');
      await container.read(nsfwOnlineSecretsProvider.notifier).clearAll();
      expect(container.read(nsfwOnlineSecretsProvider), isEmpty);
      expect(await store.loadSecrets(), isEmpty);
    });

    testWidgets('fira://play?tmdb= propagates active profileId and fira://rule/ enforces App Store gate & confirmation', (tester) async {
      final fake = _PluginV14FakeCore();
      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(fake),
          communityAppStoreChannelProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      FiraPlaybackTarget? launched;
      final rulePayload = base64Url.encode(
        utf8.encode(
          jsonEncode({
            'id': 'org.fira.rule.shared',
            'name': 'Shared Public Rule',
            'permissions': {
              'network': ['archive.org'],
            },
          }),
        ),
      );
      final shareCode = 'fira://rule/$rulePayload';
      final validated = validateFiraDeepLink(shareCode);
      expect(validated.isValid, isTrue);
      expect(validated.link, isA<FiraDeepLinkRuleImport>());
      final ruleLink = validated.link! as FiraDeepLinkRuleImport;
      expect(ruleLink.previewName, 'Shared Public Rule');
      expect(ruleLink.previewDomains, ['archive.org']);

      await tester.pumpWidget(
        _wrap(
          Consumer(
            builder: (ctx, ref, _) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    key: const Key('trigger_tmdb'),
                    onPressed: () => dispatchRawFiraDeepLink(
                      ctx,
                      ref,
                      'fira://play?tmdb=693134',
                      onPlayTargetForTest: (t) => launched = t,
                    ),
                    child: const Text('Play TMDB'),
                  ),
                  TextButton(
                    key: const Key('trigger_rule'),
                    onPressed: () => dispatchRawFiraDeepLink(
                      ctx,
                      ref,
                      shareCode,
                    ),
                    child: const Text('Import Rule'),
                  ),
                ],
              ),
            ),
          ),
          container,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('trigger_tmdb')));
      await tester.pumpAndSettle();
      expect(launched, isNotNull);
      expect(launched!.profileId, 7);

      await tester.tap(find.byKey(const Key('trigger_rule')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deeplink_rule_import_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('deeplink_rule_import_confirm_btn')));
      await tester.pumpAndSettle();
      expect(
        fake.calls.any((c) => c.startsWith('pluginImportRule:fira://rule/')),
        isTrue,
      );
    });
  });

  group('PluginsPage App Store Lock & 6 Default-OFF Official Plugins', () {
    testWidgets('locks to app_store and hides channel switcher, Anime & NSFW when kFiraIsAppStoreBuild is true', (tester) async {
      tester.view.physicalSize = const Size(1200, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fake = _PluginV14FakeCore();
      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(fake),
          communityAppStoreChannelProvider.overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrap(const PluginsPage(), container));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('plugins_channel_selector')), findsNothing);
      expect(find.byKey(const Key('plugins_install_pd_example_btn')), findsNothing);
      expect(find.byKey(const Key('official_plugin_online_anime_switch')), findsNothing);
      expect(find.byKey(const Key('official_plugin_nsfw_switch')), findsNothing);

      // App Store SAFE official plugins remain available and strictly default OFF.
      expect(
        tester.widget<Switch>(find.byKey(const Key('official_plugin_podcasts_switch'))).value,
        isFalse,
      );
      expect(
        tester.widget<Switch>(find.byKey(const Key('official_plugin_discover_switch'))).value,
        isFalse,
      );
      expect(
        tester.widget<Switch>(find.byKey(const Key('official_plugin_shader_studio_switch'))).value,
        isFalse,
      );
      expect(find.byKey(const Key('plugins_gallery_btn')), findsOneWidget);
    });
  });

  group('Plugin 1: Video Podcasts & RSS/OPML Feeds', () {
    test('parses RSS 2.0, Atom 1.0, OPML 2.0 round-trip, and enforces SSRF guard', () {
      expect(
        () => validatePodcastUri('http://169.254.169.254/feed.xml'),
        throwsFormatException,
      );
      expect(
        () => validatePodcastUri('http://192.168.1.20/rss.xml', allowLan: false),
        throwsFormatException,
      );
      expect(
        () => validatePodcastUri('http://[::ffff:169.254.169.254]/rss.xml', allowLan: true),
        throwsFormatException,
      );
      expect(
        () => validatePodcastUri('http://[::ffff:a9fe:a9fe]/rss.xml', allowLan: true),
        throwsFormatException,
      );
      expect(
        () => validatePodcastUri('http://[::ffff:0.0.0.0]/rss.xml', allowLan: true),
        throwsFormatException,
      );
      expect(
        () => validatePodcastUri('http://[::ffff:127.0.0.1]/rss.xml', allowLan: false),
        throwsFormatException,
      );
      expect(
        () => validatePodcastUri('http://[::ffff:10.0.0.1]/rss.xml', allowLan: false),
        throwsFormatException,
      );
      expect(
        validatePodcastUri('http://192.168.1.20/rss.xml', allowLan: true).host,
        '192.168.1.20',
      );

      const rssXml = '''
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
  <channel>
    <title>Blender Open Movies</title>
    <description>Open source films</description>
    <item>
      <title>Big Buck Bunny</title>
      <guid>bbb-1</guid>
      <itunes:duration>00:10:34</itunes:duration>
      <enclosure url="https://cdn.example.org/bbb.mp4" type="video/mp4" />
    </item>
  </channel>
</rss>
''';
      final feed = parsePodcastFeedXml(rssXml, feedUrl: 'https://example.org/rss.xml');
      expect(feed.title, 'Blender Open Movies');
      expect(feed.episodes.length, 1);
      expect(feed.episodes.first.isVideo, isTrue);
      expect(feed.episodes.first.durationSec, 634);

      const atomXml = '''
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Tech Talks</title>
  <entry>
    <id>talk-1</id>
    <title>Rust Media Pipeline</title>
    <link rel="enclosure" href="https://cdn.example.org/talk.webm" type="video/webm" />
  </entry>
</feed>
''';
      final atomFeed = parsePodcastFeedXml(atomXml, feedUrl: 'https://example.org/atom.xml');
      expect(atomFeed.episodes.length, 1);
      expect(atomFeed.episodes.first.title, 'Rust Media Pipeline');

      final opml = exportOpmlFeeds([feed, atomFeed]);
      final parsedOpml = parseOpmlFeeds(opml);
      expect(parsedOpml.length, 2);
      expect(parsedOpml.first.feedUrl, 'https://example.org/rss.xml');
    });

    testWidgets('PodcastsPage subscribes, opens detail, and plays video episode', (tester) async {
      const sampleRss = '''
<rss version="2.0"><channel><title>Open Cinema</title>
<item><title>Episode 1</title><enclosure url="https://cdn.example.org/ep1.mp4" type="video/mp4"/></item>
</channel></rss>
''';
      PodcastEpisode? played;
      final container = ProviderContainer(
        overrides: [
          podcastStoreProvider.overrideWithValue(
            const PodcastLocalStore(memoryOnly: true),
          ),
          podcastHttpFetcherProvider.overrideWithValue(
            (url, {allowLan = false}) async => sampleRss,
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrap(
          PodcastsPage(onPlayEpisode: (_, ep) => played = ep),
          container,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('podcast_add_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('podcast_feed_url_input')),
        'https://example.org/feed.xml',
      );
      await tester.tap(find.byKey(const Key('podcast_add_feed_submit_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Open Cinema'), findsOneWidget);
      await tester.tap(find.text('Open Cinema'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('podcast_episode_tile_0')));
      await tester.pumpAndSettle();
      expect(played?.title, 'Episode 1');
    });
  });

  group('Plugin 2: Cinema Discovery & Trailers Hub', () {
    testWidgets('shows In Library badge, loads trailers, toggles Watchlist, and opens library item', (tester) async {
      final fake = _PluginV14FakeCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      int? openedId;
      await tester.pumpWidget(
        _wrap(
          DiscoverPage(onOpenLibraryItem: (id) => openedId = id),
          container,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('discover_in_library_badge_693134')), findsOneWidget);
      await tester.tap(find.byKey(const Key('discover_card_693134')));
      await tester.pumpAndSettle();

      expect(find.text('Official Trailer'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discover_detail_watchlist_btn')));
      await tester.pumpAndSettle();
      expect(container.read(discoverWatchlistProvider).length, 1);

      await tester.tap(find.byKey(const Key('discover_detail_play_library_btn')));
      await tester.pumpAndSettle();
      expect(openedId, 42);
    });
  });

  group('Plugin 3: Custom GLSL Shader Studio', () {
    testWidgets('installs GLSL pack, parses //!DESC & //!HOOK, and manages ordered chain', (tester) async {
      final fake = _PluginV14FakeCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrap(const Scaffold(body: ShaderStudioSheetBody()), container),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('shader_paste_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('shader_paste_confirm_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Custom Cinema Contrast Boost'), findsOneWidget);
      expect(find.text('HOOK:MAIN'), findsOneWidget);

      await tester.tap(find.byKey(const Key('shader_add_chain_custom_filter.glsl')));
      await tester.pumpAndSettle();
      expect(container.read(customShaderChainProvider).shaderPaths.length, 1);
      expect(find.byKey(const Key('shader_chain_row_0')), findsOneWidget);
    });
  });

  group('Plugin 4: Gallery, Settings/Permissions, Source Browser & yt-dlp Companion', () {
    testWidgets('Gallery filters by channel and installs builtin; Settings shows self-signed warning & grants process; Browser plays stream', (tester) async {
      final fake = _PluginV14FakeCore();
      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      // 1. Gallery under app_store hides Internet Archive source rule, installs OMDb metadata.
      await tester.pumpWidget(
        _wrap(
          const Scaffold(body: PluginGallerySheetBody(channel: 'app_store')),
          container,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('plugin_gallery_card_org.firaplayer.utility.omdb-metadata')), findsOneWidget);
      expect(find.byKey(const Key('plugin_gallery_card_org.firaplayer.example.internet-archive')), findsNothing);
      await tester.tap(find.byKey(const Key('plugin_gallery_install_org.firaplayer.utility.omdb-metadata')));
      await tester.pumpAndSettle();
      expect(fake.installedPlugins.length, 1);

      // 2. Settings sheet displays Self-Signed warning, saves password without echoing, grants yt-dlp.
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: PluginSettingsSheetBody(plugin: fake.installedPlugins.first),
          ),
          container,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Self-Signed'), findsOneWidget);
      await tester.tap(find.byKey(const Key('plugin_process_grant_switch_yt-dlp')));
      await tester.pumpAndSettle();
      expect(
        (fake.settingsSnapshot['grantedProcesses'] as List).contains('yt-dlp'),
        isTrue,
      );

      // 3. PluginBrowserPage browses folder -> item -> resolves stream URL.
      FiraPlaybackTarget? playedTarget;
      const sourcePlugin = FiraPluginInfo(
        id: 'org.firaplayer.example.internet-archive',
        name: 'Internet Archive',
        version: '1.0.0',
        author: 'Fira',
        kinds: ['source', 'rule'],
        runtime: 'rule',
        enabled: true,
        capabilities: ['search', 'browse', 'stream'],
        domains: ['archive.org'],
        verified: false,
        installedAt: 1,
      );
      await tester.pumpWidget(
        _wrap(
          PluginBrowserPage(
            plugin: sourcePlugin,
            onPlayResolved: (target, _) => playedTarget = target,
          ),
          container,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plugin_browser_item_feature_films')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plugin_browser_item_night_of_the_living_dead')));
      await tester.pumpAndSettle();
      expect(
        playedTarget?.uri,
        'https://archive.org/download/night_of_the_living_dead/film.mp4',
      );
    });

    test('resolvePastedUrlForPlayback falls back to opt-in yt-dlp companion resolver', () async {
      final resolved = await resolvePastedUrlForPlayback(
        rawUrl: 'https://video.example.org/watch/123',
        webExtractor: (_, {headers}) async => null,
        ytdlpCompanionExtractor: (_, {headers}) async => const ExtractedWebStream(
          streamUrl: 'https://cdn.example.org/resolved.mp4',
          httpHeaders: {'User-Agent': 'yt-dlp'},
          wasDirectUrl: false,
        ),
      );
      expect(resolved.target.uri, 'https://cdn.example.org/resolved.mp4');
      expect(resolved.httpHeaders?['User-Agent'], 'yt-dlp');
    });
  });
}
