import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_engine.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_tab.dart';
import 'package:fira_player/src/features/nsfw/nsfw_vault_widgets.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StubResp {
  const _StubResp({
    required this.statusCode,
    this.bodyBytes = const <int>[],
    this.headers = const <String, List<String>>{},
  });

  factory _StubResp.text(
    String text, {
    int statusCode = 200,
    Map<String, List<String>> headers = const {},
  }) => _StubResp(
    statusCode: statusCode,
    bodyBytes: utf8.encode(text),
    headers: {
      Headers.contentTypeHeader: ['text/plain; charset=utf-8'],
      ...headers,
    },
  );

  factory _StubResp.redirect(String location, {int statusCode = 302}) =>
      _StubResp(
        statusCode: statusCode,
        headers: {
          HttpHeaders.locationHeader: [location],
        },
      );

  final int statusCode;
  final List<int> bodyBytes;
  final Map<String, List<String>> headers;
}

class _ReqLog {
  const _ReqLog({
    required this.method,
    required this.uri,
    required this.headers,
  });
  final String method;
  final Uri uri;
  final Map<String, String> headers;
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this._handler);

  final FutureOr<_StubResp> Function(RequestOptions options) _handler;
  final List<_ReqLog> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final flat = <String, String>{};
    options.headers.forEach((k, v) {
      if (v != null) flat[k.toString().toLowerCase()] = v.toString();
    });
    requests.add(_ReqLog(method: options.method, uri: options.uri, headers: flat));
    final stub = await _handler(options);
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
  void close({bool force = false}) {}
}

Dio _mockDio(_MockAdapter adapter) {
  final dio = Dio(
    BaseOptions(followRedirects: false, validateStatus: (_) => true),
  );
  dio.httpClientAdapter = adapter;
  return dio;
}

/// Builds a valid ISO-BMFF box (`size` + 4-char `type` + `payload`).
Uint8List _box(String type, List<int> payload) {
  final total = 8 + payload.length;
  final out = Uint8List(total);
  final bd = ByteData.sublistView(out);
  bd.setUint32(0, total, Endian.big);
  out.setRange(4, 8, type.codeUnits);
  out.setRange(8, total, payload);
  return out;
}

/// Builds a valid `mvhd` box (version 0 or 1) with exact [timescale] & [duration].
Uint8List _buildMvhdBox({
  required int timescale,
  required int duration,
  int version = 0,
}) {
  if (version == 0) {
    final payload = Uint8List(24);
    final bd = ByteData.sublistView(payload);
    payload[0] = 0; // version 0
    bd.setUint32(12, timescale, Endian.big);
    bd.setUint32(16, duration, Endian.big);
    return _box('mvhd', payload);
  }
  final payload = Uint8List(36);
  final bd = ByteData.sublistView(payload);
  payload[0] = 1; // version 1
  bd.setUint32(20, timescale, Endian.big);
  bd.setUint32(24, (duration >> 32) & 0xFFFFFFFF, Endian.big);
  bd.setUint32(28, duration & 0xFFFFFFFF, Endian.big);
  return _box('mvhd', payload);
}

/// Builds a synthetic MP4 byte buffer (`moov` either at head or at tail after `mdat`).
Uint8List _buildSyntheticMp4({
  required int timescale,
  required int duration,
  int version = 0,
  bool moovAtTail = false,
  int mdatSize = 64,
}) {
  final ftyp = _box('ftyp', utf8.encode('isom\x00\x00\x02\x00isom'));
  final moov = _box('moov', _buildMvhdBox(timescale: timescale, duration: duration, version: version));
  final mdat = _box('mdat', List<int>.filled(mdatSize, 0xAA));
  final builder = BytesBuilder(copy: false);
  builder.add(ftyp);
  if (moovAtTail) {
    builder.add(mdat);
    builder.add(moov);
  } else {
    builder.add(moov);
    builder.add(mdat);
  }
  return builder.takeBytes();
}

