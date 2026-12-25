import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_library_bridge_ext.dart';
import 'package:fira_player/src/features/anime/kazumi_models.dart';
import 'package:fira_player/src/features/anime/online_anime_cards.dart';
import 'package:fira_player/src/features/iptv/iptv_page.dart';
import 'package:fira_player/src/features/iptv/iptv_service.dart';
import 'package:fira_player/src/features/library/collections_page.dart';
import 'package:fira_player/src/features/library/downloads_page.dart';
import 'package:fira_player/src/features/library/library_page.dart';
import 'package:fira_player/src/features/library/media_detail_hero.dart';
import 'package:fira_player/src/features/library/poster_card.dart';
import 'package:fira_player/src/features/player/bluray_android_installer.dart';
import 'package:fira_player/src/features/player/bluray_runtime_types.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_online_subtitle_sheet.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _UxFakeCore extends FiraCoreService with FiraLibraryBridgeHooks {
  final Map<String, String> settings = {};
  final List<FiraCollectionSummary> collections = [
    const FiraCollectionSummary(
      id: 1,
      uid: 'col-1',
      name: 'Sci-Fi Classics',
      description: 'Best sci-fi films',
      isSmart: false,
      itemCount: 2,
      updatedAt: 100,
    ),
    const FiraCollectionSummary(
      id: 2,
      uid: 'col-2',
      name: 'Anime Watchlist',
      description: 'Top anime picks',
      isSmart: false,
      itemCount: 3,
      updatedAt: 200,
    ),
    const FiraCollectionSummary(
      id: 3,
      uid: 'col-3',
      name: '4K HDR Showcase',
      description: '',
      isSmart: true,
      itemCount: 4,
      updatedAt: 300,
    ),
  ];

  final List<FiraMediaItem> items = const [
    FiraMediaItem(
      id: 10,
      uid: 'mov-10',
      kind: 'movie',
      title: 'Interstellar',
      year: 2014,
      rating: 8.7,
      resolutionBadge: '4K',
      hdrBadge: 'HDR10',
      videoCodec: 'hevc',
      durationMs: 10140000,
      positionMs: 3600000,
      isWatched: false,
      isFavorite: true,
      childCount: 0,
    ),
    FiraMediaItem(
      id: 11,
      uid: 'mov-11',
      kind: 'movie',
      title: 'Blade Runner 2049',
      year: 2017,
      rating: 8.1,
      resolutionBadge: '4K',
      hdrBadge: 'DV',
      videoCodec: 'hevc',
      durationMs: 9840000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    ),
  ];

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<List<FiraCollectionSummary>> listCollections() async =>
      List.of(collections);

  @override
  Future<List<FiraMediaItem>> listCollectionItems(int collectionId) async =>
      List.of(items);

  @override
  Future<void> deleteCollection(int id) async {
    collections.removeWhere((c) => c.id == id);
  }

  @override
  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 50,
  }) async => const [];

  @override
  Future<List<FiraOfflineDownload>> offlineList() async => const [
    FiraOfflineDownload(
      itemId: 10,
      itemUid: 'mov-10',
      title: 'Interstellar',
      container: 'mkv',
      localPath: '/offline/10.mkv',
      status: 'completed',
      bytesDone: 2 * 1024 * 1024 * 1024,
      bytesTotal: 2 * 1024 * 1024 * 1024,
      updatedAt: 1000,
    ),
  ];

  @override
  Future<FiraOfflineStorage> offlineStorage() async => const FiraOfflineStorage(
    usedBytes: 2 * 1024 * 1024 * 1024,
    quotaMb: 20480,
    completedCount: 1,
    activeCount: 0,
  );

  @override
  Future<List<FiraGenreCount>> onListGenres() async => const [
    FiraGenreCount(id: 1, name: 'Sci-Fi', itemCount: 2),
  ];

  @override
  Future<List<FiraMediaItem>> onListItemsFiltered(
    FiraLibraryFilter filter,
  ) async => List.of(items);
}

Widget _wrapApp(
  Widget child, {
  FiraCoreService? core,
  bool disableAnimations = false,
  TargetPlatform platform = TargetPlatform.windows,
  Size? mediaSize,
}) {
  final app = MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: firaDarkTheme().copyWith(platform: platform),
    home: child,
  );

  Widget wrapped = disableAnimations || mediaSize != null
      ? MediaQuery(
          data: MediaQueryData(
            size: mediaSize ?? const Size(1280, 800),
            disableAnimations: disableAnimations,
          ),
          child: app,
        )
      : app;

  if (core != null) {
    wrapped = ProviderScope(
      overrides: [firaCoreProvider.overrideWithValue(core)],
      child: wrapped,
    );
  }
  return wrapped;
}

