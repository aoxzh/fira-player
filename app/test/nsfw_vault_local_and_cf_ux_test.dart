import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_nsfw_bridge_ext.dart';
import 'package:fira_player/src/features/library/nsfw_vault_page.dart';
import 'package:fira_player/src/features/nsfw/nsfw_cf_challenge_sheet.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_panel.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_store.dart';
import 'package:fira_player/src/features/nsfw/nsfw_online_widgets.dart';
import 'package:fira_player/src/features/nsfw/nsfw_source_diagnostics.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_engine.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_store.dart';
import 'package:fira_player/src/features/nsfw/nsfw_surfsave_tab.dart';
import 'package:fira_player/src/features/nsfw/nsfw_vault_sources_store.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart' show WebViewCookie;

class _VaultLinkFakeCore extends FiraCoreService
    with FiraLibraryBridgeHooks, FiraNsfwBridgeHooks {
  _VaultLinkFakeCore({
    List<FiraSource>? sources,
    List<FiraMediaItem>? normalItems,
    List<FiraNsfwMediaItem>? vaultItems,
  }) : sources = List<FiraSource>.from(sources ?? const []),
       normalItems = List<FiraMediaItem>.from(normalItems ?? const []),
       vaultItems = List<FiraNsfwMediaItem>.from(vaultItems ?? const []);

  final FiraNsfwPluginConfig config = const FiraNsfwPluginConfig(
    enabled: true,
    hasVaultPin: false,
    blurThumbnails: true,
  );
  final List<FiraSource> sources;
  final List<FiraMediaItem> normalItems;
  final List<FiraNsfwMediaItem> vaultItems;
  final Map<int, bool> sourceNsfw = <int, bool>{};
  final List<String> operationLog = <String>[];
  int _nextSourceId = 100;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => null;

  @override
  Future<void> setSetting(String key, String value) async {}

  @override
  Future<FiraNsfwPluginConfig>? onGetNsfwPluginConfig() async => config;

  @override
  Future<List<FiraSource>> listSources() async => List.unmodifiable(sources);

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
    final id = _nextSourceId++;
    sources.add(
      FiraSource(
        id: id,
        kind: kind,
        name: name,
        addresses: [address, ...extraAddresses],
        rootPath: rootPath,
        username: username,
        credentialRef: credentialRef,
        enabled: true,
        allowInsecureTls: allowInsecureTls,
      ),
    );
    operationLog.add('addSource:$id:$kind:$address:$rootPath');
    return id;
  }

  @override
  Future<bool>? onGetSourceNsfw(int sourceId) async =>
      sourceNsfw[sourceId] ?? false;

  @override
  Future<int>? onSetSourceNsfw(int sourceId, bool isNsfw) async {
    sourceNsfw[sourceId] = isNsfw;
    operationLog.add('setSourceNsfw:$sourceId:$isNsfw');
    if (!isNsfw) {
      vaultItems.removeWhere((e) => e.item.uid.startsWith('src_$sourceId:'));
    }
    return 1;
  }

  @override
  Future<(int added, int updated)> scanSource(
    int sourceId, {
    bool probeHeaders = true,
  }) async {
    operationLog.add('scanSource:$sourceId');
    final src = sources.where((s) => s.id == sourceId).firstOrNull;
    if (src != null && (sourceNsfw[sourceId] ?? false)) {
      final uid = 'src_$sourceId:video_1';
      if (!vaultItems.any((e) => e.item.uid == uid)) {
        vaultItems.add(
          FiraNsfwMediaItem(
            item: FiraMediaItem(
              id: 500 + sourceId,
              uid: uid,
              kind: 'movie',
              title: '${src.name} Sample Cut',
              year: 2026,
              durationMs: 3600000,
              positionMs: 0,
              isWatched: false,
              isFavorite: false,
              childCount: 0,
            ),
            releaseCode: 'VAULT-$sourceId',
          ),
        );
        return (1, 0);
      }
      return (0, 1);
    }
    return (0, 0);
  }

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 100,
    int offset = 0,
  }) async => List.unmodifiable(normalItems);

  @override
  Future<List<FiraMediaItem>> searchMedia(
    String query, {
    int limit = 50,
  }) async {
    final q = query.trim().toLowerCase();
    return normalItems
        .where((e) => e.title.toLowerCase().contains(q))
        .toList(growable: false);
  }

  @override
  Future<void>? onSetItemNsfw(int itemId, bool isNsfw) async {
    operationLog.add('setItemNsfw:$itemId:$isNsfw');
    if (isNsfw) {
      final idx = normalItems.indexWhere((e) => e.id == itemId);
      if (idx >= 0) {
        final item = normalItems.removeAt(idx);
        vaultItems.add(FiraNsfwMediaItem(item: item, releaseCode: 'LIB-$itemId'));
      }
    } else {
      final idx = vaultItems.indexWhere((e) => e.item.id == itemId);
      if (idx >= 0) {
        final removed = vaultItems.removeAt(idx);
        normalItems.add(removed.item);
      }
    }
  }

  @override
  Future<List<FiraNsfwMediaItem>>? onListNsfwMedia(
    FiraNsfwLibraryFilter filter,
  ) async => List.unmodifiable(vaultItems);

  @override
  Future<FiraNsfwFacets>? onListNsfwFacets() async =>
      FiraNsfwFacets(totalItems: vaultItems.length);
}

