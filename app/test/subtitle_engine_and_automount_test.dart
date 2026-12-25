import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_player_bridge_ext.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_online_subtitle_sheet.dart';
import 'package:fira_player/src/features/player/player_session_helpers.dart';
import 'package:fira_player/src/features/player/player_subtitle_lifecycle.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _InMemorySettingsCore extends FiraCoreService {
  _InMemorySettingsCore()
    : super(
        nativeInitializer: () =>
            Future<int>.error(StateError('offline test stub')),
      );

  final Map<String, String> settings = <String, String>{};

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }
}

class _RecordingSubtitlePlayer extends Fake implements Player {
  final List<SubtitleTrack> selectedSubtitles = <SubtitleTrack>[];
  final List<AudioTrack> selectedAudios = <AudioTrack>[];
  final List<String> events = <String>[];

  @override
  PlatformPlayer? get platform => null;

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    events.add('open(play:$play)');
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    selectedSubtitles.add(track);
    events.add('setSubtitleTrack:${track.id}');
  }

  @override
  Future<void> setAudioTrack(AudioTrack track) async {
    selectedAudios.add(track);
    events.add('setAudioTrack:${track.id}');
  }
}

Widget _wrapSheet(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    theme: firaDarkTheme(),
    home: Scaffold(body: child),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Bug A & B — SubtitleStyleConfig calibration, clamping & libmpv properties', () {
    test('defaults use calibrated font size, safe scale, sub-visibility=yes & safe ASS flags', () {
      const def = SubtitleStyleConfig();
      expect(def.fontSize, 38.0);
      expect(def.subScale, 1.0);
      expect(def.assOverride, SubtitleAssOverrideMode.no);

      final props = def.toMpvProperties();
      expect(props['sub-font-size'], '38');
      expect(props['sub-scale'], '1.00');
      expect(props['sub-visibility'], 'yes');
      expect(props['sub-scale-by-window'], 'yes');
      expect(props['sub-ass-scale-with-window'], 'no');
      expect(props['sub-scale-signs'], 'no');
      expect(props['sub-use-margins'], 'yes');
      expect(props['sub-ass-override'], 'no');
      expect(props.containsKey('sub-delay'), isFalse);
    });

    test('sanitizes extreme/corrupted persisted JSON and prevents fontSize * subScale blowup', () {
      final extreme = SubtitleStyleConfig.fromJson(const {
        'fontSize': 420.0,
        'subScale': 15.0,
        'outlineWidth': 99.0,
        'shadowOffset': -12.0,
        'bgOpacity': 4.5,
        'verticalPos': 250,
      });

      expect(extreme.fontSize, SubtitleStyleConfig.maxFontSize);
      expect(extreme.subScale, SubtitleStyleConfig.maxSubScale);
      expect(extreme.outlineWidth, 5.0);
      expect(extreme.shadowOffset, 0.0);
      expect(extreme.bgOpacity, 0.8);
      expect(extreme.verticalPos, 100);

      // Even at maximum fontSize (64) + maximum subScale (1.8), effective product
      // sent to libmpv MUST stay capped so subtitles NEVER fill the whole screen.
      final props = extreme.toMpvProperties();
      final sentFont = int.parse(props['sub-font-size']!);
      final sentScale = double.parse(props['sub-scale']!);
      expect(sentScale, closeTo(1.8, 0.001));
      expect(sentFont * sentScale, lessThanOrEqualTo(70.0));

      // NaN / Infinity / negative values fall back cleanly to sane bounds.
      final corrupted = SubtitleStyleConfig.fromJson({
        'fontSize': double.nan,
        'subScale': double.infinity,
        'verticalPos': -99,
      });
      expect(corrupted.fontSize, SubtitleStyleConfig.defaultFontSize);
      expect(corrupted.subScale, SubtitleStyleConfig.defaultSubScale);
      expect(corrupted.verticalPos, 75);
    });

    test('PlayerEngineSettings exports sub-visibility=yes & calibrated scaling properties', () {
      const settings = PlayerEngineSettings();
      final props = settings.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(props['sub-visibility'], 'yes');
      expect(props['secondary-sub-visibility'], 'yes');
      expect(props['sub-font-size'], '38');
      expect(props['sub-scale'], '1.00');
      expect(props['sub-scale-by-window'], 'yes');
      expect(props['sub-ass-scale-with-window'], 'no');
      expect(props['sub-scale-signs'], 'no');
      expect(props['sub-use-margins'], 'yes');
      expect(props['sub-ass-override'], 'no');
    });

    test('Video widget uses SubtitleViewConfiguration(visible: false) for single libmpv path', () {
      final src = File(
        'lib/src/features/player/video_player_page_platform.dart',
      ).readAsStringSync();
      expect(src, contains('SubtitleViewConfiguration('));
      expect(src, contains('visible: false'));
    });

    test('sanitizeAssSubtitleContent injects PlayResX/PlayResY when missing with HD font size', () {
      const brokenAss = '''
[Script Info]
Title: Missing PlayRes
ScriptType: v4.00+

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour
Style: Default,Noto Sans CJK SC,52,&H00FFFFFF

[Events]
Dialogue: 0,0:00:01.00,0:00:04.00,Default,,0,0,0,,测试字幕
''';
      final fixed = sanitizeAssSubtitleContent(brokenAss);
      expect(fixed, contains('PlayResX: 1920'));
      expect(fixed, contains('PlayResY: 1080'));

      // Already valid ASS script must stay completely untouched.
      const validAss = '''
[Script Info]
PlayResX: 1280
PlayResY: 720
[V4+ Styles]
Style: Default,Arial,48,&H00FFFFFF
''';
      expect(sanitizeAssSubtitleContent(validAss), equals(validAss));
    });
  });

  group('Bug A & C — Track mounting, Windows CJK/space paths, and auto-mount lifecycle', () {
    test('hasRealMediaTracks ignores synthetic auto/no placeholders', () {
      final onlySentinels = Tracks(
        video: [VideoTrack.auto(), VideoTrack.no()],
        audio: [AudioTrack.auto(), AudioTrack.no()],
        subtitle: [SubtitleTrack.auto(), SubtitleTrack.no()],
      );
      expect(hasRealMediaTracks(onlySentinels), isFalse);

      final withRealVideo = Tracks(
        video: [VideoTrack.auto(), VideoTrack.no(), const VideoTrack('1', 'Main', 'und')],
        audio: [AudioTrack.auto(), AudioTrack.no()],
        subtitle: [SubtitleTrack.auto(), SubtitleTrack.no()],
      );
      expect(hasRealMediaTracks(withRealVideo), isTrue);
    });

    test('mountSubtitleTrackOnPlayer handles Windows spaces & CJK paths, sets visibility & applies style', () async {
      final tmpDir = await Directory.systemTemp.createTemp('fira sub 字幕测试 ');
      addTearDown(() => tmpDir.delete(recursive: true));

      final subFile = File(
        '${tmpDir.path}${Platform.pathSeparator}沙丘 Dune (2021) [简体中文].srt',
      );
      await subFile.writeAsString(
        '1\n00:00:01,000 --> 00:00:04,000\n沙漠星球\n',
        flush: true,
      );

      final player = _RecordingSubtitlePlayer();
      final appliedProps = <String, String>{};
      const style = SubtitleStyleConfig(
        fontSize: 42,
        subScale: 1.1,
        verticalPos: 92,
      );

      final mounted = await mountSubtitleTrackOnPlayer(
        player: player,
        track: SubtitleTrack.uri(
          ' "${subFile.path}" ',
          title: '沙丘 [简体中文]',
          language: 'zh-cn',
        ),
        subtitleStyle: style,
        propertySetterOverride: (k, v) async => appliedProps[k] = v,
      );

      expect(mounted.uri, isTrue);
      expect(File(mounted.id).existsSync(), isTrue);
      expect(mounted.id, contains('沙丘 Dune (2021) [简体中文].srt'));
      expect(player.selectedSubtitles.length, 1);
      expect(appliedProps['sub-visibility'], 'yes');
      expect(appliedProps['sub-font-size'], '42');
      expect(appliedProps['sub-scale'], '1.10');
      expect(appliedProps['sub-pos'], '92');

      // Selecting Off explicitly turns sid=no & sub-visibility=no
      appliedProps.clear();
      final off = await mountSubtitleTrackOnPlayer(
        player: player,
        track: SubtitleTrack.no(),
        subtitleStyle: style,
        propertySetterOverride: (k, v) async => appliedProps[k] = v,
      );
      expect(off.id, 'no');
      expect(appliedProps['sid'], 'no');
      expect(appliedProps['sub-visibility'], 'no');
    });

    test('mountSubtitleTrackOnPlayer throws on missing or empty local subtitle file', () async {
      final tmpDir = await Directory.systemTemp.createTemp('fira_sub_empty_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final emptyFile = File('${tmpDir.path}${Platform.pathSeparator}empty.srt');
      await emptyFile.writeAsString('');

      final player = _RecordingSubtitlePlayer();
      await expectLater(
        mountSubtitleTrackOnPlayer(
          player: player,
          track: SubtitleTrack.uri(emptyFile.path),
        ),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        mountSubtitleTrackOnPlayer(
          player: player,
          track: SubtitleTrack.uri('${tmpDir.path}${Platform.pathSeparator}missing.srt'),
        ),
        throwsA(isA<FileSystemException>()),
      );
    });

    testWidgets('online subtitle download immediately mounts & reports error if mount fails', (
      tester,
    ) async {
      final tmpDir = Directory.systemTemp.createTempSync('fira_online_dl_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final savedSub = File(
        '${tmpDir.path}${Platform.pathSeparator}星际穿越 Interstellar.zh-cn.srt',
      );
      savedSub.writeAsStringSync(
        '1\n00:00:02,000 --> 00:00:05,000\n不要温和地走进那个良夜\n',
        flush: true,
      );

      final core = _InMemorySettingsCore();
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
              fileId: 'sc-file-1',
              fileName: '星际穿越 Interstellar.zh-cn.srt',
              language: 'zh-cn',
              format: 'srt',
              downloadCount: 120,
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
            contentUtf8: '1\n00:00:02,000 --> 00:00:05,000\n不要温和地走进那个良夜\n',
            savedPath: savedSub.path,
          ),
        ),
      );

      final player = _RecordingSubtitlePlayer();
      final appliedProps = <String, String>{};
      SubtitleTrack? mountedResult;

      await tester.pumpWidget(
        _wrapSheet(
          PlayerOnlineSubtitleSheet(
            core: core,
            itemId: 42,
            initialTitle: 'Interstellar',
            onSubtitleReady: (_, _) {},
            onSubtitleMount: (track, savedPath, source, dl) async {
              mountedResult = await mountSubtitleTrackOnPlayer(
                player: player,
                track: track,
                subtitleStyle: const SubtitleStyleConfig(),
                propertySetterOverride: (k, v) async => appliedProps[k] = v,
              );
              await DownloadedSubtitleStore.recordDownloaded(
                core,
                itemId: 42,
                itemUid: 'movie:42',
                record: FiraDownloadedSubtitleRecord(
                  path: mountedResult!.id,
                  title: mountedResult!.title ?? dl.fileName,
                  language: mountedResult!.language,
                  format: dl.format,
                  provider: dl.provider,
                  downloadedAtMs: 1700000000000,
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('online_subtitle_dl_sc-file-1')));
      await tester.pumpAndSettle();

      expect(mountedResult, isNotNull);
      expect(mountedResult!.uri, isTrue);
      expect(mountedResult!.id, equals(savedSub.absolute.path));
      expect(player.selectedSubtitles.single.id, equals(savedSub.absolute.path));
      expect(appliedProps['sub-visibility'], 'yes');

      // Re-opening the same video automatically discovers & mounts the downloaded subtitle!
      final target = FiraPlaybackTarget(
        itemId: 42,
        itemUid: 'movie:42',
        title: 'Interstellar',
        uri: '${tmpDir.path}${Platform.pathSeparator}Interstellar.mkv',
        viaProxy: false,
        container: 'mkv',
        sizeBytes: 1024,
        resumePositionMs: 0,
        durationMs: 7200000,
      );
      final discovered = await DownloadedSubtitleStore.discoverAllForTarget(
        core: core,
        target: target,
        extraCacheDirs: [tmpDir],
      );
      expect(discovered.downloaded.length, 1);
      expect(discovered.downloaded.first.uri, equals(savedSub.absolute.path));

      final nextSessionPlayer = _RecordingSubtitlePlayer();
      final nextProps = <String, String>{};
      SubtitleTrack? autoMounted;
      await restorePlayerTrackPref(
        core: core,
        player: nextSessionPlayer,
        itemUid: target.itemUid,
        tracks: Tracks(
          video: [VideoTrack.auto(), const VideoTrack('1', 'Main', 'und')],
          audio: [AudioTrack.auto(), const AudioTrack('1', 'English', 'eng')],
          subtitle: [SubtitleTrack.auto(), SubtitleTrack.no(), const SubtitleTrack('1', 'English', 'eng')],
        ),
        engineSettings: const PlayerEngineSettings(),
        downloadedSubtitles: discovered.downloaded,
        sidecarsAndTargetSubtitles: discovered.sidecarsAndTarget,
        subtitleStyle: const SubtitleStyleConfig(),
        onSubtitleApplied: (t) => autoMounted = t,
        propertySetterOverride: (k, v) async => nextProps[k] = v,
      );

      expect(autoMounted, isNotNull);
      expect(autoMounted!.uri, isTrue);
      expect(autoMounted!.id, equals(savedSub.absolute.path));
      expect(nextSessionPlayer.selectedSubtitles.single.id, equals(savedSub.absolute.path));
      expect(nextProps['sub-visibility'], 'yes');

      // Respects saved user preference when user explicitly turned subtitles Off!
      await const FiraMediaTrackPreference(subtitleId: 'no').save(core, target.itemUid);
      final offSessionPlayer = _RecordingSubtitlePlayer();
      final offProps = <String, String>{};
      SubtitleTrack? offApplied;
      await restorePlayerTrackPref(
        core: core,
        player: offSessionPlayer,
        itemUid: target.itemUid,
        tracks: Tracks(
          video: [VideoTrack.auto(), const VideoTrack('1', 'Main', 'und')],
          audio: [AudioTrack.auto()],
          subtitle: [SubtitleTrack.auto(), SubtitleTrack.no()],
        ),
        engineSettings: const PlayerEngineSettings(),
        downloadedSubtitles: discovered.downloaded,
        sidecarsAndTargetSubtitles: discovered.sidecarsAndTarget,
        subtitleStyle: const SubtitleStyleConfig(),
        onSubtitleApplied: (t) => offApplied = t,
        propertySetterOverride: (k, v) async => offProps[k] = v,
      );
      expect(offApplied?.id, 'no');
      expect(offProps['sid'], 'no');
      expect(offProps['sub-visibility'], 'no');
    });

    testWidgets('online subtitle sheet displays real error when mounting fails (never silently drops)', (
      tester,
    ) async {
      final core = _InMemorySettingsCore();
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
              provider: 'thunder',
              id: 'th-err',
              fileId: 'th-err-1',
              fileName: 'Broken.srt',
              language: 'zh-cn',
              format: 'srt',
              downloadCount: 5,
            ),
          ],
          onDownloadOnlineSubtitle: ({
            required FiraOnlineSubtitleResult subtitle,
            int? saveNextToItemId,
          }) async => const FiraOnlineSubtitleDownload(
            provider: 'thunder',
            fileId: 'th-err-1',
            fileName: 'Broken.srt',
            format: 'srt',
            contentUtf8: '',
          ),
        ),
      );

      await tester.pumpWidget(
        _wrapSheet(
          PlayerOnlineSubtitleSheet(
            core: core,
            itemId: 7,
            initialTitle: 'Broken',
            onSubtitleReady: (_, _) {},
            onSubtitleMount: (_, _, _, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('online_subtitle_dl_th-err-1')));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Downloaded subtitle content is empty'),
        findsOneWidget,
      );
    });

    test('discoverLocalSidecarSubtitles finds newly saved sidecar next to local video', () async {
      final tmpDir = await Directory.systemTemp.createTemp('fira_sidecar_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final video = File('${tmpDir.path}${Platform.pathSeparator}Your Name 你的名字.mkv');
      await video.writeAsBytes([0, 1, 2]);
      final sidecar = File('${tmpDir.path}${Platform.pathSeparator}Your Name 你的名字.zh-cn.ass');
      await sidecar.writeAsString(
        '[Script Info]\nPlayResY: 1080\n[Events]\nDialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,你好\n',
      );

      final found = DownloadedSubtitleStore.discoverLocalSidecarSubtitles(video.path);
      expect(found.length, 1);
      expect(found.first.uri, equals(sidecar.absolute.path));
      expect(found.first.format, 'ass');
      expect(found.first.language, 'zh-cn');
    });
  });
}
