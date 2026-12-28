import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/cast/connect_remote_panel.dart';
import 'package:fira_player/src/features/plugins/plugins_page.dart';
import 'package:fira_player/src/features/settings/about_section_card.dart';
import 'package:fira_player/src/features/settings/app_updater.dart';
import 'package:fira_player/src/features/settings/media_integrations_card.dart';
import 'package:fira_player/src/features/settings/scrobbler_settings_card.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/features/sources/dlna_browser_dialog.dart';
import 'package:fira_player/src/features/sources/network_source_dialog.dart';
import 'package:fira_player/src/features/sources/remote_folder_picker.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _UxFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  _UxFakeCore({
    this.sources = const [],
    this.failPing = false,
  });

  List<FiraSource> sources;
  final bool failPing;
  final List<int> deletedSourceIds = [];
  final List<int> scannedSourceIds = [];
  final List<String> addedAddresses = [];
  final List<(String?, String?)> dandanplaySaves = [];

  @override
  int? get proxyPort => 49152;

  @override
  Future<List<FiraSource>> listSources() async => sources;

  @override
  Future<void> deleteSource(int sourceId) async {
    deletedSourceIds.add(sourceId);
    sources = sources.where((s) => s.id != sourceId).toList();
  }

  @override
  Future<(int, int)> scanSource(int sourceId, {bool probeHeaders = false}) async {
    scannedSourceIds.add(sourceId);
    return (2, 1);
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
    addedAddresses.add(address);
    return 99;
  }

  @override
  Future<void>? onSetDandanplayCredentials({
    String? appId,
    String? appSecret,
  }) async {
    dandanplaySaves.add((appId, appSecret));
  }

  @override
  Future<FiraRemoteState> connectRemoteState(String deviceId) async {
    if (failPing) {
      throw Exception('Connection refused by peer');
    }
    return const FiraRemoteState(
      state: 'playing',
      positionMs: 10000,
      durationMs: 60000,
      volume: 0.8,
      queueIndex: 0,
      queueLen: 1,
    );
  }

  @override
  Future<List<FiraPluginInfo>> pluginList() async => const [];
}

class _DelayedScrobblerStore extends ScrobblerSettingsStore {
  const _DelayedScrobblerStore(this.loaded) : super(memoryOnly: true);

  final ScrobblerSettings loaded;

