import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/bridge/fira_media_extra_metadata.dart';
import 'package:fira_player/src/features/library/edit_metadata_dialog.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/media_detail_season_header.dart';
import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_osd_hover_region.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_unified_drawer.dart';
import 'package:fira_player/src/features/player/series_skip_preferences.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/sources/network_source_dialog.dart';
import 'package:fira_player/src/features/sources/source_item_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _FakePlayerStream extends Fake implements PlayerStream {
  final trackController = StreamController<Track>.broadcast();
  final tracksController = StreamController<Tracks>.broadcast();

  @override
  Stream<Track> get track => trackController.stream;

  @override
  Stream<Tracks> get tracks => tracksController.stream;

  Future<void> close() async {
    await trackController.close();
    await tracksController.close();
  }
}

class _FakeStreamPlayer extends Fake implements Player {
  _FakeStreamPlayer(this._stream);

  final _FakePlayerStream _stream;

  @override
  PlayerStream get stream => _stream;

  @override
  PlatformPlayer? get platform => null;
}

Widget _wrapApp(Widget child, {List<dynamic> overrides = const []}) {
  final app = MaterialApp(
    theme: firaDarkTheme(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    locale: const Locale('en'),
    home: child,
  );
  if (overrides.isEmpty) return ProviderScope(child: app);
  return ProviderScope(overrides: overrides.cast(), child: app);
}

void main() {
  group('1. Desktop arrow shortcuts with OSD visible', () {
    KeyEventResult dispatchArrow(
      LogicalKeyboardKey key, {
      required bool osdVisible,
      required bool enableOsdArrowFocusTraversal,
      ValueChanged<Duration>? onSeek,
      ValueChanged<double>? onVol,
      VoidCallback? onOsdInteraction,
    }) {
      return dispatchPlayerKeyShortcut(
        KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.arrowRight,
          logicalKey: key,
          timeStamp: Duration.zero,
        ),
        locked: false,
        osdVisible: osdVisible,
        enableOsdArrowFocusTraversal: enableOsdArrowFocusTraversal,
        onToggleStatsHud: () {},
        onToggleLock: () {},
        onExit: () {},
        onRevealLockHint: () {},
        onPlayOrPause: () {},
        onSeekRelative: onSeek ?? (_) {},
        onVolumeDelta: onVol ?? (_) {},
        onToggleMute: () {},
        onToggleDanmaku: () {},
        onSkipActiveSegment: () {},
        onNextEpisode: () {},
        onPreviousEpisode: () {},
        onCaptureScreenshot: () {},
        onStepSpeed: (_) {},
        onStepFrame: (_) {},
        onOsdInteraction: onOsdInteraction,
      );
    }

    test('desktop mode (enableOsdArrowFocusTraversal: false) seeks & changes volume even when OSD is visible', () {
      final seeks = <Duration>[];
      final vols = <double>[];

      expect(
        dispatchArrow(
          LogicalKeyboardKey.arrowRight,
          osdVisible: true,
          enableOsdArrowFocusTraversal: false,
          onSeek: seeks.add,
        ),
        KeyEventResult.handled,
      );
      expect(
        dispatchArrow(
          LogicalKeyboardKey.arrowLeft,
          osdVisible: true,
          enableOsdArrowFocusTraversal: false,
          onSeek: seeks.add,
        ),
        KeyEventResult.handled,
      );
      expect(
        dispatchArrow(
          LogicalKeyboardKey.arrowUp,
          osdVisible: true,
          enableOsdArrowFocusTraversal: false,
          onVol: vols.add,
        ),
        KeyEventResult.handled,
      );
      expect(
        dispatchArrow(
          LogicalKeyboardKey.arrowDown,
          osdVisible: true,
          enableOsdArrowFocusTraversal: false,
          onVol: vols.add,
        ),
        KeyEventResult.handled,
      );

      expect(seeks, [const Duration(seconds: 10), const Duration(seconds: -10)]);
      expect(vols, [5.0, -5.0]);
    });

    test('TV mode (enableOsdArrowFocusTraversal: true) yields arrows to Focus traversal when OSD is visible', () {
      var seeked = false;
      var interactions = 0;
      expect(
        dispatchArrow(
          LogicalKeyboardKey.arrowRight,
          osdVisible: true,
          enableOsdArrowFocusTraversal: true,
          onSeek: (_) => seeked = true,
          onOsdInteraction: () => interactions++,
        ),
        KeyEventResult.ignored,
      );
      expect(seeked, isFalse);
      expect(interactions, 1);
    });
  });

  group('2. Unified Cinema Drawer async subtitle selection & live track updates', () {
    testWidgets('updates checkmark after async subtitle selection and refreshes on live tracks stream', (
      tester,
    ) async {
      final fakeStream = _FakePlayerStream();
      final fakePlayer = _FakeStreamPlayer(fakeStream);
      final sleepTimer = PlayerSleepTimerController(onTriggerPause: () {});
      addTearDown(() async {
        sleepTimer.dispose();
        await fakeStream.close();
      });

      final subEn = SubtitleTrack('1', 'English Sub', 'en');
      final subJa = SubtitleTrack('2', 'Japanese Sub', 'ja');
      var tracks = Tracks(subtitle: [SubtitleTrack.no(), subEn, subJa]);
      var activeTrack = Track(subtitle: subEn);
      final selectCompleter = Completer<void>();

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => FilledButton(
                onPressed: () => showPlayerUnifiedDrawer(
                  ctx,
                  player: fakePlayer,
                  initialTab: PlayerDrawerTab.subtitles,
                  getSpeed: () => 1.0,
                  speedSteps: const [1.0, 1.5],
                  getAbRepeat: () => const PlayerAbRepeatState(),
                  sleepTimer: sleepTimer,
                  getSeriesSkip: () => const SeriesSkipPreference(),
                  getVideoZoom: () => 1.0,
                  getVideoFit: () => FiraVideoFit.contain,
                  getShaderPreset: () => FiraShaderPreset.off,
                  getShaderOnlySub4k: () => true,
                  getVideoEq: () => const FiraVideoEqState(),
                  getTracks: () => tracks,
                  getActiveTrack: () => activeTrack,
                  externalSubtitles: const [],
                  getAudioDelaySec: () => 0.0,
                  getSubDelaySec: () => 0.0,
                  getAudioEnhance: () => const PlayerAudioEnhanceState(),
                  onSelectSpeed: (_) {},
                  onSetPointA: () {},
                  onSetPointB: () {},
                  onClearAb: () {},
                  onSeriesSkipChanged: (_) {},
                  onVideoZoomChanged: (_) {},
                  onVideoFitChanged: (_) {},
                  onShaderPresetChanged: (_) {},
                  onShaderOnlySub4kChanged: (_) {},
                  onSelectAudioTrack: (_) {},
                  onAudioDelayChanged: (_) {},
                  onAudioEnhanceChanged: (_) {},
                  onSelectSubtitleTrack: (t) async {
                    await selectCompleter.future;
                    activeTrack = activeTrack.copyWith(subtitle: t);
                  },
                  onSubDelayChanged: (_) {},
                  onEngineApplied: () {},
                ),
                child: const Text('Open Drawer'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Drawer'));
      await tester.pumpAndSettle();

      // Initially English Sub is selected, Japanese Sub is not.
      bool isTileSelected(String label) {
        final tileFinder = find.ancestor(
          of: find.textContaining(label),
          matching: find.byType(DrawerTrackOptionTile),
        );
        expect(tileFinder, findsOneWidget);
        return tester.widget<DrawerTrackOptionTile>(tileFinder).selected;
      }

      expect(isTileSelected('English Sub'), isTrue);
      expect(isTileSelected('Japanese Sub'), isFalse);
      expect(fakeStream.trackController.hasListener, isTrue);
      expect(fakeStream.tracksController.hasListener, isTrue);

      // Tap Japanese Sub while async selection Future is still pending.
      await tester.tap(find.textContaining('Japanese Sub'));
      await tester.pump();
      expect(isTileSelected('Japanese Sub'), isFalse);

      // Complete async mount -> drawer automatically updates active checkmark.
      selectCompleter.complete();
      await tester.pumpAndSettle();
      expect(isTileSelected('English Sub'), isFalse);
      expect(isTileSelected('Japanese Sub'), isTrue);

      // Live tracks arrival via player.stream.tracks updates open drawer immediately.
      final subFr = SubtitleTrack('3', 'French Sub', 'fr');
      tracks = Tracks(subtitle: [SubtitleTrack.no(), subEn, subJa, subFr]);
      fakeStream.tracksController.add(tracks);
      await tester.pumpAndSettle();
      expect(find.textContaining('French Sub'), findsOneWidget);

      // Closing drawer cleanly cancels stream subscriptions.
      Navigator.of(tester.element(find.byKey(const Key('player_unified_drawer')))).pop();
      await tester.pumpAndSettle();
      expect(fakeStream.trackController.hasListener, isFalse);
      expect(fakeStream.tracksController.hasListener, isFalse);
    });
  });

  group('3. Desktop OSD hover guard, cursor auto-hide & popup menu lifecycle', () {
    test('shouldHidePlayerCursor returns true only during active unobscured playback', () {
      expect(
        shouldHidePlayerCursor(
          osdVisible: false,
          playing: true,
          locked: false,
          discMenuInteractive: false,
          desktopPipActive: false,
          pointerOverOsd: false,
        ),
        isTrue,
      );
      expect(
        shouldHidePlayerCursor(
          osdVisible: true,
          playing: true,
          locked: false,
          discMenuInteractive: false,
          desktopPipActive: false,
          pointerOverOsd: false,
        ),
        isFalse,
      );
      expect(
        shouldHidePlayerCursor(
          osdVisible: false,
          playing: false,
          locked: false,
          discMenuInteractive: false,
          desktopPipActive: false,
          pointerOverOsd: false,
        ),
        isFalse,
      );
      expect(
        shouldHidePlayerCursor(
          osdVisible: false,
          playing: true,
          locked: false,
          discMenuInteractive: false,
          desktopPipActive: false,
          pointerOverOsd: true,
        ),
        isFalse,
      );
    });

    testWidgets('PlayerCursorAutoHideRegion toggles SystemMouseCursors.none and PlayerOsdHoverGuard reports hover', (
      tester,
    ) async {
      final osdVN = ValueNotifier<bool>(false);
      final playingVN = ValueNotifier<bool>(true);
      final pipVN = ValueNotifier<bool>(false);
      var hoverState = false;
      addTearDown(() {
        osdVN.dispose();
        playingVN.dispose();
        pipVN.dispose();
      });

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: PlayerCursorAutoHideRegion(
              osdVisibleListenable: osdVN,
              playingListenable: playingVN,
              desktopPipActiveListenable: pipVN,
              locked: false,
              discMenuInteractive: false,
              isPointerOverOsd: () => hoverState,
              onHover: (_) {},
              onExit: (_) {},
              child: Center(
                child: PlayerOsdHoverGuard(
                  onHoverChanged: (v) => hoverState = v,
                  child: const SizedBox(
                    key: Key('osd_hover_box'),
                    width: 200,
                    height: 60,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      MouseRegion currentRegion() => tester.widget<MouseRegion>(
        find.byKey(const Key('player_cursor_auto_hide_region')),
      );

      expect(currentRegion().cursor, SystemMouseCursors.none);

      osdVN.value = true;
      await tester.pump();
      expect(currentRegion().cursor, MouseCursor.defer);

      osdVN.value = false;
      playingVN.value = false;
      await tester.pump();
      expect(currentRegion().cursor, MouseCursor.defer);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      await tester.pump();
      await gesture.moveTo(tester.getCenter(find.byKey(const Key('osd_hover_box'))));
      await tester.pump();
      expect(hoverState, isTrue);

      await gesture.moveTo(const Offset(2, 2));
      await tester.pump();
      expect(hoverState, isFalse);
      await gesture.removePointer();
    });

    testWidgets('VideoPlayerBottomBar fires onMenuOpened & onMenuClosed for speed popup', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(const Duration(minutes: 5));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 24));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 10));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
      });

      var opened = 0;
      var closed = 0;
      double? pickedSpeed;

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: VideoPlayerBottomBar(
                timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
                positionVN: posVN,
                durationVN: durVN,
                bufferVN: bufVN,
                playing: true,
                volume: 80,
                speed: 1.0,
                speedSteps: const [1.0, 1.5, 2.0],
                onSliderStart: () {},
                onSliderChange: (_) {},
                onSliderEnd: (_) {},
                onSeekRelative: (_) {},
                onPlayOrPause: () {},
                onToggleMute: () {},
                onSelectSpeed: (s) => pickedSpeed = s,
                onOpenAudioTracks: () {},
                onOpenSubtitleTracks: () {},
                onMenuOpened: () => opened++,
                onMenuClosed: () => closed++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('osd_speed_btn')));
      await tester.pumpAndSettle();
      expect(opened, 1);

      await tester.tap(find.text('1.5x'));
      await tester.pumpAndSettle();
      expect(pickedSpeed, 1.5);
      expect(closed, 1);

      // Opening and cancelling outside must also fire onMenuClosed.
      await tester.tap(find.byKey(const Key('osd_speed_btn')));
      await tester.pumpAndSettle();
      expect(opened, 2);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(closed, 2);
    });
  });

  group('4. Same-NAS reuse hardening & Sources Force Rescan / Error Dialog', () {
    FiraSource makeSource({
      required int id,
      String kind = 'smb',
      String name = 'MediaShare',
      List<String> addresses = const ['smb://192.0.2.10/MediaShare'],
      String rootPath = '',
      String? username = 'alice',
      String? credentialRef = 'src_1',
      String? lastScanError,
    }) => FiraSource(
      id: id,
      kind: kind,
      name: name,
      addresses: addresses,
      rootPath: rootPath,
      username: username,
      credentialRef: credentialRef,
      enabled: true,
      lastScanError: lastScanError,
    );

    test('WebDAV origin normalization dedupes sibling URL paths on same host', () {
      expect(
        parseNetworkHostOrigin('webdav', 'https://nas.example.invalid:5244/dav/Movies'),
        'https://nas.example.invalid:5244',
      );
      expect(
        parseNetworkHostOrigin('webdav', 'https://nas.example.invalid:5244/dav/Anime'),
        'https://nas.example.invalid:5244',
      );
      final s1 = makeSource(
        id: 10,
        kind: 'webdav',
        name: 'Movies',
        addresses: const ['https://nas.example.invalid:5244/dav/Movies'],
        username: 'alice',
        credentialRef: 'src_dav_1',
      );
      final s2 = makeSource(
        id: 11,
        kind: 'webdav',
        name: 'Anime',
        addresses: const ['https://nas.example.invalid:5244/dav/Anime'],
        username: 'alice',
        credentialRef: 'src_dav_1',
      );
      expect(extractSavedNetworkHostLabel(s1), 'nas.example.invalid:5244');
      final deduped = dedupeSavedNetworkHostTemplates([s1, s2]);
      expect(deduped.length, 1);
      expect(deduped.first.id, 10);
    });

    testWidgets('changing username clears reused credential; changing only WebDAV subpath preserves it', (
      tester,
    ) async {
      final smbNas = makeSource(
        id: 21,
        kind: 'smb',
        name: 'Movies',
        addresses: const ['smb://192.0.2.10/MediaShare'],
        username: 'alice',
        credentialRef: 'src_smb_21',
      );
      final davNas = makeSource(
        id: 22,
        kind: 'webdav',
        name: 'WebDavMovies',
        addresses: const ['https://nas.example.invalid:5244/dav/Movies'],
        username: 'bob',
        credentialRef: 'src_dav_22',
      );

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => FilledButton(
                onPressed: () => showNetworkSourceDialog(ctx),
                child: const Text('Open'),
              ),
            ),
          ),
          overrides: [
            sourcesProvider.overrideWith((ref) async => [smbNas, davNas]),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Pick SMB chip -> credential reused -> changing username must clear it.
      await tester.tap(find.byKey(const Key('network_saved_host_chip_21')));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('network_source_username_field')),
        'charlie',
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);

      // Pick WebDAV chip -> editing only subpath preserves reused credential.
      await tester.tap(find.byKey(const Key('network_saved_host_chip_22')));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('network_source_host_field')),
        'https://nas.example.invalid:5244/dav/Series',
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);

      // Editing host to a different server must clear reused credential.
      await tester.enterText(
        find.byKey(const Key('network_source_host_field')),
        'https://other.example.invalid:5244/dav/Series',
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);
    });

    testWidgets('SourceItemCard exposes single-source Force Rescan and tappable full scan error dialog', (
      tester,
    ) async {
      var incrementalScans = 0;
      var forceScans = 0;
      const fullError =
          'SMB timeout connecting to 192.0.2.10/MediaShare after 30000ms: connection refused on port 445';
      final src = makeSource(
        id: 77,
        name: 'Sample NAS',
        lastScanError: fullError,
      );

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => SourceItemCard(
                src: src,
                l10n: AppLocalizations.of(ctx),
                scanning: false,
                onBrowseDirect: null,
                onBrowse: () {},
                onSpeedTest: () {},
                onPickScanMode: () {},
                onToggleNsfw: () {},
                onEdit: () {},
                onScan: () => incrementalScans++,
                onForceScan: () => forceScans++,
                onDelete: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open overflow menu and tap Force Rescan Source.
      await tester.tap(find.byKey(const Key('source_more_menu_77')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('source_force_rescan_77')));
      await tester.pumpAndSettle();
      expect(forceScans, 1);
      expect(incrementalScans, 0);

      // Tap truncated scan error text -> opens full SelectableText dialog with Copy & Force Rescan.
      await tester.tap(find.byKey(const Key('source_scan_error_btn_77')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('source_scan_error_dialog_77')), findsOneWidget);
      expect(find.byKey(const Key('source_scan_error_selectable_77')), findsOneWidget);
      expect(find.text(fullError), findsWidgets);
      expect(find.byKey(const Key('source_scan_error_copy_btn_77')), findsOneWidget);

      await tester.tap(find.byKey(const Key('source_scan_error_force_rescan_btn_77')));
      await tester.pumpAndSettle();
      expect(forceScans, 2);
    });
  });

  group('5. Local NFO / Emby Rich Metadata parsing & Media Detail UI', () {
    // Minimal valid 1x1 transparent PNG bytes.
    final tinyPngBytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
    );

    test('FiraMediaExtraMetadata.fromJsonString handles empty/malformed and parses all fields', () {
      expect(FiraMediaExtraMetadata.fromJsonString(null), FiraMediaExtraMetadata.empty);
      expect(FiraMediaExtraMetadata.fromJsonString(''), FiraMediaExtraMetadata.empty);
      expect(FiraMediaExtraMetadata.fromJsonString('{}'), FiraMediaExtraMetadata.empty);
      expect(FiraMediaExtraMetadata.fromJsonString('{broken'), FiraMediaExtraMetadata.empty);

      final parsed = FiraMediaExtraMetadata.fromJsonString(
        jsonEncode({
          'local_nfo': true,
          'lock_data': true,
          'local_clearlogo': '/tmp/clearlogo.png',
          'season_posters': {'1': '/tmp/season01-poster.jpg', '2': '/tmp/season02-poster.jpg'},
          'seasons': {
            '1': {
              'title': 'Arc One',
              'sort_title': '01',
              'overview': 'Season 1 overview text.',
              'premiered': '2024-04-01',
              'year': 2024,
            },
          },
          'tagline': 'A sample tagline',
          'premiered': '2024-04-01',
          'mpaa': 'TV-14',
          'studios': ['Studio Sample'],
          'tags': ['Sci-Fi', 'Drama'],
          'set_name': 'Sample Saga',
          'collection_id': 'col-1',
        }),
      );

      expect(parsed.localNfo, isTrue);
      expect(parsed.lockData, isTrue);
      expect(parsed.localClearlogo, '/tmp/clearlogo.png');
      expect(parsed.tagline, 'A sample tagline');
      expect(parsed.mpaa, 'TV-14');
      expect(parsed.studios, ['Studio Sample']);
      expect(parsed.tags, ['Sci-Fi', 'Drama']);
      expect(parsed.setName, 'Sample Saga');
      expect(parsed.collectionId, 'col-1');

      final s1 = parsed.seasonFor(1);
      expect(s1, isNotNull);
      expect(s1!.title, 'Arc One');
      expect(s1.overview, 'Season 1 overview text.');
      expect(s1.posterPath, '/tmp/season01-poster.jpg');
      expect(s1.year, 2024);

      // Season 2 has only a poster in season_posters -> still synthesized.
      final s2 = parsed.seasonFor(2);
      expect(s2, isNotNull);
      expect(s2!.posterPath, '/tmp/season02-poster.jpg');
      expect(s2.hasDisplayContent, isTrue);
    });

    testWidgets('MediaDetailPage renders clearlogo, lock_data badge & active season header card', (
      tester,
    ) async {
      final tmpDir = Directory.systemTemp.createTempSync('fira_nfo_ui_test_');
      addTearDown(() {
        if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
      });
      final logoFile = File('${tmpDir.path}/clearlogo.png')
        ..writeAsBytesSync(tinyPngBytes);
      final seasonPosterFile = File('${tmpDir.path}/season01-poster.png')
        ..writeAsBytesSync(tinyPngBytes);

      const series = FiraMediaItem(
        id: 101,
        uid: 'series:101',
        kind: 'series',
        title: 'Sample Series',
        year: 2024,
        overview: 'Series overview.',
        durationMs: 0,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 1,
      );
      const ep1 = FiraMediaItem(
        id: 102,
        uid: 'ep:102',
        kind: 'episode',
        parentId: 101,
        seasonNo: 1,
        episodeNo: 1,
        title: 'Episode 1',
        durationMs: 1440000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );
      final extra = FiraMediaExtraMetadata(
        localNfo: true,
        lockData: true,
        localClearlogo: logoFile.path,
        seasonPosters: {1: seasonPosterFile.path},
        seasons: {
          1: FiraSeasonExtraMetadata(
            seasonNo: 1,
            title: 'Opening Arc',
            overview: 'A custom local season plot from season.nfo.',
            year: 2024,
            posterPath: seasonPosterFile.path,
          ),
        },
      );

      await tester.pumpWidget(
        _wrapApp(
          MediaDetailPage(
            initialItem: series,
            initialDetail: const FiraMediaDetail(summary: series, episodes: [ep1]),
            initialCredits: const [],
            initialSimilarItems: const [],
            initialVersions: const [],
            initialExtraMetadata: extra,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const Key('media_detail_clearlogo_image')), findsOneWidget);
      expect(find.byKey(const Key('media_detail_lock_data_badge')), findsOneWidget);
      expect(find.byKey(const Key('media_detail_season_header_1')), findsOneWidget);
      expect(find.byKey(const Key('media_detail_season_poster_1')), findsOneWidget);
      expect(find.text('Opening Arc'), findsOneWidget);
      expect(find.text('A custom local season plot from season.nfo.'), findsOneWidget);
    });

    testWidgets('MediaDetailClearlogoOrTitle falls back to title text when clearlogoPath is empty', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: MediaDetailClearlogoOrTitle(
              title: 'Fallback Movie Title',
              clearlogoPath: null,
              compactTitle: false,
              titleStyle: TextStyle(fontSize: 24),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('media_detail_clearlogo_image')), findsNothing);
      expect(find.byKey(const Key('media_detail_title_text')), findsOneWidget);
      expect(find.text('Fallback Movie Title'), findsOneWidget);
    });

    testWidgets('EditMetadataDialog displays lock_data protection notice when locked', (
      tester,
    ) async {
      const movie = FiraMediaItem(
        id: 201,
        uid: 'movie:201',
        kind: 'movie',
        title: 'Sample Movie',
        year: 2023,
        durationMs: 7200000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: EditMetadataDialog(item: movie, isMetadataLocked: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('edit_meta_locked_notice')), findsOneWidget);
    });
  });
}
