import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/nsfw/nsfw_creator_profile_page.dart';
import 'package:fira_player/src/features/nsfw/nsfw_l10n.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_detail_page.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_library_views.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_panel.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_store.dart';
import 'package:fira_player/src/features/nsfw/nsfw_sources_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const NsfwSourceConfig _sampleIwaraSource = NsfwSourceConfig(
  id: 'iwara_demo',
  name: 'Creator Hub (Iwara API)',
  adapterType: NsfwSourceAdapterType.iwaraApi,
  baseUrl: 'https://api.example.invalid',
);

const NsfwSourceSecret _sampleIwaraSecret = NsfwSourceSecret(
  sourceId: 'iwara_demo',
  token: 'access-jwt-secret-xyz',
  refreshToken: 'refresh-jwt-secret-999',
  tokenHeaderName: 'Authorization',
);

Widget _wrapApp(
  Widget child, {
  required ProviderContainer container,
  GlobalKey? boundaryKey,
  Locale locale = const Locale('en'),
}) {
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: child,
  );
  return UncontrolledProviderScope(
    container: container,
    child: boundaryKey != null
        ? RepaintBoundary(key: boundaryKey, child: app)
        : app,
  );
}

Future<void> _maybeSaveScreenshot(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String filename,
) async {
  final outDir = Platform.environment['FIRA_SCREENSHOT_DIR'];
  if (outDir == null || outDir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) return;
    final dir = Directory(outDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final file = File('${dir.path}${Platform.pathSeparator}$filename');
    file.writeAsBytesSync(byteData.buffer.asUint8List());
  });
}

Map<String, dynamic> _mockVideoJson(
  String id,
  String title, {
  String creatorId = 'u_nova',
  String creatorUsername = 'nova_mmd',
  String creatorName = 'Nova Studio',
  String rating = 'ecchi',
  int duration = 245,
  int likes = 420,
  int views = 18500,
  bool includeFileUrl = false,
}) => {
  'id': id,
  'title': title,
  'rating': rating,
  'createdAt': '2026-12-20T10:00:00.000Z',
  'numLikes': likes,
  'numViews': views,
  'liked': false,
  'body': 'High-bitrate 60fps showcase rendered in Blender & MMD.',
  'user': {
    'id': creatorId,
    'username': creatorUsername,
    'name': creatorName,
  },
  'file': {
    'id': 'file_$id',
    'duration': duration,
  },
  'tags': [
    {'id': 'mmd', 'type': 'general'},
    {'id': '60fps', 'type': 'general'},
    {'id': 'dance', 'type': 'general'},
  ],
  if (includeFileUrl)
    'fileUrl':
        'https://files.example.invalid/file/uuid-$id?expires=1799999999&hash=abc123',
};

