import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/bridge/fira_yt_download_rpc_ext.dart';
import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/downloads/offline_web_download_manager.dart';
import 'package:fira_player/src/features/library/downloads_page.dart';
import 'package:fira_player/src/features/library/downloads_series_grouping.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/download_notification_bridge.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SeriesFakeCore extends FiraCoreService {
  _SeriesFakeCore(this.items, {this.details = const {}});

  final List<FiraOfflineDownload> items;
  final Map<int, FiraMediaDetail> details;
  bool throwOnDetail = false;

  @override
  Future<List<FiraOfflineDownload>> offlineList() async => items;

  @override
  Future<FiraOfflineStorage> offlineStorage() async => FiraOfflineStorage(
    usedBytes: items
        .where((d) => d.status == 'completed')
        .fold(0, (a, b) => a + b.bytesDone),
    quotaMb: 20480,
    completedCount: items.where((d) => d.status == 'completed').length,
    activeCount: items.where((d) => d.isActive).length,
  );

  @override
  Future<FiraMediaDetail?> getMediaDetail(int itemId) async {
    if (throwOnDetail) throw StateError('detail unavailable');
    return details[itemId];
  }
}

class _RecordedNotifyCall {
  const _RecordedNotifyCall(this.method, this.args);

  final String method;
  final Map<String, Object?> args;
}

class _FakeNotifyClient implements DownloadNotificationClient {
  @override
  bool isSupported = true;
  final List<_RecordedNotifyCall> calls = [];

  @override
  Future<bool> showProgress({
    required int id,
    required String title,
    String? subtitle,
    required int progress,
    required bool indeterminate,
    required int activeCount,
  }) async {
    calls.add(
      _RecordedNotifyCall('showProgress', {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'progress': progress,
        'indeterminate': indeterminate,
        'activeCount': activeCount,
      }),
    );
    return true;
  }

  @override
  Future<bool> showComplete({
    required int id,
    required String title,
    String? subtitle,
  }) async {
    calls.add(
      _RecordedNotifyCall('showComplete', {
        'id': id,
        'title': title,
        'subtitle': subtitle,
      }),
    );
    return true;
  }

  @override
  Future<bool> showFailed({
    required int id,
    required String title,
    String? subtitle,
  }) async {
    calls.add(
      _RecordedNotifyCall('showFailed', {
        'id': id,
        'title': title,
        'subtitle': subtitle,
      }),
    );
    return true;
  }

  @override
  Future<bool> cancel(int id) async {
    calls.add(_RecordedNotifyCall('cancel', {'id': id}));
    return true;
  }

  @override
  Future<bool> cancelAll() async {
    calls.add(const _RecordedNotifyCall('cancelAll', {}));
    return true;
  }
}

Widget _wrapApp(
  Widget child, {
  required ThemeData theme,
  Locale locale = const Locale('en'),
  List<dynamic> overrides = const [],
}) => ProviderScope(
  overrides: overrides.cast(),
  child: MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: theme,
    home: child,
  ),
);