Uint8List _buildMinimalZip(Map<String, List<int>> files) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  void addU16(BytesBuilder b, int v) => b.add([v & 0xFF, (v >> 8) & 0xFF]);
  void addU32(BytesBuilder b, int v) => b.add([
    v & 0xFF,
    (v >> 8) & 0xFF,
    (v >> 16) & 0xFF,
    (v >> 24) & 0xFF,
  ]);

  var count = 0;
  for (final entry in files.entries) {
    final nameBytes = utf8.encode(entry.key);
    final plain = entry.value;
    final comp = ZLibEncoder(raw: true).convert(plain);
    final localOffset = out.length;

    addU32(out, 0x04034b50);
    addU16(out, 20);
    addU16(out, 0);
    addU16(out, 8);
    addU16(out, 0);
    addU16(out, 0);
    addU32(out, 0);
    addU32(out, comp.length);
    addU32(out, plain.length);
    addU16(out, nameBytes.length);
    addU16(out, 0);
    out.add(nameBytes);
    out.add(comp);

    addU32(central, 0x02014b50);
    addU16(central, 20);
    addU16(central, 20);
    addU16(central, 0);
    addU16(central, 8);
    addU16(central, 0);
    addU16(central, 0);
    addU32(central, 0);
    addU32(central, comp.length);
    addU32(central, plain.length);
    addU16(central, nameBytes.length);
    addU16(central, 0);
    addU16(central, 0);
    addU16(central, 0);
    addU16(central, 0);
    addU32(central, 0);
    addU32(central, localOffset);
    central.add(nameBytes);
    count++;
  }

  final cdOffset = out.length;
  final cdBytes = central.toBytes();
  out.add(cdBytes);
  addU32(out, 0x06054b50);
  addU16(out, 0);
  addU16(out, 0);
  addU16(out, count);
  addU16(out, count);
  addU32(out, cdBytes.length);
  addU32(out, cdOffset);
  addU16(out, 0);
  return out.toBytes();
}

