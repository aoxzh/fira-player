import 'dart:async';

import 'package:fira_player/src/app.dart';
import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/library/downloads_page.dart';
import 'package:fira_player/src/features/settings/auto_sync_controller.dart';
import 'package:fira_player/src/features/settings/scrobbler_settings_card.dart';
import 'package:fira_player/src/features/settings/sync_settings_card.dart';
import 'package:fira_player/src/features/sources/network_source_dialog.dart';
import 'package:fira_player/src/features/sources/server_source_dialog.dart';
import 'package:fira_player/src/features/sources/source_speed_test_dialog.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Wave2FakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = {};
  final List<String> calls = [];

  FiraSyncConfig syncConfig = const FiraSyncConfig(
    enabled: true,
    channel: 'http',
    httpUrl: 'https://sync.example.com/api/v1/sync',
    deviceId: 'dev-123',
  );
  int syncNowCalls = 0;
  bool syncShouldFail = false;
  Completer<FiraSyncReport>? pendingSync;

  List<FiraOfflineDownload> downloads = [];
  bool resumeThrowsMetered = false;

  List<FiraSource> sources = [];
  int nextSourceId = 100;
  List<String> lastAddedAddresses = const [];
  List<String> lastUpdatedAddresses = const [];
  final Map<int, String> sourceScanModes = {};

  FiraSourceSpeedTest speedTestResult = const FiraSourceSpeedTest(
    sourceId: 10,
    testedPath: '/Movies/4K/Dune.mkv',
    bytesRead: 32 * 1024 * 1024,
    latencyMs: 14,
    elapsedMs: 1200,
    mbps: 213.3,
    mbPerSec: 26.7,
  );
  int benchmarkCalls = 0;

  FiraTraktSyncReport traktSyncReport = const FiraTraktSyncReport(
    pulled: 42,
    matched: 19,
    updated: 7,
  );
  int traktPollCount = 0;

  @override
  bool get nativeAvailable => true;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
    calls.add('setSetting:$key=$value');
  }

  @override
  Future<FiraSyncConfig> getSyncConfig() async => syncConfig;

  @override
  Future<FiraSyncReport> syncNow() async {
    syncNowCalls++;
    calls.add('syncNow');
    if (pendingSync != null) {
      return pendingSync!.future;
    }
    if (syncShouldFail) {
      throw Exception('network unreachable');
    }
    return const FiraSyncReport(pushed: 3, pulled: 2, applied: 2);
  }

  @override
  Future<List<FiraOfflineDownload>> offlineList() async => downloads;

  @override
  Future<FiraOfflineStorage> offlineStorage() async => FiraOfflineStorage(
    usedBytes: downloads.fold(0, (a, b) => a + b.bytesDone),
    quotaMb: 20480,
    completedCount: downloads.where((d) => d.status == 'completed').length,
    activeCount: downloads.where((d) => d.isActive).length,
  );

  @override
  Future<FiraOfflineDownload>? onOfflinePause(int itemId) async {
    calls.add('offlinePause:$itemId');
    downloads = [
      for (final d in downloads)
        if (d.itemId == itemId)
          FiraOfflineDownload(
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
        else
          d,
    ];
    return downloads.firstWhere((d) => d.itemId == itemId);
  }

  @override
  Future<FiraOfflineDownload>? onOfflineResume(int itemId) async {
    calls.add('offlineResume:$itemId');
    if (resumeThrowsMetered) {
      throw Exception(
        'wifi_only_metered: offline downloads paused on metered connection while Wi-Fi-only is enabled',
      );
    }
    downloads = [
      for (final d in downloads)
        if (d.itemId == itemId)
          FiraOfflineDownload(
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
        else
          d,
    ];
    return downloads.firstWhere((d) => d.itemId == itemId);
  }

  @override
  Future<List<FiraSource>> listSources() async => [
    for (final s in sources)
      FiraSource(
        id: s.id,
        kind: s.kind,
        name: s.name,
        addresses: s.addresses,
        rootPath: s.rootPath,
        username: s.username,
        credentialRef: s.credentialRef,
        enabled: s.enabled,
        scanMode: sourceScanModes[s.id] ?? s.scanMode,
        lastScannedAt: s.lastScannedAt,
        lastScanError: s.lastScanError,
      ),
  ];

  @override
  Future<String> loginServer({
    required String kind,
    required String address,
    required String username,
    required String password,
    bool allowInsecureTls = false,
  }) async {
    calls.add('loginServer:$kind:$address');
    return 'cred_ref_1';
  }

  @override
  Future<int?> addSource({
    required String kind,
    required String name,
    required String address,
    List<String> extraAddresses = const [],
    String rootPath = '',
    String? username,
    String? password,
    String? credentialRef,
    bool allowInsecureTls = false,
  }) async {
    lastAddedAddresses = [address, ...extraAddresses];
    calls.add('addSource:$kind:${lastAddedAddresses.join(",")}');
    return nextSourceId++;
  }

  @override
  Future<void> updateSource({
    required int sourceId,
    required String kind,
    required String name,
    required List<String> addresses,
    String rootPath = '',
    String? username,
    String? existingCredentialRef,
    String? newPassword,
    bool clearPassword = false,
    bool? allowInsecureTls,
  }) async {
    lastUpdatedAddresses = addresses;
    calls.add('updateSource:$sourceId:${addresses.join(",")}');
  }

  @override
  Future<FiraSourceSpeedTest>? onBenchmarkSourceSpeed(
    int sourceId, {
    int? sampleBytes,
  }) async {
    benchmarkCalls++;
    calls.add('benchmarkSourceSpeed:$sourceId');
    return speedTestResult;
  }

  @override
  Future<void>? onSetSourceScanMode(int sourceId, String scanMode) async {
    sourceScanModes[sourceId] = scanMode;
    calls.add('setSourceScanMode:$sourceId:$scanMode');
  }

  @override
  Future<String>? onGetSourceScanMode(int sourceId) async =>
      sourceScanModes[sourceId] ?? 'all';

  @override
  Future<FiraTraktDeviceCode>? onTraktRequestDeviceCode() async {
    calls.add('traktRequestDeviceCode');
    return const FiraTraktDeviceCode(
      deviceCode: 'dev_code_v026',
      userCode: 'FIRA-2026',
      verificationUrl: 'https://trakt.tv/activate',
      expiresIn: 600,
      interval: 5,
    );
  }

  @override
  Future<FiraTraktDevicePoll>? onTraktPollDeviceToken(String deviceCode) async {
    traktPollCount++;
    calls.add('traktPollDeviceToken:$deviceCode');
    return const FiraTraktDevicePoll(status: 'authorized', authorized: true);
  }

  @override
  Future<FiraTraktSyncReport>? onTraktSyncWatchedHistory({int? limit}) async {
    calls.add('traktSyncWatchedHistory');
    return traktSyncReport;
  }

  @override
  Future<FiraNetworkStatus> networkStatus() async => const FiraNetworkStatus(
    isAway: false,
    manualAway: false,
    homeSsids: 'HomeWiFi',
  );
}

Widget _wrapApp(
  Widget child, {
  required FiraCoreService core,
  List<dynamic> extraOverrides = const [],
}) {
  return ProviderScope(
    overrides: [
      firaCoreProvider.overrideWithValue(core),
      ...extraOverrides.cast(),
    ],
    child: MaterialApp(
      locale: const Locale('en'),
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

void main() {
  group('P0 Trakt Client Secret & Watched History Sync', () {
    testWidgets(
      'saves Trakt Client Secret with Client ID, auto-flushes before OAuth poll, and syncs watched history',
      (tester) async {
        final core = _Wave2FakeCore();
        final capturedCreds = <(String?, String?)>[];
        final store = ScrobblerSettingsStore(
          memoryOnly: true,
          useNativeKeychain: false,
          onSetTraktCredentials: ({String? clientId, String? clientSecret}) async {
            capturedCreds.add((clientId, clientSecret));
          },
        );
        final container = ProviderContainer(
          overrides: [
            firaCoreProvider.overrideWithValue(core),
            scrobblerSettingsStoreProvider.overrideWithValue(store),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              locale: const Locale('en'),
              theme: firaDarkTheme(),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              home: const Scaffold(
                body: SingleChildScrollView(child: ScrobblerSettingsCard()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Client Secret field exists and is obscured by default; toggle reveals it.
        final secretFinder = find.byKey(
          const Key('scrobbler_trakt_client_secret'),
        );
        expect(secretFinder, findsOneWidget);
        expect(tester.widget<TextField>(secretFinder).obscureText, isTrue);
        await tester.tap(
          find.byKey(const Key('scrobbler_trakt_secret_toggle_btn')),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(secretFinder).obscureText, isFalse);

        // Enter Trakt ID + Secret and trigger Device Auth directly (auto-flushes credentials).
        await tester.enterText(
          find.byKey(const Key('scrobbler_trakt_client_id')),
          'trakt_id_abc123',
        );
        await tester.enterText(secretFinder, 'trakt_secret_xyz987');
        await tester.tap(
          find.byKey(const Key('scrobbler_trakt_device_auth_btn')),
        );
        await tester.pumpAndSettle();

        expect(capturedCreds, contains(('trakt_id_abc123', 'trakt_secret_xyz987')));
        final saved = container.read(scrobblerSettingsProvider);
        expect(saved.hasTraktClientId, isTrue);
        expect(saved.hasTraktClientSecret, isTrue);
        expect(saved.toString(), isNot(contains('trakt_secret_xyz987')));
        expect(saved.toJson().containsKey('traktClientSecret'), isFalse);

        // Poll device token -> authorized
        await tester.tap(find.byKey(const Key('scrobbler_trakt_poll_btn')));
        await tester.pumpAndSettle();
        expect(core.calls, contains('traktPollDeviceToken:dev_code_v026'));
        expect(
          container.read(scrobblerSettingsProvider).hasTraktAccessToken,
          isTrue,
        );

        ScaffoldMessenger.of(
          tester.element(find.byType(ScrobblerSettingsCard)),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        // Sync Trakt watched history -> shows pulled/matched/updated snackbar
        final syncBtn = find.byKey(
          const Key('scrobbler_trakt_sync_history_btn'),
        );
        await tester.ensureVisible(syncBtn);
        await tester.tap(syncBtn);
        await tester.pumpAndSettle();

        expect(core.calls, contains('traktSyncWatchedHistory'));
        expect(
          find.textContaining('42 pulled, 19 matched, 7 updated'),
          findsOneWidget,
        );
      },
    );
  });

  group('P0 Automatic Cross-Device HLC Sync', () {
    test('enforces cooldown, non-overlapping mutex, error swallowing, and toggle', () async {
      final core = _Wave2FakeCore();
      var now = DateTime(2026, 6, 1, 12, 0, 0);
      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(core),
          autoSyncClockProvider.overrideWithValue(() => now),
          autoSyncCooldownProvider.overrideWithValue(
            const Duration(seconds: 30),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(autoSyncControllerProvider.notifier);

      // First startup sync runs once.
      expect(await ctrl.onCoreReady(), isTrue);
      expect(core.syncNowCalls, 1);
      expect(container.read(autoSyncControllerProvider).lastTrigger, 'startup');

      // Duplicate onCoreReady() is ignored.
      now = now.add(const Duration(seconds: 60));
      expect(await ctrl.onCoreReady(), isFalse);
      expect(core.syncNowCalls, 1);

      // Triggering within cooldown (< 30s) is debounced.
      expect(await ctrl.triggerAutoSync(reason: 'resume'), isTrue);
      expect(core.syncNowCalls, 2);
      now = now.add(const Duration(seconds: 10));
      expect(await ctrl.triggerAutoSync(reason: 'playback_stop'), isFalse);
      expect(core.syncNowCalls, 2);

      // Non-overlapping mutex blocks concurrent trigger while in-flight.
      now = now.add(const Duration(seconds: 40));
      core.pendingSync = Completer<FiraSyncReport>();
      final first = ctrl.triggerAutoSync(reason: 'resume');
      await Future<void>.delayed(Duration.zero);
      final second = await ctrl.triggerAutoSync(
        reason: 'playback_stop',
        bypassCooldown: true,
      );
      expect(second, isFalse);
      core.pendingSync!.complete(const FiraSyncReport(pushed: 1));
      core.pendingSync = null;
      expect(await first, isTrue);
      expect(core.syncNowCalls, 3);

      // Errors are swallowed and recorded in state.lastError.
      now = now.add(const Duration(seconds: 40));
      core.syncShouldFail = true;
      expect(await ctrl.triggerAutoSync(reason: 'playback_stop'), isFalse);
      expect(
        container.read(autoSyncControllerProvider).lastError,
        contains('network unreachable'),
      );
      core.syncShouldFail = false;

      // Turning off sync.auto_sync persists setting and skips sync.
      await ctrl.setAutoSyncEnabled(false);
      expect(core.settings[AutoSyncController.settingKey], 'false');
      now = now.add(const Duration(seconds: 60));
      expect(await ctrl.triggerAutoSync(reason: 'resume'), isFalse);
      expect(core.syncNowCalls, 4);
    });

    testWidgets('SyncSettingsCard toggles sync.auto_sync and displays last auto-sync status', (
      tester,
    ) async {
      final core = _Wave2FakeCore();
      final now = DateTime(2026, 6, 1, 14, 30);
      final container = ProviderContainer(
        overrides: [
          firaCoreProvider.overrideWithValue(core),
          scrobblerSettingsStoreProvider.overrideWithValue(
            const ScrobblerSettingsStore(
              memoryOnly: true,
              useNativeKeychain: false,
            ),
          ),
          autoSyncClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(autoSyncControllerProvider.notifier)
          .triggerAutoSync(reason: 'startup');

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme(),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: const Scaffold(
              body: SingleChildScrollView(child: SyncSettingsCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('sync_auto_sync_switch')), findsOneWidget);
      expect(find.byKey(const Key('sync_auto_sync_status')), findsOneWidget);
      expect(find.textContaining('Last auto-sync: 2026-06-01 14:30'), findsOneWidget);

      await tester.tap(find.byKey(const Key('sync_auto_sync_switch')));
      await tester.pumpAndSettle();
      expect(core.settings[AutoSyncController.settingKey], 'false');
    });

    testWidgets('FiraApp triggers startup sync and AppLifecycleState.resumed auto-sync', (
      tester,
    ) async {
      final core = _Wave2FakeCore();
      var now = DateTime(2026, 6, 1, 10, 0, 0);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firaCoreProvider.overrideWithValue(core),
            firaCoreStatusProvider.overrideWith((ref) async => (true, null)),
            scrobblerSettingsStoreProvider.overrideWithValue(
              const ScrobblerSettingsStore(
                memoryOnly: true,
                useNativeKeychain: false,
              ),
            ),
            autoSyncClockProvider.overrideWithValue(() => now),
            autoSyncCooldownProvider.overrideWithValue(
              const Duration(seconds: 30),
            ),
          ],
          child: const FiraApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(core.syncNowCalls, 1);

      now = now.add(const Duration(seconds: 45));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(core.syncNowCalls, 2);
    });
  });

  group('P0/P1 Offline Downloads Pause/Resume, Metered Notice & Auto-Download Settings', () {
    testWidgets(
      'supports pause/resume, wifi_only_metered notice, and persists auto-download & auto-clean settings',
      (tester) async {
        final core = _Wave2FakeCore()
          ..downloads = const [
            FiraOfflineDownload(
              itemId: 10,
              itemUid: 'tmdb:tv:10:s1e1',
              title: 'Severance S01E01',
              container: 'mkv',
              localPath: '/offline/item_10.mkv',
              status: 'downloading',
              bytesDone: 300 * 1024 * 1024,
              bytesTotal: 1000 * 1024 * 1024,
              updatedAt: 100,
            ),
            FiraOfflineDownload(
              itemId: 11,
              itemUid: 'tmdb:tv:10:s1e2',
              title: 'Severance S01E02',
              container: 'mkv',
              localPath: '/offline/item_11.mkv',
              status: 'paused',
              bytesDone: 100 * 1024 * 1024,
              bytesTotal: 900 * 1024 * 1024,
              error: 'wifi_only_metered: paused on metered connection',
              updatedAt: 101,
            ),
          ];

        await tester.pumpWidget(_wrapApp(const DownloadsPage(), core: core));
        await tester.pumpAndSettle();

        // Metered notice rendered on paused item #11
        expect(find.byKey(const Key('download_metered_notice_11')), findsOneWidget);
        expect(find.text('Paused'), findsOneWidget);

        // Pause item #10
        final pause10 = find.byKey(const Key('download_pause_10'));
        await tester.ensureVisible(pause10);
        await tester.pumpAndSettle();
        await tester.tap(pause10);
        await tester.pumpAndSettle();
        expect(core.calls, contains('offlinePause:10'));

        // Resume item #10
        final resume10 = find.byKey(const Key('download_resume_10'));
        await tester.ensureVisible(resume10);
        await tester.pumpAndSettle();
        await tester.tap(resume10);
        await tester.pumpAndSettle();
        expect(core.calls, contains('offlineResume:10'));

        // Resume item #11 while metered -> shows friendly SnackBar
        core.resumeThrowsMetered = true;
        final resume11 = find.byKey(const Key('download_resume_11'));
        await tester.scrollUntilVisible(
          resume11,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(resume11);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Download blocked on metered network'),
          findsOneWidget,
        );
        ScaffoldMessenger.of(
          tester.element(find.byType(DownloadsPage)),
        ).clearSnackBars();

        // Scroll back up to the storage card under the pinned tabbed header
        // before toggling auto-clean / auto-download settings.
        final autoCleanSwitch = find.byKey(
          const Key('downloads_auto_clean_watched_switch'),
        );
        await tester.scrollUntilVisible(
          autoCleanSwitch,
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(autoCleanSwitch);
        await tester.pumpAndSettle();

        // Toggle auto-clean watched downloads -> persists offline.auto_clean_watched
        await tester.tap(autoCleanSwitch);
        await tester.pumpAndSettle();
        expect(
          core.settings[OfflineAutoCleanWatchedNotifier.settingKey],
          'true',
        );

        // Change auto-download count dropdown -> persists offline.auto_download_count
        await tester.tap(
          find.byKey(const Key('downloads_auto_download_count_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Next 5').last);
        await tester.pumpAndSettle();
        expect(
          core.settings[OfflineAutoDownloadCountNotifier.settingKey],
          '5',
        );
      },
    );
  });

  group('P1 Built-in Network Share Speed Test UI', () {
    test('SpeedTestReadiness classifies all 4 Cinema Readiness tiers', () {
      expect(SpeedTestReadiness.fromMbps(120), SpeedTestReadiness.remux4k);
      expect(SpeedTestReadiness.fromMbps(50), SpeedTestReadiness.stream4k);
      expect(SpeedTestReadiness.fromMbps(18), SpeedTestReadiness.hd1080p);
      expect(SpeedTestReadiness.fromMbps(5), SpeedTestReadiness.lowBandwidth);
    });

    testWidgets(
      'SourcesPage shows Speed Test for network sources only and dialog renders metrics + Run Again',
      (tester) async {
        tester.view.physicalSize = const Size(1100, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final core = _Wave2FakeCore()
          ..sources = const [
            FiraSource(
              id: 10,
              kind: 'smb',
              name: 'Living Room NAS',
              addresses: ['smb://192.168.1.50/Movies'],
              rootPath: '',
              enabled: true,
              scanMode: 'all',
            ),
            FiraSource(
              id: 11,
              kind: 'local',
              name: 'Local SSD',
              addresses: ['/media/ssd'],
              rootPath: '',
              enabled: true,
              scanMode: 'all',
            ),
          ];

        await tester.pumpWidget(
          _wrapApp(const Scaffold(body: SourcesPage()), core: core),
        );
        await tester.pumpAndSettle();

        // Verify local source overflow omits Speed Test
        await tester.tap(find.byKey(const Key('source_more_menu_11')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('source_speed_test_11')), findsNothing);
        Navigator.of(tester.element(find.byKey(const Key('source_delete_11')))).pop();
        await tester.pumpAndSettle();

        // Network source overflow exposes Speed Test
        await tester.tap(find.byKey(const Key('source_more_menu_10')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('source_speed_test_10')), findsOneWidget);
        await tester.tap(find.byKey(const Key('source_speed_test_10')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('source_speed_test_dialog')), findsOneWidget);
        expect(core.benchmarkCalls, 1);
        expect(find.text('26.7 MB/s'), findsOneWidget);
        expect(find.text('213.3 Mbps'), findsOneWidget);
        expect(find.text('14 ms'), findsOneWidget);
        expect(find.text('32.0 MB'), findsOneWidget);
        expect(find.text('/Movies/4K/Dune.mkv'), findsOneWidget);
        expect(find.text('4K HDR Remux Ready (>= 100 Mbps)'), findsOneWidget);

        await tester.tap(find.byKey(const Key('speed_test_run_again_btn')));
        await tester.pumpAndSettle();
        expect(core.benchmarkCalls, 2);
      },
    );
  });

  group('P1 Home/Away Multi-URL Media Server Dialog', () {
    testWidgets(
      'saves Primary LAN URL + Remote Tailscale URL + additional Backup URL on add and edit',
      (tester) async {
        final core = _Wave2FakeCore();
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => Column(
                  children: [
                    ElevatedButton(
                      onPressed: () => showServerSourceDialog(ctx),
                      child: const Text('Add Server'),
                    ),
                    ElevatedButton(
                      onPressed: () => showServerSourceDialog(
                        ctx,
                        existing: const FiraSource(
                          id: 77,
                          kind: 'jellyfin',
                          name: 'Home Jellyfin',
                          addresses: [
                            'http://192.168.1.20:8096',
                            'https://jf.tailnet.ts.net',
                          ],
                          rootPath: '',
                          username: 'alice',
                          credentialRef: 'cred_saved',
                          enabled: true,
                        ),
                      ),
                      child: const Text('Edit Server'),
                    ),
                  ],
                ),
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Add flow with 3 URLs
        await tester.tap(find.text('Add Server'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('server_primary_address')),
          'http://192.168.1.20:8096',
        );
        await tester.enterText(
          find.byKey(const Key('server_remote_address_0')),
          'https://jf.tailnet.ts.net',
        );
        await tester.tap(find.byKey(const Key('server_add_address_btn')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('server_remote_address_1')),
          'https://backup.example.com',
        );

        // Fill credentials (Username + Password)
        await tester.enterText(
          find.widgetWithText(TextField, 'Username'),
          'alice',
        );
        await tester.enterText(
          find.widgetWithText(TextField, 'Password'),
          'secret123',
        );

        await tester.tap(find.text('Add & Scan'));
        await tester.pumpAndSettle();

        expect(core.lastAddedAddresses, [
          'http://192.168.1.20:8096',
          'https://jf.tailnet.ts.net',
          'https://backup.example.com',
        ]);

        // Edit flow preserves existing addresses and persists edits
        await tester.tap(find.text('Edit Server'));
        await tester.pumpAndSettle();
        expect(find.text('https://jf.tailnet.ts.net'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('server_remote_address_0')),
          'https://jf-remote.example.com',
        );
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(core.lastUpdatedAddresses, [
          'http://192.168.1.20:8096',
          'https://jf-remote.example.com',
        ]);
      },
    );
  });

  group('P1 Per-Share Scan Mode Selector', () {
    testWidgets(
      'SourcesPage switches scanMode badge via setSourceScanMode and NetworkSourceDialog persists scanMode',
      (tester) async {
        final core = _Wave2FakeCore()
          ..sources = const [
            FiraSource(
              id: 21,
              kind: 'smb',
              name: 'Anime Share',
              addresses: ['smb://192.168.1.50/Anime'],
              rootPath: '',
              enabled: true,
              scanMode: 'all',
            ),
          ];

        await tester.pumpWidget(
          _wrapApp(const Scaffold(body: SourcesPage()), core: core),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Scan All'), findsWidgets);

        await tester.tap(find.byKey(const Key('source_more_menu_21')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('source_scan_mode_21')), findsOneWidget);
        await tester.tap(find.byKey(const Key('source_scan_mode_21')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Browse Only'));
        await tester.pumpAndSettle();

        expect(core.calls, contains('setSourceScanMode:21:on_demand'));
        expect(find.textContaining('Browse Only'), findsWidgets);

        // NetworkSourceDialog exposes scan mode dropdown & saves mode
        bool? scanImmediately;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showNetworkSourceDialog(
                    ctx,
                    onScanImmediatelyChanged: (v) => scanImmediately = v,
                  ),
                  child: const Text('Open Net'),
                ),
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open Net'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('network_source_host_field')),
          '192.168.1.50',
        );
        await tester.enterText(
          find.byKey(const Key('network_source_share_field')),
          'Movies',
        );

        final modeDropdown = find.byKey(
          const Key('network_source_scan_mode_dropdown'),
        );
        await tester.ensureVisible(modeDropdown);
        await tester.tap(modeDropdown);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Browse Only / On-Demand').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Save Only'));
        await tester.pumpAndSettle();

        expect(scanImmediately, isFalse);
        expect(
          core.calls.any((c) => c.startsWith('setSourceScanMode:') && c.endsWith(':on_demand')),
          isTrue,
        );
      },
    );
  });
}
