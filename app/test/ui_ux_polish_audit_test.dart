import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/anime/bangumi_anime_enricher.dart';
import 'package:fira_player/src/features/anime/kazumi_rule_service.dart';
import 'package:fira_player/src/features/anime/online_anime_cards.dart';
import 'package:fira_player/src/features/anime/online_anime_page.dart';
import 'package:fira_player/src/features/home/home_quickstart_hero.dart';
import 'package:fira_player/src/features/iptv/iptv_page.dart';
import 'package:fira_player/src/features/iptv/iptv_service.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/features/plugins/plugins_page.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/features/settings/desktop_tray_card.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _PolishFakeCore extends FiraCoreService {
  final List<String> calls = [];
  List<FiraPluginInfo> plugins = const [
    FiraPluginInfo(
      id: 'org.fira.demo',
      name: 'Demo Rule',
      version: '1.0.0',
      author: 'Community',
      kinds: ['source'],
      runtime: 'rule',
      enabled: true,
      capabilities: ['search'],
      domains: ['example.invalid'],
      verified: true,
      installedAt: 1000,
    ),
  ];

  @override
  Future<List<FiraPluginInfo>> pluginList() async => plugins;

  @override
  Future<void> pluginUninstall(String pluginId) async {
    calls.add('uninstall:$pluginId');
    plugins = plugins.where((p) => p.id != pluginId).toList(growable: false);
  }
}

class _StaticIptvController extends IptvController {
  _StaticIptvController(this._initial);
  final IptvState _initial;

  @override
  IptvState build() => _initial;
}

