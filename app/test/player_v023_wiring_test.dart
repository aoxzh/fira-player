import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_player_bridge_ext.dart';
import 'package:fira_player/src/features/player/bluray_android_installer.dart';
import 'package:fira_player/src/features/player/bluray_runtime_types.dart';
import 'package:fira_player/src/features/player/danmaku_engine.dart';
import 'package:fira_player/src/features/player/player_danmaku_sheet.dart';
import 'package:fira_player/src/features/player/player_online_subtitle_sheet.dart';
import 'package:fira_player/src/features/player/player_session_helpers.dart';
import 'package:fira_player/src/features/player/subtitle_tools.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/android_pip.dart';
import 'package:fira_player/src/rust/api.dart' as rust_api;
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapTestApp(Widget child, {Size? size}) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: firaDarkTheme(),
    home: Scaffold(
      body: size == null
          ? child
          : SizedBox(width: size.width, height: size.height, child: child),
    ),
  );
}

FiraCoreService _offlineCore() => FiraCoreService(
  nativeInitializer: () => Future<int>.error(StateError('offline test stub')),
);

class _PassthroughHttpOverrides extends HttpOverrides {}

Future<T> _withRealLoopbackHttp<T>(Future<T> Function() body) async {
  final prev = HttpOverrides.current;
  HttpOverrides.global = _PassthroughHttpOverrides();
  try {
    return await body();
  } finally {
    HttpOverrides.global = prev;
  }
}

/// Builds a minimal valid POSIX USTAR `.tar.gz` archive in memory for testing.
Uint8List _buildTarGz(Map<String, List<int>> files) {
  final tar = BytesBuilder();
  for (final entry in files.entries) {
    final nameBytes = utf8.encode(entry.key);
    final data = entry.value;
    final header = Uint8List(512);
    header.setRange(0, nameBytes.length, nameBytes);
    void writeField(int offset, String value) {
      final b = ascii.encode(value);
      header.setRange(offset, offset + b.length, b);
    }

    writeField(100, '0000644\x00');
    writeField(108, '0000000\x00');
    writeField(116, '0000000\x00');
    writeField(124, '${data.length.toRadixString(8).padLeft(11, '0')}\x00');
    writeField(136, '00000000000\x00');
    header.fillRange(148, 156, 0x20);
    header[156] = 0x30; // '0' normal file
    writeField(257, 'ustar\x00');
    writeField(263, '00');
    var checksum = 0;
    for (final byte in header) {
      checksum += byte;
    }
    writeField(148, '${checksum.toRadixString(8).padLeft(6, '0')}\x00 ');
    tar.add(header);
    tar.add(data);
    final pad = (512 - (data.length % 512)) % 512;
    if (pad > 0) tar.add(Uint8List(pad));
  }
  tar.add(Uint8List(1024));
  return Uint8List.fromList(gzip.encode(tar.toBytes()));
}

