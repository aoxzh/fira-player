// v0.5.6 Player, Cast, Audio DSP, Subtitles, Trickplay & SyncPlay regression suite.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_player_bridge_ext.dart';
import 'package:fira_player/src/features/cast/cast_device_sheet.dart';
import 'package:fira_player/src/features/cast/connect_runtime.dart';
import 'package:fira_player/src/features/library/media_context_menu.dart'
    show triggerAutoCleanWatchedIfEnabled;
import 'package:fira_player/src/features/player/live_thumbnail_preview.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_online_subtitle_sheet.dart';
import 'package:fira_player/src/features/player/player_platform_session.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_seek_preview.dart';
import 'package:fira_player/src/features/player/player_unified_drawer.dart';
import 'package:fira_player/src/features/player/syncplay_sheet.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd_controls.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _FakePlayerCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = <String, String>{};
  final List<(String key, String value)> writtenSettings = [];
  final List<String> queriedKeys = [];
  final List<(String deviceId, List<int> itemIds, int positionMs)>
  connectPlayOnCalls = [];
  int autoCleanWatchedCalls = 0;

  String? Function(String key)? onQuerySetting;
  void Function(String key, String value)? onSetSetting;
  List<FiraConnectDevice> pairedDevices = const [];

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async {
    queriedKeys.add(key);
    final handler = onQuerySetting;
    if (handler != null) {
      final res = handler(key);
      if (res != null) return res;
    }
    return settings[key];
  }

  @override
  Future<void> setSetting(String key, String value) async {
    writtenSettings.add((key, value));
    settings[key] = value;
    onSetSetting?.call(key, value);
  }

  @override
  Future<List<FiraCastDevice>> castDiscover({int timeoutMs = 1500}) async =>
      const [];

  @override
  Future<FiraCastPlaybackState?> castStatus() async => null;

  @override
  Future<FiraQueueReport> connectPlayOn({
    required String deviceId,
    required List<int> itemIds,
    int start = 0,
    int positionMs = 0,
    bool play = true,
  }) async {
    connectPlayOnCalls.add((deviceId, itemIds, positionMs));
    return const FiraQueueReport(
      total: 0,
      library: 0,
      sameSource: 0,
      stream: 0,
      skipped: 0,
    );
  }

  @override
  Future<List<int>>? onAutoCleanWatchedDownloads() async {
    autoCleanWatchedCalls++;
    return const [1];
  }

  @override
  Future<List<FiraConnectDevice>> connectDevices() async => pairedDevices;
}

class _StaticConnectNotifier extends ConnectRuntimeNotifier {
  _StaticConnectNotifier(this._initial);

  final ConnectRuntimeState _initial;

  @override
  ConnectRuntimeState build() => _initial;

  @override
  Future<void> refresh() async {}
}

class _FlakySyncPlayTransport implements SyncPlayTransport {
  int connectCalls = 0;
  int failNextConnects = 0;
  int closeCalls = 0;
  final List<Map<String, dynamic>> sent = [];
  StreamController<String>? activeStream;

  @override
  Future<String> createRoom({
    required String serverBaseUrl,
    required String mediaId,
    required String title,
  }) async => 'SYNC56';

  @override
  Future<Stream<String>> connectWebSocket({
    required String serverBaseUrl,
    required String roomCode,
  }) async {
    connectCalls++;
    if (failNextConnects > 0) {
      failNextConnects--;
      throw const SocketException('transient drop');
    }
    final ctrl = StreamController<String>.broadcast();
    activeStream = ctrl;
    return ctrl.stream;
  }

  @override
  void sendText(String payload) {
    sent.add((jsonDecode(payload) as Map).cast<String, dynamic>());
  }

  @override
  Future<void> close() async {
    closeCalls++;
  }
}

class _StubThumbExtractor implements LiveThumbnailFrameExtractor {
  int disposeCount = 0;
  String? openedUri;

  @override
  Future<void> ensureOpened(
    String uri, {
    Map<String, String>? httpHeaders,
  }) async {
    openedUri = uri;
  }