FiraOfflineDownload _dl({
  required int id,
  required String title,
  String? subtitle,
  String uid = 'local:ep',
  String status = 'completed',
  int done = 100,
  int total = 100,
  int updatedAt = 100,
  String? error,
}) => FiraOfflineDownload(
  itemId: id,
  itemUid: uid,
  title: title,
  subtitle: subtitle,
  container: 'mkv',
  localPath: '/offline/item_$id.mkv',
  status: status,
  bytesDone: done,
  bytesTotal: total,
  error: error,
  updatedAt: updatedAt,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parseEpisodeMarker & groupOfflineDownloadsBySeries', () {
    test('parses S01E02, S1E2, Season/Ep, and CJK episode patterns', () {
      final m1 = parseEpisodeMarker(
        title: 'Breaking Bad - S01E02 - Cat in the Bag',
      );
      expect(m1?.season, 1);
      expect(m1?.episode, 2);
      expect(m1?.code, 'S01E02');
      expect(m1?.seriesTitle, 'Breaking Bad');

      final m2 = parseEpisodeMarker(
        title: 'That Would Be Enough',
        subtitle: 'Andor · S1E3',
      );
      expect(m2?.season, 1);
      expect(m2?.episode, 3);
      expect(m2?.seriesTitle, 'Andor');

      final m3 = parseEpisodeMarker(
        title: 'My Show Season 2 Ep 4',
      );
      expect(m3?.season, 2);
      expect(m3?.episode, 4);
      expect(m3?.seriesTitle, 'My Show');

      final m4 = parseEpisodeMarker(title: '进击的巨人 第1季 第2集');
      expect(m4?.season, 1);
      expect(m4?.episode, 2);
      expect(m4?.seriesTitle, '进击的巨人');
    });

    test('groups multi-season episodes sorted, leaves movies ungrouped, computes aggregates', () {
      final items = [
        _dl(
          id: 10,
          title: 'Andor - S02E01',
          status: 'downloading',
          done: 250,
          total: 1000,
          updatedAt: 500,
        ),
        _dl(
          id: 1,
          title: 'Interstellar',
          uid: 'tmdb:movie:1',
          status: 'completed',
          done: 2000,
          total: 2000,
          updatedAt: 100,
        ),
        _dl(
          id: 12,
          title: 'andor · s01e03',
          status: 'paused',
          done: 500,
          total: 1000,
          updatedAt: 300,
        ),
        _dl(
          id: 11,
          title: 'Andor S1E1',
          status: 'completed',
          done: 1000,
          total: 1000,
          updatedAt: 200,
        ),
        _dl(
          id: 13,
          title: 'Andor - S01E02',
          status: 'failed',
          done: 0,
          total: 1000,
          error: 'timeout',
          updatedAt: 400,
        ),
      ];

      final grouped = groupOfflineDownloadsBySeries(items);
      expect(grouped.standaloneItems.map((e) => e.itemId), [1]);
      expect(grouped.seriesGroups.length, 1);

      final g = grouped.seriesGroups.single;
      expect(g.groupKey, 'title:andor');
      expect(g.episodes.map((e) => e.itemId).toList(), [11, 13, 12, 10]);
      expect(g.episodeCount, 4);
      expect(g.completedCount, 1);
      expect(g.activeCount, 1);
      expect(g.pausedCount, 1);
      expect(g.failedCount, 1);
      expect(g.doneBytes, 1750);
      expect(g.totalBytes, 4000);
      expect(g.progress, closeTo(1750 / 4000, 0.0001));
      expect(g.timestamp, 500);
    });

    test('groups by resolved parentId even when titles lack episode markers', () {
      final items = [
        _dl(id: 21, title: 'Cat in the Bag', uid: 'tmdb:episode:21'),
        _dl(id: 20, title: 'Pilot', uid: 'tmdb:episode:20'),
      ];
      const meta = {
        20: OfflineSeriesMeta(
          parentId: 900,
          seriesTitle: 'Breaking Bad',
          posterPath: 'https://example.invalid/bb.jpg',
          seasonNo: 1,
          episodeNo: 1,
        ),
        21: OfflineSeriesMeta(
          parentId: 900,
          seriesTitle: 'Breaking Bad',
          seasonNo: 1,
          episodeNo: 2,
        ),
      };

      final grouped = groupOfflineDownloadsBySeries(items, seriesMeta: meta);
      expect(grouped.seriesGroups.length, 1);
      final g = grouped.seriesGroups.single;
      expect(g.groupKey, 'series:900');
      expect(g.parentId, 900);
      expect(g.seriesTitle, 'Breaking Bad');
      expect(g.posterPath, 'https://example.invalid/bb.jpg');
      expect(g.episodes.map((e) => e.itemId).toList(), [20, 21]);
    });

    test('does not falsely merge unrelated episodes with only S01E01 subtitle', () {
      final items = [
        _dl(id: 31, title: 'Pilot', subtitle: 'S01E01'),
        _dl(id: 32, title: 'Genesis', subtitle: 'S01E02'),
      ];
      final grouped = groupOfflineDownloadsBySeries(items);
      expect(grouped.seriesGroups, isEmpty);
      expect(grouped.standaloneItems.length, 2);
    });

    test('offlineSeriesMetaProvider safely resolves parent detail and swallows errors', () async {
      final fake = _SeriesFakeCore(
        const [],
        details: {
          50: const FiraMediaDetail(
            summary: FiraMediaItem(
              id: 50,
              uid: 'tmdb:episode:50',
              kind: 'episode',
              parentId: 5,
              seasonNo: 1,
              episodeNo: 4,
              title: 'Episode 4',
              durationMs: 2400000,
              positionMs: 0,
              isWatched: false,
              isFavorite: false,
              childCount: 0,
            ),
          ),
          5: const FiraMediaDetail(
            summary: FiraMediaItem(
              id: 5,
              uid: 'tmdb:series:5',
              kind: 'series',
              title: 'Severance',
              durationMs: 0,
              positionMs: 0,
              isWatched: false,
              isFavorite: false,
              childCount: 9,
            ),
          ),
        },
      );

      final container = ProviderContainer(
        overrides: [firaCoreProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final meta = await container.read(offlineSeriesMetaProvider(50).future);
      expect(meta?.parentId, 5);
      expect(meta?.seriesTitle, 'Severance');
      expect(meta?.seasonNo, 1);
      expect(meta?.episodeNo, 4);

      fake.throwOnDetail = true;
      final failed = await container.read(offlineSeriesMetaProvider(99).future);
      expect(failed, isNull);
    });
  });

  group('SeriesDownloadGroupCard & DownloadsPage responsive UI', () {
    testWidgets('defaults to expanded preserving episode keys, collapses and re-expands on tap', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final items = [
        _dl(
          id: 101,
          title: 'Severance - S01E01',
          uid: 'tmdb:episode:101',
          status: 'completed',
          done: 500 * 1024 * 1024,
          total: 500 * 1024 * 1024,
        ),
        _dl(
          id: 102,
          title: 'Severance - S01E02',
          uid: 'tmdb:episode:102',
          status: 'downloading',
          done: 250 * 1024 * 1024,
          total: 500 * 1024 * 1024,
        ),
        _dl(
          id: 103,
          title: 'Dune',
          uid: 'tmdb:movie:103',
          status: 'completed',
          done: 1024 * 1024 * 1024,
          total: 1024 * 1024 * 1024,
        ),
      ];
      final fake = _SeriesFakeCore(items);

      await tester.pumpWidget(
        _wrapApp(
          const DownloadsPage(),
          theme: firaDarkTheme(),
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        ),
      );
      await tester.pumpAndSettle();

      // Default expanded preserves inner keys immediately.
      expect(
        find.byKey(const Key('series_download_group_title:severance')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('library_download_card_101')), findsOneWidget);
      expect(find.byKey(const Key('library_download_card_102')), findsOneWidget);
      expect(find.byKey(const Key('library_download_card_103')), findsOneWidget);
      expect(find.text('1/2'), findsOneWidget);

      // Collapse group.
      await tester.tap(
        find.byKey(const Key('series_download_group_toggle_title:severance')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library_download_card_101')), findsNothing);
      expect(find.byKey(const Key('library_download_card_102')), findsNothing);
      expect(find.byKey(const Key('library_download_card_103')), findsOneWidget);

      // Re-expand group.
      await tester.tap(
        find.byKey(const Key('series_download_group_toggle_title:severance')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('library_download_card_101')), findsOneWidget);
      expect(find.byKey(const Key('library_download_card_102')), findsOneWidget);
    });

    testWidgets('renders source section headers when Library and Web tasks coexist', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fake = _SeriesFakeCore([
        _dl(id: 1, title: 'Dune', uid: 'tmdb:movie:1'),
      ]);
      final webEntries = buildUnifiedDownloadEntries(
        libraryItems: fake.items,
        webTasks: const [
          WebDownloadTask(
            id: 'w1',
            title: 'Web Clip',
            pageUrl: 'https://example.org',
            streamLabel: 'MP4',
            streamUrl: 'https://example.org/v.mp4',
            localPath: '/tmp/v.mp4',
            partPath: '/tmp/v.mp4.part',
            bytesReceived: 100,
            totalBytes: 100,
            status: WebDownloadStatus.completed,
            createdAtMs: 1,
            updatedAtMs: 2,
          ),
        ],
        ytTasks: const [],
        filter: DownloadFilter.all,
        sortMode: DownloadSortMode.default_,
        searchQuery: '',
      );
      final rows = buildDownloadsQueueRows(
        entries: webEntries,
        sortMode: DownloadSortMode.default_,
        libraryLabel: 'Library',
        webSnifferLabel: 'Web Sniffer',
        ytDownloadLabel: 'yt-download',
        buildCard: (e) => Text(e.title),
      );
      expect(rows.whereType<DownloadsSourceSectionHeader>().length, 2);
    });

    testWidgets('zero overflow across viewports, Dark/OLED/Light themes, and 4 locales', (
      tester,
    ) async {
      final group = groupOfflineDownloadsBySeries([
        _dl(
          id: 201,
          title: 'Very Long Series Name That Should Ellipsize Cleanly - S01E01',
          done: 300 * 1024 * 1024,
          total: 300 * 1024 * 1024,
        ),
        _dl(
          id: 202,
          title: 'Very Long Series Name That Should Ellipsize Cleanly - S01E02',
          status: 'downloading',
          done: 120 * 1024 * 1024,
          total: 300 * 1024 * 1024,
        ),
      ]).seriesGroups.single;

      final matrix = [
        (const Size(360, 780), firaDarkTheme(), const Locale('en')),
        (const Size(360, 780), firaLightTheme(), const Locale('zh', 'CN')),
        (const Size(390, 844), firaDarkTheme(oled: true), const Locale('zh', 'TW')),
        (const Size(720, 900), firaLightTheme(), const Locale('ja')),
        (const Size(1440, 900), firaDarkTheme(), const Locale('en')),
      ];

      for (final (size, theme, locale) in matrix) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SeriesDownloadGroupCard(
                  group: group,
                  onPlay: (_) {},
                  onPause: (_) {},
                  onResume: (_) {},
                  onCancel: (_) {},
                  onRemove: (_) {},
                ),
              ),
            ),
            theme: theme,
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      tester.view.reset();
    });
  });

  group('DownloadNotificationCoordinator & MethodChannel bridge', () {
    test('throttles by 800ms OR 2% delta and deduplicates terminal notifications', () async {
      var now = DateTime.utc(2027, 1, 1, 0, 0, 0);
      final client = _FakeNotifyClient();
      final coordinator = DownloadNotificationCoordinator(
        client: client,
        clock: () => now,
      );

      // First sync primes already-completed item (no stale notification) and posts active item.
      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'lib:1',
          title: 'Old Movie',
          status: DownloadNotifyStatus.completed,
          bytesDone: 100,
          bytesTotal: 100,
        ),
        DownloadNotifySnapshot(
          key: 'lib:2',
          title: 'Episode 1',
          status: DownloadNotifyStatus.active,
          bytesDone: 10,
          bytesTotal: 100,
        ),
      ]);
      expect(client.calls.map((c) => c.method).toList(), ['showProgress']);
      expect(client.calls.single.args['progress'], 10);

      // Within 800ms and <2% delta (10% -> 11%): throttled (no emit).
      now = now.add(const Duration(milliseconds: 300));
      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'lib:1',
          title: 'Old Movie',
          status: DownloadNotifyStatus.completed,
          bytesDone: 100,
          bytesTotal: 100,
        ),
        DownloadNotifySnapshot(
          key: 'lib:2',
          title: 'Episode 1',
          status: DownloadNotifyStatus.active,
          bytesDone: 11,
          bytesTotal: 100,
        ),
      ]);
      expect(client.calls.length, 1);

      // Within 800ms but >=2% delta (10% -> 13%): emits immediately.
      now = now.add(const Duration(milliseconds: 100));
      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'lib:2',
          title: 'Episode 1',
          status: DownloadNotifyStatus.active,
          bytesDone: 13,
          bytesTotal: 100,
        ),
      ]);
      expect(client.calls.length, 2);
      expect(client.calls.last.args['progress'], 13);

      // After >=800ms with <2% delta (13% -> 14%): emits due to elapsed time.
      now = now.add(const Duration(milliseconds: 850));
      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'lib:2',
          title: 'Episode 1',
          status: DownloadNotifyStatus.active,
          bytesDone: 14,
          bytesTotal: 100,
        ),
      ]);
      expect(client.calls.length, 3);
      expect(client.calls.last.args['progress'], 14);

      // Complete transition: emits showComplete ONCE and cancels aggregate progress.
      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'lib:2',
          title: 'Episode 1',
          status: DownloadNotifyStatus.completed,
          bytesDone: 100,
          bytesTotal: 100,
        ),
      ]);
      expect(client.calls.length, 5);
      expect(client.calls[3].method, 'showComplete');
      expect(client.calls[3].args['subtitle'], 'Episode 1');
      expect(client.calls[4].method, 'cancel');
      expect(client.calls[4].args['id'], kAggregateDownloadNotificationId);

      // Repeated completed snapshot is deduplicated.
      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'lib:2',
          title: 'Episode 1',
          status: DownloadNotifyStatus.completed,
          bytesDone: 100,
          bytesTotal: 100,
        ),
      ]);
      expect(client.calls.length, 5);

      // Removing task cancels its terminal notification.
      await coordinator.sync(const []);
      expect(client.calls.length, 6);
      expect(client.calls.last.method, 'cancel');
      expect(
        client.calls.last.args['id'],
        DownloadNotificationCoordinator.terminalIdForKey('lib:2'),
      );
    });

    test('handles failed -> retry -> failed transitions and multi-task aggregate progress', () async {
      final client = _FakeNotifyClient();
      final coordinator = DownloadNotificationCoordinator(
        client: client,
        clock: () => DateTime.utc(2027, 1, 1, 0, 0, 0),
      );

      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'web:w1',
          title: 'Clip A',
          status: DownloadNotifyStatus.active,
          bytesDone: 50,
          bytesTotal: 100,
        ),
        DownloadNotifySnapshot(
          key: 'yt:y1',
          title: 'Clip B',
          status: DownloadNotifyStatus.active,
          bytesDone: 150,
          bytesTotal: 300,
        ),
      ]);
      expect(client.calls.single.method, 'showProgress');
      expect(client.calls.single.args['activeCount'], 2);
      expect(client.calls.single.args['progress'], 50);

      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'web:w1',
          title: 'Clip A',
          status: DownloadNotifyStatus.failed,
          error: 'network reset',
        ),
      ]);
      expect(client.calls[1].method, 'showFailed');
      expect(client.calls[1].args['subtitle'], contains('network reset'));
      expect(client.calls[2].method, 'cancel');

      // Retry restarts task and allows subsequent terminal notification.
      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'web:w1',
          title: 'Clip A',
          status: DownloadNotifyStatus.queued,
        ),
      ]);
      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'web:w1',
          title: 'Clip A',
          status: DownloadNotifyStatus.failed,
          error: 'timeout',
        ),
      ]);
      expect(
        client.calls.where((c) => c.method == 'showFailed').length,
        2,
      );
    });

    test('MethodChannel client sends exact wire calls and handles MissingPluginException gracefully', () async {
      final recorded = <MethodCall>[];
      const channel = MethodChannel(kDownloadNotificationsChannelName);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            recorded.add(call);
            return true;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final client = MethodChannelDownloadNotificationClient(
        isAndroidOverride: () => true,
      );
      expect(
        await client.showProgress(
          id: 9420,
          title: 'Andor',
          subtitle: '45%',
          progress: 45,
          indeterminate: false,
          activeCount: 1,
        ),
        isTrue,
      );
      expect(recorded.single.method, 'showProgress');
      expect(recorded.single.arguments, {
        'id': 9420,
        'title': 'Andor',
        'subtitle': '45%',
        'progress': 45,
        'indeterminate': false,
        'activeCount': 1,
      });

      final noOpClient = MethodChannelDownloadNotificationClient(
        isAndroidOverride: () => false,
      );
      expect(await noOpClient.cancel(9420), isFalse);
      expect(recorded.length, 1);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            throw MissingPluginException('missing');
          });
      expect(await client.cancelAll(), isFalse);
    });

    test('buildDownloadNotifySnapshots maps Library, Web, and yt-dlp tasks', () {
      final snapshots = buildDownloadNotifySnapshots(
        libraryItems: [
          _dl(id: 1, title: 'Lib Movie', status: 'downloading', done: 40, total: 80),
        ],
        webTasks: const [
          WebDownloadTask(
            id: 'w1',
            title: 'Web Video',
            pageUrl: 'https://example.org',
            streamLabel: 'MP4',
            streamUrl: 'https://example.org/v.mp4',
            localPath: '/tmp/v.mp4',
            partPath: '/tmp/v.mp4.part',
            bytesReceived: 20,
            totalBytes: 100,
            status: WebDownloadStatus.paused,
            createdAtMs: 1,
            updatedAtMs: 2,
          ),
        ],
        ytTasks: const [],
      );
      expect(snapshots.length, 2);
      expect(snapshots[0].key, 'lib:1');
      expect(snapshots[0].status, DownloadNotifyStatus.active);
      expect(snapshots[1].key, 'web:w1');
      expect(snapshots[1].status, DownloadNotifyStatus.paused);
    });

    test('audit regression: cold-start hydration of terminal items emits zero stale alerts and serializes concurrent syncs', () async {
      final client = _FakeNotifyClient();
      final coordinator = DownloadNotificationCoordinator(
        client: client,
        clock: () => DateTime.utc(2027, 1, 1, 0, 0, 0),
      );

      // Empty synchronous initial snapshot before disk/Rust hydration.
      await coordinator.sync(const []);
      // Hydrated completed/failed history arriving later must NOT notify.
      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'web:old_done',
          title: 'Old Web Clip',
          status: DownloadNotifyStatus.completed,
          bytesDone: 100,
          bytesTotal: 100,
        ),
        DownloadNotifySnapshot(
          key: 'lib:old_fail',
          title: 'Old Failed Movie',
          status: DownloadNotifyStatus.failed,
          error: 'timeout',
        ),
      ]);
      expect(client.calls, isEmpty);

      // Concurrent overlapping syncs serialize without duplicate terminal alerts.
      await Future.wait([
        coordinator.sync(const [
          DownloadNotifySnapshot(
            key: 'lib:live',
            title: 'Live Ep',
            status: DownloadNotifyStatus.active,
            bytesDone: 10,
            bytesTotal: 100,
          ),
        ]),
        coordinator.sync(const [
          DownloadNotifySnapshot(
            key: 'lib:live',
            title: 'Live Ep',
            status: DownloadNotifyStatus.completed,
            bytesDone: 100,
            bytesTotal: 100,
          ),
        ]),
        coordinator.sync(const [
          DownloadNotifySnapshot(
            key: 'lib:live',
            title: 'Live Ep',
            status: DownloadNotifyStatus.completed,
            bytesDone: 100,
            bytesTotal: 100,
          ),
        ]),
      ]);
      expect(client.calls.where((c) => c.method == 'showComplete').length, 1);
      expect(client.calls.where((c) => c.method == 'cancel').length, 1);
    });

    test('audit regression: mixed byte-tracked and percent-only tasks average cleanly, unknown task goes indeterminate', () async {
      final client = _FakeNotifyClient();
      final coordinator = DownloadNotificationCoordinator(
        client: client,
        clock: () => DateTime.utc(2027, 1, 1, 0, 0, 0),
      );

      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'lib:1',
          title: 'Byte Movie',
          status: DownloadNotifyStatus.active,
          bytesDone: 1000,
          bytesTotal: 2000,
        ),
        DownloadNotifySnapshot(
          key: 'yt:1',
          title: 'Percent Clip',
          status: DownloadNotifyStatus.active,
          progressPercent: 10,
        ),
      ]);
      expect(client.calls.last.args['indeterminate'], isFalse);
      expect(client.calls.last.args['progress'], 30);

      await coordinator.sync(const [
        DownloadNotifySnapshot(
          key: 'lib:1',
          title: 'Byte Movie',
          status: DownloadNotifyStatus.active,
          bytesDone: 1000,
          bytesTotal: 2000,
        ),
        DownloadNotifySnapshot(
          key: 'yt:2',
          title: 'Unknown Clip',
          status: DownloadNotifyStatus.active,
        ),
      ]);
      expect(client.calls.last.args['indeterminate'], isTrue);
    });

    testWidgets('audit regression: incomplete episode with bytesTotal==0 shows indeterminate bar and series keys preserve collapse state across sort', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final items = [
        _dl(
          id: 301,
          title: 'Alpha Show - S01E01',
          uid: 'tmdb:episode:301',
          status: 'downloading',
          done: 50 * 1024 * 1024,
          total: 0,
        ),
        _dl(
          id: 302,
          title: 'Alpha Show - S01E02',
          uid: 'tmdb:episode:302',
          status: 'queued',
          done: 0,
          total: 0,
        ),
        _dl(
          id: 401,
          title: 'Zeta Show - S01E01',
          uid: 'tmdb:episode:401',
          status: 'completed',
          done: 100 * 1024 * 1024,
          total: 100 * 1024 * 1024,
        ),
        _dl(
          id: 402,
          title: 'Zeta Show - S01E02',
          uid: 'tmdb:episode:402',
          status: 'completed',
          done: 100 * 1024 * 1024,
          total: 100 * 1024 * 1024,
        ),
      ];

      final grouped = groupOfflineDownloadsBySeries(items);
      final alpha = grouped.seriesGroups.firstWhere((g) => g.groupKey == 'title:alpha show');
      expect(alpha.hasUnknownTotal, isTrue);
      expect(alpha.progress, 0.0);

      final fake = _SeriesFakeCore(items);
      await tester.pumpWidget(
        _wrapApp(
          const DownloadsPage(),
          theme: firaDarkTheme(),
          overrides: [firaCoreProvider.overrideWithValue(fake)],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final alphaBar = tester.widget<LinearProgressIndicator>(
        find.descendant(
          of: find.byKey(const Key('series_download_group_title:alpha show')),
          matching: find.byType(LinearProgressIndicator),
        ).first,
      );
      expect(alphaBar.value, isNull);
      expect(find.textContaining('50.0 MB / 50.0 MB'), findsNothing);

      // Collapse Zeta Show, then re-sort by Largest so positions swap while keyed.
      await tester.tap(
        find.byKey(const Key('series_download_group_toggle_title:zeta show')),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('library_download_card_401')), findsNothing);
      expect(find.byKey(const Key('library_download_card_301')), findsOneWidget);

      await tester.tap(find.byKey(const Key('downloads_sort_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const Key('downloads_sort_largest')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // After sorting Largest first (Zeta 200MB moves before Alpha 0MB),
      // Zeta MUST stay collapsed and Alpha MUST stay expanded.
      expect(find.byKey(const Key('library_download_card_401')), findsNothing);
      expect(find.byKey(const Key('library_download_card_301')), findsOneWidget);
    });

    test('audit regression: toggling yt-download plugin keeps coordinator instance and cancels active notification', () async {
      final client = _FakeNotifyClient();
      final activeYt = FiraYtDownloadTask(
        id: 'yt_live',
        url: 'https://example.org/v',
        title: 'Live YT',
        formatSelector: 'best',
        qualityLabel: '1080p',
        status: 'downloading',
        progress: 0.25,
        bytesDone: 25,
        bytesTotal: 100,
        createdAt: 1,
        updatedAt: 2,
      );
      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(_SeriesFakeCore(const [])),
          downloadNotificationClientProvider.overrideWithValue(client),
          communityAppStoreChannelProvider.overrideWithValue(false),
          ytDownloadTasksProvider.overrideWith((_) async => [activeYt]),
        ],
      );
      addTearDown(container.dispose);

      final before = container.read(downloadNotificationBridgeProvider);
      await container
          .read(officialYtDownloadPluginProvider.notifier)
          .setEnabled(true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final during = container.read(downloadNotificationBridgeProvider);
      expect(identical(before, during), isTrue);
      expect(client.calls.any((c) => c.method == 'showProgress'), isTrue);

      await container
          .read(officialYtDownloadPluginProvider.notifier)
          .setEnabled(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final after = container.read(downloadNotificationBridgeProvider);
      expect(identical(before, after), isTrue);
      expect(
        client.calls.any(
          (c) =>
              c.method == 'cancel' &&
              c.args['id'] == kAggregateDownloadNotificationId,
        ),
        isTrue,
      );
    });
  });
}
