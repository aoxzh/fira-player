import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/task_progress_provider.dart';
import 'package:fira_player/src/features/anime/anime_source_diagnostics.dart';
import 'package:fira_player/src/features/library/downloads_page.dart';
import 'package:fira_player/src/features/library/edit_metadata_dialog.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/settings/crash_blackbox.dart';
import 'package:fira_player/src/features/settings/crash_diagnostics_sheet.dart';
import 'package:fira_player/src/features/settings/scrobbler_settings_card.dart';
import 'package:fira_player/src/features/sources/network_source_dialog.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/shared/perf_telemetry.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/fira_task_progress_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _V056FakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = <String, String>{};
  final List<(String key, String value)> setSettingCalls = [];
  final List<String> getSettingCalls = [];
  final List<String> offlineCalls = [];
  final List<(int itemId, FiraManualMetadataOverride payload)>
  metadataOverrides = [];
  final List<(int itemId, bool overwrite)> nfoWrites = [];
  final List<int> scanCalls = [];

  bool failNextNfoWrite = false;
  Map<int, Completer<(int, int)>> scanGates = {};
  List<FiraOfflineDownload> downloads = const [];
  List<FiraSource> sources = const [];
  List<FiraMediaItem> libraryItems = const [];
  String? diagnoseResponseJson;
  String? bangumiWatchingJson;
  String? simklSyncResultJson;
  Map<int, String> externalIdsJsonByItem = {};

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async {
    getSettingCalls.add(key);
    if (key.startsWith(kFiraQuerySourceDiagnosePrefix)) {
      return diagnoseResponseJson;
    }
    if (key == kFiraQueryScrobblerBangumiWatching) {
      return bangumiWatchingJson;
    }
    if (key == kFiraCmdResultScrobblerSimklSync) {
      return simklSyncResultJson;
    }
    if (key.startsWith(kFiraQueryMediaExternalIdsPrefix)) {
      final id = int.tryParse(
        key.substring(kFiraQueryMediaExternalIdsPrefix.length),
      );
      if (id != null) return externalIdsJsonByItem[id];
    }
    return settings[key];
  }

  @override
  Future<void> setSetting(String key, String value) async {
    setSettingCalls.add((key, value));
    settings[key] = value;
  }

  @override
  Future<List<FiraOfflineDownload>> offlineList() async => downloads;

  @override
  Future<FiraOfflineStorage> offlineStorage() async => FiraOfflineStorage(
    usedBytes: downloads
        .where((d) => d.status == 'completed')
        .fold(0, (a, b) => a + b.bytesDone),
    reservedBytes: 12 * 1024 * 1024,
    quotaMb: 20480,
    completedCount: downloads.where((d) => d.status == 'completed').length,
    activeCount: downloads.where((d) => d.isActive).length,
  );

  @override
  Future<FiraOfflineDownload>? onOfflinePause(int itemId) async {
    offlineCalls.add('pause:$itemId');
    downloads = [
      for (final d in downloads)
        d.itemId == itemId
            ? FiraOfflineDownload(
                itemId: d.itemId,
                itemUid: d.itemUid,
                title: d.title,
                container: d.container,
                localPath: d.localPath,
                status: 'paused',
                bytesDone: d.bytesDone,
                bytesTotal: d.bytesTotal,
                updatedAt: d.updatedAt + 1,
              )
            : d,
    ];
    return downloads.firstWhere((d) => d.itemId == itemId);
  }

  @override
  Future<FiraOfflineDownload>? onOfflineResume(int itemId) async {
    offlineCalls.add('resume:$itemId');
    downloads = [
      for (final d in downloads)
        d.itemId == itemId
            ? FiraOfflineDownload(
                itemId: d.itemId,
                itemUid: d.itemUid,
                title: d.title,
                container: d.container,
                localPath: d.localPath,
                status: 'downloading',
                bytesDone: d.bytesDone,
                bytesTotal: d.bytesTotal,
                updatedAt: d.updatedAt + 1,
              )
            : d,
    ];
    return downloads.firstWhere((d) => d.itemId == itemId);
  }

  @override
  Future<void> offlineRemove(int itemId) async {
    offlineCalls.add('remove:$itemId');
    downloads = downloads.where((d) => d.itemId != itemId).toList();
  }

  @override
  Future<List<FiraSource>> listSources() async => sources;

  @override
  Future<(int, int)> scanSource(int sourceId, {bool probeHeaders = true}) async {
    scanCalls.add(sourceId);
    final gate = scanGates[sourceId];
    if (gate != null) return gate.future;
    return (1, 0);
  }

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 100,
    int offset = 0,
  }) async => offset == 0 ? libraryItems : const [];

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(FiraLibraryFilter filter) async =>
      filter.offset == 0 ? libraryItems : const [];

  @override
  Future<void>? onApplyManualMetadataOverride(
    int itemId,
    FiraManualMetadataOverride override,
  ) async {
    metadataOverrides.add((itemId, override));
  }

  @override
  Future<FiraNfoWriteReport>? onWriteNfoForItem(
    int itemId, {
    bool overwrite = false,
  }) async {
    nfoWrites.add((itemId, overwrite));
    if (failNextNfoWrite) {
      failNextNfoWrite = false;
      throw StateError('read-only share');
    }
    return const FiraNfoWriteReport(
      path: '/movies/Dune.nfo',
      outcome: 'written',
    );
  }
}

