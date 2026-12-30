import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/features/settings/settings_search_index.dart';
import 'package:fira_player/src/features/sources/sources_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/shell/glass_sidebar.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/tech_badge.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _R2FakeCore extends FiraCoreService {
  _R2FakeCore({this.sources = const [], this.recentQueriesJson});

  final List<FiraSource> sources;
  String? recentQueriesJson;

  @override
  Future<List<FiraSource>> listSources() async => sources;

  @override
  Future<List<FiraPluginInfo>> pluginList() async => const [];

  @override
  Future<String?> getSetting(String key) async {
    if (key == searchRecentQueriesSettingKey) return recentQueriesJson;
    return null;
  }

  @override
  Future<void> setSetting(String key, String value) async {
    if (key == searchRecentQueriesSettingKey) recentQueriesJson = value;
  }
}

Widget _wrapR2App(
  Widget child, {
  ThemeData? theme,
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
      theme: theme ?? firaDarkTheme(),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('Design System Cohesion: Light / Dark / OLED Themes & Primitives', () {
    test('ThemeData includes floating SnackBar, Tooltip, PopupMenu, Dialog, Input, Chip themes across all 3 themes', () {
      for (final theme in [
        firaLightTheme(),
        firaDarkTheme(),
        firaDarkTheme(oled: true),
      ]) {
        expect(theme.snackBarTheme.behavior, SnackBarBehavior.floating);
        expect(theme.snackBarTheme.shape, isA<RoundedRectangleBorder>());
        expect(
          theme.tooltipTheme.waitDuration,
          const Duration(milliseconds: 300),
        );
        expect(theme.tooltipTheme.decoration, isA<BoxDecoration>());
        final popupShape = theme.popupMenuTheme.shape as RoundedRectangleBorder?;
        expect(popupShape?.borderRadius, BorderRadius.circular(FiraRadius.md));
        final dialogShape = theme.dialogTheme.shape as RoundedRectangleBorder?;
        expect(
          dialogShape?.borderRadius,
          BorderRadius.circular(FiraRadius.card),
        );
        expect(theme.inputDecorationTheme.isDense, isTrue);
      }
    });

    testWidgets('Light Warm Ivory and OLED Black render FiraSurfaceCard, FiraGlassSurface, TechBadge, and FiraGlassSidebar with zero overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final theme in [firaLightTheme(), firaDarkTheme(oled: true)]) {
        await tester.pumpWidget(
          _wrapR2App(
            Row(
              children: [
                FiraGlassSidebar(
                  appTitle: 'Fira Player',
                  primaryDestinations: const [
                    FiraNavDestination(
                      index: 0,
                      icon: Icons.home_outlined,
                      selectedIcon: Icons.home_rounded,
                      label: 'Home',
                    ),
                    FiraNavDestination(
                      index: 1,
                      icon: Icons.video_library_outlined,
                      selectedIcon: Icons.video_library_rounded,
                      label: 'Library',
                    ),
                  ],
                  selectedIndex: 0,
                  compact: false,
                  onToggleCompact: () {},
                  onSelectDestination: (_) {},
                  onOpenUrl: () {},
                  onOpenDownloads: () {},
                  onOpenPlugins: () {},
                  downloadsLabel: 'Downloads',
                  pluginsLabel: 'Plugins',
                  sourcesLabel: 'Sources',
                  settingsLabel: 'Settings',
                ),
                const Expanded(
                  child: Padding(
                    padding: EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FiraSurfaceCard(
                          key: Key('r2_surface_card'),
                          child: Wrap(
                            spacing: 6,
                            children: [
                              TechBadge(label: '4K'),
                              TechBadge(label: 'HDR10'),
                              TechBadge(label: 'DV'),
                              TechBadge(label: 'ATMOS'),
                              TechBadge(label: 'DTS:X'),
                              TechBadge(label: 'HEVC'),
                            ],
                          ),
                        ),
                        SizedBox(height: 16),
                        FiraGlassSurface(
                          tier: FiraGlassTier.panel,
                          showShadow: true,
                          padding: EdgeInsets.all(16),
                          child: Text('Liquid Glass Panel'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            theme: theme,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('4K'), findsOneWidget);
        expect(find.text('ATMOS'), findsOneWidget);
        expect(find.text('DTS:X'), findsOneWidget);
        expect(find.text('Liquid Glass Panel'), findsOneWidget);

        // Light mode lifts FiraSurfaceCard with subtle warm shadow.
        if (theme.brightness == Brightness.light) {
          final cardBox = tester.widget<Container>(
            find
                .descendant(
                  of: find.byKey(const Key('r2_surface_card')),
                  matching: find.byType(Container),
                )
                .first,
          );
          final dec = cardBox.decoration! as BoxDecoration;
          expect(dec.boxShadow, isNotNull);
        }
      }
    });
  });

  group('Settings Quick Search (EN & ZH) & PlaybackEngineCard Summary', () {
    test('matchesSettingsFilter matches EN & ZH keywords accurately', () {
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.playbackEngine,
          query: 'Anime4K',
        ),
        isTrue,
      );
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.playbackEngine,
          query: '硬解',
        ),
        isTrue,
      );
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.appearance,
          query: 'OLED',
        ),
        isTrue,
      );
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.integrations,
          query: '代理',
        ),
        isTrue,
      );
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.bluray,
          query: '蓝光',
        ),
        isTrue,
      );
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.desktopTray,
          query: 'tray',
        ),
        isTrue,
      );
      expect(
        matchesSettingsFilter(
          section: SettingsFilterSection.about,
          query: 'update',
        ),
        isTrue,
      );
    });

    testWidgets('SettingsPage filters sections by EN & ZH keywords and renders calm empty state with clear button', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapR2App(
          const SettingsPage(),
          theme: firaLightTheme(),
          core: _R2FakeCore(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final searchField = find.byKey(const Key('settings_quick_search_field'));
      expect(searchField, findsOneWidget);

      // Filter by EN keyword 'Anime4K' -> isolates PlaybackEngineSettingsCard
      await tester.enterText(searchField, 'Anime4K');
      await tester.pumpAndSettle();
      expect(find.byType(PlaybackEngineSettingsCard), findsOneWidget);
      expect(find.byKey(const Key('settings_quick_search_clear_btn')), findsOneWidget);

      // Filter by ZH keyword '纯黑' -> isolates Appearance section
      await tester.enterText(searchField, '纯黑');
      await tester.pumpAndSettle();
      expect(find.byType(PlaybackEngineSettingsCard), findsNothing);
      expect(find.text('OLED Pure Black'), findsOneWidget);

      // Unknown query -> calm empty state + clear button restores all sections
      await tester.enterText(searchField, 'zzzz_nonexistent_xyz');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_quick_search_empty')), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings_quick_search_clear_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings_quick_search_empty')), findsNothing);
      expect(find.byType(PlaybackEngineSettingsCard), findsOneWidget);
    });

    testWidgets('PlaybackEngineSettingsCard displays Active Quality Summary Strip and 1-tap Restore Max Hardware Quality button', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapR2App(
          const SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: PlaybackEngineSettingsCard(),
          ),
          core: _R2FakeCore(),
        ),
      );
      await tester.pumpAndSettle();

      // Fresh installs default to Balanced 4K60 -> summary shown, 1-tap Upgrade/Restore Max Quality button visible
      expect(
        find.byKey(const Key('playback_engine_quality_summary')),
        findsOneWidget,
      );
      expect(
        find.text('Balanced · HW Auto · BT.2446a · 128 MiB · AFR'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('playback_engine_restore_max_btn')),
        findsOneWidget,
      );

      // Tap Restore Max Hardware Quality -> switches to Cinema 128 MiB and hides button
      await tester.tap(
        find.byKey(const Key('playback_engine_restore_max_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Cinema · HW Auto · BT.2446a · 128 MiB · AFR'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('playback_engine_restore_max_btn')),
        findsNothing,
      );

      // Lower buffer to 64 MB -> Restore Max Hardware Quality button appears
      await tester.tap(find.text('64 MB'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('playback_engine_restore_max_btn')),
        findsOneWidget,
      );
      expect(
        find.text('Cinema · HW Auto · BT.2446a · 64 MiB · AFR'),
        findsOneWidget,
      );

      // Tap Restore Max Hardware Quality -> restores 128 MiB and hides button
      await tester.tap(
        find.byKey(const Key('playback_engine_restore_max_btn')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Cinema · HW Auto · BT.2446a · 128 MiB · AFR'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('playback_engine_restore_max_btn')),
        findsNothing,
      );
    });
  });

  group('Sources & Search Micro-Polish', () {
    testWidgets('SourcesPage renders protocol accent badges and scan status pills with zero overflow on mobile and desktop', (
      tester,
    ) async {
      final core = _R2FakeCore(
        sources: const [
          FiraSource(
            id: 1,
            kind: 'jellyfin',
            name: 'Home Jellyfin',
            addresses: ['https://jf.lan:8096'],
            rootPath: '',
            enabled: true,
            scanMode: 'direct',
          ),
          FiraSource(
            id: 2,
            kind: 'smb',
            name: 'Synology NAS',
            addresses: ['smb://192.168.1.10/Media', 'smb://10.0.0.10/Media'],
            rootPath: 'Movies',
            enabled: true,
            scanMode: 'all',
            lastScannedAt: 1735000000,
          ),
          FiraSource(
            id: 3,
            kind: 'openlist',
            name: 'Cloud OpenList',
            addresses: ['https://alist.lan/dav'],
            rootPath: 'Anime',
            enabled: true,
            scanMode: 'selected',
            lastScanError: 'Timeout',
          ),
        ],
      );

      for (final size in const [Size(360, 780), Size(1280, 820)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          _wrapR2App(const SourcesPage(), core: core, theme: firaLightTheme()),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Jellyfin'), findsOneWidget);
        expect(find.text('SMB'), findsOneWidget);
        expect(find.text('OpenList'), findsOneWidget);
        expect(find.byKey(const Key('source_protocol_badge_1')), findsOneWidget);
        expect(find.byKey(const Key('source_status_pill_2')), findsOneWidget);
        expect(find.byKey(const Key('source_status_pill_3')), findsOneWidget);
      }
      tester.view.reset();
    });

    testWidgets('SearchPage renders All/Movies/Series/People filter pills, result count summary, and 1-tap clear recents', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const movie = FiraMediaItem(
        id: 1,
        uid: 'm:1',
        kind: 'movie',
        title: 'Dune: Part Two',
        year: 2024,
        rating: 8.8,
        resolutionBadge: '4K',
        hdrBadge: 'DV',
        durationMs: 9000000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );
      const series = FiraMediaItem(
        id: 2,
        uid: 's:2',
        kind: 'series',
        title: 'Dune: Prophecy',
        year: 2024,
        rating: 8.0,
        durationMs: 3600000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 6,
      );
      const person = FiraPersonDetail(
        id: 9,
        name: 'Denis Villeneuve',
        roles: ['director'],
        credits: [FiraPersonCreditItem(item: movie, role: 'director')],
      );

      final core = _R2FakeCore(recentQueriesJson: '["Dune","Frieren"]');
      await tester.pumpWidget(
        _wrapR2App(
          const SearchPage(
            initialQuery: 'Dune',
            initialResults: [movie, series],
            initialPeople: [person],
          ),
          core: core,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.byKey(const Key('search_chip_all')), findsOneWidget);
      expect(find.byKey(const Key('search_chip_movie')), findsOneWidget);
      expect(find.byKey(const Key('search_chip_series')), findsOneWidget);
      expect(find.byKey(const Key('search_chip_people')), findsOneWidget);
      expect(find.byKey(const Key('search_result_summary')), findsOneWidget);
      expect(find.text('3 results'), findsOneWidget);

      // Tap People filter pill -> isolates Denis Villeneuve + updates summary
      await tester.tap(find.byKey(const Key('search_chip_people')));
      await tester.pumpAndSettle();
      expect(find.text('Denis Villeneuve'), findsOneWidget);
      expect(find.text('Showing 1 of 3'), findsOneWidget);

      // Clear search -> verify recent searches + 1-tap clear
      await tester.tap(find.byKey(const Key('search_clear_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_clear_recent_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('search_clear_recent_btn')));
      await tester.pumpAndSettle();
      expect(core.recentQueriesJson, '[]');
    });
  });
}