/// Serves a byte range slice from [fileBytes] like a standard HTTP range server.
_StubResp _serveRange(Uint8List fileBytes, RequestOptions opts) {
  final rangeHeader = opts.headers['Range']?.toString() ??
      opts.headers['range']?.toString();
  if (opts.method == 'HEAD') {
    return _StubResp(
      statusCode: 200,
      headers: {
        Headers.contentTypeHeader: ['video/mp4'],
        Headers.contentLengthHeader: ['${fileBytes.length}'],
      },
    );
  }
  if (rangeHeader != null) {
    final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(rangeHeader);
    if (m != null) {
      final start = int.parse(m.group(1)!);
      final end = int.parse(m.group(2)!).clamp(start, fileBytes.length - 1);
      final slice = fileBytes.sublist(start, end + 1);
      return _StubResp(
        statusCode: 206,
        bodyBytes: slice,
        headers: {
          Headers.contentTypeHeader: ['video/mp4'],
          Headers.contentLengthHeader: ['${slice.length}'],
          'content-range': ['bytes $start-$end/${fileBytes.length}'],
        },
      );
    }
  }
  return _StubResp(
    statusCode: 200,
    bodyBytes: fileBytes,
    headers: {Headers.contentTypeHeader: ['video/mp4']},
  );
}

SurfSaveDetectedMedia _media(
  String url, {
  String title = 'Clip',
  SurfSaveMediaKind kind = SurfSaveMediaKind.mp4,
  String pageUrl = 'https://site.example/watch/1',
  String qualityLabel = 'Auto',
  int? width,
  int? height,
  int? bandwidthBps,
  int? contentLengthBytes,
  int? estimatedSizeBytes,
  double? durationSeconds,
  String? cookie,
  int detectedAtMs = 1000,
}) => SurfSaveDetectedMedia(
  url: url,
  title: title,
  kind: kind,
  pageUrl: pageUrl,
  qualityLabel: qualityLabel,
  width: width,
  height: height,
  bandwidthBps: bandwidthBps,
  contentLengthBytes: contentLengthBytes,
  estimatedSizeBytes: estimatedSizeBytes,
  durationSeconds: durationSeconds,
  cookie: cookie,
  detectedAtMs: detectedAtMs,
);

