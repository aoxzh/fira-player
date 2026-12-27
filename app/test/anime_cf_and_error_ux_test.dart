import 'dart:async';
import 'dart:io';

import 'package:fira_player/src/features/anime/anime_cf_verify_dialog.dart';
import 'package:fira_player/src/features/anime/bangumi_anime_enricher.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/kazumi_webview_sniffer.dart';
import 'package:fira_player/src/features/anime/online_anime_detail_page.dart';
import 'package:fira_player/src/features/anime/online_anime_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _cfRuleJson = '''
{
  "api": "1",
  "type": "anime",
  "name": "CfProtectedSource",
  "version": "1.0",
  "muliSources": true,
  "useWebview": false,
  "useNativePlayer": true,
  "usePost": false,
  "userAgent": "DefaultRuleAgent/1.0",
  "baseURL": "https://cf-anime.example.invalid",
  "searchURL": "https://cf-anime.example.invalid/search?q=@keyword",
  "searchList": "//ul[@class='list']/li",
  "searchName": ".//a/text()",
  "searchResult": ".//a/@href",
  "chapterRoads": "//div[@class='road']",
  "chapterResult": ".//a[@href]",
  "referer": "https://cf-anime.example.invalid/"
}
''';

const String _backupRuleJson = '''
{
  "api": "1",
  "type": "anime",
  "name": "BackupHealthySource",
  "version": "1.0",
  "muliSources": true,
  "useWebview": false,
  "useNativePlayer": true,
  "usePost": false,
  "userAgent": "BackupAgent/1.0",
  "baseURL": "https://backup-anime.example.invalid",
  "searchURL": "https://backup-anime.example.invalid/search?q=@keyword",
  "searchList": "//ul[@class='list']/li",
  "searchName": ".//a/text()",
  "searchResult": ".//a/@href",
  "chapterRoads": "//div[@class='road']",
  "chapterResult": ".//a[@href]",
  "referer": "https://backup-anime.example.invalid/"
}
''';

const String _cfInterstitialHtml = '''
<!DOCTYPE html>
<html>
<head><title>Just a moment...</title></head>
<body>
  <div id="cf-wrapper">
    <script src="/cdn-cgi/challenge-platform/h/b/orchestrate/chl_page/v1"></script>
    <div class="cf-turnstile" data-sitekey="test"></div>
  </div>
</body>
</html>
''';

const String _validSearchHtml = '''
<html><body>
  <ul class="list">
    <li><a href="/anime/frieren">Frieren Beyond Journey</a></li>
  </ul>
</body></html>
''';

const String _validDetailHtml = '''
<html><body>
  <div class="road">
    <a href="/watch/frieren/1">EP 01</a>
    <a href="/watch/frieren/2">EP 02</a>
  </div>
</body></html>
''';

const String _validEpisodeHtml = '''
<html><body>
  <video src="https://cf-anime.example.invalid/hls/ep1.m3u8"></video>
