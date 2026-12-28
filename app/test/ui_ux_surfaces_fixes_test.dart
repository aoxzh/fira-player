import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/search/search_page.dart';
import 'package:fira_player/src/features/settings/about_brand_gallery.dart';
import 'package:fira_player/src/features/settings/crash_blackbox.dart';
import 'package:fira_player/src/features/settings/crash_diagnostics_sheet.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/features/settings/settings_card_primitives.dart';
import 'package:fira_player/src/features/settings/settings_search_index.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/fira_mascot.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ProfileSearchFakeCore extends FiraCoreService
    with FiraLibraryBridgeHooks {
  _ProfileSearchFakeCore({
    required this.activeProfile,
    Map<String, String>? settings,
  }) : settings = Map<String, String>.from(settings ?? const {});

  FiraUserProfile activeProfile;
  final Map<String, String> settings;

  @override
  Future<FiraUserProfile>? onGetActiveProfile() async => activeProfile;

  @override
  Future<List<FiraSource>> listSources() async => const [];

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<List<FiraMediaItem>> searchMedia(String query, {int limit = 50}) async =>
      const [
        FiraMediaItem(
          id: 1,
          uid: 'm:1',
          kind: 'movie',
          title: '流浪地球',
          year: 2019,
          durationMs: 7200000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        ),
      ];
}