void main() {
  group('PosterCard & MediaDetailEpisodeCard motion', () {
    const sampleItem = FiraMediaItem(
      id: 42,
      uid: 'mov-42',
      kind: 'movie',
      title: 'Dune: Part Two',
      year: 2024,
      rating: 8.8,
      resolutionBadge: '4K',
      hdrBadge: 'HDR10',
      durationMs: 100000,
      positionMs: 40000,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    );

    testWidgets('PosterCard animates on hover and respects disableAnimations', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 160,
                height: 280,
                child: PosterCard(item: sampleItem, onTap: () {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);

      await gesture.moveTo(tester.getCenter(find.byType(PosterCard)));
      await tester.pumpAndSettle();

      final scales = tester.widgetList<AnimatedScale>(find.byType(AnimatedScale));
      expect(scales.any((s) => s.scale > 1.0), isTrue);

      // Re-pump with disableAnimations=true: scale stays 1.0 and duration is zero.
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 160,
                height: 280,
                child: PosterCard(item: sampleItem, onTap: () {}),
              ),
            ),
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();
      final disabledScales = tester.widgetList<AnimatedScale>(
        find.byType(AnimatedScale),
      );
      expect(disabledScales.every((s) => s.duration == Duration.zero), isTrue);
    });

    testWidgets('MediaDetailEpisodeCard renders smooth progress & hover motion', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: MediaDetailEpisodeCard(
                  episode: sampleItem,
                  fallbackIndex: 1,
                  zh: false,
                  onTap: () => tapped = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      await tester.tap(find.byType(MediaDetailEpisodeCard));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });
  });

  group('LIB-09 Custom Collection Drag-to-Reorder & BUG-LIB-3', () {
    test('applySavedIdOrder sorts saved IDs first and preserves unseen items', () {
      final sorted = applySavedIdOrder<int>([1, 2, 3, 4], [3, 1], (v) => v);
      expect(sorted, [3, 1, 2, 4]);
    });

    testWidgets(
      'CollectionsPage renders ReorderableListView, persists order, and confirms delete',
      (tester) async {
        final core = _UxFakeCore();
        core.settings[kCollectionsOrderSettingKey] = jsonEncode([2, 1, 3]);

        await tester.pumpWidget(_wrapApp(const CollectionsPage(), core: core));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('collections_reorderable_list')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('collection_drag_handle_2')), findsOneWidget);

        // Saved order places 'Anime Watchlist' (id=2) above 'Sci-Fi Classics' (id=1).
        final y2 = tester.getTopLeft(find.text('Anime Watchlist')).dy;
        final y1 = tester.getTopLeft(find.text('Sci-Fi Classics')).dy;
        expect(y2, lessThan(y1));

        // Trigger programmatic reorder callback on ReorderableListView to verify persistence.
        final listView = tester.widget<ReorderableListView>(
          find.byKey(const Key('collections_reorderable_list')),
        );
        listView.onReorderItem!(0, 2);
        await tester.pumpAndSettle();
        expect(core.settings[kCollectionsOrderSettingKey], jsonEncode([1, 3, 2]));

        // BUG-LIB-3: delete asks confirmation dialog and respects Cancel vs Confirm.
        await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('collection_delete_confirm_dialog')),
          findsOneWidget,
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(core.collections.length, 3);

        await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('collection_delete_confirm_btn')));
        await tester.pumpAndSettle();
        expect(core.collections.length, 2);
      },
    );

    testWidgets('CollectionsPage compact 360px AppBar uses icon buttons without overflow', (
      tester,
    ) async {
      final core = _UxFakeCore();
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrapApp(const CollectionsPage(), core: core));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('collections_compact_new_manual_btn')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('collections_compact_new_smart_btn')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('CollectionDetailPage custom list toggles to reorder mode', (
      tester,
    ) async {
      final core = _UxFakeCore();
      await tester.pumpWidget(
        _wrapApp(
          CollectionDetailPage(collection: core.collections.first),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('collection_items_grid')), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('collection_detail_reorder_toggle')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('collection_items_reorderable_list')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('collection_item_drag_handle_10')),
        findsOneWidget,
      );
    });
  });

  group('BUG-LIB-1 & BUG-LIB-2 mobile 360px layout safety', () {
    testWidgets('DownloadsPage & LibraryPage render cleanly at 360px width', (
      tester,
    ) async {
      final core = _UxFakeCore();
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrapApp(const DownloadsPage(), core: core));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(body: LibraryPage(onOpenSources: () {})),
          core: core,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('Player OSD motion, Gesture HUD & BUG-PLY-3 / BUG-PLY-4', () {
    testWidgets('OsdAnimatedChrome slides & fades cleanly and respects disableAnimations', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: OsdAnimatedChrome(
              visible: false,
              hiddenOffset: Offset(0, -0.22),
              child: Text('Top OSD'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final slide = tester.widget<AnimatedSlide>(find.byType(AnimatedSlide));
      final opacity = tester.widget<AnimatedOpacity>(
        find.byType(AnimatedOpacity),
      );
      expect(slide.offset, const Offset(0, -0.22));
      expect(opacity.opacity, 0.0);

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: OsdAnimatedChrome(
              visible: true,
              hiddenOffset: Offset(0, -0.22),
              child: Text('Top OSD'),
            ),
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<AnimatedSlide>(find.byType(AnimatedSlide)).duration,
        Duration.zero,
      );
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        1.0,
      );
    });

    testWidgets('VideoPlayerAuxOverlays animates 2x speed & gesture HUD pills cleanly', (
      tester,
    ) async {
      final bufferingVN = ValueNotifier<bool>(false);
      final posVN = ValueNotifier<Duration>(const Duration(minutes: 2));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 45));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 5));
      final telVN = ValueNotifier<FiraLivePlaybackTelemetry>(
        const FiraLivePlaybackTelemetry(),
      );
      addTearDown(() {
        bufferingVN.dispose();
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
        telVN.dispose();
      });

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: VideoPlayerAuxOverlays(
              topPad: 0,
              target: const FiraPlaybackTarget(
                itemId: 1,
                itemUid: 'v1',
                title: 'Test',
                uri: '/tmp/test.mkv',
                viaProxy: false,
                container: 'mkv',
                sizeBytes: 1024,
                resumePositionMs: 0,
                durationMs: 100000,
              ),
              bufferingVN: bufferingVN,
              positionVN: posVN,
              durationVN: durVN,
              bufferVN: bufVN,
              timelineListenable: posVN,
              telemetryVN: telVN,
              locked: false,
              showLockHint: false,
              showStatsHud: false,
              speedBoostActive: true,
              boostSpeed: 2.0,
              speed: 1.0,
              volume: 80,
              brightness: 0.7,
              videoWidth: 1920,
              videoHeight: 1080,
              videoParams: const VideoParams(),
              activeTrack: const Track(),
              skipSegments: const [],
              queue: null,
              autoNextSecondsLeft: null,
              dragMode: FiraDragGestureMode.volume,
              seekOrigin: Duration.zero,
              onSkipTo: (_) {},
              onPlayNextEpisode: null,
              onCancelAutoNext: () {},
              onToggleStatsHud: () {},
              onUnlockScreen: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OsdAnimatedGestureHud), findsNWidgets(2));
      expect(find.text('2.0× Speed'), findsOneWidget);
      expect(find.text('80%'), findsOneWidget);
    });

    testWidgets('BUG-PLY-4: PlayerOnlineSubtitleSheet language Wrap has runSpacing', (
      tester,
    ) async {
      final core = _UxFakeCore();
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: PlayerOnlineSubtitleSheet(
              core: core,
              itemId: 0,
              initialTitle: 'Interstellar',
              autoSearch: false,
              onSubtitleReady: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final langWrap = tester.widget<Wrap>(
        find.byKey(const Key('online_subtitle_lang_wrap')),
      );
      expect(langWrap.runSpacing, greaterThan(0));
      expect(tester.takeException(), isNull);
    });

    test(
      'BUG-PLY-3: BlurayAndroidInstaller allows patched custom BD-J ZIP even when verifyPinnedJarHashes is true',
      () async {
        final tmp = Directory.systemTemp.createTempSync('fira_bdj_bug_ply3_');
        addTearDown(() {
          if (tmp.existsSync()) tmp.deleteSync(recursive: true);
        });

        final patchedZip = File('${tmp.path}/patched-android-bdj.zip')
          ..writeAsBytesSync(
            _buildMinimalZip({
              'libbluray-j2se-1.5.1.jar': utf8.encode('patched-android-j2se'),
              'libbluray-awt-j2se-1.5.1.jar': utf8.encode('patched-android-awt'),
            }),
          );
        final jreZip = File('${tmp.path}/android-jre.zip')
          ..writeAsBytesSync(
            _buildMinimalZip({
              'jre/lib/aarch64/server/libjvm.so': utf8.encode('fake-elf-jvm'),
              'jre/release': utf8.encode('JAVA_VERSION="21.0.5"\n'),
            }),
          );

        final runtimeDir = Directory('${tmp.path}/runtime')..createSync();
        final installer = BlurayAndroidInstaller();

        final res = await installer.install(
          settings: const BlurayMenuSettings(),
          fallbackRuntimeDir: runtimeDir,
          config: AndroidBdjInstallConfig(
            localBdjArchivePath: patchedZip.path,
            localJreArchivePath: jreZip.path,
            verifyPinnedJarHashes: true,
          ),
          isZh: false,
        );
        expect(res.hasJars, isTrue);
        expect(res.installedJ2seJarPath, isNotNull);
        expect(File(res.installedJ2seJarPath!).existsSync(), isTrue);
      },
    );
  });

  group('Anime & IPTV polished cards finite motion', () {
    testWidgets('BangumiScheduleSection & IptvPage settle cleanly with hover/epg', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: SingleChildScrollView(
              child: BangumiScheduleSection(
                calendarAsync: const AsyncData([
                  BangumiAiringItem(
                    id: 1,
                    title: 'Frieren',
                    weekday: 5,
                    score: 9.2,
                    episodeCount: 28,
                  ),
                ]),
                selectedWeekday: 5,
                onSelectWeekday: (_) {},
                onTapAnime: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Frieren'), findsOneWidget);

      final now = DateTime.utc(2026, 6, 1, 12, 30);
      const store = IptvStore(memoryOnly: true);
      final container = ProviderContainer(
        overrides: [iptvStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      await container
          .read(iptvStateProvider.notifier)
          .importM3uText(
            name: 'Demo',
            content:
                '#EXTM3U\n#EXTINF:-1 tvg-id="c1" group-title="Movies",Cinema HD\nhttp://127.0.0.1/live.m3u8\n',
          );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            theme: firaDarkTheme(),
            home: Scaffold(
              body: IptvPage(
                clock: () => now,
                autoPromptCommunitySources: false,
                onPlayChannel: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cinema HD'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