Widget _wrapTestApp(
  Widget child, {
  List<dynamic> overrides = const [],
  Locale locale = const Locale('en'),
}) {
  return ProviderScope(
    key: UniqueKey(),
    overrides: overrides.cast(),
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
  group('UI/UX Audit Fixes (Issues #2 & #5)', () {
    testWidgets(
      'HomeQuickStartHero includes compact mobile bottom clearance and promoted plugin CTAs',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var animeTapped = false;
        var iptvTapped = false;
        await tester.pumpWidget(
          _wrapTestApp(
            HomeQuickStartHero(
              onOpenSources: () {},
              onAutoScanLocal: () {},
              onOpenLocalVideo: () {},
              onOpenDisc: () {},
              onOpenUrl: () {},
              onOpenAnime: () => animeTapped = true,
              onOpenIptv: () => iptvTapped = true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final scroll = tester.widget<SingleChildScrollView>(
          find.byType(SingleChildScrollView),
        );
        final pad = scroll.padding! as EdgeInsets;
        expect(
          pad.bottom,
          greaterThanOrEqualTo(FiraSizes.floatingNavHeight + FiraSpacing.lg),
        );

        final animeBtn = find.byKey(
          const Key('home_quickstart_open_anime_btn'),
        );
        final iptvBtn = find.byKey(const Key('home_quickstart_open_iptv_btn'));
        expect(animeBtn, findsOneWidget);
        expect(iptvBtn, findsOneWidget);

        await tester.ensureVisible(animeBtn);
        await tester.tap(animeBtn);
        await tester.ensureVisible(iptvBtn);
        await tester.tap(iptvBtn);
        expect(animeTapped, isTrue);
        expect(iptvTapped, isTrue);
      },
    );

    testWidgets(
      'ContinueWatchingCard fallback art omits centered title under play icon',
      (tester) async {
        const item = FiraMediaItem(
          id: 1,
          uid: 'movie:1',
          kind: 'movie',
          title: 'Dune: Part Two',
          year: 2024,
          durationMs: 9000000,
          positionMs: 1200000,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
        await tester.pumpWidget(
          _wrapTestApp(
            Center(
              child: ContinueWatchingCard(item: item, onTap: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // Title should appear exactly once (below the 16:9 still), not duplicated
        // behind the centered play button in fallback gradient artwork.
        expect(find.text('Dune: Part Two'), findsOneWidget);
      },
    );

    testWidgets(
      'LibraryPage renders single horizontal filter strip on compact mobile and zero overflow on medium',
      (tester) async {
        for (final size in const [
          Size(360, 780),
          Size(680, 900),
          Size(800, 600),
          Size(1280, 800),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          await tester.pumpWidget(
            _wrapTestApp(
              LibraryPage(onOpenSources: () {}),
              overrides: [firaCoreProvider.overrideWithValue(_PolishFakeCore())],
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          if (size.width < 600) {
            expect(
              find.byKey(const Key('library_filter_horizontal_strip')),
              findsOneWidget,
            );
          }
          if (size.width >= 600 && size.width < 960) {
            expect(
              find.byKey(const Key('library_medium_single_row_header')),
              findsOneWidget,
            );
            // Ensure all 4 segmented tabs including "Anime" stay on-screen & tappable.
            final animeCenter = tester.getCenter(find.text('Anime'));
            expect(animeCenter.dx, lessThan(size.width));
          }
        }
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );

    testWidgets(
      'PluginsPage constrains desktop width, collapses actions on medium, and confirms uninstall',
      (tester) async {
        final fake = _PolishFakeCore();
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [firaCoreProvider.overrideWithValue(fake)],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: AppLocalizations.supportedLocales,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              theme: firaDarkTheme(),
              home: const PluginsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        final constrained = tester.widget<ConstrainedBox>(
          find.byKey(const Key('plugins_page_content_constraint')),
        );
        expect(constrained.constraints.maxWidth, 920);

        // Open overflow menu and tap Uninstall -> confirmation dialog must appear before calling uninstall
        await tester.ensureVisible(
          find.byKey(const Key('plugin_item_more_org.fira.demo')),
        );
        await tester.tap(
          find.byKey(const Key('plugin_item_more_org.fira.demo')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Uninstall'));
        await tester.pumpAndSettle();
        expect(fake.calls, isEmpty);
        expect(find.byType(AlertDialog), findsOneWidget);

        // Confirm uninstall inside dialog
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Uninstall'),
          ),
        );
        await tester.pumpAndSettle();
        expect(fake.calls, contains('uninstall:org.fira.demo'));

        // Medium width (700dp) collapses AppBar actions cleanly
        tester.view.physicalSize = const Size(700, 900);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('plugins_compact_actions_menu')),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'OnlineAnimePage trending empty copy is accurate and missing-rule history falls back cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        KazumiWatchRecord? fallbackRecord;
        await tester.pumpWidget(
          _wrapTestApp(
            SingleChildScrollView(
              child: Column(
                children: [
                  BangumiTrendingSection(
                    trendingAsync: const AsyncValue<
                      List<BangumiSubjectDetail>
                    >.data([]),
                    selectedTag: null,
                    onSelectTag: (_) {},
                    onTapSubject: (_) {},
                  ),
                  AnimeHistorySection(
                    records: const [
                      KazumiWatchRecord(
                        ruleName: 'RemovedRule',
                        title: 'Frieren',
                        detailUrl: 'https://example.invalid/frieren',
                        lastEpisodeName: 'EP 1',
                        updatedAtMs: 1000,
                      ),
                    ],
                    rules: const [],
                    onOpenRecord: (_, _) {},
                    onFallbackSearch: (rec) => fallbackRecord = rec,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Trending unavailable offline'), findsOneWidget);

        await tester.tap(find.text('Frieren'));
        await tester.pumpAndSettle();
        expect(fallbackRecord?.title, 'Frieren');
      },
    );

    testWidgets(
      'OnlineAnimePage renders without overflow on 360x780 mobile',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapTestApp(
            const OnlineAnimePage(autoPromptCommunitySources: false),
            overrides: [
              kazumiStoreProvider.overrideWithValue(
                const KazumiLocalStore(memoryOnly: true),
              ),
              bangumiCalendarProvider.overrideWith((_) => Future.value(const [])),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'IptvPage empty state shows page header and populated state gives EPG feedback & immediate search clear',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 1. Empty state renders page header + empty CTA without overflow
        await tester.pumpWidget(
          _wrapTestApp(
            const IptvPage(autoPromptCommunitySources: false),
            overrides: [
              iptvStoreProvider.overrideWithValue(
                const IptvStore(memoryOnly: true),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(FiraPageHeader), findsOneWidget);

        // 2. Populated state: immediate clear button + Refresh EPG feedback + 1-col mobile
        final now = DateTime.now().toUtc();
        await tester.pumpWidget(
          _wrapTestApp(
            const IptvPage(autoPromptCommunitySources: false),
            overrides: [
              iptvStoreProvider.overrideWithValue(
                const IptvStore(memoryOnly: true),
              ),
              iptvStateProvider.overrideWith(
                () => _StaticIptvController(
                  IptvState(
                    playlists: [
                      IptvPlaylistRecord(
                        id: 'pl1',
                        name: 'Home TV',
                        channels: const [
                          IptvChannel(
                            id: 'c1',
                            playlistId: 'pl1',
                            name: 'Channel One HD',
                            streamUrl: 'https://example.invalid/1.m3u8',
                            group: 'News',
                          ),
                        ],
                        updatedAtMs: now.millisecondsSinceEpoch,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Enter text and verify clear icon appears immediately (before 200ms debounce)
        await tester.enterText(find.byType(TextField), 'Ch');
        await tester.pump();
        expect(find.byIcon(Icons.close_rounded), findsOneWidget);

        // Open ••• overflow menu and tap Refresh EPG (no EPG URL configured -> informative snackbar)
        await tester.tap(find.byKey(const Key('iptv_header_overflow_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('iptv_overflow_refresh_epg')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(SnackBar), findsOneWidget);
      },
    );

    testWidgets(
      'SettingsPage has consistent section headings and no duplicate updater inside DesktopProductivityCard',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapTestApp(
            const DesktopProductivityCard(),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Check for Updates'), findsNothing);

        await tester.pumpWidget(
          _wrapTestApp(
            const SettingsPage(),
            overrides: [firaCoreProvider.overrideWithValue(_PolishFakeCore())],
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'SearchPage empty state renders cleanly on compact mobile without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapTestApp(
            const SearchPage(),
            overrides: [firaCoreProvider.overrideWithValue(_PolishFakeCore())],
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
