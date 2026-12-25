import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_official_plugins_provider.dart';
import 'package:fira_player/src/features/library/downloads_page.dart';
import 'package:fira_player/src/features/settings/settings_backup_card.dart';
import 'package:fira_player/src/features/settings/settings_backup_service.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/features/settings/settings_search_index.dart';
import 'package:fira_player/src/features/settings/storage_cache_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/platform/desktop_tray/desktop_tray_settings.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/theme/theme_settings.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _BackupFakeCore extends FiraCoreService {
  _BackupFakeCore({Map<String, String>? initialSettings, this.failOnKey})
    : settings = Map<String, String>.from(initialSettings ?? const {});

  final Map<String, String> settings;
  String? failOnKey;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    if (failOnKey != null && key == failOnKey) {
      throw StateError('Simulated write failure on $key');
    }
    settings[key] = value;
  }

  @override
  Future<List<FiraSource>> listSources() async => const [];

  @override
  Future<List<FiraPluginInfo>> pluginList() async => const [];
}

Widget _wrapTestApp(
  Widget child, {
  required _BackupFakeCore core,
  GlobalKey? boundaryKey,
  ThemeData? theme,
  Locale locale = const Locale('en'),
  ProviderContainer? container,
}) {
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: theme ?? firaDarkTheme(),
    home: child,
  );
  final wrapped = boundaryKey != null
      ? RepaintBoundary(key: boundaryKey, child: app)
      : app;
  if (container != null) {
    return UncontrolledProviderScope(container: container, child: wrapped);
  }
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(core)],
    child: wrapped,
  );
}

Future<void> _maybeSaveShot(
  WidgetTester tester,
  GlobalKey key,
  String filename,
) async {
  final outDir = Platform.environment['FIRA_SCREENSHOT_DIR'];
  if (outDir == null || outDir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) return;
    final dir = Directory(outDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await File(
      '${dir.path}${Platform.pathSeparator}$filename',
    ).writeAsBytes(byteData.buffer.asUint8List(), flush: true);
  });
}