NsfwHttpClient _buildMockIwaraClient({
  List<(String method, Uri uri, Map<String, String> headers)>? recordedRequests,
  bool requireLegacySalt = false,
}) {
  return NsfwHttpClient(
    methodFetcher: (method, uri, {headers = const {}, body, allowLan = false}) async {
      recordedRequests?.add((method, uri, Map<String, String>.from(headers)));
      final path = uri.path;

      // Auth: login & refresh token
      if (method == 'POST' && path == '/user/login') {
        return NsfwHttpResponse(
          statusCode: 200,
          body: jsonEncode({'token': 'refresh-token-from-login'}),
          finalUri: uri,
        );
      }
      if (method == 'POST' && path == '/user/token') {
        return NsfwHttpResponse(
          statusCode: 200,
          body: jsonEncode({'accessToken': 'access-token-from-exchange'}),
          finalUri: uri,
        );
      }

      // Like / Follow mutations
      if ((method == 'POST' || method == 'DELETE') &&
          (path.endsWith('/like') || path.endsWith('/followers'))) {
        if (!(headers['Authorization']?.startsWith('Bearer ') ?? false)) {
          return NsfwHttpResponse(statusCode: 401, body: '{}', finalUri: uri);
        }
        return NsfwHttpResponse(statusCode: 200, body: '{"ok":true}', finalUri: uri);
      }

      // Multi-resolution stream file resolution with X-Version verification
      if (uri.host == 'files.example.invalid' && path.startsWith('/file/')) {
        final expectedSalt = requireLegacySalt
            ? IwaraApiAdapter.defaultXVersionSalts[1]
            : IwaraApiAdapter.defaultXVersionSalts[0];
        final expectedXVer = IwaraApiAdapter.computeXVersion(
          uri.toString(),
          expectedSalt,
        );
        if (headers['X-Version'] != expectedXVer) {
          return NsfwHttpResponse(
            statusCode: 403,
            body: '{"message":"errors.forbidden"}',
            finalUri: uri,
          );
        }
        return NsfwHttpResponse(
          statusCode: 200,
          body: jsonEncode([
            {
              'id': 's_360',
              'name': '360',
              'type': 'video/mp4',
              'src': {
                'view': '//cdn.example.invalid/v/360.mp4',
                'download': '//cdn.example.invalid/v/360_dl.mp4',
              },
            },
            {
              'id': 's_preview',
              'name': 'preview',
              'type': 'video/mp4',
              'src': {'view': '//cdn.example.invalid/v/preview.mp4'},
            },
            {
              'id': 's_source',
              'name': 'Source',
              'type': 'video/mp4',
              'src': {
                'view': '//cdn.example.invalid/v/source.mp4',
                'download': '//cdn.example.invalid/v/source_dl.mp4',
              },
            },
            {
              'id': 's_540',
              'name': '540',
              'type': 'video/mp4',
              'src': {
                'view': '//cdn.example.invalid/v/540.mp4',
                'download': '//cdn.example.invalid/v/540_dl.mp4',
              },
            },
            // Malicious SSRF stream entry that must be filtered out
            {
              'id': 's_ssrf',
              'name': 'evil',
              'type': 'video/mp4',
              'src': {'view': 'http://169.254.169.254/latest/meta-data/'},
            },
          ]),
          finalUri: uri,
        );
      }

      // Listings: /videos
      if (path == '/videos') {
        final sort = uri.queryParameters['sort'] ?? 'date';
        final subscribed = uri.queryParameters['subscribed'] == 'true';
        final user = uri.queryParameters['user'];
        final page = int.tryParse(uri.queryParameters['page'] ?? '0') ?? 0;
        final limit = int.tryParse(uri.queryParameters['limit'] ?? '24') ?? 24;
        if (user != null) {
          return NsfwHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'count': 2,
              'limit': limit,
              'page': page,
              'results': [
                _mockVideoJson('cv1', 'Aurora Waltz 4K ($sort)'),
                _mockVideoJson('cv2', 'Midnight Stage 60fps ($sort)'),
              ],
            }),
            finalUri: uri,
          );
        }
        final prefix = subscribed ? 'Following' : sort.toUpperCase();
        return NsfwHttpResponse(
          statusCode: 200,
          body: jsonEncode({
            // Trigger sentinel when limit == 2
            'count': limit == 2 ? (page + 1) * limit + 1 : 3,
            'limit': limit,
            'page': page,
            'results': [
              _mockVideoJson('vid1', '[$prefix] Neon Cyber Dance'),
              _mockVideoJson('vid2', '[$prefix] Velvet Moonlight Render'),
            ],
          }),
          finalUri: uri,
        );
      }

      // Search: /search
      if (path == '/search') {
        final type = uri.queryParameters['type'];
        final q = uri.queryParameters['query'] ?? '';
        if (type == 'users') {
          return NsfwHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'count': 1,
              'limit': 20,
              'page': 0,
              'results': [
                {
                  'id': 'u_nova',
                  'username': 'nova_mmd',
                  'name': 'Nova Studio ($q)',
                  'following': false,
                },
              ],
            }),
            finalUri: uri,
          );
        }
        return NsfwHttpResponse(
          statusCode: 200,
          body: jsonEncode({
            'count': 1,
            'limit': 24,
            'page': 0,
            'results': [_mockVideoJson('s1', 'Search Hit: $q')],
          }),
          finalUri: uri,
        );
      }

      // Video detail, comments, related
      if (path == '/video/vid1') {
        return NsfwHttpResponse(
          statusCode: 200,
          body: jsonEncode(
            _mockVideoJson(
              'vid1',
              'Neon Cyber Dance 60fps',
              includeFileUrl: true,
            ),
          ),
          finalUri: uri,
        );
      }
      if (path == '/video/vid1/comments') {
        return NsfwHttpResponse(
          statusCode: 200,
          body: jsonEncode({
            'count': 2,
            'limit': 20,
            'page': 0,
            'results': [
              {
                'id': 'c1',
                'body': 'Incredible lighting and camera motion!',
                'createdAt': '2026-12-21T12:00:00.000Z',
                'numReplies': 1,
                'user': {
                  'id': 'u_fan1',
                  'username': 'fan_alpha',
                  'name': 'Alpha Viewer',
                },
              },
              {
                'id': 'c2',
                'body': 'Source quality plays butter-smooth.',
                'createdAt': '2026-12-22T09:15:00.000Z',
                'numReplies': 0,
                'user': {
                  'id': 'u_fan2',
                  'username': 'beta_render',
                  'name': 'Beta Render',
                },
              },
            ],
          }),
          finalUri: uri,
        );
      }
      if (path == '/video/vid1/related') {
        return NsfwHttpResponse(
          statusCode: 200,
          body: jsonEncode({
            'results': [
              _mockVideoJson('rel1', 'Related: Prism Encore'),
              _mockVideoJson('rel2', 'Related: Starlight Drift'),
            ],
          }),
          finalUri: uri,
        );
      }

      // Creator profile
      if (path == '/profile/nova_mmd') {
        return NsfwHttpResponse(
          statusCode: 200,
          body: jsonEncode({
            'body': 'Independent 3D shader & motion creator.',
            'followersCount': 1240,
            'videosCount': 38,
            'following': false,
            'user': {
              'id': 'u_nova',
              'username': 'nova_mmd',
              'name': 'Nova Studio',
              'following': false,
              'premium': true,
            },
          }),
          finalUri: uri,
        );
      }

      return NsfwHttpResponse(statusCode: 404, body: '{}', finalUri: uri);
    },
  );
}