Widget _wrapTestApp(Widget child) => ProviderScope(
  child: MaterialApp(
    locale: const Locale('zh'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: Scaffold(body: child),
  ),
);

void main() {
  group('Requirement #1: Default current-page-only scoping & stale-page filtering', () {
    test('defaults strictly to currentPageOnly and scopes out previous-page videos on navigation', () {
      final session = SurfSaveCandidateSession();
      expect(session.currentPageOnly, isTrue);

      final genA = session.beginNavigation('https://site.example/watch/1');
      final cancelA = session.probeCancelToken;
      session.upsertCandidate(
        _media(
          'https://cdn.example/a.mp4',
          pageUrl: 'https://site.example/watch/1',
          contentLengthBytes: 50 * 1024 * 1024,
          durationSeconds: 120,
        ),
        generation: genA,
        reportedPageUrl: 'https://site.example/watch/1',
      );
      expect(session.visibleCandidates.map((e) => e.url), [
        'https://cdn.example/a.mp4',
      ]);

      // Hash-only change on the same page keeps current-page candidates intact.
      final sameGen = session.beginNavigation('https://site.example/watch/1#comments');
      expect(sameGen, genA);
      expect(cancelA.isCancelled, isFalse);
      expect(session.visibleCandidates.map((e) => e.url), [
        'https://cdn.example/a.mp4',
      ]);

      // Navigating to Page B advances generation, cancels Page A probes, and hides Page A media.
      final genB = session.beginNavigation('https://site.example/watch/2');
      expect(genB, greaterThan(genA));
      expect(cancelA.isCancelled, isTrue);
      expect(session.visibleCandidates, isEmpty);

      // Late async candidate & probe from Page A are strictly ignored.
      final rejectedStaleGen = session.upsertCandidate(
        _media('https://cdn.example/late_a.mp4', pageUrl: 'https://site.example/watch/1'),
        generation: genA,
        reportedPageUrl: 'https://site.example/watch/1',
      );
      expect(rejectedStaleGen, isNull);
      expect(
        session.applyProbeResult(
          generation: genA,
          mediaUrl: 'https://cdn.example/a.mp4',
          probe: const SurfSaveProbeResult(contentLengthBytes: 999999),
        ),
        isFalse,
      );

      // Message reporting a non-active/background pageUrl is also rejected.
      final rejectedWrongPage = session.upsertCandidate(
        _media('https://cdn.example/bg.mp4', pageUrl: 'https://other.example/tab'),
        generation: genB,
        reportedPageUrl: 'https://other.example/tab',
      );
      expect(rejectedWrongPage, isNull);

      // Page B candidate is accepted and shown exclusively by default.
      session.upsertCandidate(
        _media(
          'https://cdn.example/b.mp4',
          pageUrl: 'https://site.example/watch/2',
          contentLengthBytes: 20 * 1024 * 1024,
          durationSeconds: 60,
        ),
        generation: genB,
        reportedPageUrl: 'https://site.example/watch/2',
      );
      expect(session.visibleCandidates.map((e) => e.url), [
        'https://cdn.example/b.mp4',
      ]);

      // Optional toggle can show all captured session videos (sorted by size desc).
      expect(session.hasOtherPageCandidates, isTrue);
      session.setCurrentPageOnly(false);
      expect(session.visibleCandidates.map((e) => e.url), [
        'https://cdn.example/a.mp4', // 50 MB > 20 MB
        'https://cdn.example/b.mp4',
      ]);

      session.setCurrentPageOnly(true);
      expect(session.visibleCandidates.map((e) => e.url), [
        'https://cdn.example/b.mp4',
      ]);
      session.dispose();
    });

    test('WebView JS sniffer resets SPA resource window and reports DOM duration/dimensions', () {
      final js = SurfSaveMediaSniffer.buildWebViewSnifferJs();
      expect(js, contains('resetIfPageChanged'));
      expect(js, contains('perfStartIndex'));
      expect(js, contains('loadedmetadata'));
      expect(js, contains('durationchange'));
      expect(js, contains('duration: dur'));
      expect(js, contains('pageUrl: location.href'));
    });

    test('NsfwSurfSaveTab delegates to WebSnifferWorkspace which lazily initializes WebView only on explicit navigation, guards concurrent init, and safely releases without setState on dispose', () {
      final tabSrc = File('lib/src/features/nsfw/nsfw_surfsave_tab.dart').readAsStringSync();
      expect(tabSrc, contains('WebSnifferWorkspace'));
      final src = File('lib/src/features/downloads/web_sniffer_workspace.dart').readAsStringSync();
      expect(src, isNot(contains('void initState')));
      expect(src, contains('await _ensureWindowsWebView(prefs);'));
      expect(src, contains('_winWebViewInitFuture ??='));
      expect(src, contains('WebviewController.initializeEnvironment'));
      expect(src, contains('--js-flags=--max-old-space-size=256'));
      expect(src, contains('!TickerMode.valuesOf(context).enabled'));
      expect(src, contains('_releaseWindowsWebView(notify: false)'));
    });

    test('SurfSaveCandidateSession._mergeMedia enriches candidate cookie when later webMessage supplies same-origin cookie', () {
      final session = SurfSaveCandidateSession();
      final gen = session.beginNavigation('https://site.example/watch/1');
      session.upsertCandidate(
        _media(
          'https://site.example/hls/index.m3u8',
          kind: SurfSaveMediaKind.hls,
          cookie: null,
        ),
        generation: gen,
        reportedPageUrl: 'https://site.example/watch/1',
      );
      final merged = session.upsertCandidate(
        _media(
          'https://site.example/hls/index.m3u8',
          kind: SurfSaveMediaKind.hls,
          cookie: 'sid=fresh',
        ),
        generation: gen,
        reportedPageUrl: 'https://site.example/watch/1',
      );
      expect(merged?.cookie, 'sid=fresh');
      session.dispose();
    });

    test('SurfSaveCandidateSession caps candidates per navigation to 100 keeping largest non-ads', () {
      final session = SurfSaveCandidateSession();
      final gen = session.beginNavigation('https://site.example/many');
      for (var i = 0; i < 130; i++) {
        session.upsertCandidate(
          _media(
            'https://cdn.example/v_$i.mp4',
            pageUrl: 'https://site.example/many',
            contentLengthBytes: (i + 1) * 1024 * 1024,
            durationSeconds: i < 10 ? 5.0 : 60.0,
          ),
          generation: gen,
          reportedPageUrl: 'https://site.example/many',
        );
      }
      final visible = session.visibleCandidates;
      expect(visible.length, lessThanOrEqualTo(kSurfSaveMaxCandidatesPerPage));
      // Largest candidate (v_129, 130 MB) must be retained at index 0.
      expect(visible.first.url, 'https://cdn.example/v_129.mp4');
      expect(visible.first.contentLengthBytes, 130 * 1024 * 1024);
      session.dispose();
    });

    test('NsfwVaultWidgets downscales blurred thumbnails (<=96px) with reduced sigma (<=8)', () {
      expect(kNsfwBlurSigma, inInclusiveRange(6.0, 8.0));
      expect(kNsfwBlurredCacheWidth, inInclusiveRange(64, 96));
    });
  });

  group('Requirement #2: Video size probing, descending sort & SSRF/cookie isolation', () {
    test('sorts strictly by detected size desc (known > unknown) with resolution/duration/recency tie-breaks', () {
      final items = [
        _media('https://cdn.example/unknown_720.mp4', qualityLabel: '720p', detectedAtMs: 200),
        _media('https://cdn.example/small.mp4', contentLengthBytes: 15 * 1024 * 1024, detectedAtMs: 100),
        _media('https://cdn.example/hls_est.m3u8', kind: SurfSaveMediaKind.hls, estimatedSizeBytes: 85 * 1024 * 1024, detectedAtMs: 100),
        _media('https://cdn.example/large.mp4', contentLengthBytes: 240 * 1024 * 1024, detectedAtMs: 50),
        _media('https://cdn.example/unknown_1080.mp4', qualityLabel: '1080p', detectedAtMs: 100),
        _media('https://cdn.example/unknown_720_newer.mp4', qualityLabel: '720p', detectedAtMs: 500),
      ];
      items.sort(compareSurfSaveCandidatesBySizeDesc);
      expect(items.map((e) => e.url).toList(), [
        'https://cdn.example/large.mp4', // 240 MB
        'https://cdn.example/hls_est.m3u8', // ~85 MB
        'https://cdn.example/small.mp4', // 15 MB
        'https://cdn.example/unknown_1080.mp4', // unknown, 1080p
        'https://cdn.example/unknown_720_newer.mp4', // unknown, 720p, newer
        'https://cdn.example/unknown_720.mp4', // unknown, 720p, older
      ]);
    });

    test('direct video probe uses HEAD Content-Length and falls back to Range bytes=0-0 when HEAD fails', () async {
      // 1. HEAD succeeds
      final headAdapter = _MockAdapter((opts) {
        if (opts.method == 'HEAD') {
          return const _StubResp(
            statusCode: 200,
            headers: {
              Headers.contentTypeHeader: ['video/webm'],
              Headers.contentLengthHeader: ['42000000'],
            },
          );
        }
        fail('Unexpected ${opts.method}');
      });
      final res1 = await SurfSaveMediaProber.probeCandidate(
        candidate: _media('https://cdn.example/clip.webm', kind: SurfSaveMediaKind.webm),
        dio: _mockDio(headAdapter),
      );
      expect(res1.contentLengthBytes, 42000000);
      expect(headAdapter.requests.single.method, 'HEAD');

      // 2. HEAD returns 405 -> falls back to Range: bytes=0-0 Content-Range total
      final rangeAdapter = _MockAdapter((opts) {
        if (opts.method == 'HEAD') {
          return const _StubResp(statusCode: 405);
        }
        expect(opts.headers['Range'], 'bytes=0-0');
        return const _StubResp(
          statusCode: 206,
          bodyBytes: [0],
          headers: {
            Headers.contentTypeHeader: ['video/x-matroska'],
            'content-range': ['bytes 0-0/98765432'],
          },
        );
      });
      final res2 = await SurfSaveMediaProber.probeCandidate(
        candidate: _media('https://cdn.example/movie.mkv', kind: SurfSaveMediaKind.other),
        dio: _mockDio(rangeAdapter),
      );
      expect(res2.contentLengthBytes, 98765432);
    });

    test('HLS probe estimates size from BANDWIDTH * sum(#EXTINF) / 8 and falls back to segment sampling', () async {
      // 1. Master playlist with BANDWIDTH -> media playlist with 30s total #EXTINF
      final bwAdapter = _MockAdapter((opts) {
        final url = opts.uri.toString();
        if (url == 'https://cdn.example/hls/master.m3u8') {
          return _StubResp.text(
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080\n'
            '1080p.m3u8\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=854x480\n'
            '480p.m3u8\n',
          );
        }
        if (url == 'https://cdn.example/hls/1080p.m3u8') {
          return _StubResp.text(
            '#EXTM3U\n'
            '#EXTINF:10.0,\nseg0.ts\n'
            '#EXTINF:10.0,\nseg1.ts\n'
            '#EXTINF:10.0,\nseg2.ts\n'
            '#EXT-X-ENDLIST\n',
          );
        }
        return _StubResp.text('404', statusCode: 404);
      });
      final bwProbe = await SurfSaveMediaProber.probeCandidate(
        candidate: _media('https://cdn.example/hls/master.m3u8', kind: SurfSaveMediaKind.hls),
        dio: _mockDio(bwAdapter),
      );
      expect(bwProbe.durationSeconds, closeTo(30.0, 0.01));
      // 4_000_000 bps * 30s / 8 = 15_000_000 bytes
      expect(bwProbe.estimatedSizeBytes, 15000000);

      // 2. Standalone media playlist without BANDWIDTH -> samples segments + #EXT-X-MAP
      final segAdapter = _MockAdapter((opts) {
        final url = opts.uri.toString();
        if (url == 'https://cdn.example/hls/media.m3u8') {
          return _StubResp.text(
            '#EXTM3U\n'
            '#EXT-X-MAP:URI="init.mp4"\n'
            '#EXTINF:6.0,\nseg0.m4s\n'
            '#EXTINF:6.0,\nseg1.m4s\n'
            '#EXTINF:6.0,\nseg2.m4s\n'
            '#EXTINF:6.0,\nseg3.m4s\n'
            '#EXT-X-ENDLIST\n',
          );
        }
        if (opts.method == 'HEAD' && url.endsWith('init.mp4')) {
          return const _StubResp(
            statusCode: 200,
            headers: {Headers.contentLengthHeader: ['1024']},
          );
        }
        if (opts.method == 'HEAD' && url.endsWith('.m4s')) {
          return const _StubResp(
            statusCode: 200,
            headers: {Headers.contentLengthHeader: ['1000000']},
          );
        }
        return _StubResp.text('404', statusCode: 404);
      });
      final segProbe = await SurfSaveMediaProber.probeCandidate(
        candidate: _media('https://cdn.example/hls/media.m3u8', kind: SurfSaveMediaKind.hls),
        dio: _mockDio(segAdapter),
      );
      expect(segProbe.durationSeconds, closeTo(24.0, 0.01));
      // 4 segments * 1_000_000 + 1024 init = 4_001_024
      expect(segProbe.estimatedSizeBytes, 4001024);
    });

    test('prober enforces SSRF redirect guard and strips Cookie across origins', () async {
      // 1. Block 302 to loopback/metadata
      final ssrfAdapter = _MockAdapter((opts) {
        if (opts.uri.host == 'public.example') {
          return _StubResp.redirect('http://127.0.0.1:8080/internal.mp4');
        }
        fail('SSRF target contacted: ${opts.uri}');
      });
      final ssrfRes = await SurfSaveMediaProber.probeCandidate(
        candidate: _media('https://public.example/v.mp4', cookie: 'sid=topsecret'),
        dio: _mockDio(ssrfAdapter),
      );
      expect(ssrfRes.contentLengthBytes, isNull);
      expect(ssrfRes.durationSeconds, isNull);

      // 2. Cross-origin redirect strips Cookie header
      final crossAdapter = _MockAdapter((opts) {
        if (opts.uri.host == 'origin.example') {
          return _StubResp.redirect('https://cdn.other.net/file.webm');
        }
        return const _StubResp(
          statusCode: 200,
          headers: {
            Headers.contentTypeHeader: ['video/webm'],
            Headers.contentLengthHeader: ['12345678'],
          },
        );
      });
      final crossRes = await SurfSaveMediaProber.probeCandidate(
        candidate: _media(
          'https://origin.example/file.webm',
          kind: SurfSaveMediaKind.webm,
          cookie: 'sid=secret',
        ),
        dio: _mockDio(crossAdapter),
      );
      expect(crossRes.contentLengthBytes, 12345678);
      expect(crossAdapter.requests.length, 2);
      expect(crossAdapter.requests[0].headers['cookie'], 'sid=secret');
      expect(crossAdapter.requests[1].headers.containsKey('cookie'), isFalse);
    });

    test('sniffPage cross-origin 302 redirect does NOT leak Site A Cookie into Site B HLS master expansion', () async {
      final adapter = _MockAdapter((opts) {
        final url = opts.uri.toString();
        if (url == 'https://site-a.example/go/1') {
          return _StubResp.redirect('https://site-b.example/watch/1');
        }
        if (url == 'https://site-b.example/watch/1') {
          return _StubResp.text(
            '<html><head><title>Site B</title></head>'
            '<body><video src="https://site-b.example/hls/master.m3u8"></video></body></html>',
          );
        }
        if (url == 'https://site-b.example/hls/master.m3u8') {
          return _StubResp.text(
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080\n'
            '1080p.m3u8\n',
          );
        }
        return _StubResp.text('404', statusCode: 404);
      });

      final res = await SurfSaveMediaSniffer.sniffPage(
        pageUrl: 'https://site-a.example/go/1',
        cookie: 'sid=secretA',
        dio: _mockDio(adapter),
      );

      expect(res.error, isNull);
      expect(res.candidates.length, 2); // master + 1080p variant
      for (final c in res.candidates) {
        expect(c.cookie, isNull);
      }
      expect(adapter.requests.length, 3);
      expect(adapter.requests[0].headers['cookie'], 'sid=secretA');
      expect(adapter.requests[1].headers.containsKey('cookie'), isFalse);
      expect(adapter.requests[2].headers.containsKey('cookie'), isFalse);
    });

    test('probeBatch enforces bounded concurrency and respects cancellation', () async {
      var inFlight = 0;
      var peakInFlight = 0;
      final probed = <String>[];
      final items = [
        for (var i = 0; i < 6; i++) _media('https://cdn.example/v$i.mp4'),
      ];

      await SurfSaveMediaProber.probeBatch(
        candidates: items,
        maxConcurrency: 2,
        probeOverride: (c, _) async {
          inFlight++;
          if (inFlight > peakInFlight) peakInFlight = inFlight;
          await Future<void>.delayed(const Duration(milliseconds: 15));
          inFlight--;
          return const SurfSaveProbeResult(contentLengthBytes: 1024);
        },
        onCandidateProbed: (c, _) => probed.add(c.url),
      );
      expect(peakInFlight, lessThanOrEqualTo(2));
      expect(probed, hasLength(6));
    });
  });

  group('Requirement #3: Filter out videos shorter than 10 seconds (<10s ads)', () {
    test('boundary check: <10s hidden, ==10s kept, null/unprobed kept until probed', () {
      expect(_media('https://c/a.mp4', durationSeconds: 9.99).isShortAd, isTrue);
      expect(_media('https://c/b.mp4', durationSeconds: 5.0).isShortAd, isTrue);
      expect(_media('https://c/c.mp4', durationSeconds: 10.0).isShortAd, isFalse);
      expect(_media('https://c/d.mp4', durationSeconds: 10.5).isShortAd, isFalse);
      expect(_media('https://c/e.mp4', durationSeconds: null).isShortAd, isFalse);
      expect(_media('https://c/f.mp4', durationSeconds: 0.0).isShortAd, isFalse);
    });

    test('HLS #EXTINF sum detects <10s VOD ad while keeping live sliding-window streams', () async {
      final adInfo = SurfSaveMediaProber.parseHlsMediaPlaylistInfo(
        '#EXTM3U\n#EXTINF:4.5,\nad0.ts\n#EXTINF:4.5,\nad1.ts\n#EXT-X-ENDLIST\n',
        'https://cdn.example/ad/index.m3u8',
      );
      expect(adInfo.durationSeconds, closeTo(9.0, 0.01));
      expect(
        _media('https://cdn.example/ad/index.m3u8', durationSeconds: adInfo.durationSeconds).isShortAd,
        isTrue,
      );

      // Live stream with media-sequence > 0 and no ENDLIST must NOT be dropped as a <10s ad.
      final liveInfo = SurfSaveMediaProber.parseHlsMediaPlaylistInfo(
        '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:1042\n#EXTINF:3.0,\nlive1042.ts\n#EXTINF:3.0,\nlive1043.ts\n',
        'https://cdn.example/live/index.m3u8',
      );
      expect(liveInfo.isLiveWindow, isTrue);
      expect(liveInfo.durationSeconds, isNull);
    });

    test('MP4 moov/mvhd probe extracts duration from head (v0) and trailing tail (v1 64-bit)', () async {
      // 1. Fast-start MP4 ad (6.0s, mvhd v0 at head)
      final shortMp4 = _buildSyntheticMp4(
        timescale: 1000,
        duration: 6000,
        version: 0,
        moovAtTail: false,
      );
      final shortAdapter = _MockAdapter((opts) => _serveRange(shortMp4, opts));
      final shortRes = await SurfSaveMediaProber.probeCandidate(
        candidate: _media('https://cdn.example/preroll.mp4'),
        dio: _mockDio(shortAdapter),
      );
      expect(shortRes.contentLengthBytes, shortMp4.length);
      expect(shortRes.durationSeconds, closeTo(6.0, 0.01));
      expect(
        _media('https://cdn.example/preroll.mp4', durationSeconds: shortRes.durationSeconds).isShortAd,
        isTrue,
      );

      // 2. Non-fast-start MP4 feature (185.0s, mvhd v1 64-bit at tail beyond 128 KB head)
      final longMp4 = _buildSyntheticMp4(
        timescale: 90000,
        duration: 90000 * 185,
        version: 1,
        moovAtTail: true,
        mdatSize: kSurfSaveMp4ProbeChunkBytes + 8192,
      );
      final longAdapter = _MockAdapter((opts) => _serveRange(longMp4, opts));
      final longRes = await SurfSaveMediaProber.probeCandidate(
        candidate: _media('https://cdn.example/feature.mp4'),
        dio: _mockDio(longAdapter),
      );
      expect(longRes.contentLengthBytes, longMp4.length);
      expect(longRes.durationSeconds, closeTo(185.0, 0.01));
      expect(
        _media('https://cdn.example/feature.mp4', durationSeconds: longRes.durationSeconds).isShortAd,
        isFalse,
      );

      // 3. Unknown sentinel duration (0xFFFFFFFF) yields null (not falsely filtered)
      final sentinelMp4 = _buildSyntheticMp4(
        timescale: 1000,
        duration: 0xFFFFFFFF,
        version: 0,
      );
      expect(SurfSaveMediaProber.parseMp4DurationSeconds(sentinelMp4), isNull);
    });
  });

  group('End-to-end NsfwSurfSaveTab widget UX: current-page scoping, dynamic size sort & <10s ad filter', () {
    testWidgets('ignores stale Page A results after navigating to Page B, re-sorts by size desc, and hides <10s ads', (tester) async {
      final pageACompleter = Completer<SurfSaveSniffResult>();
      final probeGate = Completer<void>();

      await tester.pumpWidget(
        _wrapTestApp(
          NsfwSurfSaveTab(
            gutter: 16,
            sniffPageOverride: ({
              required String pageUrl,
              String? userAgent,
              String? cookie,
              bool adBlocker = true,
            }) async {
              if (pageUrl.contains('/page-a')) {
                return pageACompleter.future;
              }
              return SurfSaveSniffResult(
                pageUrl: pageUrl,
                pageTitle: 'Page B',
                candidates: [
                  _media(
                    'https://cdn.example/small_b.mp4',
                    title: 'Small B',
                    pageUrl: pageUrl,
                  ),
                  _media(
                    'https://cdn.example/ad_b.mp4',
                    title: 'Short Ad B',
                    pageUrl: pageUrl,
                  ),
                  _media(
                    'https://cdn.example/large_b.m3u8',
                    title: 'Large HLS B',
                    kind: SurfSaveMediaKind.hls,
                    pageUrl: pageUrl,
                  ),
                ],
              );
            },
            probeCandidateOverride: (candidate, cancelToken) async {
              await probeGate.future;
              if (candidate.url.contains('ad_b')) {
                return const SurfSaveProbeResult(
                  contentLengthBytes: 2 * 1024 * 1024,
                  durationSeconds: 6.5,
                );
              }
              if (candidate.url.contains('small_b')) {
                return const SurfSaveProbeResult(
                  contentLengthBytes: 12 * 1024 * 1024,
                  durationSeconds: 45.0,
                );
              }
              return const SurfSaveProbeResult(
                estimatedSizeBytes: 180 * 1024 * 1024,
                durationSeconds: 600.0,
              );
            },
          ),
        ),
      );
      await tester.pump();

      // 1. Start sniffing Page A (intentionally slow)
      await tester.enterText(
        find.byKey(const Key('nsfw_surfsave_url_field')),
        'https://site.example/page-a',
      );
      await tester.tap(find.byKey(const Key('nsfw_surfsave_go_btn')));
      await tester.pump();

      // 2. Before Page A finishes, navigate to Page B
      await tester.enterText(
        find.byKey(const Key('nsfw_surfsave_url_field')),
        'https://site.example/page-b',
      );
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await tester.pump();

      // 3. Now Page A resolves late — must be completely ignored!
      pageACompleter.complete(
        SurfSaveSniffResult(
          pageUrl: 'https://site.example/page-a',
          pageTitle: 'Page A',
          candidates: [
            _media(
              'https://cdn.example/stale_a.mp4',
              title: 'Stale Video A',
              pageUrl: 'https://site.example/page-a',
              contentLengthBytes: 999 * 1024 * 1024,
              durationSeconds: 900,
            ),
          ],
        ),
      );
      await tester.pump();

      // Unprobed Page B candidates are shown (not prematurely dropped before duration is known).
      expect(find.text('Stale Video A'), findsNothing);
      expect(find.text('Short Ad B'), findsOneWidget);
      expect(find.text('Small B'), findsOneWidget);
      expect(find.text('Large HLS B'), findsOneWidget);

      // 4. Async probes finish -> <10s ad is hidden, remaining sorted largest-first!
      probeGate.complete();
      await tester.pumpAndSettle();

      expect(find.text('Short Ad B'), findsNothing);
      expect(find.byKey(const Key('nsfw_surfsave_short_filtered_badge')), findsOneWidget);

      // Row 0 must be Large HLS B (~180.0 MB · 10:00), Row 1 must be Small B (12.0 MB · 00:45).
      expect(
        find.descendant(
          of: find.byKey(const Key('nsfw_surfsave_row_0')),
          matching: find.text('Large HLS B'),
        ),
        findsOneWidget,
      );
      final meta0 = tester.widget<Text>(
        find.byKey(const Key('nsfw_surfsave_meta_0')),
      ).data;
      expect(meta0, contains('180.0 MB'));
      expect(meta0, contains('10:00'));
      expect(
        find.descendant(
          of: find.byKey(const Key('nsfw_surfsave_row_1')),
          matching: find.text('Small B'),
        ),
        findsOneWidget,
      );
      final meta1 = tester.widget<Text>(
        find.byKey(const Key('nsfw_surfsave_meta_1')),
      ).data;
      expect(meta1, contains('12.0 MB'));
      expect(meta1, contains('00:45'));
    });
  });
}
