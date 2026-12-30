import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_player_bridge_ext.dart';
import 'package:fira_player/src/features/library/fix_match_dialog.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/player/disc_menu_interactive_layer.dart';
import 'package:fira_player/src/features/player/playback_backend_resolver.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_online_subtitle_sheet.dart';
import 'package:fira_player/src/features/player/player_subtitle_lifecycle.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:fira_player/src/features/player/video_player_page.dart';
import 'package:fira_player/src/features/sources/bluray_folder_opener.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _TestCore extends FiraCoreService with FiraLibraryBridgeHooks {
  _TestCore()
    : super(
        nativeInitializer: () =>
            Future<int>.error(StateError('offline test stub')),
      );

  final Map<String, String> settings = <String, String>{};
  final List<String> callLog = <String>[];
  FiraPlaybackTarget? playbackTarget;
  List<FiraSearchEnrichCandidate> searchResults = const [];
  FiraApplyEnrichResult? applyResult;

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
    callLog.add('setSetting:$key=$value');
  }

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async =>
      playbackTarget;

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 200,
  }) async => const [];

  @override
  Future<List<FiraSearchEnrichCandidate>>? onSearchEnrichCandidates(
    String query, {
    int? year,
    String? kind,
    String? provider,
    int limit = 15,
  }) => Future.value(searchResults);

  @override
  Future<FiraApplyEnrichResult>? onApplyEnrichCandidate(
    int itemId, {
    required String provider,
    required String externalId,
    String? targetKind,
    bool applyToSeries = true,
    bool writeNfo = false,
  }) async {
    callLog.add('applyEnrich:$itemId:$provider:$externalId:writeNfo=$writeNfo');
    return applyResult ??
        FiraApplyEnrichResult(
          itemId: itemId,
          title: 'Matched Title',
          mediaKind: targetKind ?? 'movie',
          episodesUpdated: 0,
          nfoWritten: writeNfo,
        );
  }
}

class _FakeSubtitlePlayer extends Fake implements Player {
  _FakeSubtitlePlayer({this.existingTracks = const Tracks()});

  final Tracks existingTracks;
  final List<SubtitleTrack> selectedSubtitles = <SubtitleTrack>[];

  @override
  PlatformPlayer? get platform => null;

  @override
  PlayerState get state => PlayerState(tracks: existingTracks);

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    selectedSubtitles.add(track);
  }
}

