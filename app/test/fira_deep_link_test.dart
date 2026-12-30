import 'dart:io';
import 'dart:ui' as ui;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/command_palette/command_palette.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/media_share_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/fira_deep_link.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _DeepLinkFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  _DeepLinkFakeCore({this.items = const []});

  final List<FiraMediaItem> items;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 100,
    int offset = 0,
  }) async => items;

  List<FiraMediaItem>? profileScopedItems;

  @override
  Future<List<FiraMediaItem>>? onListMediaForProfile({
    required int profileId,
    String? kind,
    String? query,
    int limit = 200,
    int offset = 0,
  }) async => profileScopedItems ?? const [];

  @override
  Future<List<FiraMediaItem>> searchMediaForProfile(
    int profileId,
    String query, {
    int limit = 50,
  }) async {
    final source = profileScopedItems ?? const [];
    final needle = query.trim().toLowerCase();
    return source
        .where(
          (m) =>
              m.title.toLowerCase().contains(needle) ||
              m.uid.toLowerCase().contains(needle),
        )
        .toList(growable: false);
  }

  @override
  Future<List<FiraMediaItem>> searchMedia(
    String query, {
    int limit = 50,
  }) async {
    final needle = query.trim().toLowerCase();
    return items
        .where(
          (m) =>
              m.title.toLowerCase().contains(needle) ||
              m.uid.toLowerCase().contains(needle),
        )
        .toList(growable: false);
  }

  @override
  Future<FiraMediaDetail?> getMediaDetail(int itemId) async {
    final item = items.where((m) => m.id == itemId).firstOrNull;
    if (item == null) return null;
    return FiraMediaDetail(summary: item, container: 'mkv', fileSize: 8000000000);
  }

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async {
    final item = items.where((m) => m.id == itemId).firstOrNull;
    if (item == null) return null;
    return FiraPlaybackTarget(
      itemId: item.id,
      itemUid: item.uid,
      title: item.title,
      uri: '/media/${item.id}.mkv',
      viaProxy: false,
      container: 'mkv',
      sizeBytes: 8000000000,
      resumePositionMs: item.positionMs,
      durationMs: item.durationMs,
    );
  }

  @override
  Future<List<FiraMediaItem>> listContinueWatching({int limit = 12}) async =>
      const [];

  @override
  Future<List<FiraMediaItem>> listNextUpEpisodes({int limit = 12}) async =>
      const [];

  @override
  Future<List<FiraMediaItem>> listSimilarItems(
    int itemId, {
    int limit = 10,
  }) async => const [];

  @override
  Future<List<FiraMediaVersion>> listItemVersions(int itemId) async => const [];

  @override
  Future<List<FiraItemCredit>> listItemCredits(int itemId) async => const [];
}

const FiraMediaItem _duneMovie = FiraMediaItem(
  id: 101,
  uid: 'tmdb:693134',
  kind: 'movie',
  title: 'Dune: Part Two',
  year: 2024,
  rating: 8.8,
  overview: 'Paul Atreides unites with the Fremen on Arrakis.',
  durationMs: 9960000,
  resolutionBadge: '4K',
  hdrBadge: 'DV',
  videoCodec: 'hevc',
  positionMs: 0,
  isWatched: false,
  isFavorite: true,
  childCount: 0,
);