</body></html>
''';

Widget _wrapApp(
  Widget child, {
  ProviderContainer? container,
  Locale locale = const Locale('zh'),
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
  return ProviderScope(child: app);
}

void main() {
  setUp(() async {
    await KazumiDioClient.instance.clearVerifiedSessions();
  });

  tearDown(() async {
    await KazumiDioClient.instance.clearVerifiedSessions();
  });

  group('Cloudflare Detection & Upstream Source Diagnostics', () {
    test('detects Cloudflare human verification across headers, status, and body markers', () {
      expect(
        isCloudflareChallengeResponse(
          statusCode: 403,
          headers: const {'cf-mitigated': 'challenge'},
          body: '',
        ),
        isTrue,
      );
      expect(
        isCloudflareChallengeResponse(
          statusCode: 503,
          headers: const {'server': 'cloudflare', 'cf-ray': '8a123456-HKG'},
          body: _cfInterstitialHtml,
        ),
        isTrue,
      );
      expect(
        isLikelyCloudflareOrBotWall(
          '<html><title>Attention Required! | Cloudflare</title></html>',
        ),
        isTrue,
      );
      expect(
        isLikelyCloudflareOrBotWall(
          '<script src="https://challenges.cloudflare.com/turnstile/v0/api.js"></script>',
        ),
        isTrue,
      );
      expect(
        isLikelyCloudflareOrBotWall(
          '<html><body><div class="cf-browser-verification">Checking your browser before accessing</div></body></html>',
        ),
        isTrue,
      );
    });

    test('attributes HTTP 5xx/52x, 404, DNS, Socket, TLS, timeout, and empty stream to upstream source (非 Fira Player 问题)', () {
      final cases = <Object?>[
        const HttpException('HTTP 500'),
        const HttpException('HTTP 502'),
        const HttpException('HTTP 503'),
        const HttpException('HTTP 504'),
        const HttpException('HTTP 520'),
        const HttpException('HTTP 521'),
        const HttpException('HTTP 522'),
        const HttpException('HTTP 524'),
        const HttpException('HTTP 525'),
        const HttpException('HTTP 404'),
        const SocketException('Failed host lookup: broken.example.invalid'),
        const HandshakeException('Handshake error in client (TLS)'),
        TimeoutException('Request timed out after 15s'),
      ];

      for (final err in cases) {
        final diag = AnimeSourceDiagnostic.diagnose(
          err,
          sourceName: 'TestSource',
          targetUrl: 'https://broken.example.invalid/watch/1',
        );
        expect(
          diag.isCloudflare,
          isFalse,
          reason: 'Should NOT classify "$err" as Cloudflare human verification',
        );
        expect(diag.category, AnimeSourceErrorCategory.upstreamSiteFault);
        expect(diag.message(isZh: true), contains('非 Fira Player 问题'));
        expect(
          diag.message(isZh: true),
          contains('当前动漫源站或线路本身故障/无法访问（非 Fira Player 问题），请切换其他源或线路重试'),
        );
        expect(diag.message(isZh: false), contains('not a Fira Player issue'));
      }

      // HTTP 522 with Cloudflare server header is still an origin outage, NOT human verification!
      expect(
        isCloudflareChallengeResponse(
          statusCode: 522,
          headers: const {'server': 'cloudflare', 'cf-ray': '12345'},
          body: '<html><title>Connection timed out</title></html>',
        ),
        isFalse,
      );

      // Empty / expired video URL
      final emptyDiag = AnimeSourceDiagnostic.diagnose(
        'NO_STREAM_FOUND',
        sourceName: 'TestSource',
        emptyStreamOrEpisodes: true,
      );
      expect(emptyDiag.category, AnimeSourceErrorCategory.streamUnavailable);
      expect(emptyDiag.message(isZh: true), contains('非 Fira Player 问题'));
      expect(emptyDiag.detailTag(isZh: true), contains('为空或已过期'));
    });

    test('forwards origin-scoped cf_clearance cookie & UA without cross-origin leakage', () async {
      await KazumiDioClient.instance.saveVerifiedSession(
        url: 'https://cf-anime.example.invalid/search?q=test',
        cookieHeader: 'cf_clearance=verified_token_123; __cf_bm=bm_456',
        userAgent: 'Mozilla/5.0 VerifiedChrome/134.0',
      );

      // Same origin receives Cookie + matching User-Agent
      final sameOriginHeaders = KazumiDioClient.instance.headersForOrigin(
        'https://cf-anime.example.invalid/watch/ep1',
        baseHeaders: const {'User-Agent': 'OldAgent/1.0', 'Referer': 'https://cf-anime.example.invalid/'},
      );
      expect(sameOriginHeaders['Cookie'], contains('cf_clearance=verified_token_123'));
      expect(sameOriginHeaders['User-Agent'], 'Mozilla/5.0 VerifiedChrome/134.0');

      // www alias on same origin also receives verified session
      final wwwHeaders = KazumiDioClient.instance.headersForOrigin(
        'https://www.cf-anime.example.invalid/watch/ep1',
      );
      expect(wwwHeaders['Cookie'], contains('cf_clearance=verified_token_123'));

      // Unrelated CDN origin MUST NOT receive cf_clearance cookie
      final otherOriginHeaders = KazumiDioClient.instance.headersForOrigin(
        'https://third-party-cdn.example.invalid/video/master.m3u8',
        baseHeaders: const {'User-Agent': 'OldAgent/1.0'},
      );
      expect(otherOriginHeaders.containsKey('Cookie'), isFalse);
      expect(otherOriginHeaders['User-Agent'], 'OldAgent/1.0');
    });

    test('detects Cloudflare on search, detail, and episode resolution, then succeeds after cookie forwarding', () async {
      final rule = parseKazumiRulesJson(_cfRuleJson).first;
      final seenHeaders = <String, Map<String, String>>{};

      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          seenHeaders[url] = headers;
          final cookie = headers['Cookie'] ?? '';
          if (!cookie.contains('cf_clearance=passed')) {
            return _cfInterstitialHtml;
          }
          if (url.contains('/search')) return _validSearchHtml;
          if (url.endsWith('/anime/frieren')) return _validDetailHtml;
          if (url.endsWith('/watch/frieren/1')) return _validEpisodeHtml;
          return '';
        },
      );

      // Before verification: search, detail, and episode stream all detect Cloudflare!
      await expectLater(
        () => engine.search(rule, 'Frieren'),
        throwsA(isA<AnimeCloudflareChallengeException>()),
      );
      await expectLater(
        () => engine.fetchRoads(rule, 'https://cf-anime.example.invalid/anime/frieren'),
        throwsA(isA<AnimeCloudflareChallengeException>()),
      );
      await expectLater(
        () => engine.resolveEpisodeStream(rule, 'https://cf-anime.example.invalid/watch/frieren/1'),
        throwsA(isA<AnimeCloudflareChallengeException>()),
      );

      // Sniffer also surfaces Cloudflare instead of swallowing it into NO_STREAM_FOUND
      final sniffer = KazumiWebViewSniffer(
        fetcher: engine.fetcher,
        isAndroidOverride: false,
        isWindowsOverride: false,
      );
      final sniffBefore = await sniffer.sniff(
        rule: rule,
        pageUrl: 'https://cf-anime.example.invalid/watch/frieren/1',
      );
      expect(sniffBefore.isPlayable, isFalse);
      expect(isCloudflareChallengeError(sniffBefore.error), isTrue);

      // Simulate user completing human verification in built-in browser
      await KazumiDioClient.instance.saveVerifiedSession(
        url: 'https://cf-anime.example.invalid/anime/frieren',
        cookieHeader: 'cf_clearance=passed',
        userAgent: 'VerifiedWebViewUA/134.0',
      );

      // After verification: search, detail, and stream resolution all forward Cookie + UA and succeed!
      final hits = await engine.search(rule, 'Frieren');
      expect(hits.length, 1);
      expect(hits.first.title, 'Frieren Beyond Journey');
      expect(
        seenHeaders['https://cf-anime.example.invalid/search?q=Frieren']?['User-Agent'],
        'VerifiedWebViewUA/134.0',
      );

      final roads = await engine.fetchRoads(rule, hits.first.detailUrl);
      expect(roads.length, 1);
      expect(roads.first.episodes.length, 2);

      final resolved = await engine.resolveEpisodeStream(rule, roads.first.episodes.first.url);
      expect(resolved.isPlayable, isTrue);
      expect(resolved.streamUrl, 'https://cf-anime.example.invalid/hls/ep1.m3u8');
      expect(resolved.httpHeaders['Cookie'], contains('cf_clearance=passed'));
      expect(resolved.httpHeaders['User-Agent'], 'VerifiedWebViewUA/134.0');
    });
  });

  group('Interactive Built-in Browser Dialog & Error UX Widgets', () {
    testWidgets('AnimeCfVerifyDialog renders verification guidance, manual cookie paste, and returns session result', (
      tester,
    ) async {
      AnimeCfVerifyResult? result;

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  onPressed: () async {
                    result = await showAnimeCfVerifyDialog(
                      ctx,
                      url: 'https://cf-anime.example.invalid/anime/frieren',
                      sourceName: 'CfProtectedSource',
                      mode: AnimeBrowserDialogMode.cloudflareVerify,
                      collectSessionOverride: (currentUrl) async =>
                          AnimeCfVerifyResult(
                            targetUrl: currentUrl,
                            finalUrl: currentUrl,
                            cookieHeader: 'cf_clearance=dialog_ok',
                            userAgent: 'DialogWebViewUA/134',
                          ),
                    );
                  },
                  child: const Text('OpenVerify'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OpenVerify'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('anime_cf_verify_dialog')), findsOneWidget);
      expect(find.textContaining('内置浏览器 · 人机验证'), findsOneWidget);
      expect(find.text('已完成验证，继续重试'), findsOneWidget);
      expect(find.textContaining('非 Fira Player 问题'), findsWidgets);

      // Tap manual cookie toggle to verify fallback UI works cleanly
      await tester.tap(find.byKey(const Key('anime_cf_toggle_manual_cookie_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('anime_cf_manual_cookie_input')), findsOneWidget);

      // Tap confirm button -> returns session cookies & UA
      await tester.tap(find.byKey(const Key('anime_cf_verify_confirm_btn')));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.verified, isTrue);
      expect(result!.cookieHeader, 'cf_clearance=dialog_ok');
      expect(result!.userAgent, 'DialogWebViewUA/134');
    });

    testWidgets('OnlineAnimeDetailPage recovers from Cloudflare challenge via built-in browser verification & cookie forwarding', (
      tester,
    ) async {
      final cfRule = parseKazumiRulesJson(_cfRuleJson).first;
      final item = const KazumiSearchItem(
        ruleName: 'CfProtectedSource',
        title: 'Frieren Beyond Journey',
        detailUrl: 'https://cf-anime.example.invalid/anime/frieren',
      );
      var verifyLaunched = false;

      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if ((headers['Cookie'] ?? '').contains('cf_clearance=user_verified')) {
            return _validDetailHtml;
          }
          throw AnimeCloudflareChallengeException(url: url, statusCode: 403);
        },
      );

      final container = ProviderContainer(
        overrides: [
          kazumiStoreProvider.overrideWithValue(
            const KazumiLocalStore(memoryOnly: true),
          ),
          kazumiEngineProvider.overrideWithValue(engine),
          bangumiAnimeEnrichmentProvider.overrideWith((ref, arg) async => null),
          animeCfVerifyLauncherProvider.overrideWithValue((
            context, {
            required url,
            sourceName,
            mode = AnimeBrowserDialogMode.cloudflareVerify,
            diagnosticSummary,
          }) async {
            verifyLaunched = true;
            return AnimeCfVerifyResult(
              targetUrl: url,
              finalUrl: url,
              cookieHeader: 'cf_clearance=user_verified',
              userAgent: 'ManualBrowserUA/134',
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapApp(
          OnlineAnimeDetailPage(rule: cfRule, item: item),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      // Shows Cloudflare attribution card with 1-tap built-in browser verify button
      expect(find.byKey(const Key('anime_cf_error_card')), findsOneWidget);
      expect(find.byKey(const Key('anime_cf_open_browser_btn')), findsOneWidget);
      expect(find.text('打开内置浏览器完成验证'), findsOneWidget);
      expect(find.byKey(const Key('anime_cf_auto_prompt_checkbox')), findsOneWidget);

      // Tap verify -> saves cf_clearance + UA -> retries detail fetch -> renders episodes!
      await tester.tap(find.byKey(const Key('anime_cf_open_browser_btn')));
      await tester.pumpAndSettle();

      expect(verifyLaunched, isTrue);
      expect(find.text('EP 01'), findsOneWidget);
      expect(find.text('EP 02'), findsOneWidget);
    });

    testWidgets('OnlineAnimeDetailPage shows upstream fault attribution (非 Fira Player 问题) and switches to healthy alternative source', (
      tester,
    ) async {
      final brokenRule = parseKazumiRulesJson(_cfRuleJson).first;
      final healthyRule = parseKazumiRulesJson(_backupRuleJson).first;
      final brokenItem = const KazumiSearchItem(
        ruleName: 'CfProtectedSource',
        title: 'Frieren Beyond Journey',
        detailUrl: 'https://cf-anime.example.invalid/anime/frieren',
      );
      final healthyItem = const KazumiSearchItem(
        ruleName: 'BackupHealthySource',
        title: 'Frieren Beyond Journey',
        detailUrl: 'https://backup-anime.example.invalid/anime/frieren',
      );

      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if (url.contains('cf-anime.example.invalid')) {
            throw const HttpException('HTTP 522');
          }
          return _validDetailHtml;
        },
      );

      final container = ProviderContainer(
        overrides: [
          kazumiStoreProvider.overrideWithValue(
            const KazumiLocalStore(memoryOnly: true),
          ),
          kazumiEngineProvider.overrideWithValue(engine),
          bangumiAnimeEnrichmentProvider.overrideWith((ref, arg) async => null),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapApp(
          OnlineAnimeDetailPage(
            rule: brokenRule,
            item: brokenItem,
            alternatives: [
              (brokenRule, brokenItem),
              (healthyRule, healthyItem),
            ],
          ),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      // Upstream fault card clearly explains it's not a Fira Player issue and provides all 3 quick actions
      expect(find.byKey(const Key('anime_upstream_fault_error_card')), findsOneWidget);
      expect(find.textContaining('当前动漫源站或线路本身故障/无法访问（非 Fira Player 问题），请切换其他源或线路重试'), findsOneWidget);
      expect(find.byKey(const Key('anime_error_switch_source_btn')), findsOneWidget);
      expect(find.byKey(const Key('anime_error_check_browser_btn')), findsOneWidget);
      expect(find.byKey(const Key('anime_error_retry_btn')), findsOneWidget);

      // Tap "切换其他源" -> switches to BackupHealthySource -> loads episodes cleanly!
      await tester.tap(find.byKey(const Key('anime_error_switch_source_btn')));
      await tester.pumpAndSettle();

      expect(find.text('EP 01'), findsOneWidget);
      expect(find.text('EP 02'), findsOneWidget);
    });

    testWidgets('OnlineAnimePage search surfaces Cloudflare verify CTA and retries with forwarded cookies', (
      tester,
    ) async {
      final cfRule = parseKazumiRulesJson(_cfRuleJson).first;
      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if ((headers['Cookie'] ?? '').contains('cf_clearance=search_ok')) {
            return _validSearchHtml;
          }
          return _cfInterstitialHtml;
        },
      );

      final container = ProviderContainer(
        overrides: [
          kazumiStoreProvider.overrideWithValue(
            const KazumiLocalStore(memoryOnly: true),
          ),
          kazumiEngineProvider.overrideWithValue(engine),
          bangumiCalendarProvider.overrideWith((_) async => const []),
          bangumiSearchSubjectProvider.overrideWith((ref, title) async => null),
          animeCfVerifyLauncherProvider.overrideWithValue((
            context, {
            required url,
            sourceName,
            mode = AnimeBrowserDialogMode.cloudflareVerify,
            diagnosticSummary,
          }) async {
            return AnimeCfVerifyResult(
              targetUrl: url,
              finalUrl: url,
              cookieHeader: 'cf_clearance=search_ok',
              userAgent: 'SearchVerifiedUA/134',
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(kazumiRulesProvider.notifier)
          .importFromJsonString(_cfRuleJson);

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: OnlineAnimePage(autoPromptCommunitySources: false),
          ),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('anime_search_input')),
        'Frieren',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      // Shows Cloudflare error card with 1-tap verify button
      expect(find.byKey(const Key('anime_cf_error_card')), findsOneWidget);
      expect(find.byKey(const Key('anime_cf_open_browser_btn')), findsOneWidget);

      // Tap verify -> saves cf_clearance -> retries rule -> renders search hit!
      await tester.tap(find.byKey(const Key('anime_cf_open_browser_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Frieren Beyond Journey'), findsOneWidget);
      expect(cfRule.name, 'CfProtectedSource');
    });

    testWidgets('OnlineAnimeDetailPage episode playback surfaces Cloudflare & upstream fault recovery dialog', (
      tester,
    ) async {
      final cfRule = parseKazumiRulesJson(_cfRuleJson).first;
      final item = const KazumiSearchItem(
        ruleName: 'CfProtectedSource',
        title: 'Frieren Beyond Journey',
        detailUrl: 'https://cf-anime.example.invalid/anime/frieren',
      );
      var epRequestCount = 0;
      var cfVerifyCalled = false;

      final engine = KazumiRuleEngine(
        fetcher: (url, {bool usePost = false, Map<String, String> headers = const {}}) async {
          if (url.endsWith('/anime/frieren')) return _validDetailHtml;
          if (url.endsWith('/watch/frieren/1')) {
            epRequestCount++;
            if ((headers['Cookie'] ?? '').contains('cf_clearance=ep_verified')) {
              // Return HTTP 502 after verification to also exercise upstream fault dialog!
              throw const HttpException('HTTP 502');
            }
            return _cfInterstitialHtml;
          }
          return '';
        },
      );

      final container = ProviderContainer(
        overrides: [
          kazumiStoreProvider.overrideWithValue(
            const KazumiLocalStore(memoryOnly: true),
          ),
          kazumiEngineProvider.overrideWithValue(engine),
          kazumiWebViewSnifferProvider.overrideWithValue(
            KazumiWebViewSniffer(
              fetcher: engine.fetcher,
              isAndroidOverride: false,
              isWindowsOverride: false,
            ),
          ),
          bangumiAnimeEnrichmentProvider.overrideWith((ref, arg) async => null),
          animeCfVerifyLauncherProvider.overrideWithValue((
            context, {
            required url,
            sourceName,
            mode = AnimeBrowserDialogMode.cloudflareVerify,
            diagnosticSummary,
          }) async {
            cfVerifyCalled = true;
            return AnimeCfVerifyResult(
              targetUrl: url,
              finalUrl: url,
              cookieHeader: 'cf_clearance=ep_verified',
              userAgent: 'EpisodeBrowserUA/134',
            );
          }),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapApp(
          OnlineAnimeDetailPage(rule: cfRule, item: item),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      // Tap EP 01 -> hits Cloudflare -> opens anime_stream_error_dialog with Verify CTA
      await tester.tap(find.text('EP 01'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('anime_stream_error_dialog')), findsOneWidget);
      expect(find.byKey(const Key('anime_cf_open_browser_btn')), findsOneWidget);

      // Tap "打开内置浏览器完成验证" -> saves cf_clearance -> retries EP 01 -> hits HTTP 502 upstream fault dialog
      await tester.tap(find.byKey(const Key('anime_cf_open_browser_btn')));
      await tester.pumpAndSettle();

      expect(cfVerifyCalled, isTrue);
      expect(epRequestCount, greaterThanOrEqualTo(2));
      expect(find.byKey(const Key('anime_stream_error_dialog')), findsOneWidget);
      expect(find.byKey(const Key('anime_upstream_fault_error_card')), findsOneWidget);
      expect(
        find.textContaining('当前动漫源站或线路本身故障/无法访问（非 Fira Player 问题），请切换其他源或线路重试'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('anime_error_switch_source_btn')), findsOneWidget);
      expect(find.byKey(const Key('anime_error_check_browser_btn')), findsOneWidget);
      expect(find.byKey(const Key('anime_error_retry_btn')), findsOneWidget);
    });
  });
}
