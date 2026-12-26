import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_store.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_store.dart';
import 'package:fira_player/src/features/settings/app_data_maintenance_actions.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/theme/theme_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _CommandSpyCore extends FiraCoreService {
  _CommandSpyCore({Map<String, String>? initialSettings})
    : _settings = Map<String, String>.from(initialSettings ?? const {}),
      super(nativeInitializer: () async => 0);

  final Map<String, String> _settings;
  final List<(String key, String value)> setSettingLog = [];

  @override
  Future<void> setSetting(String key, String value) async {
    setSettingLog.add((key, value));
    if (key == kFiraCmdPurgeOrphans) {
      _settings[kFiraCmdResultPurgeOrphans] = '7';
    } else if (key == kFiraCmdRescanAllSources) {
      _settings[kFiraCmdResultRescanAllSources] =
          '{"sources_scanned":2,"added":3,"updated":5,"orphans_purged":1}';
    } else if (key == kFiraCmdRescanSource) {
      _settings[kFiraCmdResultRescanSource] =
          '{"added":1,"updated":4,"removed":0}';
    } else if (key == kFiraCmdResetAllData) {
      _settings.clear();
    } else {
      _settings[key] = value;
    }
  }

  @override
  Future<String?> getSetting(String key) async => _settings[key];
}