Widget _wrapApp(
  Widget child, {
  FiraCoreService? core,
  Locale locale = const Locale('zh'),
}) {
  return ProviderScope(
    overrides: [if (core != null) firaCoreProvider.overrideWithValue(core)],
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

const _sampleMovie = FiraMediaItem(
  id: 101,
  uid: 'movie:101',
  kind: 'movie',
  title: 'Dune: Part Two',
  originalTitle: 'Dune: Part Two',
  year: 2024,
  overview: 'Paul Atreides unites with the Fremen.',
  rating: 8.6,
  durationMs: 9960000,
  resolutionBadge: '4K',
  hdrBadge: 'DV',
  videoCodec: 'hevc',
  positionMs: 1200000,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

const _sampleMovieDetail = FiraMediaDetail(
  summary: _sampleMovie,
  container: 'mkv',
  fileSize: 12000000000,
  streams: [
    FiraMediaStream(
      index: 0,
      kind: 'video',
      codec: 'hevc',
      width: 3840,
      height: 2160,
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 1,
      kind: 'audio',
      codec: 'truehd',
      language: 'eng',
      channels: 8,
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 2,
      kind: 'subtitle',
      codec: 'hdmv_pgs_subtitle',
      language: 'eng',
      title: 'English PGS',
      isDefault: true,
      isForced: false,
      isExternal: false,
    ),
    FiraMediaStream(
      index: 3,
      kind: 'subtitle',
      codec: 'subrip',
      language: 'zho',
      title: 'Chinese SRT',
      isDefault: false,
      isForced: false,
      isExternal: false,
    ),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Bug 1.1 — MediaDetailPage Play/Start Over does not force embedded sub #0', () {
    testWidgets(
      'untouched audio/subtitle chips pass null initial indices on Play and Start Over',
      (tester) async {
        final core = _TestCore()
          ..playbackTarget = const FiraPlaybackTarget(
            itemId: 101,
            itemUid: 'movie:101',
            title: 'Dune: Part Two',
            uri: '/movies/dune2.mkv',
            viaProxy: false,
            container: 'mkv',
            sizeBytes: 12000000000,
            resumePositionMs: 1200000,
            durationMs: 9960000,
          );
        final launched = <VideoPlayerPage>[];

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          _wrapApp(
            MediaDetailPage(
              initialItem: _sampleMovie,
              initialDetail: _sampleMovieDetail,
              onLaunchPlayerForTest: launched.add,
            ),
            core: core,
            locale: const Locale('en'),
          ),
        );
        await tester.pumpAndSettle();

        // Direct Play without touching chips -> null initial indices (allows auto-load of downloaded/sidecar subs)
        await tester.tap(find.byKey(const Key('detail_primary_play_cta')));
        await tester.pumpAndSettle();
        expect(launched, hasLength(1));
        expect(launched.last.initialAudioIndex, isNull);
        expect(launched.last.initialSubtitleIndex, isNull);
        expect(launched.last.startFromBeginning, isFalse);

        // Start Over without touching chips -> still null initial indices
        await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('detail_start_over_btn')));
        await tester.pumpAndSettle();
        expect(launched, hasLength(2));
        expect(launched.last.initialAudioIndex, isNull);
        expect(launched.last.initialSubtitleIndex, isNull);
        expect(launched.last.startFromBeginning, isTrue);

        // Once user explicitly taps subtitle chip, initialSubtitleIndex is forwarded
        await tester.tap(find.byKey(const Key('preplay_sub_chip')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('detail_primary_play_cta')));
        await tester.pumpAndSettle();
        expect(launched, hasLength(3));
        expect(launched.last.initialAudioIndex, isNull);
        expect(launched.last.initialSubtitleIndex, 1);
      },
    );
  });

  group('Bug 1.2 & 1.3 — Deterministic FNV-1a, local sidecar persistence, timeout & dedup', () {
    test('stableFnv1a64Hex and buildOpticalDiscItemUid are deterministic across runs', () {
      expect(stableFnv1a64Hex(''), 'cbf29ce484222325');
      expect(stableFnv1a64Hex('a'), 'af63dc4c8601ec8c');

      final winUid = buildOpticalDiscItemUid(
        discPath: r'D:\Movies\Akira (1988) BDMV',
        kind: OpticalDiscKind.bluray,
        playlistId: 800,
      );
      final posixUid = buildOpticalDiscItemUid(
        discPath: 'D:/Movies/Akira (1988) BDMV',
        kind: OpticalDiscKind.bluray,
        playlistId: 800,
      );
      expect(winUid, equals(posixUid));
      expect(winUid, matches(RegExp(r'^bdmv:[0-9a-f]{16}:800$')));

      final isoUid = buildOpticalDiscItemUid(
        discPath: '/mnt/nas/Movie.iso',
        kind: OpticalDiscKind.bluray,
      );
      expect(isoUid, matches(RegExp(r'^disc:bluray:[0-9a-f]{16}$')));
    });

    test(
      'materializeOnlineSubtitleTrack saves <video_stem>.<lang>.<ext> next to local video AND deterministic cache for itemId==0',
      () async {
        final movieDir = Directory.systemTemp.createTempSync('fira_local_mv_');
        final cacheBase = Directory.systemTemp.createTempSync('fira_sub_cache_');
        addTearDown(() {
          movieDir.deleteSync(recursive: true);
          cacheBase.deleteSync(recursive: true);
        });

        final videoFile = File(
          '${movieDir.path}${Platform.pathSeparator}Blade Runner 2049.mkv',
        )..writeAsBytesSync(const [0, 1, 2, 3]);
        const itemUid = 'local:blade-runner-2049';

        const download = FiraOnlineSubtitleDownload(
          provider: 'subtitlecat',
          fileId: 'sc-2049',
          fileName: 'Blade.Runner.2049.zh-cn.srt',
          format: 'srt',
          contentUtf8: '1\n00:00:01,000 --> 00:00:03,000\n银翼杀手 2049\n',
        );

        final track = await materializeOnlineSubtitleTrack(
          download,
          language: 'zh-cn',
          itemId: 0,
          itemUid: itemUid,
          mediaUri: videoFile.path,
          viaProxy: false,
          cacheDirOverride: cacheBase,
        );

        final expectedSidecar = File(
          '${movieDir.path}${Platform.pathSeparator}Blade Runner 2049.zh-cn.srt',
        );
        expect(expectedSidecar.existsSync(), isTrue);
        expect(track.uri, isTrue);
        expect(track.id, equals(expectedSidecar.absolute.path));

        // Deterministic cache fallback ALSO exists and is discoverable via scanCachedFilesForItem
        final subCacheDir = Directory(
          '${cacheBase.path}${Platform.pathSeparator}fira_downloaded_subs',
        );
        final cached = DownloadedSubtitleStore.scanCachedFilesForItem(
          itemId: 0,
          itemUid: itemUid,
          mediaUri: videoFile.path,
          directories: [subCacheDir],
        );
        expect(cached, hasLength(1));
        final expectedPrefix = DownloadedSubtitleStore.stableCacheKeyForTarget(
          itemId: 0,
          itemUid: itemUid,
        );
        expect(expectedPrefix, matches(RegExp(r'^uid_[0-9a-f]{16}$')));
        expect(cached.first.title, startsWith('${expectedPrefix}_'));

        // Reopen discovery finds both the cached fallback and local sidecar
        final core = _TestCore();
        final discovered = await DownloadedSubtitleStore.discoverAllForTarget(
          core: core,
          target: FiraPlaybackTarget(
            itemId: 0,
            itemUid: itemUid,
            title: 'Blade Runner 2049',
            uri: videoFile.path,
            viaProxy: false,
            container: 'mkv',
            sizeBytes: 4,
            resumePositionMs: 0,
            durationMs: 9000000,
          ),
          extraCacheDirs: [subCacheDir],
        );
        expect(discovered.downloaded, isNotEmpty);
        expect(discovered.sidecarsAndTarget, isNotEmpty);
        expect(
          discovered.sidecarsAndTarget.first.uri,
          equals(expectedSidecar.absolute.path),
        );
      },
    );

    test(
      'materializeOnlineSubtitleTrack saves BDMV sidecar into disc root folder instead of inside BDMV/',
      () async {
        final base = Directory.systemTemp.createTempSync('fira_bdmv_sub_');
        final cacheBase = Directory.systemTemp.createTempSync('fira_bdmv_cache_');
        addTearDown(() {
          base.deleteSync(recursive: true);
          cacheBase.deleteSync(recursive: true);
        });

        final discRoot = Directory(
          '${base.path}${Platform.pathSeparator}Interstellar_UHD',
        )..createSync(recursive: true);
        final streamDir = Directory(
          '${discRoot.path}${Platform.pathSeparator}BDMV${Platform.pathSeparator}STREAM',
        )..createSync(recursive: true);
        final clip = File(
          '${streamDir.path}${Platform.pathSeparator}00001.m2ts',
        )..writeAsBytesSync(const [1, 2, 3]);

        const download = FiraOnlineSubtitleDownload(
          provider: 'shooter',
          fileId: 'sh-1',
          fileName: 'Interstellar.zh-cn.srt',
          format: 'srt',
          contentUtf8: '1\n00:00:01,000 --> 00:00:03,000\n星际穿越\n',
        );

        final track = await materializeOnlineSubtitleTrack(
          download,
          language: 'zh-cn',
          itemId: 0,
          itemUid: buildOpticalDiscItemUid(
            discPath: discRoot.path,
            kind: OpticalDiscKind.bluray,
            playlistId: 800,
          ),
          mediaUri: clip.path,
          viaProxy: false,
          cacheDirOverride: cacheBase,
        );

        final expectedDiscSidecar = File(
          '${discRoot.path}${Platform.pathSeparator}Interstellar_UHD.zh-cn.srt',
        );
        expect(expectedDiscSidecar.existsSync(), isTrue);
        expect(track.id, equals(expectedDiscSidecar.absolute.path));
      },
    );

    testWidgets(
      'PlayerOnlineSubtitleSheet saves sidecar next to unindexed itemId==0 local video and auto-mounts on reopen',
      (tester) async {
        final movieDir = Directory.systemTemp.createTempSync('fira_sheet_mv_');
        addTearDown(() => movieDir.deleteSync(recursive: true));
        final videoFile = File(
          '${movieDir.path}${Platform.pathSeparator}Arrival.mkv',
        )..writeAsBytesSync(const [9, 8, 7]);
        final target = FiraPlaybackTarget(
          itemId: 0,
          itemUid: 'local:${stableFnv1a64Hex(videoFile.path)}',
          title: 'Arrival',
          uri: videoFile.path,
          viaProxy: false,
          container: 'mkv',
          sizeBytes: 3,
          resumePositionMs: 0,
          durationMs: 7000000,
        );

        final core = _TestCore();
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
                id: 'sc-arr',
                fileId: 'arr-zh',
                fileName: 'Arrival.2016.zh-cn.srt',
                language: 'zh-cn',
                format: 'srt',
                downloadCount: 88,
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
              contentUtf8: '1\n00:00:02,000 --> 00:00:04,000\n降临\n',
              savedPath: null, // itemId == 0 -> Rust returns null savedPath
            ),
          ),
        );

        String? mountedPath;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: PlayerOnlineSubtitleSheet(
                core: core,
                itemId: 0,
                initialTitle: 'Arrival',
                target: target,
                onSubtitleReady: (_, _) {},
                onSubtitleMount: (track, savedPath, source, dl) async {
                  mountedPath = track.uri ? track.id : savedPath;
                  await DownloadedSubtitleStore.recordDownloaded(
                    core,
                    itemId: target.itemId,
                    itemUid: target.itemUid,
                    record: FiraDownloadedSubtitleRecord(
                      path: mountedPath!,
                      title: track.title ?? dl.fileName,
                      language: source.language,
                      format: dl.format,
                      provider: dl.provider,
                      downloadedAtMs: 1700000000000,
                    ),
                  );
                },
              ),
            ),
            core: core,
            locale: const Locale('en'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('online_subtitle_dl_arr-zh')));
        await tester.pumpAndSettle();

        final expectedSidecar = File(
          '${movieDir.path}${Platform.pathSeparator}Arrival.zh-cn.srt',
        );
        expect(expectedSidecar.existsSync(), isTrue);
        expect(mountedPath, equals(expectedSidecar.absolute.path));

        // Reopen discovers the persisted record & auto-selects it cleanly
        final reopened = await DownloadedSubtitleStore.discoverAllForTarget(
          core: core,
          target: target,
          extraCacheDirs: const [],
        );
        final candidate = selectAutoMountSubtitleCandidate(
          downloadedSubtitles: reopened.downloaded,
          sidecarsAndTargetSubtitles: reopened.sidecarsAndTarget,
          engineSettings: const PlayerEngineSettings(),
        );
        expect(candidate, isNotNull);
        expect(candidate!.id, equals(expectedSidecar.absolute.path));
      },
    );

    test(
      'resolvePersistentSubtitlesDir uses generous 5s timeout and avoids premature temp-dir fallback',
      () async {
        expect(
          DownloadedSubtitleStore.persistentDirTimeout,
          equals(const Duration(seconds: 5)),
        );
        final supportBase = Directory.systemTemp.createTempSync('fira_sup_');
        final tempBase = Directory.systemTemp.createTempSync('fira_tmp_');
        addTearDown(() {
          supportBase.deleteSync(recursive: true);
          tempBase.deleteSync(recursive: true);
        });

        // Simulate a 650ms support-dir resolution (which the old 500ms timeout dropped!)
        final resolved =
            await DownloadedSubtitleStore.resolvePersistentSubtitlesDir(
              supportDirResolver: () async {
                await Future<void>.delayed(const Duration(milliseconds: 650));
                return supportBase;
              },
              tempDirResolver: () async => tempBase,
            );
        expect(resolved.path, startsWith(supportBase.path));
        expect(resolved.existsSync(), isTrue);
      },
    );

    test(
      'mountSubtitleTrackOnPlayer selects existing numeric sid instead of duplicate sub-add',
      () async {
        final tmpDir = Directory.systemTemp.createTempSync('fira_dedup_sub_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));
        final subFile = File(
          '${tmpDir.path}${Platform.pathSeparator}Interstellar.zh-cn.srt',
        )..writeAsStringSync('1\n00:00:01,000 --> 00:00:03,000\n星际穿越\n');

        const existingNumericTrack = SubtitleTrack(
          '4',
          'Interstellar.zh-cn.srt',
          'zh-cn',
          codec: 'subrip',
        );
        final player = _FakeSubtitlePlayer(
          existingTracks: const Tracks(
            subtitle: [
              SubtitleTrack('1', 'English', 'eng', codec: 'hdmv_pgs_subtitle'),
              existingNumericTrack,
            ],
          ),
        );
        final props = <String, String>{};

        final mounted = await mountSubtitleTrackOnPlayer(
          player: player,
          track: SubtitleTrack.uri(
            subFile.path,
            title: 'Interstellar.zh-cn.srt',
            language: 'zh-cn',
          ),
          subtitleStyle: const SubtitleStyleConfig(),
          propertySetterOverride: (k, v) async => props[k] = v,
        );

        expect(mounted.uri, isFalse);
        expect(mounted.id, '4');
        expect(player.selectedSubtitles, hasLength(1));
        expect(player.selectedSubtitles.single.uri, isFalse);
        expect(player.selectedSubtitles.single.id, '4');
        expect(props['sub-visibility'], 'yes');
      },
    );

    test(
      'ensureLocalSubtitleUtf8Path accepts both plain path and JSON {"path": "..."} cleanly',
      () async {
        final tmpDir = Directory.systemTemp.createTempSync('fira_utf8_sub_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));
        final orig = File('${tmpDir.path}${Platform.pathSeparator}gbk.srt')
          ..writeAsStringSync('1\n00:00:01,000 --> 00:00:02,000\nraw\n');
        final transcoded = File(
          '${tmpDir.path}${Platform.pathSeparator}gbk.utf8.srt',
        )..writeAsStringSync('1\n00:00:01,000 --> 00:00:02,000\n你好\n');

        final plainResult = await ensureLocalSubtitleUtf8Path(
          orig.path,
          settingLookup: (_) async => transcoded.path,
        );
        expect(plainResult, equals(transcoded.absolute.path));

        final jsonResult = await ensureLocalSubtitleUtf8Path(
          orig.path,
          settingLookup: (_) async => jsonEncode({'path': transcoded.path}),
        );
        expect(jsonResult, equals(transcoded.absolute.path));

        final malformedFallback = await ensureLocalSubtitleUtf8Path(
          orig.path,
          settingLookup: (_) async => '{"unexpected": true}',
        );
        expect(malformedFallback, equals(orig.absolute.path));
      },
    );
  });

  group('Bug 2 — Blu-ray & HDR subtitle-select black screen guards', () {
    test('isOpticalDiscTarget treats m2ts/vob/bdmv/iso proxy streams as optical disc', () {
      expect(
        FiraPlaybackBackendResolver.isOpticalDiscTarget(
          uri: 'http://127.0.0.1:49152/stream/00800.m2ts',
          container: 'm2ts',
        ),
        isTrue,
      );
      expect(
        FiraPlaybackBackendResolver.isOpticalDiscTarget(
          uri: 'http://127.0.0.1:49152/stream/concat_main',
          container: 'm2ts',
        ),
        isTrue,
      );
      expect(
        FiraPlaybackBackendResolver.isOpticalDiscTarget(
          uri: 'http://127.0.0.1:49152/stream/vts_01_1.vob',
        ),
        isTrue,
      );
      expect(
        FiraPlaybackBackendResolver.isOpticalDiscTarget(
          uri: '/mnt/nas/Movie/BDMV/STREAM/00001.m2ts',
        ),
        isTrue,
      );
      expect(
        FiraPlaybackBackendResolver.isOpticalDiscTarget(
          uri: '/mnt/nas/Movie.iso',
          container: 'iso',
        ),
        isTrue,
      );
      expect(
        FiraPlaybackBackendResolver.isOpticalDiscTarget(
          uri: 'http://127.0.0.1:49152/stream/movie.mkv',
          container: 'mkv',
        ),
        isFalse,
      );

      // Android auto kernel keeps HDR Blu-ray M2TS proxy streams on libmpvTexture
      final kernel = FiraPlaybackBackendResolver.resolveInitialKernel(
        mode: FiraPlaybackBackendMode.auto,
        isAndroid: true,
        isDesktop: false,
        title: 'Dune 2021 4K HDR10 BluRay',
        uri: 'http://127.0.0.1:49152/stream/00800.m2ts',
        container: 'm2ts',
        hasHdrOrDvHint: true,
      );
      expect(kernel, FiraActivePlaybackKernel.libmpvTexture);
    });

    test('shouldRunInitialVideoStreamProbe fires only once on initial video probe, never on sub-add', () {
      final subtitleOnly = Tracks(
        subtitle: [
          SubtitleTrack.auto(),
          const SubtitleTrack('1', 'Chinese', 'zho'),
        ],
      );
      final withVideo = Tracks(
        video: [VideoTrack.auto(), const VideoTrack('1', 'HEVC', 'und')],
        subtitle: [const SubtitleTrack('1', 'English PGS', 'eng')],
      );
      final afterSubAdd = Tracks(
        video: [VideoTrack.auto(), const VideoTrack('1', 'HEVC', 'und')],
        subtitle: [
          const SubtitleTrack('1', 'English PGS', 'eng'),
          const SubtitleTrack('2', 'Chinese.srt', 'zh-cn'),
        ],
      );

      expect(
        shouldRunInitialVideoStreamProbe(
          alreadyProbed: false,
          tracks: subtitleOnly,
        ),
        isFalse,
      );
      expect(
        shouldRunInitialVideoStreamProbe(
          alreadyProbed: false,
          tracks: withVideo,
        ),
        isTrue,
      );
      expect(
        shouldRunInitialVideoStreamProbe(
          alreadyProbed: true,
          tracks: afterSubAdd,
        ),
        isFalse,
      );
    });

    test('player_engine sets target-colorspace-hint=yes ONLY for passthrough and keeps blend-subtitles=no', () {
      for (final profile in FiraRenderProfile.values) {
        final toneMapped = PlayerEngineSettings(
          renderProfile: profile,
          hdrToneMapping: FiraHdrToneMapping.bt2446a,
        ).buildMpvProperties(
          isWindows: true,
          isAndroid: false,
          isMacOS: false,
          isIOS: false,
          isLinux: false,
        );
        expect(toneMapped['target-colorspace-hint'], 'no');
        expect(toneMapped['blend-subtitles'], 'no');
      }

      final passthrough = const PlayerEngineSettings(
        renderProfile: FiraRenderProfile.cinema,
        hdrToneMapping: FiraHdrToneMapping.passthrough,
      ).buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(passthrough['target-colorspace-hint'], 'yes');
      expect(passthrough['blend-subtitles'], 'no');
    });
  });

  group('Fix Match UI — Manual Overwrite Opt-In Toggle (#238)', () {
    testWidgets(
      'defaults strictly to false (does not send overwrite cmd) and sends __fira_cmd__:enrich:set_manual_overwrite_next=1 only when opted in',
      (tester) async {
        final core = _TestCore()
          ..searchResults = const [
            FiraSearchEnrichCandidate(
              provider: 'tmdb',
              providerId: '693134',
              mediaKind: 'movie',
              title: 'Dune: Part Two',
              year: 2024,
              confidence: 0.98,
            ),
          ];

        FixMatchResult? result;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: FilledButton(
                    key: const Key('open_fix_match'),
                    onPressed: () async {
                      result = await showFixMatchDialog(
                        ctx,
                        item: _sampleMovie,
                        autoSearchOnOpen: true,
                      );
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
            core: core,
            locale: const Locale('zh'),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Open dialog and bind with default toggle (strictly false)
        await tester.tap(find.byKey(const Key('open_fix_match')));
        await tester.pumpAndSettle();

        final toggleFinder = find.byKey(
          const Key('fix_match_overwrite_local_toggle'),
        );
        expect(toggleFinder, findsOneWidget);
        expect(find.text('覆写本地 NFO 与本地图片'), findsOneWidget);
        final checkboxBefore = tester.widget<Checkbox>(
          find.descendant(of: toggleFinder, matching: find.byType(Checkbox)),
        );
        expect(checkboxBefore.value, isFalse);

        await tester.tap(find.byKey(const Key('fix_match_apply_tmdb_693134')));
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.overwriteLocal, isFalse);
        expect(core.settings.containsKey(kManualOverwriteNextSettingKey), isFalse);
        expect(core.callLog, ['applyEnrich:101:tmdb:693134:writeNfo=false']);

        // 2. Open dialog again, explicitly opt in to overwrite, and bind
        core.callLog.clear();
        await tester.tap(find.byKey(const Key('open_fix_match')));
        await tester.pumpAndSettle();

        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        final checkboxAfter = tester.widget<Checkbox>(
          find.descendant(of: toggleFinder, matching: find.byType(Checkbox)),
        );
        expect(checkboxAfter.value, isTrue);

        await tester.tap(find.byKey(const Key('fix_match_apply_tmdb_693134')));
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.overwriteLocal, isTrue);
        expect(core.settings[kManualOverwriteNextSettingKey], '1');
        // Must signal manual overwrite BEFORE calling applyEnrichCandidate
        expect(core.callLog, [
          'setSetting:$kManualOverwriteNextSettingKey=1',
          'applyEnrich:101:tmdb:693134:writeNfo=false',
        ]);

        // 3. Direct ID tab also respects opt-in overwrite toggle (strictly false by default)
        core.callLog.clear();
        core.settings.clear();
        await tester.tap(find.byKey(const Key('open_fix_match')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('fix_match_mode_id')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('fix_match_id_field')),
          'tmdb:693134',
        );
        await tester.pumpAndSettle();
        await tester.tap(toggleFinder);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('fix_match_bind_id_btn')));
        await tester.pumpAndSettle();

        expect(result, isNotNull);
        expect(result!.overwriteLocal, isTrue);
        expect(core.callLog, [
          'setSetting:$kManualOverwriteNextSettingKey=1',
          'applyEnrich:101:tmdb:693134:writeNfo=false',
        ]);
      },
    );
  });
}
