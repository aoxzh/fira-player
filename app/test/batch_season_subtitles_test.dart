import 'dart:async';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_player_bridge_ext.dart';
import 'package:fira_player/src/bridge/task_progress_provider.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/season_subtitle_batch_service.dart';
import 'package:fira_player/src/features/library/season_subtitle_batch_sheet.dart';
import 'package:fira_player/src/features/player/player_subtitle_lifecycle.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _BatchTestCore extends FiraCoreService {
  _BatchTestCore({this.details = const {}, this.targets = const {}})
    : super(
        nativeInitializer: () =>
            Future<int>.error(StateError('offline test stub')),
      );

  final Map<int, FiraMediaDetail> details;
  final Map<int, FiraPlaybackTarget> targets;
  final Map<String, String> settings = <String, String>{};

  @override
  Future<FiraMediaDetail?> getMediaDetail(int itemId) async => details[itemId];

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async =>
      targets[itemId];

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }
}

FiraMediaItem _makeEpisode(
  int id,
  int epNo, {
  int seasonNo = 1,
  String? title,
}) => FiraMediaItem(
  id: id,
  uid: 'ep:frieren-s${seasonNo.toString().padLeft(2, '0')}e${epNo.toString().padLeft(2, '0')}',
  kind: 'episode',
  parentId: 100,
  seasonNo: seasonNo,
  episodeNo: epNo,
  title: title ?? 'Episode $epNo',
  durationMs: 1440000,
  resolutionBadge: '1080p',
  positionMs: 0,
  isWatched: false,
  isFavorite: false,
  childCount: 0,
);

FiraMediaDetail _makeSeriesDetail(List<FiraMediaItem> episodes) {
  const series = FiraMediaItem(
    id: 100,
    uid: 'series:frieren',
    kind: 'series',
    title: 'Frieren: Beyond Journey\'s End',
    year: 2023,
    overview: 'An elf mage embarks on a new journey.',
    rating: 9.2,
    durationMs: 1440000,
    resolutionBadge: '1080p',
    videoCodec: 'hevc',
    positionMs: 0,
    isWatched: false,
    isFavorite: false,
    childCount: 3,
  );
  return FiraMediaDetail(
    summary: series,
    container: 'mkv',
    fileSize: 4000000000,
    episodes: episodes,
  );
}

