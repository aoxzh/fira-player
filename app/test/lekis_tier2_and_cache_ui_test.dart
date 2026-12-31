import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:fira_player/src/bridge/fira_cache_rpc_ext.dart';
import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_plugin_rpc_ext.dart';
import 'package:fira_player/src/features/plugins/fira_plugin_rule_editor_sheet.dart';
import 'package:fira_player/src/features/plugins/fira_plugin_test_sheet.dart';
import 'package:fira_player/src/features/plugins/fira_plugin_updates_sheet.dart';
import 'package:fira_player/src/features/settings/report_problem.dart';
import 'package:fira_player/src/features/settings/settings_reveal.dart';
import 'package:fira_player/src/features/settings/storage_cache_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/adaptive_layout.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/fira_action_menu.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _CacheFakeCore extends FiraCoreService {
  final Map<String, String> settings = {};
  final Map<String, String> rpcValues = {};
  final List<(String, String)> writes = [];

  @override
  Future<String?> getSetting(String key) async {
    if (rpcValues.containsKey(key)) return rpcValues[key];
    return settings[key];
  }

  @override
  Future<void> setSetting(String key, String value) async {
    writes.add((key, value));
    if (key == kCmdPlaybackCacheClear) {
      final decoded = jsonDecode(value) as Map<String, dynamic>;
      final reqId = decoded['req_id']?.toString() ?? '';
      final result = jsonEncode({
        'freed_bytes': 128 * 1024 * 1024,
        'removed_blocks': 128,
        'removed_entries': 2,
      });
      rpcValues['$kCmdResultPlaybackCacheClear:$reqId'] = result;
      rpcValues[kCmdResultPlaybackCacheClear] = result;
      return;
    }
    if (key == kCmdPlaybackCacheSetConfig) {
      rpcValues[key] = value;
      return;
    }
    if (key == kCmdPlaybackCacheSetMetered) {
      rpcValues[key] = value;
      return;
    }
    settings[key] = value;
  }
}

Widget _wrapApp(
  Widget home, {
  FiraCoreService? core,
  UiProfile profile = UiProfile.desktop,
  bool disableAnimations = false,
}) {
  final app = MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: MediaQuery(
      data: MediaQueryData(
        size: profile == UiProfile.mobile
            ? const Size(390, 844)
            : const Size(1280, 800),
        disableAnimations: disableAnimations,
      ),
      child: UiProfileScope(profile: profile, child: home),
    ),
  );
  if (core == null) return app;
  return ProviderScope(
    overrides: [firaCoreProvider.overrideWithValue(core)],
    child: app,
  );
}