  @override
  Future<Uint8List?> extractFrame(Duration position) async =>
      Uint8List.fromList([1, 2, 3, 4]);

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

Widget _wrapTestApp(
  Widget child, {
  FiraCoreService? core,
  ConnectRuntimeState? connectState,
  Locale locale = const Locale('en'),
}) {
  return ProviderScope(
    overrides: [
      if (core != null) firaCoreProvider.overrideWithValue(core),
      if (connectState != null)
        connectRuntimeProvider.overrideWith(
          () => _StaticConnectNotifier(connectState),
        ),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('1. P0 MPV Pitch Correction & HDMI Passthrough Conflict Fix', () {
    test('composeMpvAudioFilter omits scaletempo2 when audioPitchCorrection is false', () {
      final flatNoPitch = MpvProControls.composeMpvAudioFilter(
        const PlayerAudioEnhanceState(),
        audioPitchCorrection: false,
      );
      expect(flatNoPitch, isEmpty);

      final drcNoPitch = MpvProControls.composeMpvAudioFilter(
        const PlayerAudioEnhanceState(nightModeDrc: true, voiceBoost: true),
        includeLoudnorm: true,
        channelMode: FiraAudioChannelMode.reverseStereo,
        audioPitchCorrection: false,
      );
      expect(drcNoPitch, isNot(contains('scaletempo2')));
      expect(drcNoPitch, contains('loudnorm'));
      expect(drcNoPitch, contains('dynaudnorm'));
      expect(drcNoPitch, contains('pan=stereo|c0=c1|c1=c0'));
    });

    test('composeMpvAudioFilter & buildAudioOutputProperties return empty af when passthrough is active', () {
      const enhance = PlayerAudioEnhanceState(
        gainPercent: 150,
        nightModeDrc: true,
        voiceBoost: true,
      );
      final eq = FiraAudioEqState.preset(FiraAudioEqPreset.cinema);

      for (final mode in [
        FiraAudioPassthroughMode.all,
        FiraAudioPassthroughMode.dolbyOnly,
        FiraAudioPassthroughMode.dtsOnly,
      ]) {
        final af = MpvProControls.composeMpvAudioFilter(
          enhance,
          includeLoudnorm: true,
          channelMode: FiraAudioChannelMode.leftOnly,
          audioPitchCorrection: true,
          passthroughMode: mode,
          audioEq: eq,
        );
        expect(af, isEmpty, reason: 'mode=${mode.name} must yield empty af');

        final props = MpvEngineConfigurator.buildAudioOutputProperties(
          passthroughMode: mode,
          channelMode: FiraAudioChannelMode.reverseStereo,
          enhance: enhance,
          loudnorm: true,
          audioPitchCorrection: true,
          audioEq: eq,
        );
        expect(props['audio-spdif'], mode.mpvSpdifValue);
        expect(props['af'], isEmpty);
      }

      final settingsProps = const PlayerEngineSettings(
        audioPassthroughMode: FiraAudioPassthroughMode.all,
        audioLoudnorm: true,
        audioNightModeDrc: true,
        audioVoiceBoost: true,
        audioPitchCorrection: false,
      ).copyWith(audioEq: eq).buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(settingsProps['audio-spdif'], 'ac3,eac3,dts,dts-hd,truehd');
      expect(settingsProps['audio-pitch-correction'], 'no');
      expect(settingsProps['af'], isEmpty);
    });

    testWidgets('AudioDrawerTab displays 4-locale passthrough DSP pause pill only when passthrough != off', (
      tester,
    ) async {
      for (final locale in const [
        Locale('en'),
        Locale('zh'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        Locale('ja'),
      ]) {
        await tester.pumpWidget(
          _wrapTestApp(
            SingleChildScrollView(
              child: Builder(
                builder: (ctx) => AudioDrawerTab(
                  copy: PlayerDrawerCopy.of(ctx),
                  tracks: const Tracks(),
                  activeTrack: const Track(),
                  settings: const PlayerEngineSettings(
                    audioPassthroughMode: FiraAudioPassthroughMode.all,
                  ),
                  audioDelaySec: 0,
                  audioEnhance: const PlayerAudioEnhanceState(),
                  onSelectAudioTrack: (_) {},
                  onAudioDelayChanged: (_) {},
                  onSettingsChanged: (_) {},
                  onAudioEnhanceChanged: (_) {},
                ),
              ),
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('drawer_audio_passthrough_dsp_notice')),
          findsOneWidget,
        );
      }

      await tester.pumpWidget(
        _wrapTestApp(
          SingleChildScrollView(
            child: Builder(
              builder: (ctx) => AudioDrawerTab(
                copy: PlayerDrawerCopy.of(ctx),
                tracks: const Tracks(),
                activeTrack: const Track(),
                settings: const PlayerEngineSettings(
                  audioPassthroughMode: FiraAudioPassthroughMode.off,
                ),
                audioDelaySec: 0,
                audioEnhance: const PlayerAudioEnhanceState(),
                onSelectAudioTrack: (_) {},
                onAudioDelayChanged: (_) {},
                onSettingsChanged: (_) {},
                onAudioEnhanceChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('drawer_audio_passthrough_dsp_notice')),
        findsNothing,
      );
    });
  });

  group('2. P1 5-Band Audio Equalizer + Presets', () {
    test('FiraAudioEqState presets compile cleanly to lavfi equalizer filters & persist via PlayerEngineSettings JSON', () {
      final flat = FiraAudioEqState.preset(FiraAudioEqPreset.flat);
      expect(flat.isFlat, isTrue);
      expect(flat.activePreset, FiraAudioEqPreset.flat);
      expect(flat.toLavfiFilters(), isEmpty);

      final cinema = FiraAudioEqState.preset(FiraAudioEqPreset.cinema);
      expect(cinema.isFlat, isFalse);
      expect(cinema.activePreset, FiraAudioEqPreset.cinema);
      final af = MpvProControls.composeMpvAudioFilter(
        const PlayerAudioEnhanceState(),
        audioEq: cinema,
        audioPitchCorrection: true,
        passthroughMode: FiraAudioPassthroughMode.off,
      );
      expect(af, contains('equalizer=f=60:width_type=o:width=1.4:g=4'));
      expect(af, contains('equalizer=f=230:width_type=o:width=1.4:g=2'));
      expect(af, isNot(contains('equalizer=f=910')));
      expect(af, contains('equalizer=f=3600:width_type=o:width=1.4:g=2'));
      expect(af, contains('equalizer=f=14000:width_type=o:width=1.4:g=3'));
      expect(af, contains('scaletempo2=max-speed=8'));

      final clamped = const FiraAudioEqState().withBand(0, 99).withBand(4, -50);
      expect(clamped.band60Hz, 12.0);
      expect(clamped.band14000Hz, -12.0);
      expect(clamped.activePreset, isNull);

      final settings = const PlayerEngineSettings().copyWith(
        audioEq: FiraAudioEqState.preset(FiraAudioEqPreset.dialogue),
      );
      final roundTrip = PlayerEngineSettings.fromJson(settings.toJson());
      expect(roundTrip.audioEq, settings.audioEq);
      expect(roundTrip.audioEq.activePreset, FiraAudioEqPreset.dialogue);
    });

    testWidgets('AudioDrawerTab selects EQ presets and resets back to Flat', (
      tester,
    ) async {
      var currentEq = const FiraAudioEqState();
      await tester.pumpWidget(
        _wrapTestApp(
          StatefulBuilder(
            builder: (ctx, setState) => SingleChildScrollView(
              child: AudioDrawerTab(
                copy: PlayerDrawerCopy.of(ctx),
                tracks: const Tracks(),
                activeTrack: const Track(),
                settings: const PlayerEngineSettings().copyWith(
                  audioEq: currentEq,
                ),
                audioDelaySec: 0,
                audioEnhance: const PlayerAudioEnhanceState(),
                onSelectAudioTrack: (_) {},
                onAudioDelayChanged: (_) {},
                onSettingsChanged: (_) {},
                onAudioEnhanceChanged: (_) {},
                onAudioEqChanged: (next) => setState(() => currentEq = next),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('drawer_audio_eq_section')), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const Key('drawer_audio_eq_preset_bassBoost')),
      );
      await tester.tap(
        find.byKey(const Key('drawer_audio_eq_preset_bassBoost')),
      );
      await tester.pumpAndSettle();
      expect(currentEq, FiraAudioEqState.preset(FiraAudioEqPreset.bassBoost));

      await tester.ensureVisible(
        find.byKey(const Key('drawer_audio_eq_reset')),
      );
      await tester.tap(find.byKey(const Key('drawer_audio_eq_reset')));
      await tester.pumpAndSettle();
      expect(currentEq.isFlat, isTrue);
    });
  });

  group('3. P0/P1 Fira Connect Direct-URI Handoff', () {
    const peer = FiraConnectDevice(
      deviceId: 'tv-living-room',
      name: 'Living Room TV',
      platform: 'android_tv',
      host: '192.168.1.50',
      port: 19450,
      paired: true,
      connected: false,
    );

    testWidgets('CastDeviceSheet sends __fira_cmd__:connect:play_direct when itemId <= 0 && directUri != null', (
      tester,
    ) async {
      final core = _FakePlayerCore()..pairedDevices = const [peer];
      const connectState = ConnectRuntimeState(
        started: true,
        devices: [peer],
      );

      await tester.pumpWidget(
        _wrapTestApp(
          const CastDeviceSheet(
            itemId: 0,
            positionMs: 42000,
            directUri: 'https://jf.example.invalid/stream.m3u8',
            directTitle: 'Direct Anime Ep 1',
            directHeaders: {'Authorization': 'Bearer tok123'},
          ),
          core: core,
          connectState: connectState,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('cast_fira_peer_tv-living-room')));
      await tester.pumpAndSettle();

      expect(core.connectPlayOnCalls, isEmpty);
      final directCall = core.writtenSettings.where(
        (e) => e.$1 == kCmdConnectPlayDirect,
      );
      expect(directCall, hasLength(1));
      final payload = jsonDecode(directCall.first.$2) as Map<String, dynamic>;
      expect(payload['device_id'], 'tv-living-room');
      expect(payload['uri'], 'https://jf.example.invalid/stream.m3u8');
      expect(payload['title'], 'Direct Anime Ep 1');
      expect(payload['position_ms'], 42000);
      expect(payload['headers'], [
        ['Authorization', 'Bearer tok123'],
      ]);
    });

    testWidgets('CastDeviceSheet disables Fira peer rows cleanly when itemId <= 0 and directUri == null', (
      tester,
    ) async {
      final core = _FakePlayerCore()..pairedDevices = const [peer];
      const connectState = ConnectRuntimeState(
        started: true,
        devices: [peer],
      );

      await tester.pumpWidget(
        _wrapTestApp(
          const CastDeviceSheet(itemId: 0, positionMs: 1000),
          core: core,
          connectState: connectState,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('cast_fira_handoff_unavailable_note')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('cast_fira_peer_tv-living-room')));
      await tester.pumpAndSettle();

      expect(core.connectPlayOnCalls, isEmpty);
      expect(
        core.writtenSettings.where((e) => e.$1 == kCmdConnectPlayDirect),
        isEmpty,
      );
    });
  });

  group('4. P1 Subtitle Sidecar Persistence via __fira_cmd__:subtitle:save_sidecar', () {
    testWidgets('PlayerOnlineSubtitleSheet invokes save_sidecar RPC for NAS/Remote streams and shows destination toast', (
      tester,
    ) async {
      final tmpDir = Directory.systemTemp.createTempSync('fira_v056_sub_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final cachedFile = File('${tmpDir.path}${Platform.pathSeparator}dune.zh-cn.srt')
        ..writeAsStringSync('1\n00:00:01,000 --> 00:00:02,000\n沙丘\n');

      final core = _FakePlayerCore();
      Map<String, dynamic>? capturedRpcPayload;
      core.onSetSetting = (key, value) {
        if (key == kCmdSubtitleSaveSidecar) {
          final m = (jsonDecode(value) as Map).cast<String, dynamic>();
          capturedRpcPayload = m;
          final reqId = m['req_id'] as String;
          core.settings['$kCmdResultSubtitlePrefix$reqId'] = jsonEncode({
            'saved_path': cachedFile.path,
            'sidecar_path': 'Movies/Dune.zh-cn.srt',
            'cache_path': cachedFile.path,
            'registered_in_db': true,
          });
        }
      };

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
          }) async => const [
            FiraOnlineSubtitleResult(
              provider: 'subtitlecat',
              id: 'sc-1',
              fileId: 'dune-zh',
              fileName: 'Dune.zh-cn.srt',
              language: 'zh-cn',
              format: 'srt',
              downloadCount: 55,
            ),
          ],
          onDownloadOnlineSubtitle: ({
            required FiraOnlineSubtitleResult subtitle,
            int? saveNextToItemId,
          }) async => FiraOnlineSubtitleDownload(
            provider: subtitle.provider,
            fileId: subtitle.fileId,
            fileName: subtitle.fileName,
            format: subtitle.format,
            contentUtf8: '1\n00:00:01,000 --> 00:00:02,000\n沙丘\n',
          ),
        ),
      );

      final target = const FiraPlaybackTarget(
        itemId: 0,
        itemUid: 'remote:7:Movies/Dune.mkv',
        title: 'Dune',
        uri: 'http://127.0.0.1:49999/stream/tok1',
        viaProxy: true,
        container: 'mkv',
        sizeBytes: 1024,
        resumePositionMs: 0,
        durationMs: 7200000,
      );

      SubtitleTrack? readyTrack;
      await tester.pumpWidget(
        _wrapTestApp(
          PlayerOnlineSubtitleSheet(
            core: core,
            itemId: 0,
            initialTitle: 'Dune',
            target: target,
            onSubtitleReady: (track, _) => readyTrack = track,
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('online_subtitle_dl_dune-zh')));
      await tester.pumpAndSettle();

      expect(capturedRpcPayload, isNotNull);
      expect(capturedRpcPayload!['item_uid'], 'remote:7:Movies/Dune.mkv');
      expect(capturedRpcPayload!['language'], 'zh-cn');
      expect(capturedRpcPayload!['format'], 'srt');
      expect(readyTrack, isNotNull);
      expect(readyTrack!.id, cachedFile.absolute.path);
      expect(
        find.textContaining('Saved next to video & registered in library'),
        findsOneWidget,
      );
    });
  });

  group('5. P1 Trickplay Headers, Direct-Mode Query, LiveThumb Swap & Swipe Preview', () {
    test('createDirectTrickplayLoader queries __fira_query__:trickplay:direct: and preserves httpHeaders', () async {
      final core = _FakePlayerCore();
      core.onQuerySetting = (key) {
        if (!key.startsWith(kQueryTrickplayDirectPrefix)) return null;
        final payload =
            jsonDecode(key.substring(kQueryTrickplayDirectPrefix.length))
                as Map<String, dynamic>;
        expect(payload['source_id'], 9);
        expect(payload['remote_id'], 'jf-item-77');
        expect(payload['position_ms'], 120000);
        return jsonEncode({
          'image_url': 'https://jf.local/Videos/jf-item-77/Trickplay/320/0.jpg',
          'x': 320,
          'y': 180,
          'width': 320,
          'height': 180,
          'index': 12,
          'interval_ms': 10000,
          'http_headers': [
            ['X-Emby-Token', 'secret-token'],
          ],
        });
      };

      final loader = createDirectTrickplayLoader(
        core: core,
        sourceId: 9,
        remoteId: 'jf-item-77',
      );
      final frame = await loader(const Duration(minutes: 2));
      expect(frame, isNotNull);
      expect(
        frame!.imageUrl,
        'https://jf.local/Videos/jf-item-77/Trickplay/320/0.jpg',
      );
      expect(frame.spriteX, 320);
      expect(frame.spriteY, 180);
      expect(frame.spriteW, 320);
      expect(frame.spriteH, 180);
      expect(frame.httpHeaders, {'X-Emby-Token': 'secret-token'});
    });

    testWidgets('PlayerSeekPreviewBubble forwards httpHeaders to Image.network (both direct & sprite crop)', (
      tester,
    ) async {
      const headers = {'Authorization': 'Bearer trick-hdr'};

      await tester.pumpWidget(
        _wrapTestApp(
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlayerSeekPreviewBubble(
                position: Duration(minutes: 1, seconds: 5),
                frame: TrickplayPreviewFrame(
                  position: Duration(minutes: 1, seconds: 5),
                  imageUrl: 'http://127.0.0.1:9/single.jpg',
                  httpHeaders: headers,
                ),
              ),
              PlayerSeekPreviewBubble(
                position: Duration(minutes: 2, seconds: 10),
                frame: TrickplayPreviewFrame(
                  position: Duration(minutes: 2, seconds: 10),
                  imageUrl: 'http://127.0.0.1:9/sprite.jpg',
                  httpHeaders: headers,
                  spriteX: 160,
                  spriteY: 90,
                  spriteW: 160,
                  spriteH: 90,
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump();

      final images = tester.widgetList<Image>(find.byType(Image)).toList();
      expect(images, hasLength(2));
      for (final img in images) {
        final provider = img.image;
        expect(provider, isA<ResizeImage>());
        final inner = (provider as ResizeImage).imageProvider;
        expect(inner, isA<NetworkImage>());
        expect((inner as NetworkImage).headers, headers);
      }
    });

    testWidgets('VideoPlayerAuxOverlays renders compact PlayerSeekPreviewBubble during swipe-to-seek', (
      tester,
    ) async {
      final scrubVN = ValueNotifier<Duration?>(const Duration(minutes: 3, seconds: 15));
      final buffVN = ValueNotifier<bool>(false);
      final posVN = ValueNotifier<Duration>(const Duration(minutes: 3));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 45));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 5));
      final telVN = ValueNotifier<FiraLivePlaybackTelemetry>(
        const FiraLivePlaybackTelemetry(),
      );
      addTearDown(() {
        scrubVN.dispose();
        buffVN.dispose();
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
        telVN.dispose();
      });

      final trickplayCalls = <Duration>[];
      await tester.pumpWidget(
        _wrapTestApp(
          VideoPlayerAuxOverlays(
            topPad: 0,
            target: FiraPlaybackTarget.directFile('/tmp/demo.mkv'),
            bufferingVN: buffVN,
            positionVN: posVN,
            durationVN: durVN,
            bufferVN: bufVN,
            timelineListenable: posVN,
            telemetryVN: telVN,
            locked: false,
            showLockHint: false,
            showStatsHud: false,
            speedBoostActive: false,
            boostSpeed: 2.0,
            speed: 1.0,
            volume: 100.0,
            brightness: 1.0,
            videoWidth: 1920,
            videoHeight: 1080,
            videoParams: const VideoParams(),
            activeTrack: const Track(),
            skipSegments: const [],
            queue: null,
            autoNextSecondsLeft: null,
            dragMode: FiraDragGestureMode.seek,
            seekOrigin: const Duration(minutes: 3),
            scrubPreviewPosListenable: scrubVN,
            chapters: const [
              FiraPlayerChapter(index: 0, title: 'Opening', start: Duration.zero),
              FiraPlayerChapter(
                index: 1,
                title: 'Act I',
                start: Duration(minutes: 2),
              ),
            ],
            onRequestTrickplayFrame: (pos) async {
              trickplayCalls.add(pos);
              return TrickplayPreviewFrame(position: pos);
            },
            onSkipTo: (_) {},
            onPlayNextEpisode: null,
            onCancelAutoNext: () {},
            onToggleStatsHud: () {},
            onUnlockScreen: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('swipe_seek_preview_bubble')),
        findsOneWidget,
      );
      expect(find.text('03:15'), findsOneWidget);
      expect(find.text('+00:15'), findsOneWidget);
      expect(find.text('Act I'), findsOneWidget);
      expect(trickplayCalls, isNotEmpty);
    });

    test('LiveThumbnailPreviewController swaps cleanly when disposed on URI switch', () async {
      final ex1 = _StubThumbExtractor();
      final ex2 = _StubThumbExtractor();
      final c1 = LiveThumbnailPreviewController(
        uri: 'http://127.0.0.1/orig.mkv',
        extractor: ex1,
        debounceDuration: Duration.zero,
      );
      final c2 = LiveThumbnailPreviewController(
        uri: 'http://127.0.0.1/720p.m3u8',
        extractor: ex2,
        debounceDuration: Duration.zero,
      );
      await c1.requestFrame(const Duration(seconds: 10));
      expect(ex1.openedUri, 'http://127.0.0.1/orig.mkv');
      await c1.dispose();
      expect(ex1.disposeCount, 1);

      await c2.requestFrame(const Duration(seconds: 10));
      expect(ex2.openedUri, 'http://127.0.0.1/720p.m3u8');
      await c2.dispose();
      expect(ex2.disposeCount, 1);
    });
  });

  group('6. P1 SyncPlay Server URL Persistence, Copy Toast & Auto-Reconnect', () {
    test('SyncPlayController retries with exponential backoff on transient WS drop and cancels cleanly on leave', () async {
      final transport = _FlakySyncPlayTransport();
      final ctrl = SyncPlayController(
        transport: transport,
        initialReconnectDelay: const Duration(milliseconds: 20),
        maxReconnectDelay: const Duration(milliseconds: 120),
        maxReconnectAttempts: 4,
      );
      addTearDown(ctrl.dispose);

      expect(ctrl.computeReconnectDelay(0), const Duration(milliseconds: 20));
      expect(ctrl.computeReconnectDelay(1), const Duration(milliseconds: 40));
      expect(ctrl.computeReconnectDelay(2), const Duration(milliseconds: 80));
      expect(ctrl.computeReconnectDelay(3), const Duration(milliseconds: 120));

      final ok = await ctrl.joinRoom(
        serverBaseUrl: 'http://127.0.0.1:8080',
        roomCode: 'SYNC56',
      );
      expect(ok, isTrue);
      expect(ctrl.isConnected, isTrue);
      expect(transport.connectCalls, 1);

      // Drop WS with one failed retry before recovery.
      transport.failNextConnects = 1;
      await transport.activeStream!.close();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(ctrl.isConnected, isFalse);
      expect(ctrl.isReconnecting, isTrue);

      // Wait for exponential backoff retries (20ms + 40ms + scheduling margin).
      await Future<void>.delayed(const Duration(milliseconds: 160));
      expect(ctrl.isConnected, isTrue);
      expect(ctrl.isReconnecting, isFalse);
      expect(transport.connectCalls, 3);
      expect(
        transport.sent.where((e) => e['type'] == 'Join').length,
        greaterThanOrEqualTo(2),
      );

      // User leave cancels any further reconnect on close.
      final callsBeforeLeave = transport.connectCalls;
      await ctrl.leaveRoom();
      await transport.activeStream?.close();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(ctrl.isConnected, isFalse);
      expect(ctrl.isReconnecting, isFalse);
      expect(transport.connectCalls, callsBeforeLeave);
    });

    testWidgets('SyncPlaySheet prefills persisted URL, saves on create, and shows toast on Copy Room Code', (
      tester,
    ) async {
      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text']?.toString();
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final core = _FakePlayerCore();
      core.settings[kSyncPlayServerUrlSettingKey] = 'https://saved.node.local';
      final transport = _FlakySyncPlayTransport();
      final ctrl = SyncPlayController(transport: transport);
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        _wrapTestApp(
          SyncPlaySheet(
            controller: ctrl,
            mediaId: 'movie-1',
            title: 'Interstellar',
            core: core,
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      final field = tester.widget<TextField>(
        find.byKey(const Key('syncplay_server_url_field')),
      );
      expect(field.controller!.text, 'https://saved.node.local');

      await tester.enterText(
        find.byKey(const Key('syncplay_server_url_field')),
        'https://next.node.local',
      );
      await tester.tap(find.text('Create Room'));
      await tester.pumpAndSettle();

      expect(
        core.settings[kSyncPlayServerUrlSettingKey],
        'https://next.node.local',
      );
      expect(find.text('SYNC56'), findsOneWidget);

      await tester.tap(find.byKey(const Key('syncplay_copy_code_btn')));
      await tester.pumpAndSettle();
      expect(copiedText, 'SYNC56');
      expect(find.textContaining('Room code copied: SYNC56'), findsOneWidget);
    });
  });

  group('7. P0 Auto-Clean Watched Threshold & Trigger', () {
    test('hasCrossedWatchedThreshold matches 92% threshold and triggerAutoCleanWatchedIfEnabled respects setting', () async {
      expect(
        hasCrossedWatchedThreshold(positionMs: 0, durationMs: 100000),
        isFalse,
      );
      expect(
        hasCrossedWatchedThreshold(positionMs: 91999, durationMs: 100000),
        isFalse,
      );
      expect(
        hasCrossedWatchedThreshold(positionMs: 92000, durationMs: 100000),
        isTrue,
      );
      expect(
        hasCrossedWatchedThreshold(positionMs: 100000, durationMs: 100000),
        isTrue,
      );
      expect(
        hasCrossedWatchedThreshold(positionMs: 5000, durationMs: 0),
        isFalse,
      );

      final core = _FakePlayerCore();
      core.settings['offline.auto_clean_watched'] = 'false';
      await triggerAutoCleanWatchedIfEnabled(core);
      expect(core.autoCleanWatchedCalls, 0);

      core.settings['offline.auto_clean_watched'] = 'true';
      await triggerAutoCleanWatchedIfEnabled(core);
      expect(core.autoCleanWatchedCalls, 1);
    });
  });

  group('8. P2 Explicit Skip-Marker Callbacks (No Static Global Hack)', () {
    testWidgets('PlayerUnifiedDrawer wires explicit onMarkIntroHere / onMarkOutroHere without static globals', (
      tester,
    ) async {
      var introMarked = 0;
      var outroMarked = 0;

      await tester.pumpWidget(
        _wrapTestApp(
          SizedBox(
            height: 760,
            child: PlayerUnifiedDrawer(
              initialTab: PlayerDrawerTab.playback,
              settings: const PlayerEngineSettings(),
              speed: 1.0,
              onMarkIntroHere: () => introMarked++,
              onMarkOutroHere: () => outroMarked++,
              onSettingsChanged: (_) {},
              onSelectSpeed: (_) {},
              onSetPointA: () {},
              onSetPointB: () {},
              onClearAb: () {},
              onSeriesSkipChanged: (_) {},
              onVideoZoomChanged: (_) {},
              onVideoFitChanged: (_) {},
              onShaderPresetChanged: (_) {},
              onShaderOnlySub4kChanged: (_) {},
              onSelectAudioTrack: (_) {},
              onAudioDelayChanged: (_) {},
              onAudioEnhanceChanged: (_) {},
              onSelectSubtitleTrack: (_) {},
              onSubDelayChanged: (_) {},
              onSubtitleStyleChanged: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('drawer_mark_intro_here_btn')),
      );
      await tester.tap(find.byKey(const Key('drawer_mark_intro_here_btn')));
      await tester.ensureVisible(
        find.byKey(const Key('drawer_mark_outro_here_btn')),
      );
      await tester.tap(find.byKey(const Key('drawer_mark_outro_here_btn')));
      await tester.pumpAndSettle();

      expect(introMarked, 1);
      expect(outroMarked, 1);

      // Verify the legacy static mutable global hack no longer exists anywhere in player code.
      final playerDir = Directory('lib/src/features/player');
      for (final entity in playerDir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        expect(
          entity.readAsStringSync(),
          isNot(contains('PlayerDrawerSkipMarkBinding')),
          reason: '${entity.path} must not reference PlayerDrawerSkipMarkBinding',
        );
      }
    });
  });
}
