import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/player_cellular_guard.dart';
import 'package:fira_player/src/features/player/player_dual_subtitle_helper.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_format_badges.dart';
import 'package:fira_player/src/features/player/player_hwdec_fallback_watcher.dart';
import 'package:fira_player/src/features/player/player_remote_subtitle_browser.dart';
import 'package:fira_player/src/features/player/player_subtitle_lifecycle.dart';
import 'package:fira_player/src/features/player/player_track_modals.dart';
import 'package:fira_player/src/features/player/player_unified_drawer_audio_sub.dart';
import 'package:fira_player/src/features/player/player_unified_drawer_copy.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _InMemorySettingsCore extends FiraCoreService {
  final Map<String, String> settings = {};

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }
}

Widget _wrapApp(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    theme: firaDarkTheme(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('1. Dual Subtitles External Track Pairing + Secondary Pos/Delay', () {
    test(
      'preRegisterExternalSubtitlesOnPlayer runs sub-add <path> auto and deduplicates',
      () async {
        final commands = <List<String>>[];
        final registered = <String>{};

        const extSubs = [
          FiraExternalSubtitle(
            uri: 'http://127.0.0.1:4555/sub/movie.zh.srt',
            title: 'Chinese SRT',
            language: 'zh',
            format: 'srt',
          ),
          FiraExternalSubtitle(
            uri: 'http://127.0.0.1:4555/sub/movie.en.ass',
            title: 'English ASS',
            language: 'en',
            format: 'ass',
          ),
          // Exact duplicate URI should be skipped
          FiraExternalSubtitle(
            uri: 'http://127.0.0.1:4555/sub/movie.zh.srt',
            title: 'Chinese SRT Duplicate',
            language: 'zh',
            format: 'srt',
          ),
        ];

        final firstCount = await preRegisterExternalSubtitlesOnPlayer(
          externalSubtitles: extSubs,
          registeredKeys: registered,
          commandRunnerOverride: (args) async => commands.add(args),
        );
        expect(firstCount, 2);
        expect(commands.length, 2);
        expect(commands[0].take(3).toList(), [
          'sub-add',
          'http://127.0.0.1:4555/sub/movie.zh.srt',
          'auto',
        ]);
        expect(commands[1].take(3).toList(), [
          'sub-add',
          'http://127.0.0.1:4555/sub/movie.en.ass',
          'auto',
        ]);

        // Re-running with the same registeredKeys produces zero duplicate commands
        final secondCount = await preRegisterExternalSubtitlesOnPlayer(
          externalSubtitles: extSubs,
          registeredKeys: registered,
          commandRunnerOverride: (args) async => commands.add(args),
        );
        expect(secondCount, 0);
        expect(commands.length, 2);
      },
    );

    test(
      'buildSecondarySubtitleOptions pairs embedded+external & external+external without duplicates',
      () {
        final embPlusExt = buildSecondarySubtitleOptions(
          selectableTracks: [
            SubtitleTrack('1', 'English Embedded', 'en'),
          ],
          externalSubtitles: const [
            FiraExternalSubtitle(
              uri: '/subs/movie.zh.srt',
              title: 'Chinese External',
              language: 'zh',
              format: 'srt',
            ),
          ],
        );
        expect(embPlusExt.length, 2);
        expect(embPlusExt.map((o) => o.label), [
          'English Embedded',
          'Chinese External',
        ]);

        final extPlusExt = buildSecondarySubtitleOptions(
          selectableTracks: const [],
          externalSubtitles: const [
            FiraExternalSubtitle(
              uri: '/subs/movie.en.srt',
              title: 'EN External',
              language: 'en',
              format: 'srt',
            ),
            FiraExternalSubtitle(
              uri: '/subs/movie.zh.srt',
              title: 'ZH External',
              language: 'zh',
              format: 'srt',
            ),
          ],
        );
        expect(extPlusExt.length, 2);
        expect(extPlusExt.every((o) => o.isExternal), isTrue);
      },
    );

    test(
      'DualSubtitleMpvControls applies secondary-sid, secondary-sub-pos & secondary-sub-delay',
      () async {
        final props = <String, String>{};

        await DualSubtitleMpvControls.setSecondaryTrack(
          null,
          '2',
          propertySetterOverride: (k, v) async => props[k] = v,
        );
        expect(props['secondary-sid'], '2');
        expect(props['secondary-sub-visibility'], 'yes');

        await DualSubtitleMpvControls.setSecondaryPosition(
          null,
          15,
          propertySetterOverride: (k, v) async => props[k] = v,
        );
        expect(props['secondary-sub-pos'], '15');

        await DualSubtitleMpvControls.setSecondaryDelay(
          null,
          -0.4,
          propertySetterOverride: (k, v) async => props[k] = v,
        );
        expect(props['secondary-sub-delay'], '-0.400');

        await DualSubtitleMpvControls.setSecondaryTrack(
          null,
          null,
          propertySetterOverride: (k, v) async => props[k] = v,
        );
        expect(props['secondary-sid'], 'no');
        expect(props['secondary-sub-visibility'], 'no');
      },
    );

    testWidgets(
      'SubtitlesDrawerTab shows secondary pos/delay only when active and guards Media3',
      (tester) async {
        String? secId;
        int secPos = 0;
        double secDelay = 0.0;
        bool isMedia3 = false;

        late StateSetter rebuild;
        await tester.pumpWidget(
          _wrapApp(
            StatefulBuilder(
              builder: (ctx, setState) {
                rebuild = setState;
                return SingleChildScrollView(
                  child: SubtitlesDrawerTab(
                    copy: PlayerDrawerCopy.of(ctx),
                    tracks: Tracks(
                      subtitle: [SubtitleTrack('1', 'English', 'en')],
                    ),
                    activeTrack: Track(
                      subtitle: SubtitleTrack('1', 'English', 'en'),
                    ),
                    externalSubtitles: const [
                      FiraExternalSubtitle(
                        uri: '/subs/zh.srt',
                        title: 'Chinese External',
                        language: 'zh',
                        format: 'srt',
                      ),
                    ],
                    subDelaySec: 0,
                    subtitleStyle: const SubtitleStyleConfig(),
                    secondarySubId: secId,
                    secondarySubPos: secPos,
                    secondarySubDelaySec: secDelay,
                    isMedia3Active: isMedia3,
                    onSelectSubtitleTrack: (_) {},
                    onSubDelayChanged: (_) {},
                    onSubtitleStyleChanged: (_) {},
                    onSecondarySubChanged: (id) => setState(() => secId = id),
                    onSecondarySubPosChanged: (p) => setState(() => secPos = p),
                    onSecondarySubDelayChanged: (d) =>
                        setState(() => secDelay = d),
                  ),
                );
              },
            ),
          ),
        );

        // Secondary track is Off -> pos & delay sliders hidden
        expect(
          find.byKey(const Key('secondary_sub_controls_section')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('secondary_sub_pos_slider')), findsNothing);
        expect(
          find.byKey(const Key('secondary_sub_delay_slider')),
          findsNothing,
        );

        // Select external subtitle as secondary track
        await tester.tap(
          find.byKey(const Key('secondary_sub_chip_/subs/zh.srt')),
        );
        await tester.pumpAndSettle();
        expect(secId, '/subs/zh.srt');
        expect(
          find.byKey(const Key('secondary_sub_pos_slider')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('secondary_sub_delay_slider')),
          findsOneWidget,
        );

        // Tap +100ms delay button
        await tester.tap(find.byKey(const Key('secondary_sub_delay_plus')));
        await tester.pumpAndSettle();
        expect(secDelay, closeTo(0.1, 0.001));

        // Switch to Media3 -> secondary controls replaced by Media3 guard notice
        rebuild(() => isMedia3 = true);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('secondary_sub_media3_guard')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('secondary_sub_pos_slider')), findsNothing);
      },
    );
  });

  group('2. In-Player NAS/Remote Subtitle Browser & Downloaded Deletion', () {
    test('isSupportedRemoteSubtitleFileName filters .srt/.ass/.ssa/.vtt/.sub', () {
      expect(isSupportedRemoteSubtitleFileName('movie.srt'), isTrue);
      expect(isSupportedRemoteSubtitleFileName('episode.ASS'), isTrue);
      expect(isSupportedRemoteSubtitleFileName('track.ssa'), isTrue);
      expect(isSupportedRemoteSubtitleFileName('web.vtt'), isTrue);
      expect(isSupportedRemoteSubtitleFileName('dvd.sub'), isTrue);
      expect(isSupportedRemoteSubtitleFileName('movie.mkv'), isFalse);
      expect(isSupportedRemoteSubtitleFileName('poster.jpg'), isFalse);
    });

    testWidgets(
      'PlayerRemoteSubtitleBrowserBody browses NAS folders and resolves subtitle URI',
      (tester) async {
        final core = _InMemorySettingsCore();
        SubtitleTrack? picked;

        const nasSource = FiraSource(
          id: 7,
          kind: 'smb',
          name: 'Living Room NAS',
          addresses: ['smb://192.168.1.10/media'],
          rootPath: '/',
          enabled: true,
        );

        await tester.pumpWidget(
          _wrapApp(
            PlayerRemoteSubtitleBrowserBody(
              core: core,
              sourcesLoader: () async => const [nasSource],
              listingLoader: (sourceId, path) async {
                if (path.isEmpty) {
                  return const FiraSourceListing(
                    folders: ['Movies'],
                    files: [],
                  );
                }
                return const FiraSourceListing(
                  folders: [],
                  files: [
                    FiraRemoteVideoEntry(
                      name: 'Dune.2021.mkv',
                      path: 'Movies/Dune.2021.mkv',
                      size: 4000000000,
                      mtimeMs: 0,
                      imported: true,
                    ),
                    FiraRemoteVideoEntry(
                      name: 'Dune.2021.zh.srt',
                      path: 'Movies/Dune.2021.zh.srt',
                      size: 84200,
                      mtimeMs: 0,
                      imported: false,
                    ),
                  ],
                );
              },
              resolveSubtitleUri: (sourceId, relPath) async =>
                  'http://127.0.0.1:49000/vfs/$sourceId/$relPath',
              onSubtitleSelected: (t) => picked = t,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Auto-entered single source -> Movies folder visible
        expect(find.byKey(const Key('remote_sub_folder_Movies')), findsOneWidget);
        await tester.tap(find.byKey(const Key('remote_sub_folder_Movies')));
        await tester.pumpAndSettle();

        // Only .srt file shown (not .mkv)
        expect(
          find.byKey(const Key('remote_sub_file_Dune.2021.zh.srt')),
          findsOneWidget,
        );
        expect(find.text('Dune.2021.mkv'), findsNothing);

        await tester.tap(
          find.byKey(const Key('remote_sub_file_Dune.2021.zh.srt')),
        );
        await tester.pumpAndSettle();

        expect(picked, isNotNull);
        expect(picked!.uri, isTrue);
        expect(
          picked!.id,
          'http://127.0.0.1:49000/vfs/7/Movies/Dune.2021.zh.srt',
        );
        expect(picked!.title, 'Dune.2021.zh.srt');
      },
    );

    testWidgets(
      'showPlayerSubtitleTracksModal exposes Browse NAS button',
      (tester) async {
        var remoteClicked = false;
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showPlayerSubtitleTracksModal(
                  ctx,
                  tracks: const Tracks(),
                  activeTrack: const Track(),
                  externalSubtitles: const [],
                  onSelect: (_) {},
                  onBrowseRemoteSubtitles: () => remoteClicked = true,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final btn = find.byKey(const Key('subtitle_remote_browse_btn'));
        expect(btn, findsOneWidget);
        await tester.tap(btn);
        await tester.pumpAndSettle();
        expect(remoteClicked, isTrue);
      },
    );

    test(
      'DownloadedSubtitleStore.deleteDownloaded removes SQLite record and disk file',
      () async {
        final core = _InMemorySettingsCore();
        final tmpDir = Directory.systemTemp.createTempSync('fira_sub_del_test_');
        addTearDown(() {
          if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
        });
        final subFile = File('${tmpDir.path}${Platform.pathSeparator}item_42_zh.srt')
          ..writeAsStringSync('1\n00:00:01,000 --> 00:00:02,000\nHello\n');

        await DownloadedSubtitleStore.recordDownloaded(
          core,
          itemId: 42,
          itemUid: 'movie_42',
          record: FiraDownloadedSubtitleRecord(
            path: subFile.path,
            title: 'item_42_zh.srt',
            language: 'zh',
            format: 'srt',
            downloadedAtMs: 1700000000000,
          ),
        );

        final before = await DownloadedSubtitleStore.loadPersisted(
          core,
          itemId: 42,
          itemUid: 'movie_42',
        );
        expect(before.length, 1);
        expect(subFile.existsSync(), isTrue);

        final deleted = await DownloadedSubtitleStore.deleteDownloaded(
          core,
          itemId: 42,
          itemUid: 'movie_42',
          path: subFile.path,
        );
        expect(deleted, isTrue);
        expect(subFile.existsSync(), isFalse);

        final after = await DownloadedSubtitleStore.loadPersisted(
          core,
          itemId: 42,
          itemUid: 'movie_42',
        );
        expect(after, isEmpty);
      },
    );

    testWidgets(
      'SubtitlesDrawerTab confirms and triggers deletion for downloaded subtitles only',
      (tester) async {
        FiraExternalSubtitle? deletedSub;
        const dlSub = FiraExternalSubtitle(
          uri: '/cache/item_10_zh.srt',
          title: 'Downloaded ZH',
          language: 'zh',
          format: 'srt',
        );
        const sidecarSub = FiraExternalSubtitle(
          uri: '/movies/sidecar.en.srt',
          title: 'Sidecar EN',
          language: 'en',
          format: 'srt',
        );

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (ctx) => SingleChildScrollView(
                child: SubtitlesDrawerTab(
                  copy: PlayerDrawerCopy.of(ctx),
                  tracks: const Tracks(),
                  activeTrack: const Track(),
                  externalSubtitles: const [dlSub, sidecarSub],
                  deletableSubtitleUris: const {'/cache/item_10_zh.srt'},
                  onDeleteDownloadedSubtitle: (s) async => deletedSub = s,
                  subDelaySec: 0,
                  subtitleStyle: const SubtitleStyleConfig(),
                  onSelectSubtitleTrack: (_) {},
                  onSubDelayChanged: (_) {},
                  onSubtitleStyleChanged: (_) {},
                ),
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('drawer_sub_delete_0')), findsOneWidget);
        expect(find.byKey(const Key('drawer_sub_delete_1')), findsNothing);

        await tester.tap(find.byKey(const Key('drawer_sub_delete_0')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('drawer_sub_delete_confirm_dialog')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('drawer_sub_delete_confirm_btn')));
        await tester.pumpAndSettle();

        expect(deletedSub?.uri, dlSub.uri);
      },
    );
  });

  group('3. Live Visual Subtitle Baseline Guide, PGS/Bitmap Guard & 1-Click Reset', () {
    test('isBitmapSubtitleTrack detects PGS, VobSub & DVB accurately', () {
      expect(
        isBitmapSubtitleTrack(
          SubtitleTrack('1', 'English', 'en', codec: 'hdmv_pgs_subtitle'),
        ),
        isTrue,
      );
      expect(
        isBitmapSubtitleTrack(
          SubtitleTrack('2', 'DVD Sub', 'ja', codec: 'dvd_subtitle'),
        ),
        isTrue,
      );
      expect(
        isBitmapSubtitleTrack(
          SubtitleTrack('3', 'Broadcast', 'de', codec: 'dvb_subtitle'),
        ),
        isTrue,
      );
      expect(
        isBitmapSubtitleTrack(
          SubtitleTrack.uri('/subs/movie.sup', title: 'movie.sup'),
        ),
        isTrue,
      );
      expect(
        isBitmapSubtitleTrack(
          SubtitleTrack('4', 'English SRT', 'en', codec: 'subrip'),
        ),
        isFalse,
      );
      expect(
        isBitmapSubtitleTrack(
          SubtitleTrack('5', 'ASS Styled', 'zh', codec: 'ass'),
        ),
        isFalse,
      );
      expect(isBitmapSubtitleTrack(SubtitleTrack.no()), isFalse);
    });

    testWidgets(
      'SubtitleStyleSheet updates live baseline guide, shows PGS bitmap notice, and resets in 1 click',
      (tester) async {
        var cfg = const SubtitleStyleConfig(
          fontSize: 48,
          verticalPos: 80,
          luminance: 0.7,
          bgOpacity: 0.5,
          outlineWidth: 4.0,
        );
        var resetCalled = false;

        late StateSetter rebuild;
        await tester.pumpWidget(
          _wrapApp(
            StatefulBuilder(
              builder: (_, setState) {
                rebuild = setState;
                return SubtitleStyleSheet(
                  config: cfg,
                  activeSubtitleTrack: SubtitleTrack(
                    '1',
                    'English PGS',
                    'en',
                    codec: 'hdmv_pgs_subtitle',
                  ),
                  onChanged: (next) => setState(() => cfg = next),
                  onReset: () {
                    resetCalled = true;
                    setState(() => cfg = const SubtitleStyleConfig());
                  },
                );
              },
            ),
          ),
        );

        // Preview card, live baseline guide, and bitmap notice all present
        expect(find.byKey(const Key('subtitle_style_preview_box')), findsOneWidget);
        expect(
          find.byKey(const Key('subtitle_style_baseline_guide')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('subtitle_bitmap_format_notice')),
          findsOneWidget,
        );
        expect(find.textContaining('PGS'), findsWidgets);
        expect(find.textContaining('Baseline 80%'), findsOneWidget);
        expect(find.textContaining('HDR 70%'), findsOneWidget);

        final topAt80 = tester
            .getTopLeft(find.byKey(const Key('subtitle_style_baseline_guide')))
            .dy;

        // Moving verticalPos from 80% to 98% shifts baseline guide downward immediately
        rebuild(() => cfg = cfg.copyWith(verticalPos: 98, luminance: 0.5));
        await tester.pumpAndSettle();

        final topAt98 = tester
            .getTopLeft(find.byKey(const Key('subtitle_style_baseline_guide')))
            .dy;
        expect(topAt98, greaterThan(topAt80));
        expect(find.textContaining('Baseline 98%'), findsOneWidget);
        expect(find.textContaining('HDR 50%'), findsOneWidget);

        // 1-click Reset restores defaults
        await tester.tap(find.byKey(const Key('subtitle_style_reset_btn')));
        await tester.pumpAndSettle();

        expect(resetCalled, isTrue);
        expect(cfg.fontSize, SubtitleStyleConfig.defaultFontSize);
        expect(cfg.verticalPos, 95);
        expect(cfg.luminance, SubtitleStyleConfig.defaultLuminance);
        expect(cfg.bgOpacity, 0.0);
        expect(find.textContaining('Baseline 95%'), findsOneWidget);
      },
    );
  });

  group('4. Explicit Dolby Vision Profile & Output Path Badges', () {
    test('parseDolbyVisionProfileLabel parses P5, P7, P8.1, P8.4, and P10', () {
      expect(
        parseDolbyVisionProfileLabel(dolbyVisionProfile: 5),
        'P5',
      );
      expect(
        parseDolbyVisionProfileLabel(videoCodec: 'dvhe.07.06'),
        'P7',
      );
      expect(
        parseDolbyVisionProfileLabel(
          dolbyVisionProfile: 8,
          videoGamma: 'pq',
        ),
        'P8.1',
      );
      expect(
        parseDolbyVisionProfileLabel(
          dolbyVisionProfile: 8,
          videoGamma: 'hlg',
        ),
        'P8.4',
      );
      expect(
        parseDolbyVisionProfileLabel(videoCodec: 'dvh1.08.04'),
        'P8.1',
      );
      expect(
        parseDolbyVisionProfileLabel(
          videoCodec: 'dvh1.08.04',
          dolbyVisionCompatId: 4,
        ),
        'P8.4',
      );
      expect(
        parseDolbyVisionProfileLabel(videoCodec: 'dav1.10.01'),
        'P10',
      );
      expect(
        parseDolbyVisionProfileLabel(mediaTitle: 'Dune.2160p.DV.P8.1.mkv'),
        'P8.1',
      );
    });

    test(
      'detectPlayerMediaFormatBadges emits DV profile + Native DV / HDR10 / HLG / Tone-Mapped SDR',
      () {
        // Native DV on Android Media3
        final nativeDv = detectPlayerMediaFormatBadges(
          telemetry: const FiraLivePlaybackTelemetry(
            dolbyVisionProfile: 5,
            playbackKernel: 'Media3',
            isNativeHdrOutput: true,
            videoWidth: 3840,
            videoHeight: 2160,
          ),
          videoParams: const VideoParams(),
          activeTrack: const Track(),
        );
        expect(
          nativeDv.map((b) => b.label),
          containsAll(['Dolby Vision', 'P5', 'Native DV', '4K UHD']),
        );

        // DV P8.1 outputting HDR10 on PC gpu-next native HDR
        final dvHdr10 = detectPlayerMediaFormatBadges(
          telemetry: const FiraLivePlaybackTelemetry(
            videoCodec: 'dvhe.08.01',
            videoGamma: 'pq',
            videoOutGamma: 'pq',
            isNativeHdrOutput: true,
            videoWidth: 3840,
            videoHeight: 2160,
          ),
          videoParams: const VideoParams(),
          activeTrack: const Track(),
        );
        expect(
          dvHdr10.map((b) => b.label),
          containsAll(['Dolby Vision', 'P8.1', 'HDR10']),
        );

        // DV P8.4 outputting HLG
        final dvHlg = detectPlayerMediaFormatBadges(
          telemetry: const FiraLivePlaybackTelemetry(
            dolbyVisionProfile: 8,
            videoGamma: 'hlg',
            videoOutGamma: 'hlg',
            isNativeHdrOutput: true,
          ),
          videoParams: const VideoParams(),
          activeTrack: const Track(),
        );
        expect(
          dvHlg.map((b) => b.label),
          containsAll(['Dolby Vision', 'P8.4', 'HLG']),
        );

        // DV P7 tone-mapped to SDR on standard texture
        final toneMapped = detectPlayerMediaFormatBadges(
          telemetry: const FiraLivePlaybackTelemetry(
            dolbyVisionProfile: 7,
            videoGamma: 'pq',
            videoOutGamma: 'bt.1886',
            isNativeHdrOutput: false,
          ),
          videoParams: const VideoParams(),
          activeTrack: const Track(),
        );
        expect(
          toneMapped.map((b) => b.label),
          containsAll(['Dolby Vision', 'P7', 'Tone-Mapped SDR']),
        );
      },
    );

    testWidgets('VideoPlayerStatsHud renders DV profile & output path tags', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const VideoPlayerStatsHud(
            viaProxy: false,
            container: 'mkv',
            fileSizeBytes: 1024 * 1024 * 500,
            videoWidth: 3840,
            videoHeight: 2160,
            videoParams: VideoParams(),
            activeTrack: Track(),
            telemetry: FiraLivePlaybackTelemetry(
              hwdecCurrent: 'd3d11va',
              videoCodec: 'dvhe.08.01',
              dolbyVisionProfile: 8,
              videoGamma: 'pq',
              videoOutGamma: 'bt.1886',
              isNativeHdrOutput: false,
            ),
            speed: 1.0,
            volume: 100.0,
            position: Duration(seconds: 10),
            duration: Duration(minutes: 90),
            buffer: Duration(seconds: 40),
          ),
        ),
      );

      expect(find.text('DV P8.1'), findsOneWidget);
      expect(find.text('Tone-Mapped SDR'), findsOneWidget);
    });
  });

  group('5. Mobile Cellular (Non-WiFi) Streaming Data Guard', () {
    test('interface classification and remote target detection work cleanly', () {
      expect(classifyInterfacesAsCellular(['rmnet_data0']), isTrue);
      expect(classifyInterfacesAsCellular(['pdp_ip0']), isTrue);
      expect(classifyInterfacesAsCellular(['wlan0', 'rmnet_data0']), isFalse);
      expect(classifyInterfacesAsCellular(['en0', 'pdp_ip0']), isFalse);
      expect(classifyInterfacesAsCellular(['lo']), isFalse);

      expect(isCellularWarnEnabledFromRaw(null), isTrue);
      expect(isCellularWarnEnabledFromRaw('true'), isTrue);
      expect(isCellularWarnEnabledFromRaw('false'), isFalse);
      expect(isCellularWarnEnabledFromRaw('0'), isFalse);

      const localTarget = FiraPlaybackTarget(
        itemId: 1,
        itemUid: 'local_1',
        title: 'Local Movie',
        uri: '/storage/emulated/0/Movies/local.mkv',
        viaProxy: false,
        container: 'mkv',
        sizeBytes: 1000,
        resumePositionMs: 0,
        durationMs: 60000,
      );
      const nasProxyTarget = FiraPlaybackTarget(
        itemId: 2,
        itemUid: 'nas_2',
        title: 'NAS Movie',
        uri: 'http://127.0.0.1:48000/stream/2',
        viaProxy: true,
        container: 'mkv',
        sizeBytes: 1000,
        resumePositionMs: 0,
        durationMs: 60000,
      );
      const httpsTarget = FiraPlaybackTarget(
        itemId: 3,
        itemUid: 'web_3',
        title: 'Web Stream',
        uri: 'https://cdn.example.com/movie.m3u8',
        viaProxy: false,
        container: 'm3u8',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 60000,
      );

      expect(isRemotePlaybackTarget(localTarget), isFalse);
      expect(isRemotePlaybackTarget(nasProxyTarget), isTrue);
      expect(isRemotePlaybackTarget(httpsTarget), isTrue);
    });

    test(
      'PlayerCellularGuard gates once per session and persists playback.cellular_warn_enabled=false',
      () async {
        final core = _InMemorySettingsCore();
        const remoteTarget = FiraPlaybackTarget(
          itemId: 9,
          itemUid: 'remote_9',
          title: '4K Remux',
          uri: 'https://nas.example.com/4k.mkv',
          viaProxy: false,
          container: 'mkv',
          sizeBytes: 0,
          resumePositionMs: 0,
          durationMs: 0,
        );

        final guard = PlayerCellularGuard(
          isMobilePlatformOverride: true,
          interfaceNamesLoaderOverride: () async => ['rmnet_data0'],
        );

        expect(
          await guard.shouldPromptForTarget(core: core, target: remoteTarget),
          isTrue,
        );

        // Once confirmed for session, does not prompt again
        guard.markConfirmedForSession();
        expect(
          await guard.shouldPromptForTarget(core: core, target: remoteTarget),
          isFalse,
        );

        // Don't Ask Again persists playback.cellular_warn_enabled = 'false'
        final freshGuard = PlayerCellularGuard(
          isMobilePlatformOverride: true,
          interfaceNamesLoaderOverride: () async => ['rmnet_data0'],
        );
        await freshGuard.disableFutureWarnings(core);
        expect(core.settings[kCellularWarnEnabledSettingKey], 'false');

        final nextSessionGuard = PlayerCellularGuard(
          isMobilePlatformOverride: true,
          interfaceNamesLoaderOverride: () async => ['rmnet_data0'],
        );
        expect(
          await nextSessionGuard.shouldPromptForTarget(
            core: core,
            target: remoteTarget,
          ),
          isFalse,
        );
      },
    );

    testWidgets(
      'showPlayerCellularGuardDialog supports Continue, Dont Ask Again, and Exit',
      (tester) async {
        CellularGuardDecision? decision;

        Future<void> openDialog() async {
          await tester.tap(find.text('Trigger'));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('cellular_guard_dialog')), findsOneWidget);
        }

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  decision = await showPlayerCellularGuardDialog(ctx);
                },
                child: const Text('Trigger'),
              ),
            ),
          ),
        );

        await openDialog();
        await tester.tap(find.byKey(const Key('cellular_guard_continue_btn')));
        await tester.pumpAndSettle();
        expect(decision, CellularGuardDecision.continuePlayback);

        await openDialog();
        await tester.tap(find.byKey(const Key('cellular_guard_dont_ask_btn')));
        await tester.pumpAndSettle();
        expect(decision, CellularGuardDecision.dontAskAgain);

        await openDialog();
        await tester.tap(find.byKey(const Key('cellular_guard_exit_btn')));
        await tester.pumpAndSettle();
        expect(decision, CellularGuardDecision.exitPlayer);
      },
    );
  });

  group('6. Runtime libmpv HW->SW Decode Failure Watcher + Toast', () {
    test('HwdecFallbackWatcher fires once on HW->no drop and respects SW/suppressed modes', () {
      final watcher = HwdecFallbackWatcher(requestedMode: FiraHwdecMode.auto);

      // Active HW decoder observed
      expect(watcher.recordHwdecValue('d3d11va'), isNull);
      expect(watcher.lastActiveHwdec, 'd3d11va');

      // Unexpected mid-playback drop to SW (`no`) triggers event
      final drop = watcher.recordHwdecValue('no');
      expect(drop, isNotNull);
      expect(drop!.reason, HwdecFallbackReason.runtimeDrop);
      expect(drop.previousDecoder, 'd3d11va');

      // Repeated `no` polls do not spam duplicate toasts
      expect(watcher.recordHwdecValue('no'), isNull);

      // If HW recovers and later drops again, fires again
      expect(watcher.recordHwdecValue('d3d11va-copy'), isNull);
      final drop2 = watcher.recordHwdecValue('no');
      expect(drop2, isNotNull);
      expect(drop2!.previousDecoder, 'd3d11va-copy');

      // Toast formatting includes previous decoder
      final toast = HwdecFallbackWatcher.buildFallbackToast(
        drop2,
        const Locale('en'),
      );
      expect(toast.label, contains('SW'));
      expect(toast.subtitle, 'd3d11va-copy → SW');

      // User explicitly chose software decode -> never triggers
      final swWatcher = HwdecFallbackWatcher(
        requestedMode: FiraHwdecMode.software,
      );
      expect(swWatcher.recordHwdecValue('no', videoReady: true), isNull);

      // Intentional Android DV P5 fix suppresses watcher
      final dv5Watcher = HwdecFallbackWatcher(requestedMode: FiraHwdecMode.auto);
      dv5Watcher.setSuppressed(true);
      expect(dv5Watcher.recordHwdecValue('mediacodec'), isNull);
      expect(dv5Watcher.recordHwdecValue('no'), isNull);
    });
  });
}