Widget _wrapApp(
  Widget child, {
  required FiraCoreService core,
  Locale locale = const Locale('en'),
  UiProfile profile = UiProfile.desktop,
}) {
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(core)],
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: UiProfileScope(profile: profile, child: child),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Batch Season Subtitle Candidate Ranking', () {
    test(
      'prioritizes moviehash match, dual bilingual markers, popularity, and ASS over SRT',
      () {
        const candidates = [
          FiraOnlineSubtitleResult(
            provider: 'subtitlecat',
            id: 'c1',
            fileId: 'f1',
            fileName: 'Frieren.S01E01.chs.srt',
            language: 'zh-cn',
            format: 'srt',
            downloadCount: 250,
          ),
          FiraOnlineSubtitleResult(
            provider: 'opensubtitles',
            id: 'c2',
            fileId: 'f2',
            fileName: 'Frieren.S01E01.chs&eng.双语.ass',
            language: 'zh-cn',
            format: 'ass',
            downloadCount: 90,
            fromTrusted: true,
          ),
          FiraOnlineSubtitleResult(
            provider: 'thunder',
            id: 'c3',
            fileId: 'f3',
            fileName: 'Frieren.S01E01.exact_hash.srt',
            language: 'zh-cn',
            format: 'srt',
            downloadCount: 10,
            moviehashMatch: true,
          ),
        ];

        // Exact hash match wins first.
        final bestDefault = pickBestBatchSubtitleCandidate(candidates, const {
          SeasonSubtitleLanguageOption.zhHans,
        });
        expect(bestDefault?.fileId, 'f3');

        // Without hash match, Dual preference picks explicit bilingual ASS.
        final nonHash = candidates.where((c) => !c.moviehashMatch).toList();
        final bestDual = pickBestBatchSubtitleCandidate(nonHash, const {
          SeasonSubtitleLanguageOption.dualZhEn,
        });
        expect(bestDual?.fileId, 'f2');

        // Without Dual preference, higher download count beats lower among equal trust.
        const popularityPool = [
          FiraOnlineSubtitleResult(
            provider: 'opensubtitles',
            id: 'p1',
            fileId: 'pf1',
            fileName: 'Ep01.en.srt',
            language: 'en',
            format: 'srt',
            downloadCount: 40,
          ),
          FiraOnlineSubtitleResult(
            provider: 'opensubtitles',
            id: 'p2',
            fileId: 'pf2',
            fileName: 'Ep01.en.popular.srt',
            language: 'en',
            format: 'srt',
            downloadCount: 980,
          ),
        ];
        final bestPopular = pickBestBatchSubtitleCandidate(
          popularityPool,
          const {SeasonSubtitleLanguageOption.english},
        );
        expect(bestPopular?.fileId, 'pf2');
      },
    );

    test('expands language selections cleanly without duplicates', () {
      expect(
        expandSeasonSubtitleQueryLanguages(const [
          SeasonSubtitleLanguageOption.dualZhEn,
          SeasonSubtitleLanguageOption.zhHans,
          SeasonSubtitleLanguageOption.zhHant,
        ]),
        equals(const ['zh-cn', 'en', 'zh-tw']),
      );
    });
  });

  group('Batch Season Subtitle Orchestrator', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fira_batch_subs_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'enforces bounded concurrency, persists to DownloadedSubtitleStore, and syncs task_progress_provider',
      () async {
        final episodes = [for (var i = 1; i <= 6; i++) _makeEpisode(200 + i, i)];
        final core = _BatchTestCore();

        var inFlight = 0;
        var peakInFlight = 0;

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
              inFlight++;
              if (inFlight > peakInFlight) peakInFlight = inFlight;
              await Future<void>.delayed(const Duration(milliseconds: 25));
              inFlight--;
              return [
                FiraOnlineSubtitleResult(
                  provider: 'thunder',
                  id: 'sub-$itemId',
                  fileId: 'fid-$itemId',
                  fileName: 'Frieren.S01E$episode.chs.srt',
                  language: 'zh-cn',
                  format: 'srt',
                  downloadCount: 120,
                  moviehashMatch: true,
                ),
              ];
            },
            onDownloadOnlineSubtitle: ({
              required FiraOnlineSubtitleResult subtitle,
              int? saveNextToItemId,
            }) async {
              inFlight++;
              if (inFlight > peakInFlight) peakInFlight = inFlight;
              await Future<void>.delayed(const Duration(milliseconds: 15));
              inFlight--;
              return FiraOnlineSubtitleDownload(
                provider: subtitle.provider,
                fileId: subtitle.fileId,
                fileName: subtitle.fileName,
                format: subtitle.format,
                contentUtf8: '1\n00:00:01,000 --> 00:00:03,000\n你好 $saveNextToItemId\n',
              );
            },
          ),
        );

        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(core)],
        );
        addTearDown(container.dispose);

        final taskStates = <FiraSubtitleBatchTaskProgress>[];
        container.listen<FiraTaskProgressState>(firaTaskProgressProvider, (
          _,
          next,
        ) {
          taskStates.add(next.subtitleBatch);
        });

        final snap = await container
            .read(seasonSubtitleBatchProvider.notifier)
            .startBatch(
              SeasonSubtitleBatchRequest(
                seriesId: 100,
                seriesTitle: 'Frieren',
                seasonNo: 1,
                episodes: episodes,
                languages: const {SeasonSubtitleLanguageOption.zhHans},
                skipExisting: true,
                maxConcurrency: 2,
                cacheDirOverride: tempDir,
              ),
              taskAutoHideAfter: Duration.zero,
            );

        expect(peakInFlight, equals(2));
        expect(snap.running, isFalse);
        expect(snap.cancelled, isFalse);
        expect(snap.total, 6);
        expect(snap.completed, 6);
        expect(snap.matched, 6);
        expect(snap.skipped, 0);
        expect(snap.failed, 0);

        // Verify every episode was recorded into DownloadedSubtitleStore for playback auto-mount.
        for (final ep in episodes) {
          final persisted = await DownloadedSubtitleStore.loadPersisted(
            core,
            itemId: ep.id,
            itemUid: ep.uid,
          );
          expect(persisted, hasLength(1));
          expect(File(persisted.first.path).existsSync(), isTrue);
          expect(persisted.first.provider, 'thunder');
          expect(persisted.first.language, 'zh-cn');
        }

        // Verify task_progress_provider tracked active -> completed without breaking scan/enrich banner visibility.
        expect(taskStates.any((s) => s.active && s.total == 6), isTrue);
        final finalTaskState = container.read(firaTaskProgressProvider);
        expect(finalTaskState.subtitleBatch.isCompleted, isTrue);
        expect(finalTaskState.subtitleBatch.done, 6);
        expect(finalTaskState.subtitleBatch.matched, 6);
        expect(finalTaskState.hasVisibleSubtitleBatch, isTrue);
        expect(finalTaskState.hasVisibleTask, isFalse);
      },
    );

    test(
      'skips episodes with persisted downloaded subs or local sidecars when skipExisting is true',
      () async {
        final ep1 = _makeEpisode(301, 1);
        final ep2 = _makeEpisode(302, 2);
        final ep3 = _makeEpisode(303, 3);

        // Create a real persisted downloaded subtitle for ep1.
        final ep1Sub = File('${tempDir.path}${Platform.pathSeparator}ep1.srt')
          ..writeAsStringSync('1\n00:00:01,000 --> 00:00:02,000\nExisting\n');

        // Create a real local video + local sidecar subtitle for ep2.
        final videoDir = Directory(
          '${tempDir.path}${Platform.pathSeparator}media',
        )..createSync(recursive: true);
        final ep2Video = File('${videoDir.path}${Platform.pathSeparator}ep02.mkv')
          ..writeAsStringSync('fake video');
        File(
          '${videoDir.path}${Platform.pathSeparator}ep02.zh-cn.srt',
        ).writeAsStringSync('1\n00:00:01,000 --> 00:00:02,000\nSidecar\n');

        final core = _BatchTestCore(
          targets: {
            ep2.id: FiraPlaybackTarget(
              itemId: ep2.id,
              itemUid: ep2.uid,
              title: ep2.title,
              uri: ep2Video.path,
              viaProxy: false,
              container: 'mkv',
              sizeBytes: 1024,
              resumePositionMs: 0,
              durationMs: 1440000,
            ),
          },
        );
        await DownloadedSubtitleStore.recordDownloaded(
          core,
          itemId: ep1.id,
          itemUid: ep1.uid,
          record: FiraDownloadedSubtitleRecord(
            path: ep1Sub.path,
            title: 'ep1.srt',
            language: 'zh-cn',
            format: 'srt',
            provider: 'subtitlecat',
            downloadedAtMs: 1000,
          ),
        );

        final searchedItemIds = <int?>[];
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
              searchedItemIds.add(itemId);
              return [
                FiraOnlineSubtitleResult(
                  provider: 'subtitlecat',
                  id: 'sc-$itemId',
                  fileId: 'scf-$itemId',
                  fileName: 'Ep$episode.zh-cn.srt',
                  language: 'zh-cn',
                  format: 'srt',
                  downloadCount: 50,
                ),
              ];
            },
            onDownloadOnlineSubtitle: ({
              required FiraOnlineSubtitleResult subtitle,
              int? saveNextToItemId,
            }) async => FiraOnlineSubtitleDownload(
              provider: subtitle.provider,
              fileId: subtitle.fileId,
              fileName: subtitle.fileName,
              format: subtitle.format,
              contentUtf8: '1\n00:00:01,000 --> 00:00:02,000\nMatched\n',
            ),
          ),
        );

        final snap = await runSeasonSubtitleBatchDownload(
          core: core,
          request: SeasonSubtitleBatchRequest(
            seriesId: 100,
            seriesTitle: 'Frieren',
            seasonNo: 1,
            episodes: [ep1, ep2, ep3],
            skipExisting: true,
            maxConcurrency: 2,
            cacheDirOverride: tempDir,
          ),
        );

        expect(searchedItemIds, equals([ep3.id]));
        expect(snap.matched, 1);
        expect(snap.skipped, 2);
        expect(snap.failed, 0);
        expect(snap.outcomes[0].status, EpisodeSubtitleBatchStatus.skipped);
        expect(snap.outcomes[1].status, EpisodeSubtitleBatchStatus.skipped);
        expect(snap.outcomes[2].status, EpisodeSubtitleBatchStatus.matched);

        // When skipExisting is false, all 3 episodes are searched.
        searchedItemIds.clear();
        final snapForce = await runSeasonSubtitleBatchDownload(
          core: core,
          request: SeasonSubtitleBatchRequest(
            seriesId: 100,
            seriesTitle: 'Frieren',
            seasonNo: 1,
            episodes: [ep1, ep2, ep3],
            skipExisting: false,
            maxConcurrency: 2,
            cacheDirOverride: tempDir,
          ),
        );
        expect(searchedItemIds.length, 3);
        expect(snapForce.matched, 3);
        expect(snapForce.skipped, 0);
      },
    );

    test(
      'supports mid-flight cancellation and isolates per-episode search/download failures',
      () async {
        final episodes = [for (var i = 1; i <= 5; i++) _makeEpisode(400 + i, i)];
        final core = _BatchTestCore();
        final cancelToken = SeasonSubtitleBatchCancelToken();
        final gate = Completer<void>();
        final searched = <int?>[];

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
              searched.add(itemId);
              if (itemId == 401) {
                return const [
                  FiraOnlineSubtitleResult(
                    provider: 'thunder',
                    id: 'ok-1',
                    fileId: 'f-401',
                    fileName: 'Ep1.srt',
                    language: 'zh-cn',
                    format: 'srt',
                    downloadCount: 20,
                  ),
                ];
              }
              if (itemId == 402) {
                cancelToken.cancel();
                gate.complete();
                return const [];
              }
              return const [];
            },
            onDownloadOnlineSubtitle: ({
              required FiraOnlineSubtitleResult subtitle,
              int? saveNextToItemId,
            }) async => FiraOnlineSubtitleDownload(
              provider: subtitle.provider,
              fileId: subtitle.fileId,
              fileName: subtitle.fileName,
              format: subtitle.format,
              contentUtf8: '1\n00:00:01,000 --> 00:00:02,000\nHi\n',
            ),
          ),
        );

        final snap = await runSeasonSubtitleBatchDownload(
          core: core,
          cancelToken: cancelToken,
          request: SeasonSubtitleBatchRequest(
            seriesId: 100,
            seriesTitle: 'Frieren',
            seasonNo: 1,
            episodes: episodes,
            skipExisting: false,
            maxConcurrency: 1,
            cacheDirOverride: tempDir,
          ),
        );

        expect(gate.isCompleted, isTrue);
        expect(snap.cancelled, isTrue);
        expect(snap.matched, 1);
        expect(searched, equals([401, 402]));
        expect(
          snap.outcomes.skip(1).every(
            (o) => o.status == EpisodeSubtitleBatchStatus.cancelled,
          ),
          isTrue,
        );

        // Now test partial failures without cancellation: Ep1 match, Ep2 empty, Ep3 throws, Ep4 match.
        final core2 = _BatchTestCore();
        setFiraPlayerBridgeTestDelegate(
          core2,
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
              if (itemId == 402) return const [];
              if (itemId == 403) throw Exception('provider timeout');
              return [
                FiraOnlineSubtitleResult(
                  provider: 'shooter',
                  id: 'sh-$itemId',
                  fileId: 'shf-$itemId',
                  fileName: 'Ep$episode.srt',
                  language: 'zh-cn',
                  format: 'srt',
                  downloadCount: 15,
                ),
              ];
            },
            onDownloadOnlineSubtitle: ({
              required FiraOnlineSubtitleResult subtitle,
              int? saveNextToItemId,
            }) async => FiraOnlineSubtitleDownload(
              provider: subtitle.provider,
              fileId: subtitle.fileId,
              fileName: subtitle.fileName,
              format: subtitle.format,
              contentUtf8: '1\n00:00:01,000 --> 00:00:02,000\nOK\n',
            ),
          ),
        );

        final partialSnap = await runSeasonSubtitleBatchDownload(
          core: core2,
          request: SeasonSubtitleBatchRequest(
            seriesId: 100,
            seriesTitle: 'Frieren',
            seasonNo: 1,
            episodes: episodes.take(4).toList(),
            skipExisting: false,
            maxConcurrency: 2,
            cacheDirOverride: tempDir,
          ),
        );

        expect(partialSnap.completed, 4);
        expect(partialSnap.matched, 2);
        expect(partialSnap.failed, 2);
        expect(partialSnap.outcomes[1].status, EpisodeSubtitleBatchStatus.notFound);
        expect(partialSnap.outcomes[2].status, EpisodeSubtitleBatchStatus.failed);
        expect(partialSnap.outcomes[2].message, contains('provider timeout'));
      },
    );
  });

  group('MediaDetailPage & SeasonSubtitleBatchSheet UI', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fira_batch_sheet_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets(
      'MediaDetailPage exposes TV-DPAD focusable Batch Subtitles button and opens sheet on Select',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final episodes = [_makeEpisode(501, 1), _makeEpisode(502, 2)];
        final detail = _makeSeriesDetail(episodes);
        final core = _BatchTestCore(details: {detail.summary.id: detail});

        await tester.pumpWidget(
          _wrapApp(
            MediaDetailPage(
              initialItem: detail.summary,
              initialDetail: detail,
            ),
            core: core,
            locale: const Locale('zh'),
            profile: UiProfile.tv,
          ),
        );
        await tester.pumpAndSettle();

        final btnFinder = find.byKey(const Key('batch_season_subtitles_btn'));
        expect(btnFinder, findsOneWidget);
        expect(find.text('整季字幕'), findsOneWidget);

        // Focus the TV button and activate via DPAD Select key.
        final focusWidget = tester.widget<Focus>(
          find.descendant(of: btnFinder, matching: find.byType(Focus)).first,
        );
        focusWidget.focusNode!.requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();

        expect(find.text('整季批量下载字幕'), findsOneWidget);
        expect(find.byKey(const Key('batch_sub_lang_dualZhEn')), findsOneWidget);
        expect(
          find.byKey(const Key('batch_sub_skip_existing_switch')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('batch_sub_start_btn')), findsOneWidget);
      },
    );

    testWidgets(
      'SeasonSubtitleBatchSheet runs batch download, renders live stats, and supports cancel',
      (tester) async {
        final ep1 = _makeEpisode(601, 1);
        final ep2 = _makeEpisode(602, 2);
        final core = _BatchTestCore();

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
              if (itemId == 602) return const [];
              return const [
                FiraOnlineSubtitleResult(
                  provider: 'thunder',
                  id: 'th-601',
                  fileId: 'thf-601',
                  fileName: 'Frieren.S01E01.chs&eng.ass',
                  language: 'zh-cn',
                  format: 'ass',
                  downloadCount: 300,
                ),
              ];
            },
            onDownloadOnlineSubtitle: ({
              required FiraOnlineSubtitleResult subtitle,
              int? saveNextToItemId,
            }) async => FiraOnlineSubtitleDownload(
              provider: subtitle.provider,
              fileId: subtitle.fileId,
              fileName: subtitle.fileName,
              format: subtitle.format,
              contentUtf8: '[Script Info]\nPlayResX: 1920\nPlayResY: 1080\n',
            ),
          ),
        );

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: SeasonSubtitleBatchSheet(
                seriesId: 100,
                seriesTitle: 'Frieren',
                seasonNo: 1,
                episodes: [ep1, ep2],
                cacheDirOverride: tempDir,
                taskAutoHideAfter: Duration.zero,
              ),
            ),
            core: core,
            locale: const Locale('en'),
          ),
        );
        await tester.pumpAndSettle();

        // Toggle Dual (ZH+EN) chip and toggle skipExisting switch.
        await tester.tap(find.byKey(const Key('batch_sub_lang_dualZhEn')));
        await tester.pump();
        await tester.tap(
          find.byKey(const Key('batch_sub_skip_existing_switch')),
        );
        await tester.pump();

        // Start batch download.
        await tester.tap(find.byKey(const Key('batch_sub_start_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('batch_sub_progress_card')), findsOneWidget);
        expect(find.text('2 / 2 (100%)'), findsOneWidget);
        expect(find.text('Matched 1'), findsOneWidget);
        expect(find.text('Skipped 0'), findsOneWidget);
        expect(find.text('Failed 1'), findsOneWidget);
        expect(find.byKey(const Key('batch_sub_ep_row_601')), findsOneWidget);
        expect(find.byKey(const Key('batch_sub_ep_row_602')), findsOneWidget);

        // Verify persisted record for ep1.
        final persisted = await DownloadedSubtitleStore.loadPersisted(
          core,
          itemId: 601,
          itemUid: ep1.uid,
        );
        expect(persisted, hasLength(1));
        expect(persisted.first.title, 'Frieren.S01E01.chs&eng.ass');
      },
    );

    testWidgets(
      'SeasonSubtitleBatchSheet cancel button aborts in-flight batch cleanly',
      (tester) async {
        final episodes = [_makeEpisode(701, 1), _makeEpisode(702, 2)];
        final core = _BatchTestCore();
        final searchGate = Completer<void>();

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
              await searchGate.future;
              return const [];
            },
          ),
        );

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: SeasonSubtitleBatchSheet(
                seriesId: 100,
                seriesTitle: 'Frieren',
                seasonNo: 1,
                episodes: episodes,
                cacheDirOverride: tempDir,
                maxConcurrency: 1,
                taskAutoHideAfter: Duration.zero,
              ),
            ),
            core: core,
            locale: const Locale('en'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('batch_sub_start_btn')));
        await tester.pump();

        expect(find.byKey(const Key('batch_sub_cancel_btn')), findsOneWidget);

        await tester.tap(find.byKey(const Key('batch_sub_cancel_btn')));
        searchGate.complete();
        await tester.pumpAndSettle();

        expect(find.text('Batch download cancelled'), findsOneWidget);
        expect(find.byKey(const Key('batch_sub_start_btn')), findsOneWidget);
      },
    );
  });
}