  @override
  Future<ScrobblerSettings> load() async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return loaded;
  }
}

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  FiraCoreService? core,
  List<dynamic> extraOverrides = const [],
}) {
  return ProviderScope(
    overrides: [
      if (core != null) firaCoreProvider.overrideWithValue(core),
      ...extraOverrides.cast(),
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
  group('AboutSectionCard redesign & BUG-SET-1', () {
    testWidgets(
      'renders cleanly with zero overflow at 360px mobile and 1280px desktop, without duplicate title',
      (tester) async {
        final fake = _UxFakeCore();
        final openedUrls = <String>[];

        // 1. Narrow mobile 360x800
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AboutSectionCard(
                updateChecker: () async =>
                    const AppUpdateUpToDate(kFiraAppVersion),
                openUrl: (url) async {
                  openedUrls.add(url);
                  return true;
                },
              ),
            ),
            core: fake,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Fira Player · Fira Player'), findsNothing);
        expect(find.text('Fira Player · 焰狮影院'), findsOneWidget);
        expect(find.text('v$kFiraAppVersion'), findsWidgets);
        expect(find.text('MPL-2.0'), findsOneWidget);
        expect(find.text('LGPL LIBMPV'), findsOneWidget);
        expect(find.byKey(const Key('settings_open_logs_btn')), findsOneWidget);
        expect(
          find.byKey(const Key('settings_export_logs_btn')),
          findsOneWidget,
        );

        // 2. Desktop 1280x800
        tester.view.physicalSize = const Size(1280, 800);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // 3. Check update flow updates inline badge cleanly
        await tester.tap(find.byKey(const Key('about_check_update_row')));
        await tester.pumpAndSettle();
        expect(find.text('UP TO DATE'), findsOneWidget);

        // 4. Expand Brand Icons & 8-Pose Mascot Gallery (PRD 4.5.2)
        await tester.ensureVisible(
          find.byKey(const Key('about_brand_gallery_toggle')),
        );
        await tester.tap(find.byKey(const Key('about_brand_gallery_toggle')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('about_brand_gallery_content')),
          findsOneWidget,
        );
        expect(find.text('Classic Flame'), findsOneWidget);
        expect(find.text('Ready to Play'), findsOneWidget);
        expect(find.text('Cinema Audio'), findsOneWidget);
        expect(find.text('Roaring'), findsOneWidget);
        expect(find.text('Cheering'), findsOneWidget);

        // 5. Open Source & Third-Party Licenses modal
        await tester.ensureVisible(find.byKey(const Key('about_licenses_row')));
        await tester.tap(find.byKey(const Key('about_licenses_row')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('about_licenses_dialog')), findsOneWidget);
        expect(find.text('GPLv2+CE'), findsOneWidget);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        // 6. Diagnostics preview modal
        await tester.ensureVisible(
          find.byKey(const Key('about_view_logs_row')),
        );
        await tester.tap(find.byKey(const Key('about_view_logs_row')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('about_diagnostics_dialog')),
          findsOneWidget,
        );
        expect(find.text('PROXY 127.0.0.1:49152'), findsOneWidget);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        // 7. Follow Author on X & Project links tap
        await tester.ensureVisible(
          find.byKey(const Key('about_follow_author_x_row')),
        );
        expect(find.text('Follow Author on X'), findsOneWidget);
        expect(find.text('@aoxzh · https://x.com/aoxzh'), findsOneWidget);
        await tester.tap(find.byKey(const Key('about_follow_author_x_row')));
        await tester.pumpAndSettle();
        expect(openedUrls, contains('https://x.com/aoxzh'));

        await tester.ensureVisible(find.text('Official Website'));
        await tester.tap(find.text('Official Website'));
        await tester.pumpAndSettle();
        expect(openedUrls, contains('https://fira.aoxzh.org'));

        await tester.ensureVisible(find.text('GitHub Repo'));
        await tester.tap(find.text('GitHub Repo'));
        await tester.pumpAndSettle();
        expect(openedUrls, contains('https://github.com/aoxzh/fira-player'));
      },
    );

    testWidgets(
      'AboutSectionCard copies link and shows fallback snackbar when external URL cannot launch',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        String? copiedText;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map?)?['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );

        await tester.pumpWidget(
          _wrapApp(
            SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: AboutSectionCard(openUrl: (_) async => false),
            ),
            core: _UxFakeCore(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('about_follow_author_x_row')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('about_follow_author_x_row')));
        await tester.pumpAndSettle();

        expect(copiedText, 'https://x.com/aoxzh');
        expect(
          find.text('Could not open browser; link copied to clipboard'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'SettingsPage sidebar order aligns with body and renders without overflow on 360px mobile',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(_wrapApp(const SettingsPage()));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('about_section_card')), findsOneWidget);
      },
    );
  });

  group('BUG-SET-2 MediaIntegrationsCard DanDanPlay partial validation', () {
    testWidgets(
      'blocks partial DanDanPlay App ID without App Secret instead of silently clearing credentials',
      (tester) async {
        final fake = _UxFakeCore();
        await tester.pumpWidget(
          _wrapApp(
            const SingleChildScrollView(child: MediaIntegrationsCard()),
            core: fake,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('settings_dandanplay_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('dandanplay_appid_input')),
          'only_app_id',
        );
        await tester.tap(find.byKey(const Key('dandanplay_save_btn')));
        await tester.pumpAndSettle();

        // Validation error stays visible and keychain is NOT wiped
        expect(
          find.byKey(const Key('dandanplay_validation_error')),
          findsOneWidget,
        );
        expect(fake.dandanplaySaves, isEmpty);
      },
    );
  });

  group('BUG-SET-3 ScrobblerSettingsCard async hydrate & 360px layout', () {
    testWidgets(
      'syncs hydrated Bangumi username into text field and renders cleanly at 360px',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const store = _DelayedScrobblerStore(
          ScrobblerSettings(
            bangumiUsername: 'hydrated_user',
            hasBangumiToken: true,
          ),
        );
        await tester.pumpWidget(
          _wrapApp(
            const SingleChildScrollView(
              padding: EdgeInsets.all(12),
              child: ScrobblerSettingsCard(),
            ),
            extraOverrides: [
              scrobblerSettingsStoreProvider.overrideWithValue(store),
            ],
          ),
        );
        await tester.pump(const Duration(milliseconds: 60));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final field = tester.widget<TextField>(
          find.byKey(const Key('scrobbler_bgm_username')),
        );
        expect(field.controller?.text, 'hydrated_user');
      },
    );
  });

  group('BUG-SRC-1, BUG-PLG-1, BUG-CST-1 responsive & error fixes', () {
    testWidgets('DlnaBrowserDialog fits 360px mobile without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrapApp(const DlnaBrowserDialog()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const Key('dlna_description_url_field')),
        findsOneWidget,
      );
    });

    testWidgets(
      'PluginsPage collapses AppBar actions cleanly at 360px mobile without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapApp(const PluginsPage(), core: _UxFakeCore()),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('plugins_compact_import_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('plugins_compact_actions_menu')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'RemoteControlDialog shows error + Retry when initial ping fails instead of spinning forever',
      (tester) async {
        final fake = _UxFakeCore(failPing: true);
        const device = FiraConnectDevice(
          deviceId: 'dev-1',
          name: 'Living Room TV',
          platform: 'android',
          host: '192.168.1.20',
          port: 47655,
          paired: true,
          connected: true,
        );

        await tester.pumpWidget(
          _wrapApp(const RemoteControlDialog(device: device), core: fake),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('connect_remote_error_text')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('connect_remote_retry_btn')),
          findsOneWidget,
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);
      },
    );
  });

  group('BUG-NAS-UI-1/2/3 NAS source hardening', () {
    test(
      'buildEncodedSmbAddress & parseExistingNetworkAddress preserve spaces, #, %, and CJK',
      () {
        final encodedHash = buildEncodedSmbAddress(
          'smb://192.168.1.50',
          'Media #1',
        );
        expect(encodedHash, 'smb://192.168.1.50/Media%20%231');
        expect(
          parseExistingNetworkAddress('smb', encodedHash),
          ('192.168.1.50', 'Media #1'),
        );

        final encodedCjk = buildEncodedSmbAddress(
          'smb://nas.local:445',
          '影音库 100%',
        );
        expect(encodedCjk, contains('%25'));
        expect(
          parseExistingNetworkAddress('smb', encodedCjk),
          ('nas.local:445', '影音库 100%'),
        );
      },
    );

    test('normalizeRemotePath strips traversal segments (..) and dots', () {
      expect(normalizeRemotePath('/Movies/../4K/./HDR/'), 'Movies/4K/HDR');
      expect(normalizeRemotePath(r'..\..\secret\Movies'), 'secret/Movies');
      expect(normalizeRemotePath('///./..///'), '');
    });

    testWidgets(
      'SourcesPage shows lastScannedAt, confirms delete, scans all, and handles long rootPath at 360px',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _UxFakeCore(
          sources: [
            const FiraSource(
              id: 11,
              kind: 'smb',
              name: 'Synology NAS',
              addresses: ['smb://192.168.1.50/Media%20%231'],
              rootPath:
                  'Movies/UltraHD/4K_Remux/Collection_2026_Very_Long_Folder_Name',
              enabled: true,
              lastScannedAt: 1700000000000,
            ),
          ],
        );

        await tester.pumpWidget(_wrapApp(const SourcesPage(), core: fake));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('sources_scan_all_btn')), findsOneWidget);

        // Scan All Sources triggers scanSource(11)
        await tester.tap(find.byKey(const Key('sources_scan_all_btn')));
        await tester.pumpAndSettle();
        expect(fake.scannedSourceIds, [11]);

        // Scroll source card into view at 360px mobile to verify long rootPath & lastScannedAt render with zero overflow
        await tester.scrollUntilVisible(
          find.byKey(const Key('source_last_scanned_11')),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('source_last_scanned_11')), findsOneWidget);

        // Desktop viewport: clicking Delete (via card ••• menu) opens confirmation dialog first
        tester.view.physicalSize = const Size(1000, 800);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('source_more_menu_11')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('source_delete_11')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('sources_delete_confirm_dialog')),
          findsOneWidget,
        );
        expect(fake.deletedSourceIds, isEmpty);

        // Cancel preserves the source
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(fake.deletedSourceIds, isEmpty);

        // Confirm actually deletes the source
        await tester.tap(find.byKey(const Key('source_more_menu_11')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('source_delete_11')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('sources_delete_confirm_btn')));
        await tester.pumpAndSettle();
        expect(fake.deletedSourceIds, [11]);
      },
    );

    testWidgets(
      'NetworkSourceDialog exposes scan-immediately toggle and saves without scanning when unchecked',
      (tester) async {
        final fake = _UxFakeCore();
        bool? scanFlag;
        int? returnedId;

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (ctx) => FilledButton(
                onPressed: () async {
                  returnedId = await showNetworkSourceDialog(
                    ctx,
                    onScanImmediatelyChanged: (v) => scanFlag = v,
                  );
                },
                child: const Text('Open'),
              ),
            ),
            core: fake,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('network_source_scan_now_toggle')),
          findsOneWidget,
        );
        await tester.ensureVisible(
          find.byKey(const Key('network_source_scan_now_toggle')),
        );
        await tester.tap(
          find.byKey(const Key('network_source_scan_now_toggle')),
        );
        await tester.pumpAndSettle();

        // Fill SMB host & share containing space + #
        await tester.enterText(
          find.byKey(const Key('network_source_host_field')),
          '192.168.1.50',
        );
        await tester.enterText(
          find.byKey(const Key('network_source_share_field')),
          'Media #1',
        );
        await tester.tap(find.text('Save Only'));
        await tester.pumpAndSettle();

        expect(returnedId, 99);
        expect(scanFlag, isFalse);
        expect(fake.addedAddresses, ['smb://192.168.1.50/Media%20%231']);
      },
    );
  });
}