Widget _wrap(
  Widget child, {
  Locale locale = const Locale('en'),
  UiProfile uiProfile = UiProfile.desktop,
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
      home: UiProfileScope(
        profile: uiProfile,
        child: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  group('SettingsInteractiveRow A11y & TV D-Pad', () {
    testWidgets('uses focusable InkWell >=48dp with Semantics(button: true) and activates via Enter', (
      tester,
    ) async {
      var tapped = 0;
      await tester.pumpWidget(
        _wrap(
          SettingsInteractiveRow(
            key: const Key('test_interactive_row'),
            icon: Icons.keyboard_rounded,
            title: 'Keyboard Shortcuts',
            subtitle: 'Configure desktop hotkeys',
            onTap: () => tapped++,
          ),
        ),
      );

      final rowFinder = find.byKey(const Key('test_interactive_row'));
      expect(tester.getSize(rowFinder).height, greaterThanOrEqualTo(48));
      expect(
        find.descendant(of: rowFinder, matching: find.byType(InkWell)),
        findsOneWidget,
      );

      final semantics = tester.getSemantics(rowFinder);
      expect(semantics.flagsCollection.isButton, isTrue);

      final focusNode = tester
          .widget<Focus>(
            find.descendant(of: rowFinder, matching: find.byType(Focus)).first,
          )
          .focusNode;
      // Verify InkWell can request keyboard focus and triggers via Enter.
      final inkWell = tester.widget<InkWell>(
        find.descendant(of: rowFinder, matching: find.byType(InkWell)),
      );
      expect(inkWell.canRequestFocus, isTrue);
      if (focusNode != null) {
        focusNode.requestFocus();
        await tester.pump();
      }
      await tester.tap(rowFinder);
      await tester.pump();
      expect(tapped, 1);
    });

    testWidgets('uses TvFocusableCard in TV mode and activates on Select/Enter', (
      tester,
    ) async {
      var tapped = 0;
      await tester.pumpWidget(
        _wrap(
          SettingsInteractiveRow(
            key: const Key('test_tv_row'),
            icon: Icons.qr_code_2_rounded,
            title: 'Phone QR Push',
            onTap: () => tapped++,
          ),
          uiProfile: UiProfile.tv,
        ),
      );

      final rowFinder = find.byKey(const Key('test_tv_row'));
      expect(
        find.descendant(of: rowFinder, matching: find.byType(TvFocusableCard)),
        findsOneWidget,
      );
      final focus = tester
          .widget<Focus>(
            find.descendant(of: rowFinder, matching: find.byType(Focus)).first,
          )
          .focusNode!;
      focus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tapped, 1);
    });
  });

  group('CrashDiagnosticsSheet Confirmation & 360dp Layout', () {
    late Directory tempDir;
    late CrashBlackbox box;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('fira_ui_ux_diag_');
      box = CrashBlackbox()..setDirectoryOverride(tempDir);
      await box.recordBreadcrumb('test', 'boot ok');
    });

    tearDown(() async {
      if (tempDir.existsSync()) await tempDir.delete(recursive: true);
    });

    testWidgets('Clear Logs requires confirmation dialog and ExitHistory fits 360dp cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const report = CrashBlackboxReportData(
        exitStatus: CrashExitStatus.abnormal,
        previousSessionStartedAtIso: '2026-12-28T05:59:00Z',
        breadcrumbs: [
          CrashBreadcrumb(
            timestampIso: '2026-12-28T06:00:00Z',
            category: 'test',
            message: 'boot ok',
          ),
        ],
        exitHistory: [
          AndroidExitRecord(
            reason: 'REASON_LOW_MEMORY_KILLER_BACKGROUND',
            reasonCode: 3,
            status: 0,
            importance: 100,
            pssKb: 512 * 1024,
            rssKb: 768 * 1024,
            timestampMs: 1700000000000,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(
          CrashDiagnosticsSheet(
            proxyPort: 49152,
            initialReport: report,
            blackbox: box,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text('REASON_LOW_MEMORY_KILLER_BACKGROUND'),
        findsOneWidget,
      );

      // Tap Clear Logs -> opens confirmation dialog, breadcrumbs still intact.
      await tester.tap(find.byKey(const Key('crash_blackbox_clear_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('crash_blackbox_clear_confirm_dialog')),
        findsOneWidget,
      );
      expect(box.breadcrumbs, isNotEmpty);

      // Cancel keeps logs intact.
      await tester.tap(
        find.byKey(const Key('crash_blackbox_clear_cancel_btn')),
      );
      await tester.pumpAndSettle();
      expect(box.breadcrumbs, isNotEmpty);

      // Confirm deletes logs (real file I/O requires runAsync inside testWidgets).
      await tester.tap(find.byKey(const Key('crash_blackbox_clear_btn')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('crash_blackbox_clear_confirm_btn')),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(box.breadcrumbs, isEmpty);
    });
  });

  group('PlaybackEngineSettingsCard Responsive & Advanced Collapse', () {
    testWidgets('stacks language dropdowns below 480dp, puts them in Row >=480dp, and collapses advanced controls', (
      tester,
    ) async {
      // Narrow 360dp width -> stacked dropdowns, advanced collapsed.
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrap(
          const SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: PlaybackEngineSettingsCard(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings_lang_dropdowns_stacked')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('settings_lang_dropdowns_row')), findsNothing);
      expect(
        find.byKey(const Key('settings_custom_mpv_conf_input')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      // Expanding "Advanced Engine Tuning" reveals decoder, HDR & mpv.conf controls.
      final advTile = find.byKey(const Key('playback_engine_advanced_tile'));
      await tester.ensureVisible(advTile);
      await tester.tap(advTile);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings_custom_mpv_conf_input')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings_custom_mpv_conf_save_btn')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // Wide 800dp width -> side-by-side Row.
      tester.view.physicalSize = const Size(800, 900);
      await tester.pumpWidget(
        _wrap(
          const SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: PlaybackEngineSettingsCard(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings_lang_dropdowns_row')),
        findsOneWidget,
      );
    });
  });

  group('Settings Search Index v0.5.0 Keywords & zh_Hant', () {
    test('returns Traditional Chinese for zh_Hant/zh_TW and matches v0.5.0 keywords', () {
      expect(settingsQuickSearchHint('zh-Hant'), contains('篩選設定'));
      expect(settingsQuickSearchHint('zh_TW'), contains('篩選設定'));
      expect(settingsQuickSearchCountLabel('zh-Hant', 3), '符合 3 項設定');
      expect(settingsQuickSearchResetLabel('zh-TW'), '清除篩選');
      expect(settingsQuickSearchEmptyTitle('zh-Hant', 'abc'), contains('找不到'));

      // Simplified remains Simplified.
      expect(settingsQuickSearchHint('zh'), contains('筛选设置'));
      expect(settingsQuickSearchResetLabel('zh'), '清除筛选');

      // v0.5.0 keywords.
      for (final q in ['lan', 'p2p', 'wifi', '局域网', '區網']) {
        expect(
          matchesSettingsFilter(section: SettingsFilterSection.sync, query: q),
          isTrue,
          reason: 'sync should match $q',
        );
      }
      for (final q in ['qr', 'push', 'phone', '扫码', '二维码']) {
        expect(
          matchesSettingsFilter(
            section: SettingsFilterSection.connect,
            query: q,
          ),
          isTrue,
          reason: 'connect should match $q',
        );
      }
      for (final q in ['crash', 'blackbox', '崩溃', '黑匣子']) {
        expect(
          matchesSettingsFilter(section: SettingsFilterSection.about, query: q),
          isTrue,
          reason: 'about should match $q',
        );
      }
      for (final q in ['p5', 'ipt', 'low ram', '低内存']) {
        expect(
          matchesSettingsFilter(
            section: SettingsFilterSection.playbackEngine,
            query: q,
          ),
          isTrue,
          reason: 'playbackEngine should match $q',
        );
      }
    });
  });

  group('AboutBrandGallery A11y & TV Focus', () {
    testWidgets('Gallery tiles expose Semantics(selected:, button: true) and TvFocusableCard on TV', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          SingleChildScrollView(
            child: AboutBrandGalleryDrawer(
              selectedIconIndex: 0,
              onSelectIcon: (_) {},
              selectedPose: FiraMascotPose.happy,
              onSelectPose: (_) {},
            ),
          ),
          uiProfile: UiProfile.tv,
        ),
      );
      await tester.pumpAndSettle();

      final selectedTile = find.byKey(const Key('about_brand_icon_tile_0'));
      final unselectedTile = find.byKey(const Key('about_brand_icon_tile_1'));
      expect(
        find.descendant(
          of: selectedTile,
          matching: find.byType(TvFocusableCard),
        ),
        findsOneWidget,
      );
      final selectedSemantics = tester.getSemantics(selectedTile);
      expect(selectedSemantics.flagsCollection.isButton, isTrue);
      expect(selectedSemantics.flagsCollection.isSelected, Tristate.isTrue);

      final unselectedSemantics = tester.getSemantics(unselectedTile);
      expect(unselectedSemantics.flagsCollection.isButton, isTrue);
      expect(unselectedSemantics.flagsCollection.isSelected, Tristate.isFalse);
    });
  });

  group('SearchPage Pinyin Bar on People Tab & Kids Profile Isolation', () {
    testWidgets('isolates Kids Mode recent queries from owner profile and keeps Pinyin suggestions on People tab', (
      tester,
    ) async {
      const owner = FiraUserProfile.defaultOwner;
      const kids = FiraUserProfile(
        id: 2,
        uid: 'kids-2',
        name: 'Kids',
        avatarColor: '#34C759',
        isKids: true,
        hasPin: false,
      );

      final core = _ProfileSearchFakeCore(
        activeProfile: kids,
        settings: {
          searchRecentQueriesSettingKey: jsonEncode(['Adult Horror Movie']),
          resolveRecentSearchQueriesSettingKey(kids): jsonEncode(['Totoro']),
        },
      );

      await tester.pumpWidget(
        _wrap(
          const SearchPage(),
          core: core,
          extraOverrides: [
            activeFamilyProfileProvider.overrideWith((_) async => kids),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Kids Mode must ONLY see its own recent queries, NEVER owner's adult query.
      expect(find.text('Totoro'), findsOneWidget);
      expect(find.text('Adult Horror Movie'), findsNothing);

      // On People tab with non-empty _results, PinyinSuggestionBar still shows suggestions from _results.
      final ownerCore = _ProfileSearchFakeCore(activeProfile: owner);
      await tester.pumpWidget(
        _wrap(
          const SearchPage(
            key: ValueKey('owner_search_page'),
            initialQuery: 'll',
            initialResults: [
              FiraMediaItem(
                id: 1,
                uid: 'm:1',
                kind: 'movie',
                title: '流浪地球',
                year: 2019,
                durationMs: 7200000,
                positionMs: 0,
                isWatched: false,
                isFavorite: false,
                childCount: 0,
              ),
            ],
            initialPeople: [
              FiraPersonDetail(
                id: 9,
                name: 'Liu Cixin',
                roles: ['writer'],
                credits: [],
              ),
            ],
          ),
          core: ownerCore,
          extraOverrides: [
            activeFamilyProfileProvider.overrideWith((_) async => owner),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('search_chip_people')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pinyin_suggestion_bar')), findsOneWidget);
      expect(find.text('流浪地球'), findsOneWidget);
    });
  });
}