/// Builds a minimal valid Deflate-compressed `.zip` archive in memory for testing.
Uint8List _buildZip(Map<String, List<int>> files) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  var count = 0;

  void addU16(BytesBuilder b, int v) => b.add([v & 0xFF, (v >> 8) & 0xFF]);
  void addU32(BytesBuilder b, int v) => b.add([
    v & 0xFF,
    (v >> 8) & 0xFF,
    (v >> 16) & 0xFF,
    (v >> 24) & 0xFF,
  ]);

  for (final entry in files.entries) {
    final nameBytes = utf8.encode(entry.key);
    final plain = entry.value;
    final comp = ZLibEncoder(raw: true).convert(plain);
    final localOffset = out.length;

    addU32(out, 0x04034b50);
    addU16(out, 20);
    addU16(out, 0);
    addU16(out, 8); // deflate
    addU16(out, 0);
    addU16(out, 0);
    addU32(out, 0);
    addU32(out, comp.length);
    addU32(out, plain.length);
    addU16(out, nameBytes.length);
    addU16(out, 0);
    out.add(nameBytes);
    out.add(comp);

    addU32(central, 0x02014b50);
    addU16(central, 20);
    addU16(central, 20);
    addU16(central, 0);
    addU16(central, 8);
    addU16(central, 0);
    addU16(central, 0);
    addU32(central, 0);
    addU32(central, comp.length);
    addU32(central, plain.length);
    addU16(central, nameBytes.length);
    addU16(central, 0);
    addU16(central, 0);
    addU16(central, 0);
    addU16(central, 0);
    addU32(central, 0);
    addU32(central, localOffset);
    central.add(nameBytes);
    count++;
  }

  final cdOffset = out.length;
  final cdBytes = central.toBytes();
  out.add(cdBytes);

  addU32(out, 0x06054b50);
  addU16(out, 0);
  addU16(out, 0);
  addU16(out, count);
  addU16(out, count);
  addU32(out, cdBytes.length);
  addU32(out, cdOffset);
  addU16(out, 0);
  return out.toBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FiraPlayerBridgeExt', () {
    test('gracefully falls back when native bridge is unavailable', () async {
      final core = _offlineCore();
      expect(core.hasPlayerBridgeSupport, isFalse);
      expect(await core.searchOnlineSubtitles(title: 'Dune'), isEmpty);
      expect(
        await core.downloadOnlineSubtitle(
          subtitle: const FiraOnlineSubtitleResult(
            provider: 'opensubtitles',
            id: '1',
            fileId: 'f1',
            fileName: 'dune.srt',
            language: 'zh-cn',
            format: 'srt',
            downloadCount: 100,
          ),
        ),
        isNull,
      );
      expect(
        await core.translateSubtitleBilingual(
          sourceContent: '1\n00:00:01,000 --> 00:00:03,000\nHello',
          baseUrl: 'http://127.0.0.1:11434/v1',
          model: 'qwen2.5:7b',
        ),
        isNull,
      );
      expect(await core.fetchDanmakuForItem(itemId: 42), isNull);
      expect(
        await core.scrobbleItemPlayback(
          itemId: 42,
          action: 'stop',
          progressPercent: 90.0,
        ),
        isEmpty,
      );
    });

    test('DTO round-trips preserve all fields accurately', () {
      final subDto = rust_api.OnlineSubtitleResultDto(
        provider: 'opensubtitles',
        id: 'sub-99',
        fileId: 'file-77',
        fileName: 'Blade.Runner.2049.zh-cn.srt',
        language: 'zh-cn',
        format: 'srt',
        rating: 9.4,
        downloadCount: BigInt.from(4321),
        hearingImpaired: true,
        release: 'UHD.BluRay.Remux',
        fps: 23.976,
        moviehashMatch: true,
        fromTrusted: true,
      );
      final sub = FiraOnlineSubtitleResult.fromDto(subDto);
      expect(sub.downloadCount, 4321);
      expect(sub.moviehashMatch, isTrue);
      expect(sub.fromTrusted, isTrue);
      expect(sub.toDto(), equals(subDto));

      final dl = FiraOnlineSubtitleDownload.fromDto(
        rust_api.OnlineSubtitleDownloadDto(
          provider: 'opensubtitles',
          fileId: 'file-77',
          fileName: 'Blade.Runner.2049.zh-cn.srt',
          format: 'srt',
          contentUtf8: '1\n00:00:01,000 --> 00:00:03,000\n你好',
          remainingDownloads: BigInt.from(19),
          savedPath: '/movies/Blade.Runner.2049.zh-cn.srt',
        ),
      );
      expect(dl.remainingDownloads, 19);
      expect(dl.savedPath, '/movies/Blade.Runner.2049.zh-cn.srt');

      final trans = FiraBilingualTranslationResult.fromDto(
        const rust_api.BilingualTranslationResultDto(
          content: '[Script Info]\nDialogue: ...',
          format: 'ass',
          sourceHash: 'abc123',
          targetLang: 'zh-CN',
          provider: 'ollama:qwen2.5:7b',
          fromCache: true,
        ),
      );
      expect(trans.format, 'ass');
      expect(trans.fromCache, isTrue);

      final danmaku = FiraDanmakuFetchResult.fromDto(
        rust_api.DanmakuFetchResultDto(
          comments: const [
            rust_api.DanmakuCommentDto(
              timeSec: 12.5,
              mode: 'top',
              colorRgb: 0xFFAA00,
              text: '名场面',
              source: 'dandanplay',
            ),
          ],
          source: 'dandanplay',
          matchedEpisodeId: BigInt.from(10086),
          shiftSec: 1.5,
        ),
      );
      expect(danmaku.matchedEpisodeId, 10086);
      expect(danmaku.comments.single.text, '名场面');

      final report = FiraScrobbleReport.fromDto(
        const rust_api.ScrobbleReportDto(
          provider: 'trakt',
          action: 'stop',
          progressPercent: 92.0,
          markedWatched: true,
          remoteId: 'trakt-1',
        ),
      );
      expect(report.markedWatched, isTrue);
      expect(report.provider, 'trakt');
    });
  });

  group('ENR-05 Online Subtitles Sheet & Modal Wiring', () {
    testWidgets('searches, displays badges, downloads, and mounts track', (
      tester,
    ) async {
      final core = _offlineCore();
      int? searchedItemId;
      int? savedNextToId;
      setFiraPlayerBridgeTestDelegate(
        core,
        FiraPlayerBridgeTestDelegate(
          onSearchOnlineSubtitles: ({
            int? itemId,
            String? title,
            String? imdbId,
            int? tmdbId,
            int? season,
            int? episode,
            required List<String> languages,
          }) async {
            searchedItemId = itemId;
            return const [
              FiraOnlineSubtitleResult(
                provider: 'opensubtitles',
                id: '101',
                fileId: 'f-101',
                fileName: 'Interstellar.2014.zh-cn.srt',
                language: 'zh-cn',
                format: 'srt',
                rating: 9.8,
                downloadCount: 999,
                moviehashMatch: true,
                fromTrusted: true,
              ),
            ];
          },
          onDownloadOnlineSubtitle: ({
            required FiraOnlineSubtitleResult subtitle,
            int? saveNextToItemId,
          }) async {
            savedNextToId = saveNextToItemId;
            return FiraOnlineSubtitleDownload(
              provider: subtitle.provider,
              fileId: subtitle.fileId,
              fileName: subtitle.fileName,
              format: subtitle.format,
              contentUtf8: '1\n00:00:01,000 --> 00:00:04,000\n不要温和地走进那个良夜\n',
            );
          },
        ),
      );

      SubtitleTrack? mountedTrack;
      await tester.pumpWidget(
        _wrapTestApp(
          PlayerOnlineSubtitleSheet(
            core: core,
            itemId: 77,
            initialTitle: 'Interstellar',
            onSubtitleReady: (track, _) => mountedTrack = track,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(searchedItemId, 77);
      expect(find.text('Interstellar.2014.zh-cn.srt'), findsOneWidget);
      expect(find.text('HASH MATCH'), findsOneWidget);
      expect(find.text('TRUSTED'), findsOneWidget);

      await tester.tap(find.byKey(const Key('online_subtitle_dl_f-101')));
      await tester.pumpAndSettle();

      expect(savedNextToId, 77);
      expect(mountedTrack, isNotNull);
      expect(mountedTrack!.title, 'Interstellar.2014.zh-cn.srt');
      expect(mountedTrack!.language, 'zh-cn');
    });

    testWidgets('subtitle tracks modal exposes Online Subtitles button', (
      tester,
    ) async {
      var openedOnline = false;
      await tester.pumpWidget(
        _wrapTestApp(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () {
                showPlayerSubtitleTracksModal(
                  ctx,
                  tracks: const Tracks(),
                  activeTrack: const Track(),
                  externalSubtitles: const [],
                  onSelect: (_) {},
                  onSearchOnlineSubtitles: () => openedOnline = true,
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('subtitle_online_search_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('subtitle_online_search_btn')));
      await tester.pumpAndSettle();
      expect(openedOnline, isTrue);
    });
  });

  group('ENR-06 Upgraded AI Bilingual Subtitles', () {
    test('uses Rust core for ASS + remote VFS HTTP subtitle + SQLite cache', () async {
      await _withRealLoopbackHttp(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      const assSample =
          '[Script Info]\nTitle: Test\n[Events]\nDialogue: 0,0:00:01.00,0:00:04.00,Default,,0,0,0,,Hello world';
      server.listen((req) {
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.text
          ..write(assSample);
        req.response.close();
      });

      final tempDir = await Directory.systemTemp.createTemp('fira_enr06_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final core = _offlineCore();
      int? capturedFocusMs;
      String? capturedFormatHint;
      setFiraPlayerBridgeTestDelegate(
        core,
        FiraPlayerBridgeTestDelegate(
          onTranslateSubtitleBilingual: ({
            required String sourceContent,
            String? formatHint,
            required int focusTimeMs,
            required String mode,
            String? secondaryStyleTag,
            required String baseUrl,
            String? apiKey,
            required String model,
            required String targetLang,
            int? batchSize,
            int? concurrency,
          }) async {
            capturedFocusMs = focusTimeMs;
            capturedFormatHint = formatHint;
            return const FiraBilingualTranslationResult(
              content:
                  '[Script Info]\nTitle: Test\n[Events]\nDialogue: 0,0:00:01.00,0:00:04.00,Default,,0,0,0,,你好世界\\NHello world',
              format: 'ass',
              sourceHash: 'deadbeef',
              targetLang: 'zh-CN',
              provider: 'ollama:qwen2.5:7b',
              fromCache: true,
            );
          },
        ),
      );

      const translator = AiBilingualSubtitleTranslator(
        endpoint: 'http://127.0.0.1:11434/v1',
        model: 'qwen2.5:7b',
        targetLanguage: 'zh-CN',
      );
      final outcome = await translator.translateSourceToBilingual(
        sourcePathOrUri: 'http://127.0.0.1:${server.port}/remote/ep01.ass',
        core: core,
        focusPosition: const Duration(seconds: 95),
        cacheDirOverride: tempDir,
      );

      expect(outcome.usedRustCore, isTrue);
      expect(outcome.fromCache, isTrue);
      expect(outcome.format, 'ass');
      expect(outcome.outputPath.endsWith('.ass'), isTrue);
      expect(capturedFocusMs, 95000);
      expect(capturedFormatHint, 'ass');
      expect(await File(outcome.outputPath).readAsString(), contains('你好世界'));
      });
    });

    test('falls back cleanly to Dart SRT translator when core is offline', () async {
      await _withRealLoopbackHttp(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        await utf8.decoder.bind(req).join();
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': '1|你好，世界'},
                },
              ],
            }),
          );
        await req.response.close();
      });

      final tempDir = await Directory.systemTemp.createTemp('fira_enr06_fb_');
      addTearDown(() => tempDir.delete(recursive: true));
      final srtFile = File('${tempDir.path}${Platform.pathSeparator}sample.srt');
      await srtFile.writeAsString('1\n00:00:01,000 --> 00:00:03,000\nHello world\n');

      final translator = AiBilingualSubtitleTranslator(
        endpoint: 'http://127.0.0.1:${server.port}/v1',
        model: 'qwen2.5:7b',
      );
      final outcome = await translator.translateSourceToBilingual(
        sourcePathOrUri: srtFile.path,
        core: _offlineCore(),
        cacheDirOverride: tempDir,
      );

      expect(outcome.usedRustCore, isFalse);
      expect(outcome.fromCache, isFalse);
      expect(outcome.format, 'srt');
      final text = await File(outcome.outputPath).readAsString();
      expect(text, contains('你好，世界'));
      expect(text, contains('Hello world'));
      });
    });
  });

  group('ENR-07 Upgraded Danmaku Auto-Match', () {
    test('convertFiraDanmakuComments maps modes, shifts time, and sorts', () {
      final items = convertFiraDanmakuComments(
        const [
          FiraDanmakuComment(
            timeSec: 30.0,
            mode: 'bottom',
            colorRgb: 0x00FF00,
            text: 'Second',
            source: 'dandanplay',
          ),
          FiraDanmakuComment(
            timeSec: 10.0,
            mode: 'top',
            colorRgb: 0xFF0000,
            text: 'First',
            source: 'dandanplay',
          ),
          FiraDanmakuComment(
            timeSec: 5.0,
            mode: 'scroll',
            colorRgb: 0xFFFFFF,
            text: '   ',
            source: 'dandanplay',
          ),
        ],
        shiftSec: 2.0,
      );
      expect(items.length, 2);
      expect(items[0].text, 'First');
      expect(items[0].timeSec, 12.0);
      expect(items[0].mode, DanmakuMode.top);
      expect(items[1].text, 'Second');
      expect(items[1].timeSec, 32.0);
      expect(items[1].mode, DanmakuMode.bottom);
    });

    testWidgets('PlayerDanmakuSheet triggers Rust fetchDanmakuForItem', (
      tester,
    ) async {
      final core = _offlineCore();
      int? fetchedItemId;
      setFiraPlayerBridgeTestDelegate(
        core,
        FiraPlayerBridgeTestDelegate(
          onFetchDanmakuForItem: ({
            required int itemId,
            required bool allowOnline,
          }) async {
            fetchedItemId = itemId;
            return const FiraDanmakuFetchResult(
              comments: [
                FiraDanmakuComment(
                  timeSec: 4.5,
                  mode: 'scroll',
                  colorRgb: 0xFFFFFF,
                  text: 'Opening!',
                  source: 'dandanplay',
                ),
              ],
              source: 'dandanplay',
              matchedEpisodeId: 202501,
              shiftSec: 0.5,
            );
          },
        ),
      );

      List<DanmakuItem> loaded = const [];
      await tester.pumpWidget(
        _wrapTestApp(
          PlayerDanmakuSheet(
            initialQuery: 'Frieren',
            loadedCount: 0,
            config: const DanmakuConfig(),
            core: core,
            itemId: 55,
            onConfigChanged: (_) {},
            onItemsLoaded: (items) => loaded = items,
          ),
        ),
      );

      expect(find.byKey(const Key('danmaku_auto_match_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('danmaku_auto_match_btn')));
      await tester.pumpAndSettle();

      expect(fetchedItemId, 55);
      expect(loaded.length, 1);
      expect(loaded.single.text, 'Opening!');
      expect(loaded.single.timeSec, 5.0);
      expect(find.textContaining('dandanplay (#202501)'), findsOneWidget);
    });
  });

  group('SYN-05 Live Playback Scrobbling Guard', () {
    test('triggers once at >= 85% and suppresses duplicates', () async {
      final core = _offlineCore();
      final calls = <(int, String, double)>[];
      setFiraPlayerBridgeTestDelegate(
        core,
        FiraPlayerBridgeTestDelegate(
          onScrobbleItemPlayback: ({
            required int itemId,
            required String action,
            required double progressPercent,
          }) async {
            calls.add((itemId, action, progressPercent));
            return const [
              FiraScrobbleReport(
                provider: 'trakt',
                action: 'stop',
                progressPercent: 86.0,
                markedWatched: true,
              ),
            ];
          },
        ),
      );

      final guard = PlayerScrobbleSessionGuard();
      const dur = Duration(minutes: 100);

      // Below threshold: must not trigger.
      await guard.maybeScrobble(
        core: core,
        itemId: 12,
        position: const Duration(minutes: 84),
        duration: dur,
      );
      expect(calls, isEmpty);
      expect(guard.hasTriggered, isFalse);

      // Crosses 85%: fires once with action='stop'.
      final reports = await guard.maybeScrobble(
        core: core,
        itemId: 12,
        position: const Duration(minutes: 86),
        duration: dur,
      );
      expect(calls.length, 1);
      expect(calls.single.$1, 12);
      expect(calls.single.$2, 'stop');
      expect(calls.single.$3, closeTo(86.0, 0.01));
      expect(reports.single.markedWatched, isTrue);
      expect(guard.hasTriggered, isTrue);

      // Further updates (95%, 100%) must NOT fire again.
      await guard.maybeScrobble(
        core: core,
        itemId: 12,
        position: const Duration(minutes: 95),
        duration: dur,
      );
      await guard.maybeScrobble(
        core: core,
        itemId: 12,
        position: dur,
        duration: dur,
      );
      expect(calls.length, 1);
    });
  });

  group('PLY-11 Android Picture-in-Picture', () {
    test('invokes exact dev.fira.player/platform contract and handles callback', () async {
      const channel = MethodChannel(AndroidPipController.channelName);
      final invoked = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            invoked.add(call);
            switch (call.method) {
              case 'isPipSupported':
                return true;
              case 'enterPip':
              case 'setAutoPipEnabled':
                return true;
              default:
                return null;
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final pip = AndroidPipController(isAndroidOverride: true);
      expect(await pip.initialize(), isTrue);
      expect(pip.isSupported, isTrue);

      expect(await pip.enterPip(aspectWidth: 1920, aspectHeight: 1080), isTrue);
      expect(
        await pip.setAutoPipEnabled(
          enabled: true,
          aspectWidth: 1920,
          aspectHeight: 1080,
        ),
        isTrue,
      );
      // Duplicate identical call is deduplicated.
      expect(
        await pip.setAutoPipEnabled(
          enabled: true,
          aspectWidth: 1920,
          aspectHeight: 1080,
        ),
        isTrue,
      );

      // Simulate native -> Dart callback `onPipModeChanged(true)`.
      final codec = const StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            AndroidPipController.channelName,
            codec.encodeMethodCall(const MethodCall('onPipModeChanged', true)),
            (_) {},
          );
      expect(pip.isInPipMode.value, isTrue);

      await pip.dispose();

      expect(
        invoked.map((c) => c.method).toList(),
        equals([
          'isPipSupported',
          'enterPip',
          'setAutoPipEnabled',
          'setAutoPipEnabled',
        ]),
      );
      expect(invoked[1].arguments, {'aspectWidth': 1920, 'aspectHeight': 1080});
      expect(invoked[2].arguments, {
        'enabled': true,
        'aspectWidth': 1920,
        'aspectHeight': 1080,
      });
      expect(invoked[3].arguments, {'enabled': false});
    });

    test('is a graceful no-op on non-Android platforms', () async {
      final pip = AndroidPipController(isAndroidOverride: false);
      expect(await pip.initialize(), isFalse);
      expect(await pip.enterPip(aspectWidth: 16, aspectHeight: 9), isFalse);
      expect(await pip.setAutoPipEnabled(enabled: true), isFalse);
      await pip.dispose();
    });

    testWidgets('VideoPlayerTopBar shows PiP button in wide and compact modes', (
      tester,
    ) async {
      var pipTapped = 0;
      const target = FiraPlaybackTarget(
        itemId: 1,
        itemUid: 'u1',
        title: 'Test Movie',
        uri: 'file:///test.mkv',
        viaProxy: false,
        container: 'mkv',
        sizeBytes: 1024,
        resumePositionMs: 0,
        durationMs: 60000,
      );

      for (final width in [1200.0, 500.0]) {
        await tester.pumpWidget(
          _wrapTestApp(
            VideoPlayerTopBar(
              target: target,
              hasChapters: false,
              showStatsHud: false,
              showAndroidPipButton: true,
              onEnterAndroidPip: () => pipTapped++,
              onBack: () {},
              onOpenChapters: () {},
              onOpenDanmaku: () {},
              onCaptureScreenshot: () {},
              onOpenEngineSettings: () {},
              onOpenCast: () {},
              onToggleStatsHud: () {},
              onToggleLock: () {},
            ),
            size: Size(width, 140),
          ),
        );
        expect(find.byKey(const Key('osd_android_pip_btn')), findsOneWidget);
        await tester.tap(find.byKey(const Key('osd_android_pip_btn')));
        await tester.pump();
      }
      expect(pipTapped, 2);
    });
  });

  group('Android BD-J 1-Click Installer Foundation', () {
    test('pure-Dart SHA-256 matches NIST FIPS 180-4 vectors', () {
      expect(
        sha256Bytes(Uint8List(0)),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        sha256Bytes(Uint8List.fromList(utf8.encode('abc'))),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('blocks Zip-Slip path traversal in tar.gz and zip archives', () async {
      final tmp = await Directory.systemTemp.createTemp('fira_zipslip_');
      addTearDown(() => tmp.delete(recursive: true));

      final badZip = File('${tmp.path}${Platform.pathSeparator}bad.zip');
      await badZip.writeAsBytes(_buildZip({'../evil.txt': utf8.encode('nope')}));
      await expectLater(
        extractRuntimeArchive(archiveFile: badZip, destinationDir: tmp),
        throwsStateError,
      );

      final badTar = File('${tmp.path}${Platform.pathSeparator}bad.tar.gz');
      await badTar.writeAsBytes(_buildTarGz({'../../evil.sh': utf8.encode('no')}));
      await expectLater(
        extractRuntimeArchive(archiveFile: badTar, destinationDir: tmp),
        throwsStateError,
      );
    });

    test('installs BD-J JARs + ARM64 JRE, invokes DCL prepare & applyAndroidBdjEnv', () async {
      final tmp = await Directory.systemTemp.createTemp('fira_android_bdj_');
      addTearDown(() => tmp.delete(recursive: true));

      final filesDir = Directory('${tmp.path}${Platform.pathSeparator}files')
        ..createSync(recursive: true);
      final runtimeDir = Directory(
        '${filesDir.path}${Platform.pathSeparator}bluray_runtime',
      );

      final bdjZip = File('${tmp.path}${Platform.pathSeparator}bdj.zip');
      await bdjZip.writeAsBytes(
        _buildZip({
          'usr/share/java/libbluray-j2se-1.5.1.jar': utf8.encode('j2se-bytes'),
          'usr/share/java/libbluray-awt-j2se-1.5.1.jar': utf8.encode('awt-bytes'),
        }),
      );

      final jreTarGz = File('${tmp.path}${Platform.pathSeparator}jre.tar.gz');
      final jreBytes = _buildTarGz({
        'openjdk21-arm64/lib/aarch64/server/libjvm.so': utf8.encode('elf-jvm'),
        'openjdk21-arm64/release': utf8.encode('JAVA_VERSION="21.0.13"\n'),
      });
      await jreTarGz.writeAsBytes(jreBytes);
      final jreSha = sha256Bytes(jreBytes);

      const channel = MethodChannel('dev.fira.player/platform');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'getAndroidRuntimePaths':
                return <String, Object?>{
                  'filesDir': filesDir.path,
                  'bdjDir': '${runtimeDir.path}${Platform.pathSeparator}bdj',
                  'jreDir': '${runtimeDir.path}${Platform.pathSeparator}jre',
                  'bdjCacheDir':
                      '${runtimeDir.path}${Platform.pathSeparator}cache',
                  'bdjPersistentDir':
                      '${runtimeDir.path}${Platform.pathSeparator}persistent',
                };
              case 'prepareExtractedBdjRuntime':
                return <String, Object?>{
                  'ok': true,
                  'path': (call.arguments as Map)['path'],
                  'soCount': 1,
                  'jarCount': 2,
                  'failedCount': 0,
                };
              case 'applyAndroidBdjEnv':
                final args = call.arguments as Map;
                return <String, Object?>{
                  'JAVA_HOME': args['javaHome'],
                  'LIBBLURAY_CP': args['bdjClasspath'],
                  '_JAVA_OPTIONS': '-Xint',
                };
              default:
                return null;
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final installer = BlurayAndroidInstaller(
        channel: const AndroidBdjInstallerChannel(isAndroidOverride: true),
      );
      final report = await installer.install(
        settings: const BlurayMenuSettings(),
        fallbackRuntimeDir: runtimeDir,
        config: AndroidBdjInstallConfig(
          localBdjArchivePath: bdjZip.path,
          localJreArchivePath: jreTarGz.path,
          jreArchiveSha256: jreSha,
          verifyPinnedJarHashes: false,
        ),
        isZh: false,
      );

      expect(report.hasJars, isTrue);
      expect(report.hasJre, isTrue);
      expect(File(report.installedJ2seJarPath!).existsSync(), isTrue);
      expect(File(report.installedAwtJarPath!).existsSync(), isTrue);
      expect(report.dclPrepare?.ok, isTrue);
      expect(report.dclPrepare?.soCount, 1);
      expect(report.dclPrepare?.jarCount, 2);
      expect(report.appliedEnv['_JAVA_OPTIONS'], '-Xint');
      expect(
        calls.map((c) => c.method).toList(),
        equals([
          'getAndroidRuntimePaths',
          'prepareExtractedBdjRuntime',
          'applyAndroidBdjEnv',
        ]),
      );
    });
  });
}