void main() {
  group('FiraPaneResizeHandle & resizable FiraTwoPane', () {
    testWidgets('drags, clamps bounds, and resets on double-tap', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      double? lastWidth;
      var resetCount = 0;

      await tester.pumpWidget(
        _wrapApp(
          FiraTwoPane(
            resizable: true,
            initialPrimaryWidth: 320,
            minPrimaryWidth: 220,
            maxPrimaryWidth: 500,
            minSecondaryWidth: 300,
            paneGap: 12,
            dividerKey: const Key('test_resize_handle'),
            onPrimaryWidthChanged: (w) => lastWidth = w,
            onResetPrimaryWidth: () => resetCount++,
            startPane: const SizedBox(key: Key('pane_start')),
            endPane: const SizedBox(key: Key('pane_end')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.getSize(find.byKey(const Key('pane_start'))).width, 320);

      // Drag right +100 -> 420
      final handle = find.byKey(const Key('test_resize_handle'));
      await tester.drag(handle, const Offset(100, 0));
      await tester.pumpAndSettle();
      expect(lastWidth, closeTo(420, 1.0));
      expect(
        tester.getSize(find.byKey(const Key('pane_start'))).width,
        closeTo(420, 1.0),
      );

      // Drag way right +400 -> clamped to maxPrimaryWidth (500)
      await tester.drag(handle, const Offset(400, 0));
      await tester.pumpAndSettle();
      expect(lastWidth, closeTo(500, 1.0));

      // Drag way left -600 -> clamped to minPrimaryWidth (220)
      await tester.drag(handle, const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(lastWidth, closeTo(220, 1.0));

      // Double-tap resets to initialPrimaryWidth (320)
      await tester.tap(handle);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(handle);
      await tester.pumpAndSettle();
      expect(resetCount, 1);
      expect(
        tester.getSize(find.byKey(const Key('pane_start'))).width,
        closeTo(320, 1.0),
      );
    });

    testWidgets('stays crease-locked on vertical-hinge foldables', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const hinge = DisplayFeature(
        bounds: Rect.fromLTWH(390, 0, 20, 720),
        type: DisplayFeatureType.hinge,
        state: DisplayFeatureState.postureHalfOpened,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(800, 720),
              displayFeatures: [hinge],
            ),
            child: const FiraTwoPane(
              resizable: true,
              dividerKey: Key('hinged_handle'),
              startPane: SizedBox(key: Key('hinge_start')),
              endPane: SizedBox(key: Key('hinge_end')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('hinged_handle')), findsNothing);
      expect(
        tester.getRect(find.byKey(const Key('hinge_start'))).right,
        lessThanOrEqualTo(390.1),
      );
      expect(
        tester.getRect(find.byKey(const Key('hinge_end'))).left,
        greaterThanOrEqualTo(409.9),
      );
    });
  });

  group('FiraActionMenuButton', () {
    testWidgets('opens desktop pointer popup and returns selected action', (
      tester,
    ) async {
      String? chosen;
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Center(
              child: FiraActionMenuButton<String>(
                key: const Key('desktop_menu_btn'),
                title: 'Plugin Actions',
                tooltip: 'More',
                actions: () => const [
                  FiraMenuAction('settings', Icons.tune_rounded, 'Settings'),
                  FiraMenuAction(
                    'delete',
                    Icons.delete_outline_rounded,
                    'Uninstall',
                    startsGroup: true,
                    destructive: true,
                  ),
                ],
                onSelected: (v) => chosen = v,
              ),
            ),
          ),
          profile: UiProfile.desktop,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('desktop_menu_btn')));
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuItem<String>), findsNWidgets(2));
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(chosen, 'settings');
    });

    testWidgets('opens mobile modal sheet and returns selected action', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      String? chosen;
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Center(
              child: FiraActionMenuButton<String>(
                key: const Key('mobile_menu_btn'),
                title: 'Mobile Actions',
                tooltip: 'More',
                actions: () => const [
                  FiraMenuAction('export', Icons.share_rounded, 'Export'),
                ],
                onSelected: (v) => chosen = v,
              ),
            ),
          ),
          profile: UiProfile.mobile,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('mobile_menu_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fira_adaptive_bottom_sheet')), findsOneWidget);
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();
      expect(chosen, 'export');
    });
  });

  group('Plugin Workbench Sheets & SemVer Updates', () {
    const samplePlugin = FiraPluginInfo(
      id: 'org.fira.sample',
      name: 'Sample Plugin',
      version: '1.0.0',
      author: 'Community',
      kinds: ['source'],
      runtime: 'rule',
      enabled: true,
      capabilities: ['search', 'subtitle'],
      domains: ['example.org'],
      verified: true,
      installedAt: 1,
    );

    test('compareSemVer and diffPluginUpdates rank SemVer updates accurately', () {
      expect(compareSemVer('1.2.0', '1.1.9'), greaterThan(0));
      expect(compareSemVer('v2.0.0-alpha.2', '2.0.0-alpha.1'), greaterThan(0));
      expect(compareSemVer('2.0.0-rc.1', '2.0.0'), lessThan(0));
      expect(compareSemVer('1.0.0+build.1', '1.0.0'), equals(0));

      final updates = diffPluginUpdates(
        installed: const [samplePlugin],
        gallery: const [
          FiraPluginGalleryItem(
            id: 'org.fira.sample',
            name: 'Sample Plugin',
            version: '1.2.0',
            description: 'Updated gallery build',
            runtime: 'rule',
            kinds: ['source'],
            capabilities: ['search'],
            domains: ['example.org'],
            processes: [],
            desktopOnly: false,
            appStoreSafe: false,
            hasSettings: false,
            author: 'Fira',
            installed: true,
          ),
        ],
        externalEntries: const [
          PluginCatalogEntry(
            id: 'org.fira.sample',
            name: 'Sample Plugin',
            version: '1.5.0',
            downloadUrl: 'https://catalog.example.org/sample-1.5.0.zip',
            changelog: 'Faster search',
            verified: false,
          ),
        ],
      );

      expect(updates, hasLength(1));
      expect(updates.first.latestVersion, '1.5.0');
      expect(updates.first.sourceLabel, 'HTTPS Catalog');
      expect(parseHttpsCatalogUri('http://insecure.example.org/p.json'), isNull);
      expect(
        parseHttpsCatalogUri('https://user:pass@example.org/p.json'),
        isNull,
      );
      expect(
        parseHttpsCatalogUri('https://example.org/plugins.json'),
        isNotNull,
      );
      // SSRF host blocking regressions.
      for (final blocked in const [
        'https://localhost/p.json',
        'https://sub.localhost/p.json',
        'https://nas.local/p.json',
        'https://127.0.0.1/p.json',
        'https://10.0.0.5/p.json',
        'https://172.16.0.1/p.json',
        'https://192.168.1.1/p.json',
        'https://169.254.169.254/latest/meta-data',
        'https://metadata.google.internal/v1',
        'https://100.64.0.1/p.json',
        'https://[::1]/p.json',
        'https://[::ffff:169.254.169.254]/p.json',
        'https://[fc00::1]/p.json',
        'https://[fe80::1]/p.json',
        'https://2130706433/p.json',
        'https://0x7f000001/p.json',
        'https://0177.0.0.1/p.json',
      ]) {
        expect(
          parseHttpsCatalogUri(blocked),
          isNull,
          reason: 'Expected SSRF host blocked: $blocked',
        );
      }
    });

    test('fetchExternalPluginCatalog blocks private DNS, redirect downgrade/SSRF, and oversized bodies', () async {
      // 1. Private DNS resolution blocked before making HTTP request.
      await expectLater(
        () => fetchExternalPluginCatalog(
          Uri.parse('https://rebind.example.org/plugins.json'),
          dnsLookup: (_) async => [InternetAddress('10.0.0.5')],
          httpClient: _FakeCatalogHttpClient((_) => throw StateError('must not connect')),
        ),
        throwsFormatException,
      );

      // 2. HTTPS -> HTTP redirect downgrade blocked.
      await expectLater(
        () => fetchExternalPluginCatalog(
          Uri.parse('https://cdn.example.org/plugins.json'),
          dnsLookup: (_) async => [InternetAddress('93.184.216.34')],
          httpClient: _FakeCatalogHttpClient(
            (_) => _FakeCatalogResponse(
              statusCode: 302,
              location: 'http://cdn.example.org/downgraded.json',
            ),
          ),
        ),
        throwsFormatException,
      );

      // 3. HTTPS -> metadata SSRF redirect blocked.
      await expectLater(
        () => fetchExternalPluginCatalog(
          Uri.parse('https://cdn.example.org/plugins.json'),
          dnsLookup: (_) async => [InternetAddress('93.184.216.34')],
          httpClient: _FakeCatalogHttpClient(
            (_) => _FakeCatalogResponse(
              statusCode: 302,
              location: 'https://169.254.169.254/latest/meta-data',
            ),
          ),
        ),
        throwsFormatException,
      );

      // 4. Oversized body (> maxBytes) rejected.
      await expectLater(
        () => fetchExternalPluginCatalog(
          Uri.parse('https://cdn.example.org/huge.json'),
          dnsLookup: (_) async => [InternetAddress('93.184.216.34')],
          maxBytes: 64,
          httpClient: _FakeCatalogHttpClient(
            (_) => _FakeCatalogResponse(
              statusCode: 200,
              bodyBytes: List<int>.filled(128, 0x20),
            ),
          ),
        ),
        throwsFormatException,
      );
    });

    test('dryRunDraftRule interpolates template URL and flags missing network permission', () {
      final okJson = dryRunDraftRule(
        draftRuleJson: jsonEncode({
          'api': '1.3',
          'id': 'draft.demo',
          'name': 'Draft Demo',
          'baseUrl': 'https://api.example.org/',
          'permissions': {
            'network': ['api.example.org'],
          },
          'search': {
            'request': {
              'method': 'GET',
              'url': '{{baseUrl}}/v1/search',
              'query': {'q': '{{query}}', 'limit': '{{limit}}'},
            },
            'list': r'$.items[*]',
          },
        }),
        capability: 'search',
        paramsJson: '{"query":"Dune","limit":5}',
      );
      final ok = jsonDecode(okJson) as Map<String, dynamic>;
      expect(ok['mode'], 'draft_dry_run');
      expect(ok['valid'], isTrue);
      final req = ok['resolvedRequest'] as Map<String, dynamic>;
      expect(req['url'], 'https://api.example.org/v1/search');
      expect((req['query'] as Map<String, dynamic>)['q'], 'Dune');

      final missingPermJson = dryRunDraftRule(
        draftRuleJson: jsonEncode({
          'id': 'draft.warn',
          'baseUrl': 'https://unlisted.example.org',
          'permissions': {'network': <String>[]},
          'search': {
            'request': {'url': '{{baseUrl}}/search'},
          },
        }),
        capability: 'search',
        paramsJson: '{}',
      );
      final warned = jsonDecode(missingPermJson) as Map<String, dynamic>;
      expect(warned['valid'], isFalse);
      expect(warned['warnings'], isNotEmpty);
    });

    testWidgets('FiraPluginTestSheetBody shows latency pill & formats JSON', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: FiraPluginTestSheetBody(
              plugin: samplePlugin,
              onInvokeOverride: (cap, _) async => '{"cap":"$cap","ok":true}',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('plugin_test_run_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('plugin_test_latency_pill')), findsOneWidget);
      expect(find.textContaining('{"cap":"search","ok":true}'), findsOneWidget);

      await tester.tap(find.byKey(const Key('plugin_test_format_toggle_btn')));
      await tester.pumpAndSettle();
      expect(find.textContaining('"cap": "search"'), findsOneWidget);
    });

    testWidgets('FiraPluginRuleEditorBody validates and formats JSON', (
      tester,
    ) async {
      String? saved;
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: FilledButton(
                  onPressed: () async {
                    saved = await showFiraPluginRuleEditorSheet(
                      context,
                      initialText: '{"id":"demo","name":"Demo"',
                    );
                  },
                  child: const Text('Open Editor'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Editor'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('plugin_rule_save_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('plugin_rule_error_banner')), findsOneWidget);
      expect(saved, isNull);

      await tester.enterText(
        find.byKey(const Key('plugin_rule_editor_input')),
        '{"id":"demo","name":"Demo","api":"1.3"}',
      );
      await tester.tap(find.byKey(const Key('plugin_rule_format_btn')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('plugin_rule_editor_input')))
            .controller!
            .text,
        contains('\n  "id": "demo"'),
      );

      await tester.tap(find.byKey(const Key('plugin_rule_save_btn')));
      await tester.pumpAndSettle();
      expect(saved, contains('"api": "1.3"'));
    });
  });

  group('SettingsReveal & ReportProblem', () {
    testWidgets('SettingsReveal pulses finitely and disposes cleanly', (
      tester,
    ) async {
      final request = Object();
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: SingleChildScrollView(
              child: SettingsReveal(
                target: const ValueKey('sec_target'),
                request: request,
                child: const SettingsRevealTarget(
                  targetKey: ValueKey('sec_target'),
                  child: SizedBox(
                    key: Key('pulse_box'),
                    height: 80,
                    child: Text('Target'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Target'), findsOneWidget);
      await tester.pumpAndSettle();

      // Remove revealed widget to verify controller/curved animation disposal.
      await tester.pumpWidget(_wrapApp(const SizedBox.shrink()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    test('redactDiagnostics, issue URL, and pure-Dart PKZIP work cleanly', () {
      final fakeWinHome = ['C:', 'Users', 'alice_demo'].join(r'\');
      final fakeUnixHome = ['', 'home', 'bob_demo', 'videos'].join('/');
      final raw = [
        'Authorization: Bearer super_secret_token_123',
        'url=https://user:pass@192.168.1.50:8096/stream?api_key=abc123&t=xyz#frag',
        'win=$fakeWinHome\\secret.mkv',
        'unix=$fakeUnixHome/clip.mp4',
        'mac=AA:BB:CC:DD:EE:FF email=person@example.org',
        'password=myPassword99',
      ].join('\n');

      final redacted = redactDiagnostics(raw);
      expect(redacted, isNot(contains('super_secret_token_123')));
      expect(redacted, isNot(contains('user:pass')));
      expect(redacted, isNot(contains('192.168.1.50')));
      expect(redacted, isNot(contains('abc123')));
      expect(redacted, isNot(contains('alice_demo')));
      expect(redacted, isNot(contains('bob_demo')));
      expect(redacted, isNot(contains('AA:BB:CC:DD:EE:FF')));
      expect(redacted, isNot(contains('person@example.org')));
      expect(redacted, isNot(contains('myPassword99')));

      final env = DiagnosticsEnvironment(
        appVersion: '0.6.0',
        buildMode: 'release',
        os: 'linux',
        osVersion: '6.8',
        arch: 'x86_64',
        appLanguage: 'en',
        playbackSummary: 'libmpv 4K HEVC',
        pluginSummary: '1 enabled',
        sourceKinds: const {'smb': 1},
      );
      final issueUri = buildFiraIssueUri(
        env,
        problemContext: 'Crashed on $fakeUnixHome',
        diagnosticsExcerpt: raw,
      );
      expect(
        issueUri.toString(),
        startsWith('https://github.com/aoxzh/fira-player/issues/new'),
      );
      expect(issueUri.toString().length, lessThanOrEqualTo(kFiraIssueUrlMaxLength));
      expect(issueUri.queryParameters['body'], isNot(contains('bob_demo')));
      expect(issueUri.queryParameters['body'], contains('libmpv 4K HEVC'));

      final zip = buildDiagnosticsZip(
        env: env,
        logLines: [raw],
        problemContext: 'Test context $raw',
        now: DateTime.utc(2026, 12, 31, 12, 0, 0),
      );
      // Verify PKZIP signatures (`PK\x03\x04`, `PK\x01\x02`, `PK\x05\x06`).
      expect(zip.sublist(0, 4), equals([0x50, 0x4B, 0x03, 0x04]));
      final hasCentralDir = _containsBytes(zip, [0x50, 0x4B, 0x01, 0x02]);
      final hasEocd = _containsBytes(zip, [0x50, 0x4B, 0x05, 0x06]);
      expect(hasCentralDir, isTrue);
      expect(hasEocd, isTrue);

      // Verify first local file payload decompresses cleanly via raw DEFLATE.
      final compressedLen =
          zip[18] | (zip[19] << 8) | (zip[20] << 16) | (zip[21] << 24);
      final nameLen = zip[26] | (zip[27] << 8);
      final extraLen = zip[28] | (zip[29] << 8);
      final dataStart = 30 + nameLen + extraLen;
      final compressed = zip.sublist(dataStart, dataStart + compressedLen);
      final inflated = utf8.decode(ZLibCodec(raw: true).decode(compressed));
      expect(inflated, contains('Fira Player Diagnostics Bundle'));

      // Verify RedactionContext scrubs environment.txt, environment.json (incl. osVersion), and issue markdown.
      final ctx = const RedactionContext(
        literals: [
          ('SECRET_HOST_NAME', '<host>'),
          ('SECRET_OS_BUILD', '<redacted-os>'),
        ],
      );
      final leakyEnv = DiagnosticsEnvironment(
        appVersion: '0.6.0',
        buildMode: 'release',
        os: 'linux',
        osVersion: '6.8 SECRET_OS_BUILD',
        arch: 'x86_64',
        appLanguage: 'en',
        playbackSummary: 'Playing on SECRET_HOST_NAME',
        pluginSummary: '1 enabled',
      );
      expect(leakyEnv.toPlainText(ctx), isNot(contains('SECRET_HOST_NAME')));
      expect(leakyEnv.toPlainText(ctx), isNot(contains('SECRET_OS_BUILD')));
      final envJson = jsonEncode(leakyEnv.toJson(ctx));
      expect(envJson, isNot(contains('SECRET_HOST_NAME')));
      expect(envJson, isNot(contains('SECRET_OS_BUILD')));
      final mdIssue = buildFiraIssueBody(leakyEnv, context: ctx);
      expect(mdIssue, isNot(contains('SECRET_HOST_NAME')));
      expect(mdIssue, isNot(contains('SECRET_OS_BUILD')));
    });
  });

  group('Track 6 Frontend: FiraCacheRpcExt & StorageCacheSettingsCard', () {
    test('parses RPC stats/config, clears cache, and falls back to SQLite', () async {
      final core = _CacheFakeCore();
      core.settings[kPlaybackCacheEnabledKey] = 'true';
      core.settings[kPlaybackCacheMaxGbKey] = '10';
      core.settings[kPlaybackCacheCellularCapMbKey] = '250';

      // Fallback when RPC returns null.
      final fallbackStats = await core.playbackCacheStats();
      expect(fallbackStats.available, isFalse);
      expect(fallbackStats.maxGb, 10);
      expect(fallbackStats.cellularCapMb, 250);

      // Live RPC response.
      core.rpcValues[kQueryPlaybackCacheStats] = jsonEncode({
        'enabled': true,
        'max_bytes': 5 * (1 << 30),
        'max_gb': 5,
        'used_bytes': 512 * (1 << 20),
        'entry_count': 4,
        'block_count': 512,
        'disk_hit_rate_pct': 82.5,
        'metered_active': true,
        'cellular_cap_mb': 50,
        'cellular_cap_bytes': 50 * (1 << 20),
        'metered_prefetch_bytes_used': 50 * (1 << 20),
        'cellular_cap_reached': true,
      });

      final stats = await core.playbackCacheStats();
      expect(stats.available, isTrue);
      expect(stats.diskHitRatePct, 82.5);
      expect(stats.entryCount, 4);
      expect(stats.blockCount, 512);
      expect(stats.meteredActive, isTrue);
      expect(stats.cellularCapReached, isTrue);

      await core.playbackCacheSetConfig(maxGb: 20, cellularCapMb: 500);
      expect(core.settings[kPlaybackCacheMaxGbKey], '20');
      expect(core.settings[kPlaybackCacheCellularCapMbKey], '500');

      await core.playbackCacheSetMetered(true, resetCounters: true);
      expect(core.rpcValues[kCmdPlaybackCacheSetMetered], contains('"metered":true'));

      final cleared = await core.playbackCacheClear();
      expect(cleared.freedBytes, 128 * 1024 * 1024);
      expect(cleared.removedBlocks, 128);
      expect(cleared.removedEntries, 2);
    });

    testWidgets(
      'StorageCacheSettingsCard displays telemetry, [1..20]GB & [0..2048]MB chips, and Clear action',
      (tester) async {
        final core = _CacheFakeCore();
        var blockCleared = false;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: StorageCacheSettingsCard(
                  loadCacheStats: () async => const FiraCacheStats(
                    imageMemoryBytes: 10 * 1024 * 1024,
                    diskCacheBytes: 20 * 1024 * 1024,
                    diskFileCount: 12,
                  ),
                  loadBlockCacheStats: () async => const FiraDiskCacheStats(
                    enabled: true,
                    maxGb: 5,
                    maxBytes: 5 * (1 << 30),
                    usedBytes: 256 * (1 << 20),
                    entryCount: 3,
                    blockCount: 256,
                    diskHitRatePct: 76.4,
                    meteredActive: true,
                    cellularCapMb: 50,
                    cellularCapBytes: 50 * (1 << 20),
                    meteredPrefetchBytesUsed: 50 * (1 << 20),
                    cellularCapReached: true,
                    available: true,
                  ),
                  clearBlockCache: () async {
                    blockCleared = true;
                    return const FiraDiskCacheClearResult(
                      freedBytes: 256 * (1 << 20),
                      removedBlocks: 256,
                      removedEntries: 3,
                    );
                  },
                ),
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('settings_storage_cache_card')), findsOneWidget);
        expect(find.byKey(const Key('storage_bar_seg_block_cache')), findsOneWidget);
        expect(find.text('Hit 76.4%'), findsOneWidget);
        expect(find.byKey(const Key('settings_block_cache_metered_badge')), findsOneWidget);
        expect(find.byKey(const Key('settings_block_cache_cap_reached')), findsOneWidget);

        for (final gb in const [1, 2, 5, 10, 20]) {
          expect(find.byKey(Key('settings_cache_quota_${gb}gb')), findsOneWidget);
        }
        for (final mb in const [0, 50, 250, 500, 1024, 2048]) {
          expect(
            find.byKey(Key('settings_cache_cellular_cap_${mb}mb')),
            findsOneWidget,
          );
        }

        await tester.ensureVisible(find.byKey(const Key('settings_cache_quota_20gb')));
        await tester.tap(find.byKey(const Key('settings_cache_quota_20gb')));
        await tester.pumpAndSettle();
        expect(core.settings[kPlaybackCacheMaxGbKey], '20');

        await tester.ensureVisible(
          find.byKey(const Key('settings_cache_cellular_cap_1024mb')),
        );
        await tester.tap(
          find.byKey(const Key('settings_cache_cellular_cap_1024mb')),
        );
        await tester.pumpAndSettle();
        expect(core.settings[kPlaybackCacheCellularCapMbKey], '1024');

        await tester.ensureVisible(
          find.byKey(const Key('settings_clear_block_cache_btn')),
        );
        await tester.tap(find.byKey(const Key('settings_clear_block_cache_btn')));
        await tester.pumpAndSettle();
        expect(blockCleared, isTrue);
      },
    );

    testWidgets(
      'Clear All Caches also clears persistent disk block cache & preserves cap-reached when lowering cap',
      (tester) async {
        final core = _CacheFakeCore();
        var blockClearCount = 0;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: StorageCacheSettingsCard(
                  loadCacheStats: () async => const FiraCacheStats(
                    imageMemoryBytes: 0,
                    diskCacheBytes: 0,
                  ),
                  loadShaderCacheStats: () async =>
                      const FiraShaderCacheStats(bytes: 0, fileCount: 0),
                  clearCache: () async => 0,
                  clearShaderCache: () async => 0,
                  loadBlockCacheStats: () async => const FiraDiskCacheStats(
                    enabled: true,
                    maxGb: 2,
                    maxBytes: 2 * (1 << 30),
                    usedBytes: 64 * (1 << 20),
                    entryCount: 1,
                    blockCount: 64,
                    meteredActive: true,
                    cellularCapMb: 250,
                    cellularCapBytes: 250 * (1 << 20),
                    meteredPrefetchBytesUsed: 60 * (1 << 20),
                    cellularCapReached: false,
                    available: true,
                  ),
                  clearBlockCache: () async {
                    blockClearCount++;
                    return const FiraDiskCacheClearResult(
                      freedBytes: 64 * (1 << 20),
                      removedBlocks: 64,
                      removedEntries: 1,
                    );
                  },
                ),
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Lowering metered cap to 50 MB while 60 MB is already used -> cap reached!
        await tester.ensureVisible(
          find.byKey(const Key('settings_cache_cellular_cap_50mb')),
        );
        await tester.tap(
          find.byKey(const Key('settings_cache_cellular_cap_50mb')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('settings_block_cache_cap_reached')),
          findsOneWidget,
        );

        // Clear All Caches must invoke clearBlockCache and include 64.0 MB freed.
        await tester.ensureVisible(
          find.byKey(const Key('settings_clear_all_caches_btn')),
        );
        await tester.tap(find.byKey(const Key('settings_clear_all_caches_btn')));
        await tester.pumpAndSettle();
        expect(blockClearCount, 1);
        expect(find.textContaining('64.0 MB freed'), findsOneWidget);
      },
    );
  });
}

bool _containsBytes(List<int> haystack, List<int> needle) {
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    var matched = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return true;
  }
  return false;
}

class _FakeCatalogHttpClient implements HttpClient {
  _FakeCatalogHttpClient(this._handler);

  final _FakeCatalogResponse Function(Uri url) _handler;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _FakeCatalogRequest(url, _handler(url));

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCatalogRequest implements HttpClientRequest {
  _FakeCatalogRequest(this.uri, this._response);

  @override
  final Uri uri;

  final _FakeCatalogResponse _response;

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  final HttpHeaders headers = _FakeHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _response;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCatalogResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _FakeCatalogResponse({
    required this.statusCode,
    this.location,
    this.bodyBytes = const [],
  }) : headers = _FakeHttpHeaders(location: location);

  @override
  final int statusCode;

  final String? location;
  final List<int> bodyBytes;

  @override
  final HttpHeaders headers;

  @override
  int get contentLength => -1;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(bodyBytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  _FakeHttpHeaders({String? location})
    : _map = {
        if (location != null) HttpHeaders.locationHeader: [location],
      };

  final Map<String, List<String>> _map;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = ['$value'];
  }

  @override
  String? value(String name) => _map[name.toLowerCase()]?.firstOrNull;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