void main() {
  group('GAP-07b Strict Secret Exclusion & Schema Validation', () {
    const secretKeys = <String>[
      'tmdb.api_key',
      'bangumi.access_token',
      'scrobbler.trakt_token',
      'scrobbler.simkl_token',
      'scrobbler.anilist_token',
      'sync.webdav_password',
      'sync.http_bearer_token',
      'proxy.password',
      'http.cookie',
      'kazumi.session_cookie',
      'nsfw.vault_pin_hash',
      'vault.pin',
      'dandanplay.app_secret',
      'opensubtitles.api_key',
      'ai_translator.api_key',
      'source.smb.credential',
      '__fira_cmd__:reset_all_data',
      // Disguised under allowlisted prefixes — still MUST be blocked!
      'theme.secret_token',
      'library.api_key',
      'bluray.password',
      'desktop_tray.auth_token',
    ];

    test('secret denylist and strict allowlist block every credential/PIN/token key', () {
      for (final secret in secretKeys) {
        expect(
          isSecretSettingsKey(secret),
          isTrue,
          reason: '$secret must be flagged as secret',
        );
        expect(
          isSettingsBackupKeyAllowed(secret),
          isFalse,
          reason: '$secret must NEVER pass allowlist',
        );
      }

      const allowedKeys = <String>[
        'theme.mode',
        'theme.oled_black',
        'locale',
        'ui_profile',
        'player.engine_settings',
        'player.subtitle_style',
        'player.custom_hotkeys',
        'player.gesture_prefs',
        'home.shelves_config',
        'library.sort_by',
        'library.grid_density',
        'plugins.official_online_anime_enabled',
        'plugins.official_iptv_enabled',
        'offline.auto_download_count',
        'offline.auto_clean_watched',
        'bluray.region_code',
        'desktop_tray.enabled',
        'desktop.tray.enabled',
        'desktop.close_to_tray',
      ];
      for (final allowed in allowedKeys) {
        expect(
          isSettingsBackupKeyAllowed(allowed),
          isTrue,
          reason: '$allowed must be permitted by allowlist',
        );
      }
    });

    test('exportSettingsBackup never exports secrets even if present in core', () async {
      final core = _BackupFakeCore(
        initialSettings: {
          'theme.mode': 'light',
          'theme.oled_black': 'true',
          'locale': 'ja',
          'ui_profile': 'tv',
          'player.engine_settings': '{"bufferSizeMb":128}',
          'player.custom_hotkeys': '{"togglePlay":"Space"}',
          'player.gesture_prefs': '{"doubleTapSeekSec":15}',
          'home.shelves_config': '{"order":["continue","recent"]}',
          'library.sort_by': 'year_desc',
          kOfficialOnlineAnimePluginSettingKey: 'true',
          kOfficialIptvPluginSettingKey: 'false',
          OfflineAutoDownloadCountNotifier.settingKey: '3',
          DesktopTraySettingKeys.trayEnabled: 'true',
          for (final s in secretKeys) s: 'SUPER_SECRET_VALUE_$s',
        },
      );

      final payload = await exportSettingsBackup(
        core: core,
        extraCandidateKeys: secretKeys,
        appVersion: '0.3.2',
        now: DateTime.utc(2026, 12, 25, 18, 0),
      );

      final encoded = payload.toPrettyJson();
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      expect(decoded['schemaVersion'], 1);
      expect(decoded['appVersion'], '0.3.2');
      expect(decoded['exportedAt'], '2026-12-25T18:00:00.000Z');

      final exportedMap = decoded['settings'] as Map<String, dynamic>;
      expect(exportedMap['theme.mode'], 'light');
      expect(exportedMap['player.custom_hotkeys'], '{"togglePlay":"Space"}');
      expect(exportedMap['home.shelves_config'], '{"order":["continue","recent"]}');
      expect(exportedMap['library.sort_by'], 'year_desc');

      for (final s in secretKeys) {
        expect(exportedMap.containsKey(s), isFalse);
        expect(encoded, isNot(contains('SUPER_SECRET_VALUE_$s')));
      }
    });

    test('parseSettingsBackupJson rejects malformed or future schemas and strips injected secrets', () async {
      expect(
        () => parseSettingsBackupJson('{not valid json'),
        throwsA(
          isA<SettingsBackupParseException>().having(
            (e) => e.code,
            'code',
            SettingsBackupParseErrorCode.invalidJson,
          ),
        ),
      );
      expect(
        () => parseSettingsBackupJson('[]'),
        throwsA(
          isA<SettingsBackupParseException>().having(
            (e) => e.code,
            'code',
            SettingsBackupParseErrorCode.invalidRootObject,
          ),
        ),
      );
      expect(
        () => parseSettingsBackupJson('{"settings":{}}'),
        throwsA(
          isA<SettingsBackupParseException>().having(
            (e) => e.code,
            'code',
            SettingsBackupParseErrorCode.missingSchemaVersion,
          ),
        ),
      );
      expect(
        () => parseSettingsBackupJson('{"schemaVersion":99,"settings":{}}'),
        throwsA(
          isA<SettingsBackupParseException>().having(
            (e) => e.code,
            'code',
            SettingsBackupParseErrorCode.unsupportedSchemaVersion,
          ),
        ),
      );

      final craftedJson = jsonEncode({
        'schemaVersion': 1,
        'appVersion': '0.3.2',
        'exportedAt': '2026-12-25T18:00:00Z',
        'settings': {
          'theme.mode': 'light',
          'tmdb.api_key': 'EVIL_API_KEY',
          'nsfw.vault_pin_hash': 'EVIL_PIN_HASH',
          'sync.webdav_password': 'EVIL_PASSWORD',
          'http.cookie': 'EVIL_COOKIE',
          'unknown.custom.key': 'IGNORED',
        },
      });

      final parsed = parseSettingsBackupJson(craftedJson);
      expect(parsed.settings.keys, ['theme.mode']);
      expect(
        parsed.skippedKeys,
        containsAll([
          'http.cookie',
          'nsfw.vault_pin_hash',
          'sync.webdav_password',
          'tmdb.api_key',
          'unknown.custom.key',
        ]),
      );

      final core = _BackupFakeCore();
      await restoreSettingsBackup(
        core: core,
        payload: parsed,
        selectedCategories: SettingsBackupCategory.values.toSet(),
      );
      expect(core.settings, {'theme.mode': 'light'});
    });

    test('versioned round-trip, selective category restore, and atomic rollback work cleanly', () async {
      final sourceCore = _BackupFakeCore(
        initialSettings: {
          'theme.mode': 'light',
          'theme.oled_black': 'true',
          'locale': 'zh_Hant',
          'player.engine_settings': '{"bufferSizeMb":512}',
          'player.custom_hotkeys': '{"skipIntro":"K"}',
          'player.gesture_prefs': '{"swipeVolume":false}',
          'home.shelves_config': '{"hidden":["iptv"]}',
          'library.sort_by': 'rating_desc',
        },
      );

      final exported = await exportSettingsBackup(core: sourceCore);
      final parsed = parseSettingsBackupJson(exported.toPrettyJson());

      // Target core has existing values
      final targetCore = _BackupFakeCore(
        initialSettings: {
          'theme.mode': 'dark',
          'player.engine_settings': '{"bufferSizeMb":256}',
          'player.custom_hotkeys': '{"skipIntro":"S"}',
          'library.sort_by': 'recent',
        },
      );

      // Compute diff before import
      final diff = await computeSettingsBackupDiff(
        core: targetCore,
        payload: parsed,
      );
      expect(diff.changedCount, 8);
      expect(diff.unchangedCount, 0);

      // Selectively restore ONLY Hotkeys & Gestures
      final res = await restoreSettingsBackup(
        core: targetCore,
        payload: parsed,
        selectedCategories: {SettingsBackupCategory.hotkeysAndGestures},
      );
      expect(res.restoredKeys, [
        'player.custom_hotkeys',
        'player.gesture_prefs',
      ]);
      expect(targetCore.settings['player.custom_hotkeys'], '{"skipIntro":"K"}');
      expect(targetCore.settings['player.gesture_prefs'], '{"swipeVolume":false}');
      // Unselected categories stay untouched!
      expect(targetCore.settings['theme.mode'], 'dark');
      expect(targetCore.settings['player.engine_settings'], '{"bufferSizeMb":256}');
      expect(targetCore.settings['library.sort_by'], 'recent');

      // Atomic rollback on mid-batch write failure
      final flakyCore = _BackupFakeCore(
        initialSettings: {
          'locale': 'en',
          'theme.mode': 'dark',
        },
        failOnKey: 'theme.oled_black',
      );
      await expectLater(
        restoreSettingsBackup(
          core: flakyCore,
          payload: parsed,
          selectedCategories: {SettingsBackupCategory.appearance},
        ),
        throwsA(isA<StateError>()),
      );
      // Previously written keys in the same batch were rolled back!
      expect(flakyCore.settings['locale'], 'en');
      expect(flakyCore.settings['theme.mode'], 'dark');
    });
  });

  group('GAP-07b Widget Flow, Diff Preview UI & Screenshots', () {
    testWidgets(
      'SettingsBackupCard exports, previews diff, honors category checkboxes, refreshes providers, and saves screenshots',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1120);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final core = _BackupFakeCore(
          initialSettings: {
            'player.engine_settings': '{"bufferSizeMb":256}',
            'player.custom_hotkeys': '{"togglePlay":"Space"}',
            'library.sort_by': 'recent',
          },
        );
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(core)],
        );
        addTearDown(container.dispose);

        String? copiedJson;
        String? savedFileName;
        final incomingBackupJson = jsonEncode({
          'schemaVersion': 1,
          'appVersion': '0.3.2',
          'exportedAt': '2026-12-25T17:30:00Z',
          'settings': {
            'theme.mode': 'light',
            'theme.oled_black': 'true',
            'locale': 'ja',
            'ui_profile': 'tv',
            'player.engine_settings': '{"bufferSizeMb":512}',
            'player.custom_hotkeys': '{"togglePlay":"Space"}',
            'player.gesture_prefs': '{"holdSpeed":2.5}',
            'library.sort_by': 'rating_desc',
            'tmdb.api_key': 'SHOULD_BE_EXCLUDED',
          },
        });

        final shotKey = GlobalKey();
        await tester.pumpWidget(
          _wrapTestApp(
            Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    children: [
                      StorageCacheSettingsCard(
                        loadCacheStats: () async => const FiraCacheStats(
                          imageMemoryBytes: 8 * 1024 * 1024,
                          diskCacheBytes: 24 * 1024 * 1024,
                          diskFileCount: 64,
                        ),
                        loadShaderCacheStats: () async =>
                            const FiraShaderCacheStats(
                              bytes: 4 * 1024 * 1024,
                              fileCount: 7,
                            ),
                        clearShaderCache: () async => 4 * 1024 * 1024,
                      ),
                      const SizedBox(height: 16),
                      SettingsBackupCard(
                        appVersionOverride: '0.3.2',
                        nowOverride: DateTime.utc(2026, 12, 25, 18, 0),
                        onSaveBackupFile: (name, content) async {
                          savedFileName = name;
                          return '/tmp/$name';
                        },
                        onWriteClipboard: (content) async {
                          copiedJson = content;
                        },
                        onPickBackupFile: () async => incomingBackupJson,
                        onReadClipboard: () async => incomingBackupJson,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            core: core,
            container: container,
            boundaryKey: shotKey,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _maybeSaveShot(tester, shotKey, 'settings_backup_card_desktop.png');

        // 1. Export to file & copy to clipboard
        await tester.ensureVisible(
          find.byKey(const Key('settings_backup_export_file_row')),
        );
        await tester.tap(find.byKey(const Key('settings_backup_export_file_row')));
        await tester.pumpAndSettle();
        expect(savedFileName, 'fira-settings-backup-20261225.json');

        ScaffoldMessenger.of(
          tester.element(find.byKey(const Key('settings_backup_card'))),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const Key('settings_backup_copy_clipboard_row')),
        );
        await tester.pumpAndSettle();
        expect(copiedJson, isNotNull);
        expect(jsonDecode(copiedJson!)['schemaVersion'], 1);

        ScaffoldMessenger.of(
          tester.element(find.byKey(const Key('settings_backup_card'))),
        ).clearSnackBars();
        await tester.pumpAndSettle();

        // 2. Import from file -> Pre-Import Diff Preview sheet opens
        await tester.ensureVisible(
          find.byKey(const Key('settings_backup_import_file_row')),
        );
        await tester.tap(find.byKey(const Key('settings_backup_import_file_row')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('settings_backup_diff_sheet')), findsOneWidget);
        expect(find.byKey(const Key('settings_backup_diff_changed_pill')), findsOneWidget);
        expect(find.byKey(const Key('settings_backup_diff_unchanged_pill')), findsOneWidget);
        expect(find.byKey(const Key('settings_backup_diff_skipped_pill')), findsOneWidget);
        expect(find.text('7 changed'), findsOneWidget);
        expect(find.text('1 unchanged'), findsOneWidget);
        expect(find.text('1 excluded'), findsOneWidget);
        await _maybeSaveShot(
          tester,
          shotKey,
          'settings_backup_diff_preview_desktop.png',
        );

        // Uncheck Home & Library -> library.sort_by should NOT be restored
        await tester.tap(find.byKey(const Key('settings_backup_cat_homeAndLibrary')));
        await tester.pumpAndSettle();

        // Confirm Restore
        await tester.tap(find.byKey(const Key('settings_backup_diff_confirm_btn')));
        await tester.pumpAndSettle();

        // Live providers refreshed!
        expect(container.read(themeModeProvider), ThemeMode.light);
        expect(container.read(oledBlackProvider), isTrue);
        expect(container.read(localeProvider), const Locale('ja'));
        expect(container.read(uiProfileOverrideProvider), UiProfile.tv);
        expect(core.settings['player.engine_settings'], '{"bufferSizeMb":512}');
        expect(core.settings['player.gesture_prefs'], '{"holdSpeed":2.5}');
        // Unchecked category untouched & secret never imported!
        expect(core.settings['library.sort_by'], 'recent');
        expect(core.settings.containsKey('tmdb.api_key'), isFalse);
      },
    );

    testWidgets('SettingsBackupCard renders cleanly at 360px mobile in Light theme & 4 locales', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final core = _BackupFakeCore();
      for (final locale in const [
        Locale('en'),
        Locale('zh'),
        kTraditionalChineseLocale,
        Locale('ja'),
      ]) {
        await tester.pumpWidget(
          _wrapTestApp(
            const Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: SettingsBackupCard(),
              ),
            ),
            core: core,
            theme: firaLightTheme(),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('settings_backup_card')), findsOneWidget);
      }
    });
  });

  group('GPU Shader / Anime4K Cache & Keyboard Shortcuts Entry', () {
    test('defaultLoadGpuShaderCacheStats & defaultClearGpuShaderCache inspect and clear shader folders', () async {
      final tmp = await Directory.systemTemp.createTemp('fira_shader_test_');
      addTearDown(() => tmp.delete(recursive: true));

      final shaderDir = Directory(
        '${tmp.path}${Platform.pathSeparator}fira_shaders_v2',
      )..createSync(recursive: true);
      final fileA = File('${shaderDir.path}${Platform.pathSeparator}a.glsl')
        ..writeAsBytesSync(List<int>.filled(2048, 65));
      final fileB = File('${shaderDir.path}${Platform.pathSeparator}b.glsl')
        ..writeAsBytesSync(List<int>.filled(4096, 66));
      expect(fileA.existsSync(), isTrue);
      expect(fileB.existsSync(), isTrue);

      final before = await defaultLoadGpuShaderCacheStats(baseDirOverride: tmp);
      expect(before.bytes, 6144);
      expect(before.fileCount, 2);

      final freed = await defaultClearGpuShaderCache(baseDirOverride: tmp);
      expect(freed, 6144);
      expect(shaderDir.existsSync(), isFalse);

      final after = await defaultLoadGpuShaderCacheStats(baseDirOverride: tmp);
      expect(after.bytes, 0);
      expect(after.fileCount, 0);
    });

    testWidgets('StorageCacheSettingsCard displays GPU Shader / Anime4K Cache row and clears on 1-tap', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(960, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var shaderCleared = false;
      final core = _BackupFakeCore();
      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: StorageCacheSettingsCard(
                loadCacheStats: () async => const FiraCacheStats(
                  imageMemoryBytes: 1024 * 1024,
                  diskCacheBytes: 2 * 1024 * 1024,
                  diskFileCount: 10,
                ),
                loadShaderCacheStats: () async => const FiraShaderCacheStats(
                  bytes: 5 * 1024 * 1024,
                  fileCount: 6,
                ),
                clearShaderCache: () async {
                  shaderCleared = true;
                  return 5 * 1024 * 1024;
                },
              ),
            ),
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('settings_clear_shader_cache_btn')), findsOneWidget);
      expect(find.text('5.0 MB'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings_clear_shader_cache_btn')));
      await tester.pumpAndSettle();

      expect(shaderCleared, isTrue);
      expect(find.textContaining('5.0 MB'), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
    });

    testWidgets('SettingsPage search finds Backup/Restore & Keyboard Shortcuts (EN & ZH) and opens PlayerShortcutsSheet', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final q in const ['shortcuts', 'hotkeys', '快捷键']) {
        expect(
          matchesSettingsFilter(
            section: SettingsFilterSection.keyboardShortcuts,
            query: q,
          ),
          isTrue,
        );
      }
      for (final q in const ['backup', 'restore', 'json', '备份', '恢复']) {
        expect(
          matchesSettingsFilter(
            section: SettingsFilterSection.backupRestore,
            query: q,
          ),
          isTrue,
        );
      }
      for (final q in const ['shader', 'anime4k', '着色器']) {
        expect(
          matchesSettingsFilter(
            section: SettingsFilterSection.storageCache,
            query: q,
          ),
          isTrue,
        );
      }

      final core = _BackupFakeCore();
      await tester.pumpWidget(
        _wrapTestApp(const Scaffold(body: SettingsPage()), core: core),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final searchField = find.byKey(const Key('settings_quick_search_field'));

      // Filter by 'backup' -> isolates SettingsBackupCard
      await tester.enterText(searchField, 'backup');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_backup_card')), findsOneWidget);

      // Filter by '快捷键' -> shows Keyboard Shortcuts entry -> tap opens PlayerShortcutsSheet
      await tester.enterText(searchField, '快捷键');
      await tester.pumpAndSettle();
      final shortcutRow = find.byKey(const Key('settings_keyboard_shortcuts_row'));
      expect(shortcutRow, findsOneWidget);

      await tester.tap(shortcutRow);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player_shortcuts_sheet')), findsOneWidget);

      await tester.tap(find.byKey(const Key('shortcuts_sheet_close_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('player_shortcuts_sheet')), findsNothing);
    });
  });
}