class _StubHttpAdapter implements HttpClientAdapter {
  _StubHttpAdapter(this.handler);

  final ({int status, String body, Map<String, List<String>> headers}) Function(
    RequestOptions options,
  )
  handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final r = handler(options);
    return ResponseBody.fromBytes(
      utf8.encode(r.body),
      r.status,
      headers: r.headers,
    );
  }

  @override
  void close({bool force = false}) {}
}

Widget _wrapApp(
  Widget child, {
  List<dynamic> overrides = const [],
  Locale locale = const Locale('zh'),
  Size surfaceSize = const Size(1100, 800),
}) => ProviderScope(
  overrides: overrides.cast(),
  child: MediaQuery(
    data: MediaQueryData(size: surfaceSize),
    child: MaterialApp(
      locale: locale,
      theme: firaDarkTheme(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    ),
  ),
);

void main() {
  group('Vault Local / NAS Source Linking — Store & Unit Tests', () {
    test('path helpers normalize local and remote subfolder paths safely', () {
      expect(normalizeVaultLocalPath(r'D:\Media\VaultA\'), 'D:/Media/VaultA');
      expect(joinVaultRemotePath('/Movies/', '../VaultDir/2026/'), 'Movies/VaultDir/2026');
      expect(vaultFolderLeafName(r'D:\Media\VaultBox'), 'VaultBox');
      expect(isVaultBrowseableSourceKind('smb'), isTrue);
      expect(isVaultBrowseableSourceKind('webdav'), isTrue);
      expect(isVaultBrowseableSourceKind('jellyfin'), isFalse);
    });

    test(
      'linkLocalFolder marks source NSFW BEFORE scanSource and persists atomically',
      () async {
        final tmp = Directory.systemTemp.createTempSync('fira_vault_test_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        final core = _VaultLinkFakeCore();
        final container = ProviderContainer(
          overrides: [
            nsfwOnlineStoreProvider.overrideWithValue(
              NsfwOnlineLocalStore(overrideDir: tmp),
            ),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(nsfwVaultBoundFoldersProvider.notifier);
        final res = await notifier.linkLocalFolder(core, '/data/private_clips');

        expect(res.added, 1);
        expect(res.folder.isLocal, isTrue);
        expect(res.folder.displayName, 'private_clips');
        // Ordering invariant: setSourceNsfw MUST precede scanSource!
        final setIdx = core.operationLog.indexWhere(
          (e) => e.startsWith('setSourceNsfw:${res.folder.sourceId}:true'),
        );
        final scanIdx = core.operationLog.indexWhere(
          (e) => e == 'scanSource:${res.folder.sourceId}',
        );
        expect(setIdx, greaterThanOrEqualTo(0));
        expect(scanIdx, greaterThan(setIdx));

        // Persisted JSON file exists under isolated fira_nsfw_online directory.
        final persistedFile = File(
          '${tmp.path}${Platform.pathSeparator}fira_nsfw_online${Platform.pathSeparator}vault_bound_folders.json',
        );
        expect(persistedFile.existsSync(), isTrue);

        // Rescan & Unbind cleanly restore source back to normal library.
        final rescanned = await notifier.rescanFolder(core, res.folder);
        expect(rescanned.updated, 1);

        await notifier.unbindFolder(core, res.folder.sourceId);
        expect(container.read(nsfwVaultBoundFoldersProvider), isEmpty);
        expect(core.sourceNsfw[res.folder.sourceId], isFalse);
      },
    );

    test(
      'linkSavedSourceFolder creates isolated NSFW child source for NAS subfolder without mutating parent',
      () async {
        final core = _VaultLinkFakeCore(
          sources: const [
            FiraSource(
              id: 7,
              kind: 'smb',
              name: 'Home NAS',
              addresses: ['smb://192.168.1.10/share'],
              rootPath: 'Media',
              username: 'alice',
              credentialRef: 'cred_7',
              enabled: true,
            ),
          ],
        );
        final container = ProviderContainer(
          overrides: [
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        final res = await container
            .read(nsfwVaultBoundFoldersProvider.notifier)
            .linkSavedSourceFolder(
              core,
              core.sources.first,
              subfolderPath: 'Secret/Collection',
            );

        // Parent source #7 remains normal (NOT marked NSFW).
        expect(core.sourceNsfw[7], isNot(isTrue));
        // Dedicated child source created with combined rootPath & inherited creds.
        expect(res.folder.sourceId, isNot(7));
        expect(res.folder.rootPath, 'Media/Secret/Collection');
        expect(res.folder.displayName, 'Home NAS / Collection');
        expect(core.sourceNsfw[res.folder.sourceId], isTrue);
        final child = core.sources.firstWhere((s) => s.id == res.folder.sourceId);
        expect(child.credentialRef, 'cred_7');
        expect(child.username, 'alice');
      },
    );
  });

  group('Vault Local / NAS Import & Move Library Items — Widget Tests', () {
    testWidgets(
      'empty unlocked Vault imports Local folder, binds NAS subfolder, moves Library item in, and restores out',
      (tester) async {
        final core = _VaultLinkFakeCore(
          sources: const [
            FiraSource(
              id: 12,
              kind: 'webdav',
              name: 'Cloud NAS',
              addresses: ['https://nas.example.invalid/dav'],
              rootPath: 'Videos',
              enabled: true,
            ),
          ],
          normalItems: const [
            FiraMediaItem(
              id: 42,
              uid: 'normal-42',
              kind: 'movie',
              title: 'Hidden Archive 2026',
              year: 2026,
              durationMs: 5400000,
              positionMs: 0,
              isWatched: false,
              isFavorite: false,
              childCount: 0,
            ),
          ],
        );

        await tester.pumpWidget(
          _wrapApp(
            NsfwVaultPage(
              initialMode: NsfwHubMode.vault,
              pickLocalDirectoryOverride: () async => '/mnt/local_secret',
              pickRemoteFolderOverride: (_) async => 'PrivateRoom',
            ),
            overrides: [
              firaCoreProvider.overrideWithValue(core),
              nsfwOnlineStoreProvider.overrideWithValue(
                const NsfwOnlineLocalStore(memoryOnly: true),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Unlock vault
        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();

        // Empty state presents direct "Import Local / NAS" CTA
        expect(find.byKey(const Key('nsfw_vault_empty_import_btn')), findsOneWidget);
        await tester.tap(find.byKey(const Key('nsfw_vault_empty_import_btn')));
        await tester.pumpAndSettle();

        // 1) Pick Local Folder -> links & scans into Vault
        await tester.tap(find.byKey(const Key('nsfw_vault_pick_local_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_vault_import_status')), findsOneWidget);

        // 2) Switch to NAS / Saved Sources tab -> Pick Subfolder on Cloud NAS
        await tester.tap(find.byKey(const Key('nsfw_vault_import_tab_nas')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_vault_pick_subfolder_12')), findsOneWidget);
        await tester.tap(find.byKey(const Key('nsfw_vault_pick_subfolder_12')));
        await tester.pumpAndSettle();
        expect(core.sources.any((s) => s.rootPath == 'Videos/PrivateRoom'), isTrue);

        // 3) Switch to "From Library" tab -> select existing item -> Move to Vault
        await tester.tap(find.byKey(const Key('nsfw_vault_import_tab_library')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_vault_lib_item_42')), findsOneWidget);
        await tester.tap(find.byKey(const Key('nsfw_vault_lib_item_42')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nsfw_vault_move_selected_btn')));
        await tester.pumpAndSettle();

        expect(core.operationLog, contains('setItemNsfw:42:true'));
        expect(core.normalItems, isEmpty);

        // Close sheet -> Vault grid & Bound Sources Bar immediately show all 3!
        await tester.tap(find.byKey(const Key('nsfw_vault_import_close_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_vault_bound_sources_bar')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_vault_grid')), findsOneWidget);
        expect(find.text('Hidden Archive 2026'), findsOneWidget);

        // 4) Restore item #42 out of Vault back to Library
        await tester.tap(find.byKey(const Key('nsfw_vault_card_menu_42')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nsfw_action_remove_vault_42')));
        await tester.pumpAndSettle();
        expect(core.operationLog, contains('setItemNsfw:42:false'));
        expect(core.normalItems.any((e) => e.id == 42), isTrue);
      },
    );
  });

  group('Cloudflare Detection, Error Classification & Origin Cookie Isolation', () {
    test('NsfwCfDetector detects Cloudflare challenges and distinguishes 52x origin outages', () {
      expect(
        NsfwCfDetector.isCloudflareChallenge(
          statusCode: 403,
          headers: const {'cf-mitigated': 'challenge'},
          body: '<html><title>Just a moment...</title></html>',
        ),
        isTrue,
      );
      expect(
        NsfwCfDetector.isCloudflareChallenge(
          statusCode: 503,
          headers: const {'server': 'cloudflare'},
          body: '<script src="/cdn-cgi/challenge-platform/h/b/orchestrate"></script>',
        ),
        isTrue,
      );
      expect(
        NsfwCfDetector.isCloudflareChallenge(
          statusCode: 403,
          body: '<title>Attention Required! | Cloudflare</title>',
        ),
        isTrue,
      );
      // Cloudflare 520-530 origin outages are server faults, NOT human checks!
      expect(
        NsfwCfDetector.isCloudflareChallenge(
          statusCode: 522,
          headers: const {'server': 'cloudflare'},
          body: 'Connection timed out',
        ),
        isFalse,
      );
      expect(NsfwCfDetector.isCloudflareOriginOutageStatus(522), isTrue);
      expect(NsfwCfDetector.isCloudflareOriginOutageStatus(500), isFalse);
    });

    test('NsfwHttpClient classifies Cloudflare 403, 200 HTML interstitial, 522, DNS, and TLS', () async {
      final cfClient = NsfwHttpClient(
        methodFetcher: (method, uri, {headers = const {}, body, allowLan = false}) async =>
            NsfwHttpResponse(
              statusCode: 403,
              finalUri: uri,
              headers: const {'cf-mitigated': 'challenge'},
              body: '<html><title>Just a moment...</title></html>',
            ),
      );
      await expectLater(
        () => cfClient.getJson('https://site.example.invalid/api'),
        throwsA(
          isA<NsfwSourceFailure>().having(
            (e) => e.code,
            'code',
            NsfwSourceFailureCode.cloudflareChallenge,
          ),
        ),
      );

      // HTTP 200 Cloudflare interstitial returned instead of JSON
      final cf200Client = NsfwHttpClient(
        methodFetcher: (method, uri, {headers = const {}, body, allowLan = false}) async =>
            NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: '<html><body><div class="cf-turnstile"></div></body></html>',
            ),
      );
      await expectLater(
        () => cf200Client.getJson('https://site.example.invalid/api'),
        throwsA(
          isA<NsfwSourceFailure>().having(
            (e) => e.code,
            'code',
            NsfwSourceFailureCode.cloudflareChallenge,
          ),
        ),
      );

      expect(
        NsfwHttpClient.classifyHttpStatus(522, host: 'down.invalid').code,
        NsfwSourceFailureCode.serverError,
      );
      expect(
        NsfwHttpClient.classifyException(
          const SocketException('Failed host lookup: dead.invalid'),
        ).code,
        NsfwSourceFailureCode.dnsError,
      );
      expect(
        NsfwHttpClient.classifyException(
          const HandshakeException('CERTIFICATE_VERIFY_FAILED'),
        ).code,
        NsfwSourceFailureCode.tlsError,
      );
    });

    test('NsfwHttpClient injects origin-scoped cookies from SurfSaveOriginCookieJar without cross-origin leaks', () async {
      final jar = SurfSaveOriginCookieJar()
        ..setCookieForUrl('https://verified.example.invalid/page', 'cf_clearance=tok123')
        ..setUserAgentForUrl('https://verified.example.invalid/page', 'CustomBrowserUA/1.0');
      final captured = <String, Map<String, String>>{};
      final client = NsfwHttpClient(
        cookieJar: jar,
        methodFetcher: (method, uri, {headers = const {}, body, allowLan = false}) async {
          captured[uri.host] = Map<String, String>.from(headers);
          return NsfwHttpResponse(statusCode: 200, body: '{}', finalUri: uri);
        },
      );

      await client.getJson('https://verified.example.invalid/api/list');
      await client.getJson('https://other.example.invalid/api/list');

      expect(captured['verified.example.invalid']?['Cookie'], 'cf_clearance=tok123');
      expect(captured['verified.example.invalid']?['User-Agent'], 'CustomBrowserUA/1.0');
      expect(captured['other.example.invalid']?['Cookie'], isNull);
      expect(captured['other.example.invalid']?['User-Agent'], 'FiraPlayer/1.0');
    });

    test('NsfwSourceDiagnostics clearly attributes upstream faults as NOT a Fira Player bug', () {
      for (final code in const [
        NsfwSourceFailureCode.cloudflareChallenge,
        NsfwSourceFailureCode.serverError,
        NsfwSourceFailureCode.dnsError,
        NsfwSourceFailureCode.tlsError,
        NsfwSourceFailureCode.timeout,
        NsfwSourceFailureCode.authRequired,
        NsfwSourceFailureCode.notFound,
        NsfwSourceFailureCode.emptyStream,
        NsfwSourceFailureCode.network,
      ]) {
        final zhAttr = NsfwSourceDiagnostics.attribute(
          NsfwSourceFailure(code: code, message: 'err', statusCode: code == NsfwSourceFailureCode.serverError ? 522 : null),
          const Locale('zh'),
          sourceName: 'DemoSite',
        );
        final enAttr = NsfwSourceDiagnostics.attribute(
          NsfwSourceFailure(code: code, message: 'err'),
          const Locale('en'),
          sourceName: 'DemoSite',
        );
        expect(zhAttr.isUpstreamWebsiteFault, isTrue, reason: '$code zh');
        expect(zhAttr.explanation, contains('Fira Player'));
        expect(enAttr.isUpstreamWebsiteFault, isTrue, reason: '$code en');
        expect(enAttr.explanation, contains('NOT a Fira Player'));
      }

      final ssrfAttr = NsfwSourceDiagnostics.attribute(
        const NsfwSourceFailure(code: NsfwSourceFailureCode.ssrfBlocked, message: 'blocked'),
        const Locale('zh'),
      );
      expect(ssrfAttr.isLocalPolicyBlock, isTrue);
      expect(ssrfAttr.isUpstreamWebsiteFault, isFalse);
      expect(ssrfAttr.canOpenBrowser, isFalse);
    });

    test('SurfSaveMediaSniffer.sniffPage flags Cloudflare challenge and HTTP 522 cleanly', () async {
      final cfDio = Dio(BaseOptions(followRedirects: false, validateStatus: (_) => true))
        ..httpClientAdapter = _StubHttpAdapter(
          (_) => (
            status: 403,
            body: '<html><title>Just a moment...</title><script src="/cdn-cgi/challenge-platform/x"></script></html>',
            headers: const {'cf-mitigated': ['challenge']},
          ),
        );
      final cfRes = await SurfSaveMediaSniffer.sniffPage(
        pageUrl: 'https://guarded.example.invalid/watch/1',
        dio: cfDio,
        useAndroidWebViewFallbackOverride: false,
      );
      expect(cfRes.requiresHumanVerification, isTrue);
      expect(cfRes.failure?.code, NsfwSourceFailureCode.cloudflareChallenge);

      final outageDio = Dio(BaseOptions(followRedirects: false, validateStatus: (_) => true))
        ..httpClientAdapter = _StubHttpAdapter(
          (_) => (
            status: 522,
            body: 'Origin timed out',
            headers: const {'server': ['cloudflare']},
          ),
        );
      final outageRes = await SurfSaveMediaSniffer.sniffPage(
        pageUrl: 'https://down.example.invalid/watch/1',
        dio: outageDio,
        useAndroidWebViewFallbackOverride: false,
      );
      expect(outageRes.requiresHumanVerification, isFalse);
      expect(outageRes.failure?.code, NsfwSourceFailureCode.serverError);
      expect(outageRes.failure?.statusCode, 522);
    });

    test('decodeWebViewJsString unquotes JSON-encoded WebView results safely', () {
      expect(decodeWebViewJsString('"cf_clearance=abc123; sid=9"'), 'cf_clearance=abc123; sid=9');
      expect(decodeWebViewJsString('cf_clearance=plain'), 'cf_clearance=plain');
      expect(decodeWebViewJsString('""'), isNull);
      expect(decodeWebViewJsString('null'), isNull);
    });

    test('mergeWebViewCookieHeaders and formatMobileWebViewCookies preserve HttpOnly cf_clearance', () {
      final mobileNative = formatMobileWebViewCookies(const [
        WebViewCookie(
          name: 'cf_clearance',
          value: 'httponly_token_999',
          domain: '.example.invalid',
        ),
        WebViewCookie(
          name: 'sid',
          value: 'fresh_sid',
          domain: 'example.invalid',
        ),
      ]);
      expect(mobileNative, 'cf_clearance=httponly_token_999; sid=fresh_sid');

      final merged = mergeWebViewCookieHeaders([
        'theme=dark; sid=old_sid',
        mobileNative,
      ]);
      expect(merged, 'theme=dark; sid=fresh_sid; cf_clearance=httponly_token_999');
      expect(mergeWebViewCookieHeaders([null, '   ']), isNull);
    });
  });

  group('Cloudflare Interactive Browser Sheet & Retry Handoff — Widget Tests', () {
    testWidgets(
      'showNsfwCfChallengeSheet lets user complete manually and hands off origin-scoped cookies',
      (tester) async {
        NsfwCfVerificationResult? captured;
        final jar = SurfSaveOriginCookieJar();

        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  key: const Key('open_cf_test_btn'),
                  onPressed: () async {
                    captured = await showNsfwCfChallengeSheet(
                      ctx,
                      url: 'https://cf-site.example.invalid/watch',
                      sourceName: 'CF Site',
                      webViewBuilderOverride: (_, url, _) => Center(
                        child: Text('Interactive Browser: $url'),
                      ),
                      cookieReaderOverride: (_) async => (
                        cookie: 'cf_clearance=human_ok_42',
                        userAgent: 'TestBrowser/134',
                      ),
                    );
                    captured?.applyToCookieJar(jar);
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_cf_test_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_cf_challenge_sheet')), findsOneWidget);
        expect(find.text('Interactive Browser: https://cf-site.example.invalid/watch'), findsOneWidget);
        // Never auto-completes without user tapping Done!
        expect(captured, isNull);

        await tester.tap(find.byKey(const Key('nsfw_cf_done_retry_btn')));
        await tester.pumpAndSettle();

        expect(captured?.completed, isTrue);
        expect(jar.cookieForUrl('https://cf-site.example.invalid/api'), 'cf_clearance=human_ok_42');
        expect(jar.userAgentForUrl('https://cf-site.example.invalid/api'), 'TestBrowser/134');
        expect(jar.cookieForUrl('https://unrelated.example.invalid/api'), isNull);
      },
    );

    testWidgets(
      'NsfwOnlinePanel auto-prompts interactive browser on Cloudflare challenge, captures cookies, and retries successfully',
      (tester) async {
        final jar = SurfSaveOriginCookieJar();
        var cfSheetInvocations = 0;
        final seenCookies = <String?>[];
        final client = NsfwHttpClient(
          cookieJar: jar,
          methodFetcher: (method, uri, {headers = const {}, body, allowLan = false}) async {
            final cookie = headers['Cookie'];
            seenCookies.add(cookie);
            if (cookie == null || !cookie.contains('cf_clearance=passed')) {
              return NsfwHttpResponse(
                statusCode: 403,
                finalUri: uri,
                headers: const {'cf-mitigated': 'challenge'},
                body: '<html><title>Just a moment...</title></html>',
              );
            }
            return NsfwHttpResponse(
              statusCode: 200,
              finalUri: uri,
              body: jsonEncode({
                'page': 1,
                'pagecount': 1,
                'class': [
                  {'type_id': 1, 'type_name': 'All'},
                ],
                'list': [
                  {
                    'vod_id': 'v1',
                    'vod_name': 'Unlocked Stream Title',
                    'vod_pic': '',
                    'vod_play_from': 'hls',
                    'vod_play_url': 'HD\$https://cdn.example.invalid/v1.m3u8',
                  },
                ],
              }),
            );
          },
        );

        const source = NsfwSourceConfig(
          id: 'cf_demo',
          name: 'CF Demo Source',
          adapterType: NsfwSourceAdapterType.maccmsJson,
          baseUrl: 'https://cf-demo.example.invalid/api.php/provide/vod/',
        );

        final container = ProviderContainer(
          overrides: [
            nsfwOnlineStoreProvider.overrideWithValue(
              const NsfwOnlineLocalStore(memoryOnly: true),
            ),
            nsfwOriginCookieJarProvider.overrideWithValue(jar),
            nsfwHttpClientProvider.overrideWithValue(client),
          ],
        );
        addTearDown(container.dispose);
        await container.read(nsfwOnlineSourcesProvider.notifier).upsertSource(source);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MediaQuery(
              data: const MediaQueryData(size: Size(1100, 800)),
              child: MaterialApp(
                locale: const Locale('zh'),
                theme: firaDarkTheme(),
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  ...GlobalMaterialLocalizations.delegates,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: NsfwOnlinePanel(
                    blurThumbnails: false,
                    gutter: 16,
                    openCfChallengeOverride: (ctx, {required url, sourceName, allowLan = false}) async {
                      cfSheetInvocations++;
                      return NsfwCfVerificationResult(
                        completed: true,
                        originUrl: url,
                        cookie: 'cf_clearance=passed',
                        userAgent: 'FiraVerifiedUA/1.0',
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(cfSheetInvocations, 1);
        expect(jar.cookieForUrl(source.baseUrl), contains('cf_clearance=passed'));
        expect(seenCookies.any((c) => c != null && c.contains('cf_clearance=passed')), isTrue);
        expect(find.text('Unlocked Stream Title'), findsWidgets);
      },
    );

    testWidgets(
      'NsfwFailureBanner renders upstream website attribution and Open Browser / Switch Source / Retry CTAs',
      (tester) async {
        var opened = false;
        var switched = false;
        var retried = false;

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: NsfwFailureBanner(
                sourceName: 'UpstreamSite',
                failure: const NsfwSourceFailure(
                  code: NsfwSourceFailureCode.serverError,
                  statusCode: 522,
                  message: 'HTTP 522 from upstream.invalid',
                ),
                onOpenBrowser: () => opened = true,
                onSwitchSource: () => switched = true,
                onRetry: () => retried = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_failure_headline')), findsOneWidget);
        expect(find.textContaining('522'), findsWidgets);
        expect(find.textContaining('Fira Player'), findsOneWidget);

        await tester.tap(find.byKey(const Key('nsfw_failure_open_browser_btn')));
        await tester.tap(find.byKey(const Key('nsfw_failure_switch_source_btn')));
        await tester.tap(find.byKey(const Key('nsfw_failure_retry_btn')));
        expect(opened, isTrue);
        expect(switched, isTrue);
        expect(retried, isTrue);
      },
    );

    testWidgets(
      'NsfwSurfSaveTab shows Cloudflare banner and retries with verified origin cookies',
      (tester) async {
        final jar = SurfSaveOriginCookieJar();
        final receivedCookies = <String?>[];

        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: NsfwSurfSaveTab(
                gutter: 16,
                sniffPageOverride: ({
                  required pageUrl,
                  userAgent,
                  cookie,
                  adBlocker = true,
                }) async {
                  receivedCookies.add(cookie);
                  if (cookie == null || !cookie.contains('cf_clearance=ss_ok')) {
                    return SurfSaveSniffResult(
                      pageUrl: pageUrl,
                      pageTitle: 'Just a moment...',
                      candidates: const [],
                      failure: NsfwSourceFailure(
                        code: NsfwSourceFailureCode.cloudflareChallenge,
                        message: 'Cloudflare challenge',
                        statusCode: 403,
                        challengeUrl: pageUrl,
                      ),
                    );
                  }
                  return SurfSaveSniffResult(
                    pageUrl: pageUrl,
                    pageTitle: 'Verified Video',
                    candidates: [
                      SurfSaveDetectedMedia(
                        url: 'https://cdn.example.invalid/stream_1080p.m3u8',
                        title: 'Verified Video',
                        kind: SurfSaveMediaKind.hls,
                        pageUrl: pageUrl,
                        qualityLabel: '1080p',
                        durationSeconds: 180,
                        detectedAtMs: 1,
                      ),
                    ],
                  );
                },
                openCfChallengeOverride: (_, {required url}) async =>
                    NsfwCfVerificationResult(
                      completed: true,
                      originUrl: url,
                      cookie: 'cf_clearance=ss_ok',
                    ),
              ),
            ),
            overrides: [
              nsfwOnlineStoreProvider.overrideWithValue(
                const NsfwOnlineLocalStore(memoryOnly: true),
              ),
              nsfwOriginCookieJarProvider.overrideWithValue(jar),
              surfSaveStoreProvider.overrideWith(SurfSaveStoreNotifier.new),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('nsfw_surfsave_url_field')),
          'https://protected.example.invalid/v/9',
        );
        await tester.tap(find.byKey(const Key('nsfw_surfsave_go_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_surfsave_failure_banner')), findsOneWidget);
        await tester.tap(find.byKey(const Key('nsfw_failure_open_browser_btn')));
        await tester.pumpAndSettle();

        expect(receivedCookies, [null, 'cf_clearance=ss_ok']);
        expect(find.text('Verified Video'), findsWidgets);
      },
    );
  });
}
