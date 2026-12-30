import 'dart:io';
import 'dart:ui' as ui;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/anime/community_sources_consent.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/online_anime_page.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/iptv/iptv_page.dart';
import 'package:fira_player/src/features/iptv/iptv_service.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/adaptive_layout.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _maybeSaveScreenshot(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String filename,
) async {
  final outDir = Platform.environment['FIRA_SCREENSHOT_DIR'];
  if (outDir == null || outDir.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) return;
    final dir = Directory(outDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await File('${dir.path}${Platform.pathSeparator}$filename').writeAsBytes(
      byteData.buffer.asUint8List(),
      flush: true,
    );
  });
}

Widget _wrapApp(
  Widget child, {
  ProviderContainer? container,
  GlobalKey? boundaryKey,
  ThemeData? theme,
  Locale locale = const Locale('en'),
  EdgeInsets padding = EdgeInsets.zero,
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
    builder: (context, widget) => MediaQuery(
      data: MediaQuery.of(context).copyWith(padding: padding),
      child: widget!,
    ),
    home: Scaffold(body: child),
  );
  final wrapped = boundaryKey != null
      ? RepaintBoundary(key: boundaryKey, child: app)
      : app;
  if (container != null) {
    return UncontrolledProviderScope(container: container, child: wrapped);
  }
  return ProviderScope(child: wrapped);
}

class _FakePlaybackCore extends FiraCoreService {
  final List<int> playedItemIds = [];

  @override
  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async {
    playedItemIds.add(itemId);
    return null;
  }
}