void main() {
  group('IwaraApiAdapter protocol, X-Version SHA-1 & compliance', () {
    test('pure-Dart RFC 3174 SHA-1 matches NIST test vectors & X-Version', () {
      expect(
        computeIwaraSha1Hex(''),
        'da39a3ee5e6b4b0d3255bfef95601890afd80709',
      );
      expect(
        computeIwaraSha1Hex('abc'),
        'a9993e364706816aba3e25717850c26c9cd0d89d',
      );
      expect(
        computeIwaraSha1Hex(
          'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
        ),
        '84983e441c3bd26ebaae4aa1f95129e5e54670f1',
      );

      final xver = IwaraApiAdapter.computeXVersion(
        'https://files.example.invalid/file/abc-uuid?expires=1700000000&hash=h',
        'test_salt',
      );
      expect(xver, computeIwaraSha1Hex('abc-uuid_1700000000_test_salt'));
    });

    test('supports all sort modes, rating, tags, following & paging sentinel', () async {
      final recorded = <(String, Uri, Map<String, String>)>[];
      final adapter = IwaraApiAdapter(
        _buildMockIwaraClient(recordedRequests: recorded),
      );

      // Trending + rating + tags + sentinel
      final page = await adapter.fetchBrowsePage(
        _sampleIwaraSource,
        sort: NsfwIwaraSort.trending,
        rating: NsfwIwaraRating.ecchi,
        tags: const ['mmd', '60fps'],
        page: 1,
        limit: 2,
      );
      expect(page.items, hasLength(2));
      expect(page.hasMore, isTrue);
      expect(page.total, isNull); // sentinel must not fabricate total count
      final q = recorded.last.$2.queryParameters;
      expect(q['sort'], 'trending');
      expect(q['rating'], 'ecchi');
      expect(q['tags'], 'mmd,60fps');
      expect(q['page'], '0');

      // Following without token throws authRequired
      await expectLater(
        () => adapter.fetchBrowsePage(
          _sampleIwaraSource,
          sort: NsfwIwaraSort.following,
        ),
        throwsA(
          isA<NsfwSourceFailure>().having(
            (f) => f.code,
            'code',
            NsfwSourceFailureCode.authRequired,
          ),
        ),
      );

      // Following with Bearer token succeeds with subscribed=true
      final subPage = await adapter.fetchBrowsePage(
        _sampleIwaraSource,
        sort: NsfwIwaraSort.following,
        secret: _sampleIwaraSecret,
      );
      expect(subPage.items.first.title, contains('[Following]'));
      expect(recorded.last.$2.queryParameters['subscribed'], 'true');
      expect(
        recorded.last.$3['Authorization'],
        'Bearer ${_sampleIwaraSecret.token}',
      );
    });

    test('resolves multi-resolution streams with X-Version salt fallback & SSRF guard', () async {
      final adapter = IwaraApiAdapter(
        _buildMockIwaraClient(requireLegacySalt: true),
      );

      final detail = await adapter.fetchDetail(
        _sampleIwaraSource,
        itemId: 'vid1',
        secret: _sampleIwaraSecret,
      );

      // Ordered Source > 540p > 360p; preview separated; SSRF evil URL filtered
      expect(
        detail.streams.map((s) => s.label).toList(),
        ['Source', '540p', '360p'],
      );
      expect(detail.streams.first.url, 'https://cdn.example.invalid/v/source.mp4');
      expect(detail.previewStreams.map((s) => s.label).toList(), ['Preview']);
      expect(detail.streams.any((s) => s.url.contains('169.254')), isFalse);

      // SSRF blocked on unsafe fileUrl
      const evilDetail = NsfwVideoDetail(
        summary: NsfwVideoSummary(
          sourceId: 'iwara_demo',
          itemId: 'evil',
          title: 'Evil',
        ),
        fileUrl: 'http://169.254.169.254/file/secret?expires=1',
      );
      await expectLater(
        () => adapter.resolveStreams(_sampleIwaraSource, evilDetail),
        throwsA(
          isA<NsfwSourceFailure>().having(
            (f) => f.code,
            'code',
            NsfwSourceFailureCode.ssrfBlocked,
          ),
        ),
      );
    });

    test('search videos/creators, profile, creator videos, comments, related, login & mutations', () async {
      final adapter = IwaraApiAdapter(_buildMockIwaraClient());

      final searchVideos = await adapter.search(
        _sampleIwaraSource,
        query: 'cyber',
      );
      expect(searchVideos.items.single.title, 'Search Hit: cyber');

      final creators = await adapter.searchCreators(
        _sampleIwaraSource,
        query: 'nova',
      );
      expect(creators.single.username, 'nova_mmd');

      final profile = await adapter.fetchCreatorProfile(
        _sampleIwaraSource,
        username: 'nova_mmd',
      );
      expect(profile.displayName, 'Nova Studio');
      expect(profile.followersCount, 1240);
      expect(profile.videosCount, 38);

      final creatorVideos = await adapter.fetchCreatorVideos(
        _sampleIwaraSource,
        userId: profile.userId,
        sort: NsfwIwaraSort.views,
      );
      expect(creatorVideos.items, hasLength(2));
      expect(creatorVideos.items.first.title, contains('(views)'));

      final comments = await adapter.fetchComments(
        _sampleIwaraSource,
        videoId: 'vid1',
      );
      expect(comments.comments, hasLength(2));
      expect(comments.comments.first.authorName, 'Alpha Viewer');

      final related = await adapter.fetchRelatedVideos(
        _sampleIwaraSource,
        videoId: 'vid1',
      );
      expect(related, hasLength(2));
      expect(related.first.itemId, 'rel1');

      // Login -> exchanges refresh token -> access token
      final creds = await adapter.loginWithCredentials(
        _sampleIwaraSource,
        credential: 'user@example.invalid',
        password: 'pw',
      );
      expect(creds.token, 'access-token-from-exchange');
      expect(creds.refreshToken, 'refresh-token-from-login');

      // Authenticated Like & Follow
      expect(
        await adapter.toggleLike(
          _sampleIwaraSource,
          videoId: 'vid1',
          liked: true,
          secret: creds,
        ),
        isTrue,
      );
      expect(
        await adapter.toggleFollow(
          _sampleIwaraSource,
          userId: 'u_nova',
          following: true,
          secret: creds,
        ),
        isTrue,
      );
    });

    test('persists bearer & refresh tokens strictly in sealed vault (never plaintext source_secrets.json) and redacts export', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_iwara_sec_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final store = NsfwOnlineLocalStore(overrideDir: tempDir);
      final container = ProviderContainer(
        overrides: [nsfwOnlineStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      await container
          .read(nsfwOnlineSourcesProvider.notifier)
          .upsertSource(_sampleIwaraSource, secret: _sampleIwaraSecret);

      final sourcesFile = File(
        '${tempDir.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}sources.json',
      );
      final legacyPlaintextFile = File(
        '${tempDir.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}source_secrets.json',
      );
      final sealedFile = File(
        '${tempDir.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}source_secrets.sealed',
      );
      expect(sourcesFile.existsSync(), isTrue);
      expect(legacyPlaintextFile.existsSync(), isFalse);
      expect(sealedFile.existsSync(), isTrue);

      final sourcesRaw = sourcesFile.readAsStringSync();
      final sealedRaw = sealedFile.readAsStringSync();
      expect(sourcesRaw.contains('access-jwt-secret'), isFalse);
      expect(sourcesRaw.contains('refresh-jwt-secret'), isFalse);
      expect(sealedRaw.contains('access-jwt-secret-xyz'), isFalse);
      expect(sealedRaw.contains('refresh-jwt-secret-999'), isFalse);

      final reloaded = await store.loadSecrets();
      expect(reloaded[_sampleIwaraSource.id]?.token, 'access-jwt-secret-xyz');
      expect(
        reloaded[_sampleIwaraSource.id]?.refreshToken,
        'refresh-jwt-secret-999',
      );

      final exported = container
          .read(nsfwOnlineSourcesProvider.notifier)
          .exportAllRedactedJson();
      expect(exported.contains('access-jwt-secret'), isFalse);
      expect(exported.contains('refresh-jwt-secret'), isFalse);
      expect(exported.contains('iwara_api'), isTrue);
    });
  });

  group('NsfwDownloadManager atomic .part lifecycle & isolation', () {
    test('downloads via .part atomic rename, tracks progress, builds offline target, and wipes on clear', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_iwara_dl_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final progressEvents = <int>[];
      final container = ProviderContainer(
        overrides: [
          nsfwOnlineStoreProvider.overrideWithValue(
            NsfwOnlineLocalStore(overrideDir: tempDir),
          ),
          nsfwDownloadTransportProvider.overrideWithValue(({
            required Uri uri,
            required File partFile,
            required Map<String, String> headers,
            required bool allowLan,
            required NsfwDownloadCancelHandle cancelHandle,
            required void Function(int receivedBytes, int totalBytes) onProgress,
          }) async {
            final sink = partFile.openWrite();
            sink.add(List<int>.filled(512, 0x41));
            onProgress(512, 1024);
            progressEvents.add(50);
            await Future<void>.delayed(const Duration(milliseconds: 5));
            sink.add(List<int>.filled(512, 0x42));
            onProgress(1024, 1024);
            progressEvents.add(100);
            await sink.close();
          }),
        ],
      );
      addTearDown(container.dispose);

      final mgr = container.read(nsfwDownloadManagerProvider.notifier);
      const summary = NsfwVideoSummary(
        sourceId: 'iwara_demo',
        itemId: 'vid1',
        title: 'Neon Cyber Dance',
        creatorName: 'Nova Studio',
      );
      const stream = NsfwStreamOption(
        label: 'Source',
        url: 'https://cdn.example.invalid/v/source.mp4',
        height: 1080,
        format: 'mp4',
      );

      final task = await mgr.enqueueDownload(summary: summary, stream: stream);
      await mgr.waitForTask(task.id);

      final finished = container
          .read(nsfwDownloadManagerProvider)
          .firstWhere((t) => t.id == task.id);
      expect(finished.status, NsfwDownloadStatus.completed);
      expect(finished.percent, 100);
      expect(finished.bytesReceived, 1024);
      expect(progressEvents, [50, 100]);
      expect(File(finished.partPath).existsSync(), isFalse);
      expect(File(finished.localPath).existsSync(), isTrue);
      expect(
        finished.localPath.replaceAll('\\', '/'),
        contains('fira_nsfw_online/downloads/'),
      );

      final target = NsfwDownloadManager.buildOfflinePlaybackTarget(finished);
      expect(target.uri, finished.localPath);
      expect(target.sizeBytes, 1024);
      expect(target.subtitle, contains('Offline'));

      // Vault clear (includeFavorites: true) automatically wipes downloads!
      await container
          .read(nsfwOnlineLibraryProvider.notifier)
          .clearHistory(includeFavorites: true);
      expect(container.read(nsfwDownloadManagerProvider), isEmpty);
      expect(File(finished.localPath).existsSync(), isFalse);
    });

    test('supports pause, cancel (.part cleanup), delete, and SSRF guard', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_iwara_dl2_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final gate = Completer<void>();
      final container = ProviderContainer(
        overrides: [
          nsfwOnlineStoreProvider.overrideWithValue(
            NsfwOnlineLocalStore(overrideDir: tempDir),
          ),
          nsfwDownloadTransportProvider.overrideWithValue(({
            required Uri uri,
            required File partFile,
            required Map<String, String> headers,
            required bool allowLan,
            required NsfwDownloadCancelHandle cancelHandle,
            required void Function(int receivedBytes, int totalBytes) onProgress,
          }) async {
            partFile.writeAsBytesSync(List<int>.filled(256, 7));
            onProgress(256, 1024);
            cancelHandle.addListener(() {
              if (!gate.isCompleted) gate.complete();
            });
            await gate.future;
          }),
        ],
      );
      addTearDown(container.dispose);

      final mgr = container.read(nsfwDownloadManagerProvider.notifier);

      // SSRF blocked before touching filesystem
      await expectLater(
        () => mgr.enqueueDownload(
          summary: const NsfwVideoSummary(
            sourceId: 'iwara_demo',
            itemId: 'bad',
            title: 'Bad',
          ),
          stream: const NsfwStreamOption(
            label: 'Source',
            url: 'http://169.254.169.254/latest/meta-data/',
          ),
        ),
        throwsA(
          isA<NsfwSourceFailure>().having(
            (f) => f.code,
            'code',
            NsfwSourceFailureCode.ssrfBlocked,
          ),
        ),
      );

      final task = await mgr.enqueueDownload(
        summary: const NsfwVideoSummary(
          sourceId: 'iwara_demo',
          itemId: 'vid_cancel',
          title: 'Cancelable Video',
        ),
        stream: const NsfwStreamOption(
          label: '540p',
          url: 'https://cdn.example.invalid/v/540.mp4',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await mgr.cancelDownload(task.id);
      await mgr.waitForTask(task.id);

      final cancelled = container
          .read(nsfwDownloadManagerProvider)
          .firstWhere((t) => t.id == task.id);
      expect(cancelled.status, NsfwDownloadStatus.cancelled);
      expect(File(cancelled.partPath).existsSync(), isFalse);

      await mgr.deleteDownload(task.id);
      expect(container.read(nsfwDownloadManagerProvider), isEmpty);
    });
  });

  group('UI widget tests & screenshots (IwaraTool integration)', () {
    testWidgets('Discover with Iwara sort chips switches feeds & captures screenshot', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final recorded = <(String, Uri, Map<String, String>)>[];
      final container = ProviderContainer(
        overrides: [
          nsfwOnlineStoreProvider.overrideWithValue(
            const NsfwOnlineLocalStore(memoryOnly: true),
          ),
          nsfwHttpClientProvider.overrideWithValue(
            _buildMockIwaraClient(recordedRequests: recorded),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(nsfwOnlineSourcesProvider.notifier)
          .upsertSource(_sampleIwaraSource, secret: _sampleIwaraSecret);

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: SafeArea(
              child: Padding(
                padding: EdgeInsets.only(top: FiraSpacing.md),
                child: NsfwOnlinePanel(blurThumbnails: true, gutter: 24),
              ),
            ),
          ),
          container: container,
          boundaryKey: boundaryKey,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('nsfw_iwara_sort_bar')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_iwara_sort_date')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_iwara_sort_trending')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_iwara_sort_popularity')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_iwara_sort_views')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_iwara_sort_likes')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_iwara_sort_following')), findsOneWidget);

      // Tap Trending sort chip
      await tester.tap(find.byKey(const Key('nsfw_iwara_sort_trending')));
      await tester.pumpAndSettle();
      expect(find.textContaining('[TRENDING] Neon Cyber Dance'), findsWidgets);

      await _maybeSaveScreenshot(
        tester,
        boundaryKey,
        'iwara_discover_sort_chips.png',
      );
    });

    testWidgets('Creator Profile Page renders stats, toggles Follow, sorts videos & captures screenshot', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final container = ProviderContainer(
        overrides: [
          nsfwOnlineStoreProvider.overrideWithValue(
            const NsfwOnlineLocalStore(memoryOnly: true),
          ),
          nsfwHttpClientProvider.overrideWithValue(_buildMockIwaraClient()),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(nsfwOnlineSecretsProvider.notifier)
          .saveSecret(_sampleIwaraSecret);

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        _wrapApp(
          const NsfwCreatorProfilePage(
            source: _sampleIwaraSource,
            username: 'nova_mmd',
            initialBlurThumbnails: true,
          ),
          container: container,
          boundaryKey: boundaryKey,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('nsfw_creator_header_card')), findsOneWidget);
      expect(find.text('1240 Followers'), findsOneWidget);
      expect(find.text('38 Videos'), findsOneWidget);
      expect(find.byKey(const Key('nsfw_creator_video_cv1')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_creator_video_blur_cv1')), findsOneWidget);

      // Toggle Follow -> increments count & updates button label
      await tester.tap(find.byKey(const Key('nsfw_creator_follow_btn')));
      await tester.pumpAndSettle();
      expect(find.text('1241 Followers'), findsOneWidget);
      expect(find.text('Following'), findsOneWidget);

      await _maybeSaveScreenshot(
        tester,
        boundaryKey,
        'iwara_creator_profile.png',
      );
    });

    testWidgets('Detail Page supports multi-res streams, Download quality picker, Comments, Related & Creator tap', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('fira_iwara_ui_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final container = ProviderContainer(
        overrides: [
          nsfwOnlineStoreProvider.overrideWithValue(
            NsfwOnlineLocalStore(overrideDir: tempDir),
          ),
          nsfwHttpClientProvider.overrideWithValue(_buildMockIwaraClient()),
          nsfwDownloadTransportProvider.overrideWithValue(({
            required Uri uri,
            required File partFile,
            required Map<String, String> headers,
            required bool allowLan,
            required NsfwDownloadCancelHandle cancelHandle,
            required void Function(int receivedBytes, int totalBytes) onProgress,
          }) async {
            partFile.writeAsBytesSync(List<int>.filled(2048, 1));
            onProgress(2048, 2048);
          }),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(nsfwOnlineSecretsProvider.notifier)
          .saveSecret(_sampleIwaraSecret);

      const summary = NsfwVideoSummary(
        sourceId: 'iwara_demo',
        itemId: 'vid1',
        title: 'Neon Cyber Dance 60fps',
        creatorId: 'u_nova',
        creatorUsername: 'nova_mmd',
        creatorName: 'Nova Studio',
      );

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        _wrapApp(
          const NsfwOnlineDetailPage(
            source: _sampleIwaraSource,
            summary: summary,
            initialBlurThumbnails: true,
          ),
          container: container,
          boundaryKey: boundaryKey,
        ),
      );
      await tester.pumpAndSettle();

      // Streams Source / 540p / 360p visible
      expect(find.text('Source (MP4)'), findsOneWidget);
      expect(find.text('540p (MP4)'), findsOneWidget);
      expect(find.text('360p (MP4)'), findsOneWidget);
      expect(find.byKey(const Key('nsfw_detail_creator_chip')), findsOneWidget);
      expect(find.byKey(const Key('nsfw_detail_download_btn')), findsOneWidget);

      // Expand Comments section
      await tester.ensureVisible(
        find.byKey(const Key('nsfw_detail_comments_toggle')),
      );
      await tester.tap(find.byKey(const Key('nsfw_detail_comments_toggle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Incredible lighting'), findsOneWidget);

      // Related videos loaded
      expect(find.byKey(const Key('nsfw_related_card_rel1')), findsOneWidget);

      await _maybeSaveScreenshot(
        tester,
        boundaryKey,
        'iwara_detail_download_comments.png',
      );

      // Scroll back to top so hero actions are fully visible & hit-testable
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 600));
      await tester.pumpAndSettle();

      // Tap Download -> choose 540p -> enqueues in NsfwDownloadManager
      await tester.tap(find.byKey(const Key('nsfw_detail_download_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nsfw_dl_quality_opt_1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('nsfw_dl_quality_opt_1')));
      await tester.pumpAndSettle();

      final downloads = container.read(nsfwDownloadManagerProvider);
      expect(downloads, hasLength(1));
      expect(downloads.first.streamLabel, '540p');
      expect(downloads.first.status, NsfwDownloadStatus.completed);

      // Tap Creator chip -> pushes NsfwCreatorProfilePage
      await tester.tap(find.byKey(const Key('nsfw_detail_creator_chip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nsfw_creator_profile_page')), findsOneWidget);
    });

    testWidgets('Library Downloads sub-segment displays progress & 1-tap Offline Play', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1100, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tempDir = Directory.systemTemp.createTempSync('fira_iwara_lib_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final container = ProviderContainer(
        overrides: [
          nsfwOnlineStoreProvider.overrideWithValue(
            NsfwOnlineLocalStore(overrideDir: tempDir),
          ),
          nsfwDownloadTransportProvider.overrideWithValue(({
            required Uri uri,
            required File partFile,
            required Map<String, String> headers,
            required bool allowLan,
            required NsfwDownloadCancelHandle cancelHandle,
            required void Function(int receivedBytes, int totalBytes) onProgress,
          }) async {
            partFile.writeAsBytesSync(List<int>.filled(1024, 9));
            onProgress(1024, 1024);
          }),
        ],
      );
      addTearDown(container.dispose);

      final task = await container
          .read(nsfwDownloadManagerProvider.notifier)
          .enqueueDownload(
            summary: const NsfwVideoSummary(
              sourceId: 'iwara_demo',
              itemId: 'vid_offline',
              title: 'Offline Ready Showcase',
              creatorName: 'Nova Studio',
            ),
            stream: const NsfwStreamOption(
              label: 'Source',
              url: 'https://cdn.example.invalid/v/source.mp4',
            ),
          );
      await container
          .read(nsfwDownloadManagerProvider.notifier)
          .waitForTask(task.id);

      FiraPlaybackTarget? launchedTarget;
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: SafeArea(
              child: NsfwOnlineLibraryView(
                blurThumbnails: true,
                gutter: 24,
                bottomPadding: 24,
                onOpenDetail: (_) {},
                onSearchQuery: (_) {},
                onPlayOffline: (target) async {
                  launchedTarget = target;
                },
              ),
            ),
          ),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('nsfw_lib_seg_downloads')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('nsfw_online_downloads_list')), findsOneWidget);
      expect(find.text('Offline Ready Showcase'), findsOneWidget);

      await tester.tap(find.byKey(Key('nsfw_download_play_${task.id}')));
      await tester.pumpAndSettle();
      expect(launchedTarget, isNotNull);
      expect(launchedTarget!.uri, endsWith('.mp4'));
    });

    testWidgets('NsfwSourcesSheet supports 5th adapter Iwara-Compatible API + Account Sign-In', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final container = ProviderContainer(
        overrides: [
          nsfwOnlineStoreProvider.overrideWithValue(
            const NsfwOnlineLocalStore(memoryOnly: true),
          ),
          nsfwHttpClientProvider.overrideWithValue(_buildMockIwaraClient()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(body: Center(child: NsfwSourcesSheet())),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('nsfw_sources_add_btn')));
      await tester.pumpAndSettle();

      // Switch dropdown to 5th adapter: Iwara-Compatible API
      await tester.tap(find.byKey(const Key('nsfw_editor_adapter_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Iwara-Compatible API').last);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('nsfw_editor_name_input')),
        'My Iwara Hub',
      );
      await tester.enterText(
        find.byKey(const Key('nsfw_editor_url_input')),
        'https://api.example.invalid',
      );
      await tester.enterText(
        find.byKey(const Key('nsfw_editor_iwara_user_input')),
        'demo_user',
      );
      await tester.enterText(
        find.byKey(const Key('nsfw_editor_iwara_pass_input')),
        'demo_pass',
      );

      await tester.ensureVisible(
        find.byKey(const Key('nsfw_editor_iwara_signin_btn')),
      );
      await tester.tap(find.byKey(const Key('nsfw_editor_iwara_signin_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nsfw_editor_status_text')), findsOneWidget);

      await tester.tap(find.byKey(const Key('nsfw_editor_save_btn')));
      await tester.pumpAndSettle();

      final sources = container.read(nsfwOnlineSourcesProvider);
      expect(sources, hasLength(1));
      expect(sources.first.adapterType, NsfwSourceAdapterType.iwaraApi);
      final savedSecret = container.read(nsfwOnlineSecretsProvider)[sources.first.id];
      expect(savedSecret?.token, 'access-token-from-exchange');
      expect(savedSecret?.refreshToken, 'refresh-token-from-login');
    });

    test('4-locale NsfwL10n parity & static compliance guards on features/nsfw', () {
      for (final locale in const [
        Locale('en'),
        Locale('zh'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        Locale('ja'),
      ]) {
        final nl = NsfwL10n.fromLocale(locale);
        expect(nl.adapterLabel(NsfwSourceAdapterType.iwaraApi), isNotEmpty);
        for (final sort in NsfwIwaraSort.values) {
          expect(nl.iwaraSortLabel(sort), isNotEmpty);
        }
        expect(nl.segDownloads, isNotEmpty);
        expect(nl.creatorProfileTitle, isNotEmpty);
        expect(nl.commentsHeader, isNotEmpty);
        expect(nl.relatedVideosHeader, isNotEmpty);
        expect(nl.downloadAction, isNotEmpty);
      }

      // Guard: zero `zh ?` / `isZh ?` ternaries and zero raw `Color(0x...)`
      final nsfwDir = Directory('lib/src/features/nsfw');
      final ternaryRx = RegExp(r'\b(_?isZh|zh)\s*\?');
      final rawColorRx = RegExp(r'Color\s*\(\s*0x');
      for (final entity in nsfwDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final codeLines = entity
            .readAsLinesSync()
            .where((l) => !l.trimLeft().startsWith('//'))
            .join('\n');
        expect(
          ternaryRx.hasMatch(codeLines),
          isFalse,
          reason: '${entity.path} contains forbidden zh ? ternary',
        );
        expect(
          rawColorRx.hasMatch(codeLines),
          isFalse,
          reason: '${entity.path} contains forbidden raw Color(0x...)',
        );
      }
    });
  });
}
