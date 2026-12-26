import 'dart:ui' show ImageFilter;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/bridge/fira_nsfw_bridge_ext.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_sections.dart';
import 'package:fira_player/src/features/library/nsfw_pin_dialog.dart';
import 'package:fira_player/src/features/library/nsfw_vault_page.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeNsfwCoreService extends FiraCoreService
    with FiraLibraryBridgeHooks, FiraNsfwBridgeHooks {
  _FakeNsfwCoreService({
    this.config = const FiraNsfwPluginConfig(),
    this.throwOnGetConfig = false,
    this.validPin = '1234',
    List<FiraNsfwMediaItem>? items,
    this.facets = const FiraNsfwFacets(),
    Map<int, FiraNsfwItemMetadata>? itemMetadata,
  }) : items = List<FiraNsfwMediaItem>.from(items ?? const []),
       itemMetadata = Map<int, FiraNsfwItemMetadata>.from(
         itemMetadata ?? const {},
       );

  FiraNsfwPluginConfig config;
  bool throwOnGetConfig;
  String? validPin;
  final List<FiraNsfwMediaItem> items;
  FiraNsfwFacets facets;
  final Map<int, FiraNsfwItemMetadata> itemMetadata;

  int listNsfwMediaCalls = 0;
  int listNsfwFacetsCalls = 0;
  final List<FiraNsfwLibraryFilter> recordedFilters = [];
  final List<String?> setPinCalls = [];
  final List<String> verifyPinCalls = [];
  final List<int> croppedItemIds = [];
  final List<(int, bool)> setItemNsfwCalls = [];

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => null;

  @override
  Future<void> setSetting(String key, String value) async {}

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 200,
  }) async => const [];

  @override
  Future<List<FiraMediaItem>>? onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async => const [];

  @override
  Future<List<FiraGenreCount>>? onListGenres() async => const [];

  @override
  Future<FiraNsfwPluginConfig>? onGetNsfwPluginConfig() async {
    if (throwOnGetConfig) {
      throw StateError('config unavailable');
    }
    return config;
  }

  @override
  Future<bool>? onSetNsfwVaultPin(String? pin) async {
    setPinCalls.add(pin);
    validPin = pin;
    config = config.copyWith(hasVaultPin: pin != null && pin.isNotEmpty);
    return config.hasVaultPin;
  }

  @override
  Future<bool>? onVerifyNsfwVaultPin(String pin) async {
    verifyPinCalls.add(pin);
    return validPin != null && pin == validPin;
  }

  @override
  Future<List<FiraNsfwMediaItem>>? onListNsfwMedia(
    FiraNsfwLibraryFilter filter,
  ) async {
    listNsfwMediaCalls++;
    recordedFilters.add(filter);
    return items.where((entry) {
      if (filter.subtitledOnly && !entry.subtitledC) return false;
      if (filter.uncensoredOnly && !entry.uncensoredU) return false;
      if (filter.kind != null &&
          entry.subkind.toLowerCase() != filter.kind!.toLowerCase()) {
        return false;
      }
      if (filter.actor != null && !entry.actors.contains(filter.actor)) {
        return false;
      }
      if (filter.studio != null && entry.studioName != filter.studio) {
        return false;
      }
      if (filter.series != null && entry.seriesName != filter.series) {
        return false;
      }
      if (filter.query != null && filter.query!.trim().isNotEmpty) {
        final q = filter.query!.trim().toLowerCase();
        final hay =
            '${entry.releaseCode ?? ''} ${entry.item.title}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).toList(growable: false);
  }

  @override
  Future<FiraNsfwFacets>? onListNsfwFacets() async {
    listNsfwFacetsCalls++;
    return facets;
  }

  @override
  Future<FiraNsfwItemMetadata?>? onGetNsfwItemMetadata(int itemId) async =>
      itemMetadata[itemId];

  @override
  Future<void>? onSetItemNsfw(int itemId, bool isNsfw) async {
    setItemNsfwCalls.add((itemId, isNsfw));
    if (!isNsfw) {
      items.removeWhere((e) => e.item.id == itemId);
    }
  }

  @override
  Future<String>? onCropNsfwPosterFromFanart(
    int itemId, {
    double? widthRatio,
  }) async {
    croppedItemIds.add(itemId);
    return '/tmp/cropped_$itemId.webp';
  }
}

FiraNsfwMediaItem _sampleVaultItem({
  required int id,
  required String title,
  String? releaseCode,
  String? studioName,
  String? seriesName,
  String subkind = 'jav',
  bool subtitledC = false,
  bool uncensoredU = false,
  List<String> actors = const [],
}) => FiraNsfwMediaItem(
  item: FiraMediaItem(
    id: id,
    uid: 'vault-$id',
    kind: 'movie',
    title: title,
    year: 2025,
    durationMs: 3600000,
    positionMs: 0,
    isWatched: false,
    isFavorite: false,
    childCount: 0,
  ),
  releaseCode: releaseCode,
  studioName: studioName,
  seriesName: seriesName,
  subkind: subkind,
  subtitledC: subtitledC,
  uncensoredU: uncensoredU,
  actors: actors,
);

Widget _wrapWithCore(
  Widget child, {
  required _FakeNsfwCoreService core,
  Locale locale = const Locale('en'),
  Size? mediaSize,
}) {
  Widget app = MaterialApp(
    locale: locale,
    theme: firaDarkTheme(),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
  if (mediaSize != null) {
    app = MediaQuery(data: MediaQueryData(size: mediaSize), child: app);
  }
  return ProviderScope(
    key: ValueKey(core),
    overrides: [firaCoreProvider.overrideWithValue(core)],
    child: app,
  );
}

void main() {
  group('NsfwVaultPage — Disabled, Lock & Lifecycle', () {
    testWidgets(
      'disabled plugin renders empty state and queries zero NSFW data',
      (tester) async {
        final core = _FakeNsfwCoreService(
          config: const FiraNsfwPluginConfig(enabled: false),
          items: [_sampleVaultItem(id: 1, title: 'Secret', releaseCode: 'ABC-123')],
        );

        await tester.pumpWidget(_wrapWithCore(const NsfwVaultPage(), core: core));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_vault_disabled_view')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsNothing);
        expect(find.text('Secret'), findsNothing);
        expect(core.listNsfwMediaCalls, 0);
        expect(core.listNsfwFacetsCalls, 0);
      },
    );

    testWidgets(
      'starts locked when enabled, unlocks in-session without PIN, quick-locks, and auto-locks on background lifecycle',
      (tester) async {
        final core = _FakeNsfwCoreService(
          config: const FiraNsfwPluginConfig(
            enabled: true,
            hasVaultPin: false,
            blurThumbnails: true,
          ),
          items: [
            _sampleVaultItem(
              id: 10,
              title: 'Midnight Studio Cut',
              releaseCode: 'ABC-123',
              studioName: 'NorthStar',
              subtitledC: true,
              uncensoredU: true,
              actors: const ['Aoi'],
            ),
          ],
          facets: const FiraNsfwFacets(
            totalItems: 1,
            subtitledCount: 1,
            uncensoredCount: 1,
            actors: [FiraNsfwFacetCount(name: 'Aoi', count: 1)],
          ),
        );

        await tester.pumpWidget(_wrapWithCore(const NsfwVaultPage(), core: core));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);
        expect(core.listNsfwMediaCalls, 0);
        expect(core.listNsfwFacetsCalls, 0);

        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_vault_grid')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(FiraMetaTag),
            matching: find.text('ABC-123'),
          ),
          findsOneWidget,
        );
        expect(find.text('-C'), findsOneWidget);
        expect(find.text('-U'), findsOneWidget);
        expect(core.listNsfwMediaCalls, 1);
        expect(core.listNsfwFacetsCalls, 1);

        // Quick Lock button returns to locked view immediately.
        await tester.tap(find.byKey(const Key('nsfw_vault_lock_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);
        expect(find.text('ABC-123'), findsNothing);

        // Unlock again and verify auto-lock on AppLifecycleState.paused.
        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_vault_grid')), findsOneWidget);

        // Simulate valid Flutter background lifecycle (inactive -> hidden -> paused)
        // and return (hidden -> inactive -> resumed) -> vault must auto-lock!
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);

        // Unlock again and verify auto-lock on AppLifecycleState.hidden alone.
        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_vault_grid')), findsOneWidget);

        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);
      },
    );
  });

  group('NsfwPinDialog — Unlock & Set/Change PIN', () {
    testWidgets(
      'prompts PIN when hasVaultPin is true, rejects wrong PIN, and unlocks on valid PIN',
      (tester) async {
        final core = _FakeNsfwCoreService(
          config: const FiraNsfwPluginConfig(
            enabled: true,
            hasVaultPin: true,
          ),
          validPin: '4321',
          items: [
            _sampleVaultItem(id: 21, title: 'Locked Item', releaseCode: 'XYZ-009'),
          ],
        );

        await tester.pumpWidget(_wrapWithCore(const NsfwVaultPage(), core: core));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_pin_input')), findsOneWidget);

        // Wrong PIN shows error and keeps vault locked.
        await tester.enterText(find.byKey(const Key('nsfw_pin_input')), '0000');
        await tester.tap(find.byKey(const Key('nsfw_pin_submit_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_pin_error')), findsOneWidget);
        expect(core.verifyPinCalls, ['0000']);
        expect(core.listNsfwMediaCalls, 0);

        // Correct PIN closes dialog and unlocks vault.
        await tester.enterText(find.byKey(const Key('nsfw_pin_input')), '4321');
        await tester.tap(find.byKey(const Key('nsfw_pin_submit_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('nsfw_pin_input')), findsNothing);
        expect(find.byKey(const Key('nsfw_vault_grid')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(FiraMetaTag),
            matching: find.text('XYZ-009'),
          ),
          findsOneWidget,
        );
        expect(core.verifyPinCalls, ['0000', '4321']);
      },
    );

    testWidgets(
      'setPin mode validates min length & confirmation, saves PIN, and supports clearing PIN',
      (tester) async {
        final core = _FakeNsfwCoreService(
          config: const FiraNsfwPluginConfig(enabled: true, hasVaultPin: true),
        );

        await tester.pumpWidget(
          _wrapWithCore(
            const Scaffold(
              body: NsfwPinDialog(
                mode: NsfwPinDialogMode.setPin,
                hasExistingPin: true,
              ),
            ),
            core: core,
          ),
        );
        await tester.pumpAndSettle();

        // Too short
        await tester.enterText(find.byKey(const Key('nsfw_pin_input')), '12');
        await tester.tap(find.byKey(const Key('nsfw_pin_submit_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_pin_error')), findsOneWidget);

        // Mismatch
        await tester.enterText(find.byKey(const Key('nsfw_pin_input')), '2468');
        await tester.enterText(find.byKey(const Key('nsfw_pin_confirm_input')), '2469');
        await tester.tap(find.byKey(const Key('nsfw_pin_submit_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_pin_error')), findsOneWidget);
        expect(core.setPinCalls, isEmpty);

        // Valid match
        await tester.enterText(find.byKey(const Key('nsfw_pin_confirm_input')), '2468');
        await tester.tap(find.byKey(const Key('nsfw_pin_submit_btn')));
        await tester.pumpAndSettle();
        expect(core.setPinCalls, ['2468']);

        // Removing an existing PIN calls setNsfwVaultPin(null)
        final clearCore = _FakeNsfwCoreService(
          config: const FiraNsfwPluginConfig(enabled: true, hasVaultPin: true),
        );
        await tester.pumpWidget(
          _wrapWithCore(
            const Scaffold(
              body: NsfwPinDialog(
                mode: NsfwPinDialogMode.setPin,
                hasExistingPin: true,
              ),
            ),
            core: clearCore,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nsfw_pin_clear_btn')));
        await tester.pumpAndSettle();
        expect(clearCore.setPinCalls, [null]);
      },
    );
  });

  group('NsfwVaultPage — Blur, Search, Facets & Card Actions', () {
    testWidgets(
      'toggles ImageFilter.blur(16, 16), filters by search/chips/facets, and executes crop & remove actions',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final core = _FakeNsfwCoreService(
          config: const FiraNsfwPluginConfig(
            enabled: true,
            hasVaultPin: false,
            blurThumbnails: true,
          ),
          items: [
            _sampleVaultItem(
              id: 101,
              title: 'Crimson Night',
              releaseCode: 'ABC-123',
              studioName: 'StudioAlpha',
              seriesName: 'Midnight',
              subtitledC: true,
              actors: const ['Yui'],
            ),
            _sampleVaultItem(
              id: 102,
              title: 'Neon OVA',
              releaseCode: 'OVA-001',
              studioName: 'StudioBeta',
              seriesName: 'Cyber',
              subkind: 'ova',
              uncensoredU: true,
              actors: const ['Ren'],
            ),
          ],
          facets: const FiraNsfwFacets(
            totalItems: 2,
            subtitledCount: 1,
            uncensoredCount: 1,
            ovaCount: 1,
            actors: [
              FiraNsfwFacetCount(name: 'Yui', count: 1),
              FiraNsfwFacetCount(name: 'Ren', count: 1),
            ],
            studios: [
              FiraNsfwFacetCount(name: 'StudioAlpha', count: 1),
              FiraNsfwFacetCount(name: 'StudioBeta', count: 1),
            ],
            series: [
              FiraNsfwFacetCount(name: 'Midnight', count: 1),
              FiraNsfwFacetCount(name: 'Cyber', count: 1),
            ],
          ),
        );

        await tester.pumpWidget(_wrapWithCore(const NsfwVaultPage(), core: core));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nsfw_vault_unlock_btn')));
        await tester.pumpAndSettle();

        // Blur active by default (downscaled GPU blur: sigmaX: 7, sigmaY: 7)
        final blurredLayer = tester.widget<ImageFiltered>(
          find.byKey(const Key('nsfw_vault_blur_layer_101')),
        );
        expect(
          blurredLayer.imageFilter,
          ImageFilter.blur(sigmaX: 7, sigmaY: 7),
        );

        // Toggle blur off
        await tester.tap(find.byKey(const Key('nsfw_vault_blur_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_vault_blur_layer_101')), findsNothing);

        // Filter by Subtitled (-C)
        await tester.tap(find.byKey(const Key('nsfw_filter_subtitled')));
        await tester.pumpAndSettle();
        expect(core.recordedFilters.last.subtitledOnly, isTrue);
        expect(find.byKey(const Key('nsfw_vault_card_101')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_vault_card_102')), findsNothing);

        // Reset via All chip
        await tester.tap(find.byKey(const Key('nsfw_filter_all')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('nsfw_vault_card_102')), findsOneWidget);

        // Filter by OVA & Uncensored
        await tester.tap(find.byKey(const Key('nsfw_filter_ova')));
        await tester.pumpAndSettle();
        expect(core.recordedFilters.last.kind, 'ova');
        expect(find.byKey(const Key('nsfw_vault_card_102')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_vault_card_101')), findsNothing);

        // Reset, then tap Performer / Studio / Series facet pills
        await tester.tap(find.byKey(const Key('nsfw_filter_all')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('nsfw_actor_pill_Yui')));
        await tester.pumpAndSettle();
        expect(core.recordedFilters.last.actor, 'Yui');

        await tester.tap(find.byKey(const Key('nsfw_studio_pill_StudioAlpha')));
        await tester.pumpAndSettle();
        expect(core.recordedFilters.last.studio, 'StudioAlpha');

        await tester.tap(find.byKey(const Key('nsfw_series_pill_Midnight')));
        await tester.pumpAndSettle();
        expect(core.recordedFilters.last.series, 'Midnight');

        // Release code search
        await tester.tap(find.byKey(const Key('nsfw_filter_all')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('nsfw_vault_search_input')),
          'ABC-123',
        );
        await tester.pumpAndSettle();
        expect(core.recordedFilters.last.query, 'ABC-123');
        expect(find.byKey(const Key('nsfw_vault_card_101')), findsOneWidget);
        expect(find.byKey(const Key('nsfw_vault_card_102')), findsNothing);

        // Card menu -> Crop Cover (2:3)
        await tester.tap(find.byKey(const Key('nsfw_vault_card_menu_101')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nsfw_action_crop_cover_101')));
        await tester.pumpAndSettle();
        expect(core.croppedItemIds, [101]);

        // Card menu -> Move out of Private Vault
        await tester.tap(find.byKey(const Key('nsfw_vault_card_menu_101')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('nsfw_action_remove_vault_101')));
        await tester.pumpAndSettle();
        expect(core.setItemNsfwCalls, [(101, false)]);
        expect(find.byKey(const Key('nsfw_vault_card_101')), findsNothing);
      },
    );
  });

  group('LibraryPage — Gated Private Vault Entry', () {
    testWidgets(
      'hides Private Vault entry when disabled or on config error, shows when enabled (wide & compact)',
      (tester) async {
        // 1. Desktop wide viewport with plugin disabled -> hidden
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final disabledCore = _FakeNsfwCoreService(
          config: const FiraNsfwPluginConfig(enabled: false),
        );
        await tester.pumpWidget(
          _wrapWithCore(
            Scaffold(body: LibraryPage(onOpenSources: () {})),
            core: disabledCore,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_tool_nsfw_vault')), findsNothing);

        // 2. Config error gracefully defaults to hidden
        final errorCore = _FakeNsfwCoreService(throwOnGetConfig: true);
        await tester.pumpWidget(
          _wrapWithCore(
            Scaffold(body: LibraryPage(onOpenSources: () {})),
            core: errorCore,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_tool_nsfw_vault')), findsNothing);

        // 3. Enabled on wide desktop -> inside unified Tools overflow menu & opens NsfwVaultPage
        final enabledCore = _FakeNsfwCoreService(
          config: const FiraNsfwPluginConfig(enabled: true),
        );
        await tester.pumpWidget(
          _wrapWithCore(
            Scaffold(body: LibraryPage(onOpenSources: () {})),
            core: enabledCore,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('library_tools_overflow_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_tool_nsfw_vault')), findsOneWidget);

        await tester.tap(find.byKey(const Key('library_tool_nsfw_vault')));
        await tester.pumpAndSettle();
        expect(find.byType(NsfwVaultPage), findsOneWidget);
        expect(find.byKey(const Key('nsfw_vault_locked_view')), findsOneWidget);

        // 4. Compact mobile viewport -> inside Tools overflow menu ONLY when enabled
        tester.view.physicalSize = const Size(480, 800);
        final compactEnabledCore = _FakeNsfwCoreService(
          config: const FiraNsfwPluginConfig(enabled: true),
        );
        await tester.pumpWidget(
          _wrapWithCore(
            Scaffold(body: LibraryPage(onOpenSources: () {})),
            core: compactEnabledCore,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('library_tools_overflow_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('library_tool_nsfw_vault')), findsOneWidget);
      },
    );
  });

  group('MediaDetailSections — Calm Monochrome Metadata & Crop Cover', () {
    testWidgets(
      'hides strip when no metadata, renders monochrome FiraMetaTags and crops cover when metadata exists',
      (tester) async {
        final emptyCore = _FakeNsfwCoreService();
        const item = FiraMediaItem(
          id: 55,
          uid: 'item-55',
          kind: 'movie',
          title: 'Local NAS Movie',
          durationMs: 3600000,
          positionMs: 0,
          isWatched: false,
          isFavorite: false,
          childCount: 0,
        );
        const detail = FiraMediaDetail(
          summary: item,
          container: 'mp4',
          fileSize: 2048,
        );

        await tester.pumpWidget(
          _wrapWithCore(
            const Scaffold(
              body: SingleChildScrollView(
                child: MediaDetailStreamsSection(detail: detail),
              ),
            ),
            core: emptyCore,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('detail_nsfw_metadata_card')), findsNothing);

        final metaCore = _FakeNsfwCoreService(
          itemMetadata: const {
            55: FiraNsfwItemMetadata(
              itemId: 55,
              isNsfw: true,
              releaseCode: 'SSIS-888',
              studioName: 'S1',
              maker: 'S1-Maker',
              seriesName: 'Collector Series',
              subtitledC: true,
              uncensoredU: true,
              actors: ['Mina'],
            ),
          },
        );
        await tester.pumpWidget(
          _wrapWithCore(
            const Scaffold(
              body: SingleChildScrollView(
                child: MediaDetailStreamsSection(detail: detail),
              ),
            ),
            core: metaCore,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('detail_nsfw_metadata_card')), findsOneWidget);
        expect(find.text('SSIS-888'), findsOneWidget);
        expect(find.text('-C Subtitled'), findsOneWidget);
        expect(find.text('-U Uncensored'), findsOneWidget);
        expect(find.text('Studio · S1'), findsOneWidget);
        expect(find.text('Maker · S1-Maker'), findsOneWidget);
        expect(find.text('Series · Collector Series'), findsOneWidget);

        // Verify all FiraMetaTag widgets inside the metadata card are calm monochrome neutral.
        final metaTags = tester.widgetList<FiraMetaTag>(
          find.descendant(
            of: find.byKey(const Key('detail_nsfw_metadata_card')),
            matching: find.byType(FiraMetaTag),
          ),
        );
        expect(metaTags, isNotEmpty);
        for (final tag in metaTags) {
          expect(tag.tone, FiraMetaTagTone.neutral);
        }

        // Crop Landscape Cover (2:3) action invokes bridge.
        await tester.tap(find.byKey(const Key('detail_crop_cover_btn')));
        await tester.pumpAndSettle();
        expect(metaCore.croppedItemIds, [55]);
      },
    );
  });
}
