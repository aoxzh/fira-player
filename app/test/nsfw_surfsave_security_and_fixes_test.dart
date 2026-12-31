import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_store.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_engine.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_store.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_tab.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubResponse {
  const _StubResponse({
    required this.statusCode,
    this.bodyBytes = const <int>[],
    this.headers = const <String, List<String>>{},
  });

  factory _StubResponse.text(
    String text, {
    int statusCode = 200,
    Map<String, List<String>> headers = const {},
  }) => _StubResponse(
    statusCode: statusCode,
    bodyBytes: utf8.encode(text),
    headers: {
      Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
      ...headers,
    },
  );

  factory _StubResponse.redirect(String location, {int statusCode = 302}) =>
      _StubResponse(
        statusCode: statusCode,
        headers: {
          HttpHeaders.locationHeader: [location],
        },
      );

  final int statusCode;
  final List<int> bodyBytes;
  final Map<String, List<String>> headers;
}

class _RecordedRequest {
  const _RecordedRequest({required this.uri, required this.headers});

  final Uri uri;
  final Map<String, String> headers;
}

class _MockDioAdapter implements HttpClientAdapter {
  _MockDioAdapter(this._handler);

  final _StubResponse Function(RequestOptions options) _handler;
  final List<_RecordedRequest> requests = [];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final flatHeaders = <String, String>{};
    options.headers.forEach((k, v) {
      if (v != null) flatHeaders[k.toString().toLowerCase()] = v.toString();
    });
    requests.add(_RecordedRequest(uri: options.uri, headers: flatHeaders));
    final stub = _handler(options);
    return ResponseBody.fromBytes(
      stub.bodyBytes,
      stub.statusCode,
      headers: {
        ...stub.headers,
        if (!stub.headers.containsKey(Headers.contentLengthHeader) &&
            stub.bodyBytes.isNotEmpty)
          Headers.contentLengthHeader: ['${stub.bodyBytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }
}

Dio _mockDio(_MockDioAdapter adapter) {
  final dio = Dio(
    BaseOptions(followRedirects: false, validateStatus: (_) => true),
  );
  dio.httpClientAdapter = adapter;
  return dio;
}

class _DelayedSurfSaveLocalStore extends NsfwOnlineLocalStore {
  const _DelayedSurfSaveLocalStore({
    required Directory super.overrideDir,
    required this.firstReadGate,
  });

  final Completer<void> firstReadGate;

  @override
  Future<File?> stateFile(String name) async {
    if (name == 'surfsave_state.json' && !firstReadGate.isCompleted) {
      await firstReadGate.future;
    }
    return super.stateFile(name);
  }
}

void main() {
  group('P1 #7: SSRF & cross-origin credential-leak redirect guards', () {
    test('SurfSaveMediaSniffer.sniffPage blocks 302 redirect to loopback/metadata', () async {
      for (final evilTarget in const [
        'http://127.0.0.1:8080/internal',
        'http://169.254.169.254/latest/meta-data/',
      ]) {
        final adapter = _MockDioAdapter((opts) {
          if (opts.uri.host == 'public.example.com') {
            return _StubResponse.redirect(evilTarget);
          }
          fail('Should never contact SSRF target: ${opts.uri}');
        });
        final dio = _mockDio(adapter);
        final res = await SurfSaveMediaSniffer.sniffPage(
          pageUrl: 'https://public.example.com/watch/1',
          cookie: 'session=secret',
          dio: dio,
        );
        expect(res.candidates, isEmpty);
        expect(res.error, contains('ssrfBlocked'));
        expect(adapter.requests.length, 1);
        expect(adapter.closed, isFalse);
      }
    });

    test('SurfSaveMediaSniffer.sniffPage strips Cookie on cross-origin redirect and iframe probe', () async {
      final adapter = _MockDioAdapter((opts) {
        final url = opts.uri.toString();
        if (url == 'https://site-a.example.com/start') {
          return _StubResponse.redirect('https://site-b.example.com/watch/1');
        }
        if (url == 'https://site-b.example.com/watch/1') {
          return _StubResponse.text(
            '<html><head><title>Page B</title></head>'
            '<body><iframe src="https://embed.example.net/player/7"></iframe></body></html>',
          );
        }
        if (url == 'https://embed.example.net/player/7') {
          return _StubResponse.text(
            '<video><source src="media/clip_1080p.mp4"></video>',
          );
        }
        return _StubResponse.text('not found', statusCode: 404);
      });
      final dio = _mockDio(adapter);

      final res = await SurfSaveMediaSniffer.sniffPage(
        pageUrl: 'https://site-a.example.com/start',
        cookie: 'session=secretA',
        dio: dio,
      );

      expect(res.error, isNull);
      expect(res.candidates.length, 1);
      expect(
        res.candidates.first.url,
        'https://embed.example.net/player/media/clip_1080p.mp4',
      );
      expect(res.candidates.first.cookie, isNull);

      expect(adapter.requests.length, 3);
      expect(adapter.requests[0].headers['cookie'], 'session=secretA');
      expect(adapter.requests[1].headers.containsKey('cookie'), isFalse);
      expect(adapter.requests[2].headers.containsKey('cookie'), isFalse);
    });

    test('defaultNsfwDownloadTransport blocks SSRF redirects, strips cross-origin credentials, and requires 200/206', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_ssrf_dl_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      // 1. Block 302 to 127.0.0.1
      final ssrfAdapter = _MockDioAdapter((opts) {
        if (opts.uri.host == 'cdn.example.com') {
          return _StubResponse.redirect('http://127.0.0.1:9000/secret.mp4');
        }
        fail('Should never request loopback target');
      });
      final ssrfPart = File('${tempDir.path}/ssrf.part');
      await expectLater(
        () => defaultNsfwDownloadTransport(
          uri: Uri.parse('https://cdn.example.com/video.mp4'),
          partFile: ssrfPart,
          headers: const {
            'Cookie': 'sid=topsecret',
            'Authorization': 'Bearer tok',
          },
          allowLan: false,
          cancelHandle: NsfwDownloadCancelHandle(),
          onProgress: (_, _) {},
          dio: _mockDio(ssrfAdapter),
        ),
        throwsA(
          isA<NsfwSourceFailure>().having(
            (e) => e.code,
            'code',
            NsfwSourceFailureCode.ssrfBlocked,
          ),
        ),
      );
      expect(ssrfPart.existsSync(), isFalse);

      // 2. Reject non-200/206 status (e.g. 304) without writing body to disk
      final status304Adapter = _MockDioAdapter(
        (_) => _StubResponse.text('<html>not modified</html>', statusCode: 304),
      );
      final badPart = File('${tempDir.path}/bad304.part');
      await expectLater(
        () => defaultNsfwDownloadTransport(
          uri: Uri.parse('https://cdn.example.com/video.mp4'),
          partFile: badPart,
          headers: const {},
          allowLan: false,
          cancelHandle: NsfwDownloadCancelHandle(),
          onProgress: (_, _) {},
          dio: _mockDio(status304Adapter),
        ),
        throwsA(isA<NsfwSourceFailure>()),
      );
      expect(badPart.existsSync(), isFalse);

      // 3. Cross-origin 302 strips Cookie/Authorization and streams 200 body
      final okAdapter = _MockDioAdapter((opts) {
        if (opts.uri.host == 'origin.example.com') {
          return _StubResponse.redirect('https://storage.othercdn.net/v.mp4');
        }
        return _StubResponse(
          statusCode: 200,
          bodyBytes: utf8.encode('MP4DATA'),
        );
      });
      final okPart = File('${tempDir.path}/ok.part');
      await defaultNsfwDownloadTransport(
        uri: Uri.parse('https://origin.example.com/v.mp4'),
        partFile: okPart,
        headers: const {
          'Cookie': 'sid=secret',
          'Authorization': 'Bearer secret',
          'Referer': 'https://origin.example.com/page',
        },
        allowLan: false,
        cancelHandle: NsfwDownloadCancelHandle(),
        onProgress: (_, _) {},
        dio: _mockDio(okAdapter),
      );
      expect(okPart.readAsStringSync(), 'MP4DATA');
      expect(okAdapter.requests.length, 2);
      expect(okAdapter.requests[0].headers['cookie'], 'sid=secret');
      expect(okAdapter.requests[0].headers['authorization'], 'Bearer secret');
      expect(okAdapter.requests[1].headers.containsKey('cookie'), isFalse);
      expect(
        okAdapter.requests[1].headers.containsKey('authorization'),
        isFalse,
      );
      expect(
        okAdapter.requests[1].headers['referer'],
        'https://origin.example.com/page',
      );
    });
  });

  group('P1 #9: SurfSave HLS AES-128 decryption, DRM rejection, #EXT-X-MAP, & post-redirect URI resolution', () {
    test('decrypts METHOD=AES-128 (NIST FIPS-197 + sequence IV) while still rejecting SAMPLE-AES / DRM', () async {
      // Standard HLS AES-128 with URI is now supported; DRM & missing URI remain rejected.
      expect(
        SurfSaveHlsDownloader.hasUnsupportedEncryption(
          '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\nseg0.ts',
        ),
        isFalse,
      );
      expect(
        SurfSaveHlsDownloader.hasUnsupportedEncryption(
          '#EXTM3U\n#EXT-X-KEY:URI="key.bin",METHOD=AES-128\nseg0.ts',
        ),
        isFalse,
      );
      expect(
        SurfSaveHlsDownloader.hasUnsupportedEncryption(
          '#EXTM3U\n#EXT-X-KEY:METHOD=NONE\nseg0.ts',
        ),
        isFalse,
      );
      expect(
        SurfSaveHlsDownloader.hasUnsupportedEncryption(
          '#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI="key.bin"\nseg0.ts',
        ),
        isTrue,
      );
      expect(
        SurfSaveHlsDownloader.hasUnsupportedEncryption(
          '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128\nseg0.ts',
        ),
        isTrue,
      );

      // Verify FIPS-197 / RFC 3602 AES-128-CBC exact test vector (Case #1).
      Uint8List hexBytes(String hex) => Uint8List.fromList([
        for (var i = 0; i < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ]);
      final rfcKey = hexBytes('06a9214036b8a15b512e03d534120006');
      final rfcIv = hexBytes('3dafba429d9eb430b422da802c9fac41');
      final rfcPlain = Uint8List.fromList(utf8.encode('Single block msg'));
      final rfcCipherBlock = hexBytes('e353779c1079aeb82708942dbe77181a');
      expect(
        decryptAes128Cbc(rfcCipherBlock, rfcKey, rfcIv),
        equals(rfcPlain),
      );

      final tempDir = Directory.systemTemp.createTempSync('fira_hls_aes_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      // 1. SAMPLE-AES DRM still throws UnsupportedError without creating part file.
      final drmAdapter = _MockDioAdapter(
        (_) => _StubResponse.text(
          '#EXTM3U\n'
          '#EXT-X-VERSION:3\n'
          '#EXT-X-KEY:METHOD=SAMPLE-AES,URI="https://cdn.example.com/drm.key"\n'
          '#EXTINF:4.0,\n'
          'seg0.ts\n',
        ),
      );
      final drmPart = File('${tempDir.path}/drm.part');
      await expectLater(
        () => SurfSaveHlsDownloader.downloadHlsToPartFile(
          playlistUrl: 'https://cdn.example.com/drm.m3u8',
          partFile: drmPart,
          headers: const {},
          dio: _mockDio(drmAdapter),
        ),
        throwsA(isA<UnsupportedError>()),
      );
      expect(drmPart.existsSync(), isFalse);
      expect(drmAdapter.closed, isFalse);

      // 2. AES-128 encrypted segments + disguised PNG header + 403 Origin fallback succeed cleanly.
      final tsSeg0 = Uint8List(188 * 3);
      tsSeg0[0] = 0x47;
      tsSeg0[188] = 0x47;
      tsSeg0[376] = 0x47;
      tsSeg0[1] = 0x11;
      // Prepend a fake PNG header before valid MPEG-TS packets on seg1.
      final pngPrefix = <int>[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00];
      final tsSeg1Plain = Uint8List(188 * 3);
      tsSeg1Plain[0] = 0x47;
      tsSeg1Plain[188] = 0x47;
      tsSeg1Plain[376] = 0x47;
      tsSeg1Plain[1] = 0x22;
      final tsSeg1Disguised = Uint8List.fromList([...pngPrefix, ...tsSeg1Plain]);

      final encSeg0 = encryptAes128Cbc(tsSeg0, rfcKey, buildHlsAes128Iv(null, 10));
      final encSeg1 = encryptAes128Cbc(tsSeg1Disguised, rfcKey, buildHlsAes128Iv(null, 11));

      final aesAdapter = _MockDioAdapter((opts) {
        final url = opts.uri.toString();
        // Simulate strict-origin CDN requiring origin-slash Referer `https://site.example/`
        // and rejecting full path Referer `https://site.example/watch/1` with 403.
        if (opts.headers['referer'] == 'https://site.example/watch/1') {
          return _StubResponse.text('Forbidden', statusCode: 403);
        }
        if (url == 'https://cdn.example.com/index.m3u8') {
          return _StubResponse.text(
            '#EXTM3U\n'
            '#EXT-X-VERSION:3\n'
            '#EXT-X-MEDIA-SEQUENCE:10\n'
            '#EXT-X-KEY:METHOD=AES-128,URI="enc.key"\n'
            '#EXTINF:4.0,\n'
            'seg0.jpeg\n'
            '#EXTINF:4.0,\n'
            'seg1.png\n'
            '#EXT-X-ENDLIST\n',
          );
        }
        if (url == 'https://cdn.example.com/enc.key') {
          return _StubResponse(statusCode: 200, bodyBytes: rfcKey);
        }
        if (url == 'https://cdn.example.com/seg0.jpeg') {
          return _StubResponse(statusCode: 200, bodyBytes: encSeg0);
        }
        if (url == 'https://cdn.example.com/seg1.png') {
          return _StubResponse(statusCode: 200, bodyBytes: encSeg1);
        }
        return _StubResponse.text('missing', statusCode: 404);
      });

      final aesPart = File('${tempDir.path}/aes_ok.part');
      final total = await SurfSaveHlsDownloader.downloadHlsToPartFile(
        playlistUrl: 'https://cdn.example.com/index.m3u8',
        partFile: aesPart,
        headers: const {
          'Referer': 'https://site.example/watch/1',
          'Origin': 'https://site.example',
        },
        dio: _mockDio(aesAdapter),
      );
      final outBytes = aesPart.readAsBytesSync();
      expect(total, tsSeg0.length + tsSeg1Plain.length);
      expect(outBytes, equals([...tsSeg0, ...tsSeg1Plain]));
    });

    test('prepends #EXT-X-MAP init segment and resolves relative URIs against post-redirect finalUri', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_hls_fmp4_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final adapter = _MockDioAdapter((opts) {
        final url = opts.uri.toString();
        if (url == 'https://entry.example.com/go/master.m3u8') {
          return _StubResponse.redirect('https://cdn1.example.net/v2/master.m3u8');
        }
        if (url == 'https://cdn1.example.net/v2/master.m3u8') {
          return _StubResponse.text(
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080\n'
            'hd/playlist.m3u8\n',
          );
        }
        if (url == 'https://cdn1.example.net/v2/hd/playlist.m3u8') {
          return _StubResponse.redirect('https://cdn2.example.org/streams/1080/index.m3u8');
        }
        if (url == 'https://cdn2.example.org/streams/1080/index.m3u8') {
          return _StubResponse.text(
            '#EXTM3U\n'
            '#EXT-X-VERSION:7\n'
            '#EXT-X-MAP:URI="init.mp4"\n'
            '#EXTINF:4.0,\n'
            'seg_000.m4s\n'
            '#EXTINF:4.0,\n'
            'seg_001.m4s\n'
            '#EXT-X-ENDLIST\n',
          );
        }
        if (url == 'https://cdn2.example.org/streams/1080/init.mp4') {
          return _StubResponse(statusCode: 200, bodyBytes: utf8.encode('MOOV_'));
        }
        if (url == 'https://cdn2.example.org/streams/1080/seg_000.m4s') {
          return _StubResponse(statusCode: 200, bodyBytes: utf8.encode('SEG0_'));
        }
        if (url == 'https://cdn2.example.org/streams/1080/seg_001.m4s') {
          return _StubResponse(statusCode: 200, bodyBytes: utf8.encode('SEG1'));
        }
        return _StubResponse.text('not found: $url', statusCode: 404);
      });

      final partFile = File('${tempDir.path}/fmp4.part');
      final bytes = await SurfSaveHlsDownloader.downloadHlsToPartFile(
        playlistUrl: 'https://entry.example.com/go/master.m3u8',
        partFile: partFile,
        headers: const {'Cookie': 'entry_sid=secret'},
        dio: _mockDio(adapter),
      );

      expect(bytes, 'MOOV_SEG0_SEG1'.length);
      expect(partFile.readAsStringSync(), 'MOOV_SEG0_SEG1');
      // Entry cookie sent only to entry.example.com, stripped on redirect to cdn1 & cdn2.
      expect(adapter.requests.first.headers['cookie'], 'entry_sid=secret');
      for (final req in adapter.requests.skip(1)) {
        expect(req.headers.containsKey('cookie'), isFalse);
      }
    });

    test('blocks SSRF redirect on HLS segment hop', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_hls_ssrf_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final adapter = _MockDioAdapter((opts) {
        final url = opts.uri.toString();
        if (url == 'https://cdn.example.com/index.m3u8') {
          return _StubResponse.text('#EXTM3U\n#EXTINF:4.0,\nseg0.ts\n');
        }
        if (url == 'https://cdn.example.com/seg0.ts') {
          return _StubResponse.redirect('http://127.0.0.1:8080/private.ts');
        }
        fail('Should never contact loopback segment target');
      });

      final partFile = File('${tempDir.path}/ssrf_hls.part');
      await expectLater(
        () => SurfSaveHlsDownloader.downloadHlsToPartFile(
          playlistUrl: 'https://cdn.example.com/index.m3u8',
          partFile: partFile,
          headers: const {},
          dio: _mockDio(adapter),
        ),
        throwsA(
          isA<NsfwSourceFailure>().having(
            (e) => e.code,
            'code',
            NsfwSourceFailureCode.ssrfBlocked,
          ),
        ),
      );
    });
  });

  group('P1 #8(b,c) & P2 #14: Vault Clear, origin cookie isolation, UA toggle & hydration race', () {
    test('SurfSaveOriginCookieJar isolates cookies strictly by origin', () {
      final jar = SurfSaveOriginCookieJar();
      jar.setCookieForUrl('https://site-a.example/watch/1', 'sid=alpha');
      expect(jar.cookieForUrl('https://site-a.example/video/2'), 'sid=alpha');
      expect(jar.cookieForUrl('https://site-b.example/watch/1'), isNull);
      expect(jar.cookieForUrl('http://site-a.example/watch/1'), isNull);
      expect(jar.cookieForUrl('https://site-a.example:8443/watch/1'), isNull);

      jar.setCookieForUrl('https://site-a.example/watch/1', '   ');
      expect(jar.cookieForUrl('https://site-a.example/watch/1'), isNull);
    });

    test('Vault Clear (clearHistory includeFavorites:true) clears SurfSave bookmarks/history & deletes surfsave_state.json', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_vault_clear_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final store = NsfwOnlineLocalStore(overrideDir: tempDir);
      final container = ProviderContainer(
        overrides: [nsfwOnlineStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      await container
          .read(surfSaveStoreProvider.notifier)
          .toggleBookmark(url: 'https://site-a.example/v/1', title: 'Clip A');
      await container
          .read(surfSaveStoreProvider.notifier)
          .recordVisit(url: 'https://site-a.example/v/1', title: 'Clip A');
      await container
          .read(nsfwOnlineSearchHistoryProvider.notifier)
          .recordQuery('secret-tag');

      final ssFile = await store.stateFile('surfsave_state.json');
      expect(ssFile!.existsSync(), isTrue);
      expect(container.read(surfSaveStoreProvider).bookmarks, hasLength(1));

      await container
          .read(nsfwOnlineLibraryProvider.notifier)
          .clearHistory(includeFavorites: true);

      expect(container.read(surfSaveStoreProvider).bookmarks, isEmpty);
      expect(container.read(surfSaveStoreProvider).history, isEmpty);
      expect(container.read(nsfwOnlineSearchHistoryProvider), isEmpty);
      expect(ssFile.existsSync(), isFalse);
    });

    test('SurfSaveStoreNotifier hydration does not clobber mutations made before disk load finishes', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_ss_race_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final nsfwDir = Directory('${tempDir.path}/fira_nsfw_online')
        ..createSync(recursive: true);
      File('${nsfwDir.path}/surfsave_state.json').writeAsStringSync(
        jsonEncode({
          'bookmarks': [
            {
              'id': 'bm_old',
              'title': 'Stale Disk Bookmark',
              'url': 'https://old.example/1',
              'createdAtMs': 1,
            },
          ],
          'history': const [],
          'adBlockEnabled': true,
          'desktopUserAgent': true,
        }),
      );

      final gate = Completer<void>();
      final container = ProviderContainer(
        overrides: [
          nsfwOnlineStoreProvider.overrideWithValue(
            _DelayedSurfSaveLocalStore(
              overrideDir: tempDir,
              firstReadGate: gate,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Kick off build() + async _hydrate(), which blocks on `gate`.
      expect(container.read(surfSaveStoreProvider).bookmarks, isEmpty);

      // User mutates state BEFORE disk hydration finishes.
      final mut1 = container
          .read(surfSaveStoreProvider.notifier)
          .toggleBookmark(url: 'https://new.example/2', title: 'Fresh');
      final mut2 = container
          .read(surfSaveStoreProvider.notifier)
          .setDesktopUserAgent(false);

      // Release delayed disk hydration and wait for all futures.
      gate.complete();
      await Future.wait([mut1, mut2]);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final state = container.read(surfSaveStoreProvider);
      expect(state.desktopUserAgent, isFalse);
      expect(state.bookmarks.map((b) => b.url), ['https://new.example/2']);
    });

    test('NsfwSurfSaveTab delegates to WebSnifferWorkspace which applies setUserAgent on active WebView2 when toggling UA', () {
      final tabSrc = File(
        'lib/src/features/nsfw/nsfw_surfsave_tab.dart',
      ).readAsStringSync();
      expect(tabSrc, contains('WebSnifferWorkspace'));
      final src = File(
        'lib/src/features/downloads/web_sniffer_workspace.dart',
      ).readAsStringSync();
      expect(src, contains('_toggleUserAgent'));
      expect(src, contains('await wv.setUserAgent('));
    });
  });

  group('P2 #17: NsfwDownloadManager.clearAllDownloads() awaits active tasks before wiping', () {
    test('waits for open IOSink to close so directory & downloads_state.json are cleanly removed', () async {
      final tempDir = Directory.systemTemp.createTempSync('fira_dl_clear_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final started = Completer<void>();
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
            final sink = partFile.openWrite(mode: FileMode.write);
            final stopGate = Completer<void>();
            cancelHandle.addListener(() {
              if (!stopGate.isCompleted) stopGate.complete();
            });
            try {
              sink.add(List<int>.filled(128, 42));
              await sink.flush();
              onProgress(128, 1024);
              if (!started.isCompleted) started.complete();
              await stopGate.future;
              // Simulate async teardown delay while file handle is still open.
              await Future<void>.delayed(const Duration(milliseconds: 40));
            } finally {
              await sink.close();
            }
          }),
        ],
      );
      addTearDown(container.dispose);

      final mgr = container.read(nsfwDownloadManagerProvider.notifier);
      await mgr.enqueueDownload(
        summary: const NsfwVideoSummary(
          sourceId: 'surfsave',
          itemId: 'active_1',
          title: 'Active Download',
        ),
        stream: const NsfwStreamOption(
          label: '1080p',
          url: 'https://cdn.example.com/active.mp4',
        ),
      );
      await started.future;

      await mgr.clearAllDownloads();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(container.read(nsfwDownloadManagerProvider), isEmpty);
      final dlDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}downloads',
      );
      final stateFile = File(
        '${tempDir.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}downloads_state.json',
      );
      expect(dlDir.existsSync(), isFalse);
      expect(stateFile.existsSync(), isFalse);
    });
  });
}