Widget _wrapApp(
  Widget child, {
  FiraCoreService? core,
  Locale locale = const Locale('en'),
  GlobalKey? boundaryKey,
}) {
  final app = MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: child,
  );
  return ProviderScope(
    overrides: [if (core != null) firaCoreProvider.overrideWithValue(core)],
    child: boundaryKey != null
        ? RepaintBoundary(key: boundaryKey, child: app)
        : app,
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
  group('GAP-10b fira:// Deep Link Parser & Safety Validation', () {
    test('parses all 4 supported fira:// routes cleanly', () {
      expect(
        parseFiraDeepLink('fira://play?tmdb=693134'),
        const FiraDeepLinkPlayTmdb(tmdbId: 693134),
      );
      expect(
        parseFiraDeepLink('FIRA://play?tmdb=1399&media=tv'),
        const FiraDeepLinkPlayTmdb(tmdbId: 1399, mediaType: 'tv'),
      );
      expect(
        parseFiraDeepLink('fira://item/101'),
        const FiraDeepLinkItem(itemId: 101),
      );
      expect(
        parseFiraDeepLink('fira://search?q=Dune%20Part%20Two'),
        const FiraDeepLinkSearch(query: 'Dune Part Two'),
      );
      final open = parseFiraDeepLink(
        'fira://open?url=https%3A%2F%2Fcdn.example.com%2Fvideo.m3u8',
      );
      expect(open, isA<FiraDeepLinkOpenUrl>());
      expect(
        (open! as FiraDeepLinkOpenUrl).url.toString(),
        'https://cdn.example.com/video.m3u8',
      );
    });

    test('strictly rejects unsafe schemes, loopback/metadata hosts, credentials, and bad IDs', () {
      expect(
        validateFiraDeepLink('http://item/1').rejection,
        FiraDeepLinkRejection.invalidScheme,
      );
      expect(
        validateFiraDeepLink('javascript:alert(1)').rejection,
        FiraDeepLinkRejection.invalidScheme,
      );
      expect(
        validateFiraDeepLink('fira://open?url=http://cdn.example.com/a.mp4').rejection,
        FiraDeepLinkRejection.unsafeUrlScheme,
      );
      expect(
        validateFiraDeepLink('fira://open?url=file:///etc/passwd').rejection,
        FiraDeepLinkRejection.unsafeUrlScheme,
      );
      expect(
        validateFiraDeepLink('fira://open?url=javascript:alert(1)').rejection,
        FiraDeepLinkRejection.unsafeUrlScheme,
      );
      expect(
        validateFiraDeepLink('fira://open?url=https://127.0.0.1/secret.mp4').rejection,
        FiraDeepLinkRejection.blockedHost,
      );
      expect(
        validateFiraDeepLink('fira://open?url=https://localhost:8080/a.m3u8').rejection,
        FiraDeepLinkRejection.blockedHost,
      );
      expect(
        validateFiraDeepLink('fira://open?url=https://169.254.169.254/latest/meta-data').rejection,
        FiraDeepLinkRejection.blockedHost,
      );
      expect(
        validateFiraDeepLink('fira://open?url=https://user:pass@cdn.example.com/a.m3u8').rejection,
        FiraDeepLinkRejection.credentialsNotAllowed,
      );
      expect(
        validateFiraDeepLink('fira://item/0').rejection,
        FiraDeepLinkRejection.invalidId,
      );
      expect(
        validateFiraDeepLink('fira://item/12/extra').rejection,
        FiraDeepLinkRejection.invalidId,
      );
      expect(
        validateFiraDeepLink('fira://play?tmdb=abc').rejection,
        FiraDeepLinkRejection.invalidId,
      );
      expect(
        validateFiraDeepLink('fira://search?q=%20%20').rejection,
        FiraDeepLinkRejection.emptyQuery,
      );
      expect(
        validateFiraDeepLink('fira://search?q=a\nb').rejection,
        FiraDeepLinkRejection.controlCharacters,
      );
      expect(
        validateFiraDeepLink('fira://search?q=${'a' * 2100}').rejection,
        FiraDeepLinkRejection.tooLong,
      );
    });

    test('extractTmdbIdFromMediaItem and URI builders round-trip cleanly', () {
      expect(extractTmdbIdFromMediaItem(_duneMovie), 693134);
      final itemLink = buildFiraItemDeepLink(_duneMovie.id);
      expect(parseFiraDeepLink(itemLink), const FiraDeepLinkItem(itemId: 101));
      final playLink = buildFiraPlayTmdbDeepLink(693134);
      expect(
        parseFiraDeepLink(playLink),
        const FiraDeepLinkPlayTmdb(tmdbId: 693134),
      );
    });
  });

  group('GAP-10b Pure-Flutter ISO/IEC 18004 QR Code Encoder', () {
    test('generates deterministic valid QR matrices with finder, timing, and dark module', () {
      final m1 = FiraQrEncoder.encode('fira://item/101');
      final m1Repeat = FiraQrEncoder.encode('fira://item/101');
      expect(m1.version, 1);
      expect(m1.size, 21);
      expect(m1.modules, equals(m1Repeat.modules));

      // Top-left, top-right, bottom-left 7x7 finder outer ring & 3x3 center
      for (final (top, left) in [
        (0, 0),
        (0, m1.size - 7),
        (m1.size - 7, 0),
      ]) {
        expect(m1.isDark(top, left), isTrue);
        expect(m1.isDark(top + 3, left + 3), isTrue);
        expect(m1.isDark(top + 1, left + 1), isFalse);
      }
      // Standard dark module at (4*version + 9, 8) == (size - 8, 8)
      expect(m1.isDark(m1.size - 8, 8), isTrue);

      // Longer payload upgrades cleanly to Version 2+
      final m2 = FiraQrEncoder.encode('fira://play?tmdb=693134&media=movie');
      expect(m2.version, greaterThanOrEqualTo(2));
      expect(m2.size, 17 + m2.version * 4);

      // Extended capacity: Versions 7..10 without silent truncation.
      final v7 = FiraQrEncoder.encode('https://lan.example.invalid/?t=${'a' * 115}'); // 146 bytes -> V7
      expect(v7.version, 7);
      expect(v7.size, 45);
      final v10 = FiraQrEncoder.encode('https://lan.example.invalid/?t=${'b' * 240}'); // 271 bytes -> V10
      expect(v10.version, 10);
      expect(v10.size, 57);

      // Exceeding 271 bytes throws FiraQrCapacityException (never silently truncates).
      final tooLong = 'https://lan.example.invalid/?t=${'c' * 260}';
      expect(
        () => FiraQrEncoder.encode(tooLong),
        throwsA(isA<FiraQrCapacityException>()),
      );
      expect(FiraQrEncoder.tryEncode(tooLong), isNull);
      expect(FiraQrCodeView.quietZoneModules, 4);
    });

    testWidgets('FiraQrCodeView shows explicit error fallback instead of truncating >271-byte URLs', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: FiraQrCodeView(
              data: 'https://example.invalid/${'x' * 300}',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fira_qr_overflow_error')), findsOneWidget);
    });

    testWidgets(
      'dispatchFiraDeepLink enforces Kids Mode blocking (open/rule) and profile scoping (item/play/search)',
      (tester) async {
        final core = _DeepLinkFakeCore(items: const [_duneMovie])
          ..profileScopedItems = const []; // Adult movie not allowed in Kids profile
        const kidsProfile = FiraUserProfile(
          id: 2,
          uid: 'kids',
          name: 'Kids',
          avatarColor: '#34C759',
          isKids: true,
          maxRating: 'PG',
          hasPin: false,
        );

        FiraPlaybackTarget? played;
        FiraMediaDetail? openedDetail;
        Uri? openedUrl;
        FiraDeepLinkRuleImport? importedRule;

        late BuildContext capturedCtx;
        late WidgetRef capturedRef;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              firaCoreProvider.overrideWithValue(core),
              activeFamilyProfileProvider.overrideWith((_) async => kidsProfile),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              theme: firaDarkTheme(),
              home: Consumer(
                builder: (ctx, ref, _) {
                  capturedCtx = ctx;
                  capturedRef = ref;
                  return const Scaffold(body: SizedBox.shrink());
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Blocked in Kids Mode: fira://open and fira://rule
        expect(
          await dispatchRawFiraDeepLink(
            capturedCtx,
            capturedRef,
            'fira://open?url=https%3A%2F%2Fcdn.example.com%2Fmovie.m3u8',
            onOpenUrlForTest: (u) => openedUrl = u,
          ),
          isFalse,
        );
        expect(openedUrl, isNull);

        expect(
          await dispatchFiraDeepLink(
            capturedCtx,
            capturedRef,
            const FiraDeepLinkRuleImport(shareCode: 'fira://rule/e30='),
            onImportRuleForTest: (r) => importedRule = r,
          ),
          isFalse,
        );
        expect(importedRule, isNull);

        // Restricted item blocked for Kids profile via listMediaForProfile
        expect(
          await dispatchRawFiraDeepLink(
            capturedCtx,
            capturedRef,
            'fira://item/101',
            onOpenDetailForTest: (d) => openedDetail = d,
          ),
          isFalse,
        );
        expect(openedDetail, isNull);

        // Restricted TMDB play blocked for Kids profile
        expect(
          await dispatchRawFiraDeepLink(
            capturedCtx,
            capturedRef,
            'fira://play?tmdb=693134',
            onPlayTargetForTest: (t) => played = t,
          ),
          isFalse,
        );
        expect(played, isNull);
      },
    );
  });

  group('GAP-10b Command Palette, Shell Dispatch & QR Share Sheet Widgets', () {
    testWidgets(
      'CommandPalette parses and dispatches valid fira:// URI and rejects unsafe URLs',
      (tester) async {
        FiraDeepLink? dispatched;
        await tester.pumpWidget(
          _wrapApp(
            Scaffold(
              body: CommandPaletteDialog(
                onNavigateTab: (_) {},
                onDispatchDeepLinkForTest: (link) => dispatched = link,
              ),
            ),
            core: _DeepLinkFakeCore(items: const [_duneMovie]),
          ),
        );
        await tester.pumpAndSettle();

        // Unsafe HTTP link shows error and does not dispatch
        await tester.enterText(
          find.byKey(const Key('cmd_palette_input')),
          'fira://open?url=http://evil.example/a.mp4',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('cmd_palette_deeplink_error')), findsOneWidget);
        expect(find.byKey(const Key('cmd_palette_deeplink_row')), findsNothing);

        // Valid fira://play?tmdb=693134 shows highlighted row and executes on tap
        await tester.enterText(
          find.byKey(const Key('cmd_palette_input')),
          'fira://play?tmdb=693134',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('cmd_palette_deeplink_row')), findsOneWidget);

        await tester.tap(find.byKey(const Key('cmd_palette_deeplink_row')));
        await tester.pumpAndSettle();
        expect(dispatched, const FiraDeepLinkPlayTmdb(tmdbId: 693134));
      },
    );

    testWidgets(
      'dispatchFiraDeepLink routes item, tmdb play, search, and https open cleanly',
      (tester) async {
        final core = _DeepLinkFakeCore(items: const [_duneMovie]);
        FiraPlaybackTarget? played;
        FiraMediaDetail? openedDetail;
        String? searchedQuery;
        Uri? openedUrl;

        late BuildContext capturedCtx;
        late WidgetRef capturedRef;
        await tester.pumpWidget(
          _wrapApp(
            Consumer(
              builder: (ctx, ref, _) {
                capturedCtx = ctx;
                capturedRef = ref;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          await dispatchRawFiraDeepLink(
            capturedCtx,
            capturedRef,
            'fira://item/101',
            onOpenDetailForTest: (d) => openedDetail = d,
          ),
          isTrue,
        );
        expect(openedDetail?.summary.title, 'Dune: Part Two');

        expect(
          await dispatchRawFiraDeepLink(
            capturedCtx,
            capturedRef,
            'fira://play?tmdb=693134',
            onPlayTargetForTest: (t) => played = t,
          ),
          isTrue,
        );
        expect(played?.itemId, 101);

        expect(
          await dispatchRawFiraDeepLink(
            capturedCtx,
            capturedRef,
            'fira://search?q=Dune',
            onOpenSearchForTest: (q) => searchedQuery = q,
          ),
          isTrue,
        );
        expect(searchedQuery, 'Dune');

        expect(
          await dispatchRawFiraDeepLink(
            capturedCtx,
            capturedRef,
            'fira://open?url=https%3A%2F%2Fcdn.example.com%2Fmovie.m3u8',
            onOpenUrlForTest: (u) => openedUrl = u,
          ),
          isTrue,
        );
        expect(openedUrl.toString(), 'https://cdn.example.com/movie.m3u8');
      },
    );

    testWidgets(
      'FiraAppShell consumes pendingFiraDeepLinkProvider and opens MediaDetailPage',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final core = _DeepLinkFakeCore(items: const [_duneMovie]);
        await tester.pumpWidget(
          _wrapApp(const FiraAppShell(), core: core),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(FiraAppShell)),
        );
        container
            .read(pendingFiraDeepLinkProvider.notifier)
            .enqueue('fira://item/101');
        await tester.pumpAndSettle();

        expect(find.byType(MediaDetailPage), findsOneWidget);
        expect(find.text('Dune: Part Two'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MediaDetailPage ••• menu opens QR Share Sheet, switches item/TMDB links, copies URI, and captures screenshot',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        String? copiedClipboard;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedClipboard =
                  (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null),
        );

        final core = _DeepLinkFakeCore(items: const [_duneMovie]);
        final shotKey = GlobalKey();
        await tester.pumpWidget(
          _wrapApp(
            const MediaDetailPage(
              initialItem: _duneMovie,
              initialDetail: FiraMediaDetail(summary: _duneMovie),
            ),
            core: core,
            boundaryKey: shotKey,
          ),
        );
        await tester.pumpAndSettle();

        // Open ••• overflow menu -> Share & QR Link
        await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detail_menu_share')), findsOneWidget);

        await tester.tap(find.byKey(const Key('detail_menu_share')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('media_share_sheet')), findsOneWidget);
        expect(find.byKey(const Key('media_share_qr_view')), findsOneWidget);
        expect(find.text('fira://item/101'), findsOneWidget);

        // Toggle to TMDB Play deep link
        await tester.tap(find.text('TMDB Play'));
        await tester.pumpAndSettle();
        expect(find.text('fira://play?tmdb=693134'), findsOneWidget);

        await _maybeSaveShot(tester, shotKey, 'media_qr_share_sheet.png');

        // Copy link to clipboard
        await tester.tap(find.byKey(const Key('media_share_copy_btn')));
        await tester.pumpAndSettle();
        expect(copiedClipboard, 'fira://play?tmdb=693134');
        expect(tester.takeException(), isNull);
      },
    );
  });
}