void main() {
  group('Unified shellBottomClearance Helper', () {
    test('returns compact floating-nav clearance vs desktop FiraSpacing.xxl', () {
      final compact = FiraAdaptiveInfo.fromMedia(size: const Size(390, 844));
      final medium = FiraAdaptiveInfo.fromMedia(size: const Size(720, 900));
      final desktop = FiraAdaptiveInfo.fromMedia(size: const Size(1440, 900));

      expect(
        compact.shellBottomClearance,
        FiraSizes.floatingNavHeight +
            FiraSizes.floatingNavMargin * 2 +
            FiraSpacing.lg,
      );
      expect(medium.shellBottomClearance, FiraSpacing.xxl);
      expect(desktop.shellBottomClearance, FiraSpacing.xxl);
    });

    testWidgets('shellBottomClearance(context) includes bottom safe-area inset', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      double? measured;
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (ctx) {
              measured = shellBottomClearance(ctx);
              return const SizedBox.shrink();
            },
          ),
          padding: const EdgeInsets.only(bottom: 34),
        ),
      );
      expect(
        measured,
        FiraSizes.floatingNavHeight +
            FiraSizes.floatingNavMargin * 2 +
            FiraSpacing.lg +
            34,
      );
    });
  });

  group('GAP-03 Cross-Source Continue Watching Deduplication', () {
    test('deduplicates by TMDB ID and normalized metadata while preserving recency order', () {
      const items = [
        FiraMediaItem(
          id: 10,
          uid: 'jellyfin:tmdb:693134',
          kind: 'movie',
          title: 'Dune: Part Two',
          year: 2024,
          durationMs: 9960000,
          resolutionBadge: '4K',
          hdrBadge: 'DV',
          videoCodec: 'hevc',
          positionMs: 4200000,
          isWatched: false,
          isFavorite: true,
          childCount: 0,
        ),
        FiraMediaItem(
          id: 11,
          uid: 'smb:nas/movies/interstellar',
          kind: 'movie',
          title: 'Interstellar',
          year: 2014,
          durationMs: 10140000,
          resolutionBadge: '4K',
          positionMs: 3600000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
        FiraMediaItem(
          id: 12,
          uid: 'smb:tmdb:693134',
          kind: 'movie',
          title: 'Dune - Part Two',
          year: 2024,
          durationMs: 9960000,
          resolutionBadge: '1080P',
          videoCodec: 'h264',
          positionMs: 1800000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
        // Same title+year across different source without TMDB ID
        FiraMediaItem(
          id: 13,
          uid: 'emby:item:991',
          kind: 'movie',
          title: 'interstellar',
          year: 2014,
          durationMs: 10140000,
          resolutionBadge: '1080P',
          positionMs: 1200000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
        // Two episodes of same series with SAME tmdbId must NOT collide
        FiraMediaItem(
          id: 20,
          uid: 'jellyfin:tmdb:83867:s1e1',
          kind: 'episode',
          seasonNo: 1,
          episodeNo: 1,
          title: 'Andor',
          year: 2022,
          durationMs: 2400000,
          positionMs: 600000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
        FiraMediaItem(
          id: 21,
          uid: 'jellyfin:tmdb:83867:s1e2',
          kind: 'episode',
          seasonNo: 1,
          episodeNo: 2,
          title: 'Andor',
          year: 2022,
          durationMs: 2400000,
          positionMs: 900000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
      ];

      final deduped = deduplicateContinueWatching(items);
      expect(deduped.length, 4);

      // Order preserves most-recently-played first
      expect(deduped[0].primary.id, 10);
      expect(deduped[0].copyCount, 2);
      expect(deduped[0].copies.map((c) => c.id), [10, 12]);

      expect(deduped[1].primary.id, 11);
      expect(deduped[1].copyCount, 2);
      expect(deduped[1].copies.map((c) => c.id), [11, 13]);

      // Episodes S01E01 and S01E02 remain distinct
      expect(deduped[2].primary.id, 20);
      expect(deduped[2].copyCount, 1);
      expect(deduped[3].primary.id, 21);
      expect(deduped[3].copyCount, 1);
    });

    testWidgets(
      'HomePage deduplicates Continue Watching, shows 2 copies pill, and opens copy picker sheet',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeCore = _FakePlaybackCore();
        final container = ProviderContainer(
          overrides: [firaCoreProvider.overrideWithValue(fakeCore)],
        );
        addTearDown(container.dispose);

        const dupCw = [
          FiraMediaItem(
            id: 1,
            uid: 'jellyfin:tmdb:693134',
            kind: 'movie',
            title: 'Dune: Part Two',
            year: 2024,
            rating: 8.6,
            overview: 'Paul Atreides unites with the Fremen.',
            durationMs: 9960000,
            resolutionBadge: '4K',
            hdrBadge: 'DV',
            videoCodec: 'hevc',
            positionMs: 4200000,
            isWatched: false,
            isFavorite: true,
            childCount: 0,
          ),
          FiraMediaItem(
            id: 2,
            uid: 'smb:tmdb:693134',
            kind: 'movie',
            title: 'Dune: Part Two',
            year: 2024,
            rating: 8.6,
            overview: 'Paul Atreides unites with the Fremen.',
            durationMs: 9960000,
            resolutionBadge: '1080P',
            videoCodec: 'h264',
            positionMs: 1800000,
            isWatched: false,
            isFavorite: false,
            childCount: 0,
          ),
          FiraMediaItem(
            id: 3,
            uid: 'smb:tmdb:157336',
            kind: 'movie',
            title: 'Interstellar',
            year: 2014,
            rating: 8.7,
            overview: 'A team of explorers travel through a wormhole.',
            durationMs: 10140000,
            resolutionBadge: '4K',
            hdrBadge: 'HDR10',
            videoCodec: 'hevc',
            positionMs: 3600000,
            isWatched: false,
            isFavorite: true,
            childCount: 0,
          ),
        ];

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          _wrapApp(
            HomePage(
              onOpenSources: () {},
              initialContinueWatching: dupCw,
              initialNextUp: const [],
              initialRecent: dupCw,
            ),
            container: container,
            boundaryKey: boundaryKey,
          ),
        );
        await tester.pumpAndSettle();

        // Top capsule has 2 controls: Quick Play + Customize
        expect(find.byKey(const Key('home_quick_play_btn')), findsOneWidget);
        expect(
          find.byKey(const Key('home_customize_shelves_btn')),
          findsOneWidget,
        );

        // Multi-copy pill is shown on deduplicated Dune: Part Two card
        final copiesPill = find.byKey(const Key('cw_copies_pill_1'));
        expect(copiesPill, findsOneWidget);
        expect(find.text('2 copies'), findsOneWidget);
        expect(find.byKey(const Key('cw_copies_pill_3')), findsNothing);
        expect(tester.takeException(), isNull);

        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'after_home_desktop.png',
        );

        // Tapping the pill opens the Copy Picker Sheet & lets user resume copy #2 (SMB)
        await tester.tap(copiesPill);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('cw_copy_option_1')), findsOneWidget);
        expect(find.byKey(const Key('cw_copy_option_2')), findsOneWidget);
        expect(find.text('Jellyfin'), findsOneWidget);
        expect(find.text('SMB'), findsOneWidget);

        await tester.tap(find.byKey(const Key('cw_copy_option_2')));
        await tester.pumpAndSettle();
        expect(fakeCore.playedItemIds, [2]);
      },
    );
  });

  group('GAP-09 IPTV Multi-Line Channel Grouping & 3-Row Declutter', () {
    test('normalizes channel names and groups multi-line streams across playlists', () {
      expect(normalizeIptvChannelName('CCTV-1 4K'), 'cctv-1');
      expect(normalizeIptvChannelName('CCTV-1 [HD]'), 'cctv-1');
      expect(normalizeIptvChannelName('cctv-1 (Backup)'), 'cctv-1');

      const channels = [
        IptvChannel(
          id: 'p1:0',
          playlistId: 'p1',
          name: 'Global News 4K',
          streamUrl: 'https://a.example.invalid/news1.m3u8',
          group: 'News',
        ),
        IptvChannel(
          id: 'p2:0',
          playlistId: 'p2',
          name: 'Global News [HD]',
          streamUrl: 'https://b.example.invalid/news2.m3u8',
          group: 'News',
        ),
        // Duplicate exact URL must be deduplicated
        IptvChannel(
          id: 'p3:0',
          playlistId: 'p3',
          name: 'Global News (Backup)',
          streamUrl: 'https://a.example.invalid/news1.m3u8',
          group: 'News',
        ),
        IptvChannel(
          id: 'p1:1',
          playlistId: 'p1',
          name: 'Planet Docs HD',
          streamUrl: 'https://a.example.invalid/docs.m3u8',
          group: 'Docs',
        ),
      ];

      final grouped = groupIptvChannelsByLine(channels);
      expect(grouped.length, 2);
      expect(grouped[0].primary.id, 'p1:0');
      expect(grouped[0].lineCount, 2);
      expect(grouped[0].lines.map((l) => l.streamUrl), [
        'https://a.example.invalid/news1.m3u8',
        'https://b.example.invalid/news2.m3u8',
      ]);
      expect(grouped[1].lineCount, 1);

      final routes = buildIptvLineRoutes(
        grouped[0],
        locale: const Locale('en'),
        playlistNamesById: const {'p1': 'Main IPTV', 'p2': 'Backup Lines'},
      );
      expect(routes.length, 2);
      expect(routes[0].name, 'Line 1 · Main IPTV');
      expect(routes[1].name, 'Line 2 · Backup Lines');
    });

    testWidgets(
      'IptvPage renders crisp 3-row header (no InputChip bar), 2 lines badge, playlist sheet & line picker',
      (tester) async {
        final fixedNow = DateTime.utc(2026, 5, 1, 12, 30);
        final container = ProviderContainer(
          overrides: [
            iptvStoreProvider.overrideWithValue(
              const IptvStore(memoryOnly: true),
            ),
            communitySourcesStoreProvider.overrideWithValue(
              const CommunitySourcesStore(memoryOnly: true),
            ),
          ],
        );
        addTearDown(container.dispose);

        final p1 = await container
            .read(iptvStateProvider.notifier)
            .importM3uText(
              name: 'Main IPTV',
              autoFetchEpg: false,
              content: '''
#EXTM3U
#EXTINF:-1 tvg-id="ch.news" tvg-chno="01" group-title="News",Global News 4K
https://live.example.invalid/news-line1.m3u8
#EXTINF:-1 tvg-id="ch.doc" tvg-chno="02" group-title="Docs",Planet Docs HD
https://live.example.invalid/docs-line1.m3u8
''',
            );
        await container.read(iptvStateProvider.notifier).importM3uText(
          name: 'Backup Lines',
          autoFetchEpg: false,
          content: '''
#EXTM3U
#EXTINF:-1 tvg-id="ch.news" tvg-chno="01" group-title="News",Global News 4K
https://backup.example.invalid/news-line2.m3u8
#EXTINF:-1 tvg-id="ch.sports" tvg-chno="03" group-title="Sports",Arena Sports
https://backup.example.invalid/sports.m3u8
''',
        );
        container.read(iptvStateProvider.notifier).loadEpgXml('''
<tv>
  <programme start="20260501120000 +0000" stop="20260501130000 +0000" channel="ch.news">
    <title>Midday World Report</title>
  </programme>
</tv>
''');

        IptvChannel? launched;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          _wrapApp(
            IptvPage(
              clock: () => fixedNow,
              autoPromptCommunitySources: false,
              onPlayChannel: (ch) => launched = ch,
            ),
            container: container,
            boundaryKey: boundaryKey,
          ),
        );
        await tester.pumpAndSettle();

        // Zero InputChip playlist rows dumped onto the page!
        expect(find.byType(InputChip), findsNothing);
        expect(find.byKey(const Key('iptv_manage_playlists_btn')), findsOneWidget);
        expect(find.byKey(const Key('iptv_import_btn')), findsOneWidget);
        expect(find.byKey(const Key('iptv_header_overflow_btn')), findsOneWidget);

        // Multi-line channel shows subtle "2 lines" badge
        final linesBadge = find.byKey(
          Key('iptv_lines_badge_${p1.channels[0].id}'),
        );
        expect(linesBadge, findsOneWidget);
        expect(find.text('2 lines'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'after_iptv_desktop.png',
        );

        // Tapping "2 lines" opens Line Picker Sheet and lets user launch Line 2
        await tester.tap(linesBadge);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('iptv_channel_lines_sheet')), findsOneWidget);
        expect(find.text('Line 1 · Main IPTV'), findsOneWidget);
        expect(find.text('Line 2 · Backup Lines'), findsOneWidget);

        await tester.tap(find.byKey(const Key('iptv_line_option_1')));
        await tester.pumpAndSettle();
        expect(launched?.streamUrl, 'https://backup.example.invalid/news-line2.m3u8');

        // Manage Playlists opens clean management sheet with delete & EPG info
        await tester.tap(find.byKey(const Key('iptv_manage_playlists_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('iptv_playlists_sheet')), findsOneWidget);
        expect(find.text('Main IPTV'), findsOneWidget);
        expect(find.text('Backup Lines'), findsOneWidget);
        Navigator.of(tester.element(find.byKey(const Key('iptv_playlists_sheet')))).pop();
        await tester.pumpAndSettle();

        // Compact mobile 390x844 renders cleanly with zero overflow
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'after_iptv_mobile.png',
        );
      },
    );
  });

  group('Online Anime & SearchPage UI Spec Declutter', () {
    testWidgets(
      'OnlineAnimePage removes extra Search FilledButton, keeps <= 2 header actions, and renders cleanly across breakpoints',
      (tester) async {
        final container = ProviderContainer(
          overrides: [
            kazumiStoreProvider.overrideWithValue(
              const KazumiLocalStore(memoryOnly: true),
            ),
            communitySourcesStoreProvider.overrideWithValue(
              const CommunitySourcesStore(memoryOnly: true),
            ),
            bangumiCalendarProvider.overrideWith((_) async => const []),
          ],
        );
        addTearDown(container.dispose);

        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          _wrapApp(
            const OnlineAnimePage(autoPromptCommunitySources: false),
            container: container,
            boundaryKey: boundaryKey,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('anime_manage_rules_btn')), findsOneWidget);
        expect(find.byKey(const Key('anime_header_overflow_btn')), findsOneWidget);
        expect(find.byKey(const Key('anime_discovery_segmented')), findsOneWidget);
        // No standalone Search FilledButton next to the TextField!
        expect(
          find.widgetWithText(FilledButton, 'Search'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);

        await _maybeSaveScreenshot(
          tester,
          boundaryKey,
          'after_anime_desktop.png',
        );

        for (final size in const [Size(390, 844), Size(720, 900)]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'SearchPage renders single-row filter + summary cleanly in Dark, OLED & Warm Ivory Light themes',
      (tester) async {
        const movie = FiraMediaItem(
          id: 1,
          uid: 'movie:1',
          kind: 'movie',
          title: 'Dune: Part Two',
          year: 2024,
          rating: 8.6,
          durationMs: 9960000,
          resolutionBadge: '4K',
          hdrBadge: 'DV',
          positionMs: 0,
          isWatched: false,
          isFavorite: true,
          childCount: 0,
        );

        final boundaryKey = GlobalKey();
        for (final theme in [
          firaDarkTheme(),
          firaDarkTheme(oled: true),
          firaLightTheme(),
        ]) {
          for (final size in const [Size(1280, 800), Size(390, 844)]) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            await tester.pumpWidget(
              _wrapApp(
                const SearchPage(
                  initialQuery: 'Dune',
                  initialResults: [movie],
                ),
                theme: theme,
                boundaryKey: boundaryKey,
              ),
            );
            await tester.pumpAndSettle();
            expect(find.byKey(const Key('search_glass_bar')), findsOneWidget);
            expect(
              find.byKey(const Key('search_result_summary')),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);

            if (theme.brightness == Brightness.light && size.width == 1280) {
              await _maybeSaveScreenshot(
                tester,
                boundaryKey,
                'after_search_light.png',
              );
            }
          }
        }
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );
  });
}