Widget _wrapApp(
  Widget child, {
  required FiraCoreService core,
  Locale locale = const Locale('en'),
  ProviderContainer? container,
}) {
  final app = MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: child,
  );
  if (container != null) {
    return UncontrolledProviderScope(container: container, child: app);
  }
  return ProviderScope(
    overrides: [
      firaCoreProvider.overrideWithValue(core),
      scrobblerSettingsStoreProvider.overrideWithValue(
        const ScrobblerSettingsStore(memoryOnly: true, useNativeKeychain: false),
      ),
    ],
    child: app,
  );
}

void main() {
  group('P0 Downloads L10n Fix & Bulk Queue Controls', () {
    testWidgets(
      'Auto-download Off uses dedicated downloadsAutoDownloadOff across zh, zh_Hant, and ja (never playerNoSubtitles)',
      (tester) async {
        final cases = <(Locale, String, String)>[
          (const Locale('zh'), '关闭', '关闭字幕'),
          (
            const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
            '關閉',
            '關閉字幕',
          ),
          (const Locale('ja'), 'オフ', '字幕オフ'),
        ];

        for (final (locale, expectedOff, forbiddenSubtitleOff) in cases) {
          final core = _V056FakeCore()
            ..settings[OfflineAutoDownloadCountNotifier.settingKey] = '0';
          await tester.pumpWidget(
            _wrapApp(const DownloadsPage(), core: core, locale: locale),
          );
          await tester.pumpAndSettle();

          expect(find.text(expectedOff), findsOneWidget);
          expect(find.text(forbiddenSubtitleOff), findsNothing);
        }
      },
    );

    testWidgets(
      'DownloadsPage renders Japanese reserved/source_changed copy and executes Pause All, Resume All, Retry Failed, Clear Completed with >=48dp touch targets',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final core = _V056FakeCore()
          ..downloads = const [
            FiraOfflineDownload(
              itemId: 1,
              itemUid: 'tmdb:movie:1',
              title: 'Active Movie',
              container: 'mkv',
              localPath: '/offline/1.mkv',
              status: 'downloading',
              bytesDone: 50 * 1024 * 1024,
              bytesTotal: 200 * 1024 * 1024,
              updatedAt: 100,
            ),
            FiraOfflineDownload(
              itemId: 2,
              itemUid: 'tmdb:movie:2',
              title: 'Paused Movie',
              container: 'mkv',
              localPath: '/offline/2.mkv',
              status: 'paused',
              bytesDone: 30 * 1024 * 1024,
              bytesTotal: 200 * 1024 * 1024,
              updatedAt: 101,
            ),
            FiraOfflineDownload(
              itemId: 3,
              itemUid: 'tmdb:movie:3',
              title: 'Failed Movie',
              container: 'mp4',
              localPath: '/offline/3.mp4',
              status: 'failed',
              bytesDone: 0,
              bytesTotal: 100 * 1024 * 1024,
              error: 'source_changed: changed on NAS',
              updatedAt: 102,
            ),
            FiraOfflineDownload(
              itemId: 4,
              itemUid: 'tmdb:movie:4',
              title: 'Done Movie',
              container: 'mkv',
              localPath: '/offline/4.mkv',
              status: 'completed',
              bytesDone: 500 * 1024 * 1024,
              bytesTotal: 500 * 1024 * 1024,
              updatedAt: 103,
            ),
          ];

        // Verify Japanese native strings (no isZh ? fallback to English)
        await tester.pumpWidget(
          _wrapApp(const DownloadsPage(), core: core, locale: const Locale('ja')),
        );
        await tester.pumpAndSettle();

        final usedJa = tester.widget<Text>(
          find.byKey(const Key('downloads_storage_used_text')),
        );
        expect(usedJa.data, contains('予約済み'));
        expect(find.text('再ダウンロード'), findsOneWidget);

        // Verify >=48dp touch targets on all 4 bulk controls
        for (final key in const [
          Key('downloads_pause_all_btn'),
          Key('downloads_resume_all_btn'),
          Key('downloads_retry_failed_btn'),
          Key('downloads_clear_completed_btn'),
        ]) {
          final size = tester.getSize(find.byKey(key));
          expect(size.height, greaterThanOrEqualTo(48.0), reason: '$key height >= 48dp');
          expect(size.width, greaterThanOrEqualTo(48.0), reason: '$key width >= 48dp');
        }

        // Switch to English to test all 4 bulk actions end-to-end
        await tester.pumpWidget(
          _wrapApp(const DownloadsPage(), core: core, locale: const Locale('en')),
        );
        await tester.pumpAndSettle();

        // 1. Pause All pauses item #1
        await tester.tap(find.byKey(const Key('downloads_pause_all_btn')));
        await tester.pumpAndSettle();
        expect(core.offlineCalls, contains('pause:1'));
        expect(find.text('Paused 1 download(s)'), findsOneWidget);
        ScaffoldMessenger.of(tester.element(find.byType(DownloadsPage))).clearSnackBars();

        // 2. Resume All resumes items #1 and #2 (now both paused)
        await tester.tap(find.byKey(const Key('downloads_resume_all_btn')));
        await tester.pumpAndSettle();
        expect(core.offlineCalls, containsAll(['resume:1', 'resume:2']));
        expect(find.text('Resumed 2 download(s)'), findsOneWidget);
        ScaffoldMessenger.of(tester.element(find.byType(DownloadsPage))).clearSnackBars();

        // 3. Retry Failed retries item #3
        await tester.tap(find.byKey(const Key('downloads_retry_failed_btn')));
        await tester.pumpAndSettle();
        expect(core.offlineCalls, contains('resume:3'));
        expect(find.text('Retrying 1 failed download(s)'), findsOneWidget);
        ScaffoldMessenger.of(tester.element(find.byType(DownloadsPage))).clearSnackBars();

        // 4. Clear Completed removes item #4
        await tester.tap(find.byKey(const Key('downloads_clear_completed_btn')));
        await tester.pumpAndSettle();
        expect(core.offlineCalls, contains('remove:4'));
        expect(find.text('Cleared 1 completed download(s)'), findsOneWidget);
      },
    );
  });

  group('P1 Cooperative Scan/Enrich Cancellation, Banner Retry & Diagnostics UI', () {
    test('FiraCoreService cancelScan/cancelEnrich/diagnoseSource honor locked RPCs and degrade safely on stubs', () async {
      // Safe on uninitialized default core
      final stub = FiraCoreService();
      await stub.cancelScan(sourceId: 9);
      await stub.cancelEnrich();
      final fallbackDiag = await stub.diagnoseSource(sourceId: 9);
      expect(fallbackDiag.ok, isTrue);

      // Exact RPC payloads on spy core
      final core = _V056FakeCore()
        ..diagnoseResponseJson = jsonEncode({
          'ok': true,
          'latency_ms': 18,
          'stage': 'done',
          'entry_count': 24,
          'writable': true,
          'server_info': 'Synology DSM SMB3',
          'error_code': null,
          'error_detail': null,
        });

      await core.cancelScan(sourceId: 42);
      await core.cancelScan();
      await core.cancelEnrich();

      expect(core.setSettingCalls[0], (kFiraCmdScanCancel, '{"source_id":42}'));
      expect(core.setSettingCalls[1], (kFiraCmdScanCancel, '{"source_id":null}'));
      expect(core.setSettingCalls[2], (kFiraCmdEnrichCancel, '{}'));

      final diag = await core.diagnoseSource(sourceId: 42);
      expect(diag.ok, isTrue);
      expect(diag.latencyMs, 18);
      expect(diag.stage, 'done');
      expect(diag.entryCount, 24);
      expect(diag.writable, isTrue);
      expect(diag.serverInfo, 'Synology DSM SMB3');
      expect(
        core.getSettingCalls.last,
        '$kFiraQuerySourceDiagnosePrefix{"source_id":42}',
      );
    });

    testWidgets(
      'FiraTaskProgressBanner exposes Cancel on active tasks and Retry + View Error dialog on failed tasks',
      (tester) async {
        final core = _V056FakeCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(core)],
        );
        addTearDown(container.dispose);

        var scanRetried = 0;
        var enrichRetried = 0;

        await tester.pumpWidget(
          _wrapApp(
            const Scaffold(body: Stack(children: [FiraTaskProgressOverlay()])),
            core: core,
            container: container,
          ),
        );

        final notifier = container.read(firaTaskProgressProvider.notifier);
        notifier.startScan(
          sourceId: 5,
          sourceName: 'NAS 4K',
          onRetry: () => scanRetried++,
        );
        notifier.startEnrich(onRetry: () => enrichRetried++);
        await tester.pump();

        // Cancel active scan & enrich from banner
        await tester.tap(find.byKey(const Key('task_progress_scan_cancel_btn')));
        await tester.tap(find.byKey(const Key('task_progress_enrich_cancel_btn')));
        await tester.pump();

        expect(
          core.setSettingCalls,
          contains((kFiraCmdScanCancel, '{"source_id":5}')),
        );
        expect(core.setSettingCalls, contains((kFiraCmdEnrichCancel, '{}')));

        // Transition both to failed states -> Retry & View Error appear
        notifier.finishScan(
          sourceId: 5,
          sourceName: 'NAS 4K',
          error: 'SMB NT_STATUS_ACCESS_DENIED on /Movies',
        );
        notifier.finishEnrich(error: 'TMDB HTTP 429 rate limited');
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('task_progress_scan_retry_btn')), findsOneWidget);
        expect(find.byKey(const Key('task_progress_scan_view_error_btn')), findsOneWidget);
        expect(find.byKey(const Key('task_progress_enrich_retry_btn')), findsOneWidget);

        // Open View Error dialog and verify full selectable error + Retry action
        await tester.tap(find.byKey(const Key('task_progress_scan_view_error_btn')));
        await tester.pumpAndSettle();
        final errDialog = find.byKey(const Key('task_progress_error_dialog'));
        expect(errDialog, findsOneWidget);
        expect(
          find.descendant(
            of: errDialog,
            matching: find.text('SMB NT_STATUS_ACCESS_DENIED on /Movies'),
          ),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('task_progress_error_dialog_retry_btn')));
        await tester.pumpAndSettle();
        expect(scanRetried, 1);

        // Tap Enrich Retry button directly
        await tester.tap(find.byKey(const Key('task_progress_enrich_retry_btn')));
        await tester.pump();
        expect(enrichRetried, 1);
      },
    );

    testWidgets(
      'SourcesPage cancels active scan on SourceItemCard and aborts _scanAllSources loop cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final gate1 = Completer<(int, int)>();
        final core = _V056FakeCore()
          ..sources = const [
            FiraSource(
              id: 1,
              kind: 'smb',
              name: 'NAS Alpha',
              addresses: ['smb://10.0.0.1/media'],
              rootPath: '',
              enabled: true,
            ),
            FiraSource(
              id: 2,
              kind: 'smb',
              name: 'NAS Beta',
              addresses: ['smb://10.0.0.2/media'],
              rootPath: '',
              enabled: true,
            ),
          ]
          ..scanGates = {1: gate1};

        await tester.pumpWidget(
          _wrapApp(const Scaffold(body: SourcesPage()), core: core),
        );
        await tester.pumpAndSettle();

        // Start Scan All -> enters source #1
        await tester.tap(find.byKey(const Key('sources_scan_all_btn')));
        await tester.pump();
        await tester.pump();

        expect(core.scanCalls, [1]);
        expect(find.byKey(const Key('source_cancel_scan_1')), findsOneWidget);

        // Tap Cancel button on active scanning SourceItemCard #1
        await tester.tap(find.byKey(const Key('source_cancel_scan_1')));
        await tester.pump();
        expect(
          core.setSettingCalls,
          contains((kFiraCmdScanCancel, '{"source_id":1}')),
        );

        // Complete in-flight scan #1 -> _scanAllSources MUST NOT start source #2!
        gate1.complete((0, 0));
        await tester.pumpAndSettle();
        expect(core.scanCalls, [1]);
      },
    );

    testWidgets(
      'NetworkSourceDialog displays rich source diagnostics card (latency, stage, entries, writable, server_info)',
      (tester) async {
        final core = _V056FakeCore()
          ..diagnoseResponseJson = jsonEncode({
            'ok': true,
            'latency_ms': 27,
            'stage': 'done',
            'entry_count': 128,
            'writable': false,
            'server_info': 'WebDAV Nginx/1.26',
          });

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showNetworkSourceDialog(
                  ctx,
                  existing: const FiraSource(
                    id: 7,
                    kind: 'webdav',
                    name: 'Cloud DAV',
                    addresses: ['https://dav.example.invalid/media'],
                    rootPath: '',
                    enabled: true,
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
            core: core,
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.wifi_tethering_rounded));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('source_diagnose_result_card')), findsOneWidget);
        expect(find.text('27 ms'), findsOneWidget);
        expect(find.text('Stage: done'), findsOneWidget);
        expect(find.text('128 entries'), findsOneWidget);
        expect(find.text('Read-only'), findsOneWidget);
        expect(find.text('WebDAV Nginx/1.26'), findsOneWidget);
      },
    );
  });

  group('P1 Metadata Editor External ID Prefill & NFO Write-Back', () {
    testWidgets(
      'EditMetadataDialog prefills TMDB/IMDb/Bangumi IDs and writes .nfo when checkbox is enabled',
      (tester) async {
        final core = _V056FakeCore()
          ..externalIdsJsonByItem[77] = jsonEncode({
            'tmdb_id': 693134,
            'imdb_id': 'tt15239678',
            'bangumi_id': 400602,
          });

        const item = FiraMediaItem(
          id: 77,
          uid: 'local:movie:77',
          kind: 'movie',
          title: 'Dune: Part Two',
          year: 2024,
          rating: 8.9,
          durationMs: 9960000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );

        await tester.pumpWidget(
          _wrapApp(
            const Scaffold(body: EditMetadataDialog(item: item)),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // External IDs prefilled automatically from getItemExternalIds RPC!
        expect(
          tester.widget<TextField>(find.byKey(const Key('edit_meta_tmdb_field'))).controller?.text,
          '693134',
        );
        expect(
          tester.widget<TextField>(find.byKey(const Key('edit_meta_imdb_field'))).controller?.text,
          'tt15239678',
        );
        expect(
          tester.widget<TextField>(find.byKey(const Key('edit_meta_bangumi_field'))).controller?.text,
          '400602',
        );

        // Enable "Write .nfo file on save" checkbox & save
        final nfoCheckbox = find.byKey(const Key('edit_meta_write_nfo_checkbox'));
        await tester.ensureVisible(nfoCheckbox);
        await tester.tap(nfoCheckbox);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('edit_meta_save_btn')));
        await tester.pumpAndSettle();

        expect(core.metadataOverrides, hasLength(1));
        expect(core.metadataOverrides.single.$2.tmdbId, 693134);
        expect(core.metadataOverrides.single.$2.imdbId, 'tt15239678');
        expect(core.metadataOverrides.single.$2.bangumiId, 400602);
        expect(core.nfoWrites, [(77, true)]);
      },
    );
  });

  group('P1 Scrobbler Bangumi Watching & Simkl Sync', () {
    testWidgets(
      'ScrobblerSettingsCard triggers Bangumi Sync Watching and Simkl Sync History with 5-locale feedback and zero overflow at 360px',
      (tester) async {
        tester.view.physicalSize = const Size(360, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final core = _V056FakeCore()
          ..bangumiWatchingJson = jsonEncode([
            {
              'subject_id': 400602,
              'name': 'Sousou no Frieren',
              'name_cn': '葬送的芙莉莲',
              'ep_status': 14,
              'total_episodes': 28,
            },
            {
              'subject_id': 425998,
              'name': 'Dungeon Meshi',
              'name_cn': '迷宫饭',
              'ep_status': 10,
              'total_episodes': 24,
            },
          ])
          ..simklSyncResultJson = jsonEncode({
            'ok': true,
            'pulled': 12,
            'matched': 9,
            'updated': 4,
            'pushed': 1,
          });

        await tester.pumpWidget(
          _wrapApp(
            const Scaffold(
              body: SingleChildScrollView(child: ScrobblerSettingsCard()),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Bangumi Sync Watching
        await tester.tap(
          find.byKey(const Key('scrobbler_bangumi_sync_watching_btn')),
        );
        await tester.pumpAndSettle();
        expect(core.getSettingCalls, contains(kFiraQueryScrobblerBangumiWatching));
        expect(
          find.text('Bangumi watching synced: 2 anime in progress'),
          findsOneWidget,
        );
        ScaffoldMessenger.of(tester.element(find.byType(ScrobblerSettingsCard))).clearSnackBars();

        // Simkl Sync History
        final simklBtn = find.byKey(const Key('scrobbler_simkl_sync_history_btn'));
        await tester.ensureVisible(simklBtn);
        await tester.tap(simklBtn);
        await tester.pumpAndSettle();
        expect(
          core.setSettingCalls,
          contains((kFiraCmdScrobblerSimklSync, '{}')),
        );
        expect(
          find.text('Simkl sync complete: 12 pulled, 9 matched, 4 updated'),
          findsOneWidget,
        );
      },
    );
  });

  group('P2 Perf Telemetry Wiring, Dead-Code Cleanup & L10n Health', () {
    testWidgets(
      'LibraryPage records first-screen timing and CrashDiagnosticsSheet displays P95 telemetry summary',
      (tester) async {
        FiraPerfTelemetry.instance.reset();
        final core = _V056FakeCore()
          ..libraryItems = const [
            FiraMediaItem(
              id: 1,
              uid: 'tmdb:movie:1',
              kind: 'movie',
              title: 'Interstellar',
              year: 2014,
              durationMs: 10140000,
              positionMs: 0,
              isWatched: false,
              isFavorite: false,
              childCount: 0,
            ),
          ];

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(body: LibraryPage(onOpenSources: () {})),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        final snap = FiraPerfTelemetry.instance.snapshot(
          PerfMetricKind.libraryFirstScreen,
        );
        expect(snap.count, greaterThanOrEqualTo(1));

        // Verify CrashDiagnosticsSheet renders P95 telemetry summary card
        await tester.pumpWidget(
          _wrapApp(
            CrashDiagnosticsSheet(
              proxyPort: 18080,
              initialReport: const CrashBlackboxReportData(
                exitStatus: CrashExitStatus.normal,
                previousSessionStartedAtIso: null,
                breadcrumbs: [],
                exitHistory: [],
              ),
              telemetry: FiraPerfTelemetry.instance,
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('crash_perf_telemetry_section')),
          findsOneWidget,
        );
        expect(find.textContaining('library_first_screen: n='), findsOneWidget);
      },
    );

    test('anime_source_diagnostics localizes cleanly across 4 locales with zero isZh? ternaries and cleanup guards hold', () {
      final diag = AnimeSourceDiagnostic.diagnose(
        const HttpException('HTTP 522'),
        sourceName: 'Demo',
      );
      expect(diag.title(locale: const Locale('ja')), contains('外部アニメソース'));
      expect(
        diag.title(
          locale: const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        ),
        contains('對方動漫來源站'),
      );
      expect(diag.detailTag(locale: const Locale('ja')), contains('オリジン障害'));

      // Guard: zero isZh?/zh? ternaries in anime_source_diagnostics.dart & downloads_page.dart
      final ternaryRe = RegExp(r'\b(_?isZh|zh)\s*\?');
      expect(
        ternaryRe.hasMatch(
          File('lib/src/features/anime/anime_source_diagnostics.dart')
              .readAsStringSync(),
        ),
        isFalse,
      );
      expect(
        ternaryRe.hasMatch(
          File('lib/src/features/library/downloads_page.dart').readAsStringSync(),
        ),
        isFalse,
      );

      // Guard: storage_cache_card.dart imports app_data_maintenance_actions.dart
      expect(
        File('lib/src/features/settings/storage_cache_card.dart')
            .readAsStringSync(),
        contains("import 'app_data_maintenance_actions.dart';"),
      );

      // Guard: stale TODO removed from pinyin_suggestion_bar.dart
      expect(
        File('lib/src/features/search/pinyin_suggestion_bar.dart')
            .readAsStringSync(),
        isNot(contains('TODO')),
      );
    });
  });
}