void main() {
  group('FiraCoreService maintenance bridge methods', () {
    test('routes purgeOrphanMedia, rescanAllSources, rescanSource, resetAllAppData via reserved commands', () async {
      final spy = _CommandSpyCore(
        initialSettings: {'custom.key': 'keep-until-reset'},
      );

      final purged = await spy.purgeOrphanMedia();
      expect(purged, 7);
      expect(
        spy.setSettingLog.last,
        (kFiraCmdPurgeOrphans, '1'),
      );

      final rescanAll = await spy.rescanAllSources(force: true);
      expect(rescanAll.sourcesScanned, 2);
      expect(rescanAll.added, 3);
      expect(rescanAll.updated, 5);
      expect(rescanAll.orphansPurged, 1);
      expect(
        spy.setSettingLog.last,
        (kFiraCmdRescanAllSources, '1'),
      );

      final single = await spy.rescanSource(42, force: false);
      expect(single, (1, 4));
      expect(
        spy.setSettingLog.last,
        (kFiraCmdRescanSource, '42:0'),
      );

      await spy.resetAllAppData();
      expect(
        spy.setSettingLog.last,
        (kFiraCmdResetAllData, '1'),
      );
      expect(await spy.getSetting('custom.key'), isNull);
    });

    test('supports debug test hook overrides without native bridge', () async {
      final core = FiraCoreService();
      var resetCalled = false;
      core.debugPurgeOrphanMediaOverride = () async => 4;
      core.debugRescanAllSourcesOverride = ({bool force = true}) async => (
        sourcesScanned: 3,
        added: 10,
        updated: 2,
        orphansPurged: force ? 4 : 0,
      );
      core.debugRescanSourceOverride = (int id, {bool force = true}) async =>
          (id, force ? 1 : 0);
      core.debugResetAllAppDataOverride = () async {
        resetCalled = true;
      };

      expect(await core.purgeOrphanMedia(), 4);
      final rescan = await core.rescanAllSources(force: true);
      expect(rescan.sourcesScanned, 3);
      expect(rescan.orphansPurged, 4);
      expect(await core.rescanSource(9, force: true), (9, 1));
      await core.resetAllAppData();
      expect(resetCalled, isTrue);
    });
  });

  group('app_data_maintenance_actions UI helpers', () {
    testWidgets('runRescanAllSourcesWithFeedback & runPurgeOrphanMediaWithFeedback bump refresh tick and show feedback', (
      tester,
    ) async {
      final core = FiraCoreService();
      core.debugRescanAllSourcesOverride = ({bool force = true}) async => (
        sourcesScanned: 2,
        added: 4,
        updated: 6,
        orphansPurged: 3,
      );
      core.debugPurgeOrphanMediaOverride = () async => 5;

      late WidgetRef capturedRef;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [firaCoreProvider.overrideWithValue(core)],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme(),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  capturedRef = ref;
                  return Column(
                    children: [
                      ElevatedButton(
                        onPressed: () =>
                            runRescanAllSourcesWithFeedback(context, ref),
                        child: const Text('Rescan'),
                      ),
                      ElevatedButton(
                        onPressed: () =>
                            runPurgeOrphanMediaWithFeedback(context, ref),
                        child: const Text('Purge'),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );

      final tickBefore = capturedRef.read(libraryRefreshTickProvider);
      await tester.tap(find.text('Rescan'));
      await tester.pumpAndSettle();
      expect(
        capturedRef.read(libraryRefreshTickProvider),
        greaterThan(tickBefore),
      );
      expect(find.textContaining('2 sources'), findsOneWidget);

      final tickBeforePurge = capturedRef.read(libraryRefreshTickProvider);
      await tester.tap(find.text('Purge'));
      await tester.pumpAndSettle();
      expect(
        capturedRef.read(libraryRefreshTickProvider),
        greaterThan(tickBeforePurge),
      );
      expect(find.textContaining('5 orphaned'), findsOneWidget);
    });

    testWidgets('confirmAndResetAllAppData requires 2-step confirmation, wipes local dirs, resets theme/vault/plugins, and invalidates providers', (
      tester,
    ) async {
      final tempRoot = Directory.systemTemp.createTempSync(
        'fira_maint_reset_test_',
      );
      addTearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      final kazumiDir = Directory('${tempRoot.path}/fira_kazumi')..createSync();
      final nsfwDir = Directory('${tempRoot.path}/fira_nsfw_online')
        ..createSync();
      final iptvDir = Directory('${tempRoot.path}/fira_iptv')..createSync();
      final legacyIptvDir = Directory('${tempRoot.path}/iptv')..createSync();
      File('${kazumiDir.path}/history.json').writeAsStringSync('{}');
      File('${nsfwDir.path}/sources.json').writeAsStringSync('{}');
      File('${iptvDir.path}/channels.json').writeAsStringSync('{}');
      File('${legacyIptvDir.path}/epg.xml').writeAsStringSync('<tv/>');

      final core = FiraCoreService();
      var resetCount = 0;
      core.debugResetAllAppDataOverride = () async {
        resetCount++;
      };

      late WidgetRef capturedRef;
      bool? lastResult;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firaCoreProvider.overrideWithValue(core),
            nsfwOnlineStoreProvider.overrideWithValue(
              NsfwOnlineLocalStore(overrideDir: tempRoot),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme(),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  capturedRef = ref;
                  return ElevatedButton(
                    onPressed: () async {
                      lastResult = await confirmAndResetAllAppData(
                        context,
                        ref,
                        supportDirProvider: () async => tempRoot,
                      );
                    },
                    child: const Text('Open Reset'),
                  );
                },
              ),
            ),
          ),
        ),
      );

      // Mutate theme, OLED, vault lock, NSFW stores, and plugin state before reset
      capturedRef.read(themeModeProvider.notifier).set(ThemeMode.light);
      capturedRef.read(oledBlackProvider.notifier).set(true);
      capturedRef.read(nsfwVaultUnlockedProvider.notifier).unlock();
      await capturedRef
          .read(surfSaveStoreProvider.notifier)
          .toggleBookmark(url: 'https://site-a.example/v/1', title: 'Clip');
      await capturedRef
          .read(nsfwOnlineLibraryProvider.notifier)
          .addWantedCode('DEMO-001');
      await capturedRef
          .read(nsfwOnlineSearchHistoryProvider.notifier)
          .recordQuery('secret-query');
      await capturedRef
          .read(officialOnlineAnimePluginProvider.notifier)
          .setEnabled(true);
      await capturedRef
          .read(officialIptvPluginProvider.notifier)
          .setEnabled(true);

      // Cancel on step 1 -> nothing wiped
      await tester.tap(find.text('Open Reset'));
      await tester.pumpAndSettle();
      expect(find.text('Clear all app data?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(lastResult, isFalse);
      expect(resetCount, 0);
      expect(kazumiDir.existsSync(), isTrue);

      // Confirm step 1, cancel step 2 -> still nothing wiped
      await tester.tap(find.text('Open Reset'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(
        find.text('Final confirmation: Reset all app data'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(lastResult, isFalse);
      expect(resetCount, 0);
      expect(nsfwDir.existsSync(), isTrue);

      // Confirm both step 1 and step 2 -> full wipe + state reset
      final tickBefore = capturedRef.read(libraryRefreshTickProvider);
      await tester.tap(find.text('Open Reset'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset All Data'));
      await tester.pumpAndSettle();

      expect(lastResult, isTrue);
      expect(resetCount, 1);
      expect(kazumiDir.existsSync(), isFalse);
      expect(nsfwDir.existsSync(), isFalse);
      expect(iptvDir.existsSync(), isFalse);
      expect(legacyIptvDir.existsSync(), isFalse);
      expect(capturedRef.read(themeModeProvider), ThemeMode.dark);
      expect(capturedRef.read(oledBlackProvider), isFalse);
      expect(capturedRef.read(nsfwVaultUnlockedProvider), isFalse);
      expect(capturedRef.read(surfSaveStoreProvider).bookmarks, isEmpty);
      expect(capturedRef.read(nsfwOnlineLibraryProvider), isEmpty);
      expect(capturedRef.read(nsfwDownloadManagerProvider), isEmpty);
      expect(capturedRef.read(nsfwOnlineSearchHistoryProvider), isEmpty);
      expect(capturedRef.read(officialOnlineAnimePluginProvider), isFalse);
      expect(capturedRef.read(officialIptvPluginProvider), isFalse);
      expect(
        capturedRef.read(libraryRefreshTickProvider),
        greaterThan(tickBefore),
      );
      expect(
        find.text('All app data has been cleared and reset'),
        findsOneWidget,
      );
    });

    testWidgets('renders native localized reset dialog across zh, zh-Hant, and ja without zh? ternaries', (
      tester,
    ) async {
      final cases = <(Locale, String)>[
        (const Locale('zh'), '清除全部应用数据？'),
        (
          const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
          '清除全部應用資料？',
        ),
        (const Locale('ja'), 'すべてのアプリデータを消去しますか？'),
      ];
      for (final (locale, expectedTitle) in cases) {
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              locale: locale,
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              theme: firaDarkTheme(),
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => ElevatedButton(
                    onPressed: () => confirmAndResetAllAppData(context, ref),
                    child: const Text('Trigger'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Trigger'));
        await tester.pumpAndSettle();
        expect(find.text(expectedTitle), findsOneWidget);
        // Dismiss dialog before next locale iteration
        Navigator.of(tester.element(find.text(expectedTitle))).pop(false);
        await tester.pumpAndSettle();
      }
    });
  });
}
