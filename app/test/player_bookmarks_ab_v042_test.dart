import 'dart:convert';

import 'package:fira_player/src/features/player/player_bookmarks_sheet.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_seekbar_track.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _FakeNativePlayer extends Fake implements NativePlayer {
  final Map<String, String> writtenProperties = <String, String>{};
  final Map<String, String> readableProperties = <String, String>{};

  @override
  Future<void> setProperty(
    String name,
    String value, {
    bool waitForInitialization = true,
  }) async {
    writtenProperties[name] = value;
  }

  @override
  Future<String> getProperty(
    String name, {
    bool waitForInitialization = true,
  }) async => readableProperties[name] ?? '';
}

class _FakeMpvPlayer extends Fake implements Player {
  _FakeMpvPlayer(this._platform);
  final PlatformPlayer? _platform;

  @override
  PlatformPlayer? get platform => _platform;
}

class _SpyWindowAdapter implements DesktopWindowAdapter {
  _SpyWindowAdapter({this.supported = true});

  final bool supported;
  bool alwaysOnTop = false;
  int setAlwaysOnTopCalls = 0;
  int setBoundsCalls = 0;
  int setMinimumSizeCalls = 0;

  @override
  bool get isSupported => supported;

  @override
  Future<Rect> getBounds() async => const Rect.fromLTWH(50, 50, 1280, 720);

  @override
  Future<void> setBounds(Rect bounds) async {
    setBoundsCalls++;
  }

  @override
  Future<void> setAlwaysOnTop(bool value) async {
    alwaysOnTop = value;
    setAlwaysOnTopCalls++;
  }

  @override
  Future<void> setMinimumSize(Size size) async {
    setMinimumSizeCalls++;
  }
}

Widget _wrapApp(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    theme: firaDarkTheme(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('FiraVideoBookmark & navigation helpers', () {
    test('JSON roundtrip, displayLabel, tooltipText, and copyWith', () {
      const bm = FiraVideoBookmark(
        id: 7,
        itemUid: 'tmdb:movie:438631',
        profileId: 2,
        positionMs: 95000,
        label: 'Sandworm',
        note: 'IMAX scene',
        createdAtMs: 1700000000000,
      );

      final parsed = FiraVideoBookmark.fromJson(bm.toJson());
      expect(parsed, equals(bm));
      expect(parsed.position, const Duration(seconds: 95));
      expect(parsed.displayLabel, 'Sandworm');
      expect(parsed.tooltipText, '01:35 · Sandworm');

      final unnamed = bm.copyWith(label: '   ');
      expect(unnamed.displayLabel, '01:35');
      expect(unnamed.tooltipText, '01:35');
    });

    test('findPreviousBookmark and findNextBookmark navigate sorted positions', () {
      const list = [
        FiraVideoBookmark(id: 3, itemUid: 'm', positionMs: 300000, label: 'End'),
        FiraVideoBookmark(id: 1, itemUid: 'm', positionMs: 30000, label: 'Intro'),
        FiraVideoBookmark(id: 2, itemUid: 'm', positionMs: 120000, label: 'Mid'),
      ];

      expect(findPreviousBookmark(list, const Duration(seconds: 10)), isNull);
      // Within 2s tolerance of 30s -> skips 30s and returns null
      expect(findPreviousBookmark(list, const Duration(seconds: 31)), isNull);
      expect(
        findPreviousBookmark(list, const Duration(seconds: 121))?.id,
        1,
      );
      expect(
        findPreviousBookmark(list, const Duration(seconds: 150))?.id,
        2,
      );
      expect(
        findNextBookmark(list, const Duration(seconds: 150))?.id,
        3,
      );
      expect(
        findNextBookmark(list, const Duration(seconds: 300)),
        isNull,
      );
    });
  });

  group('FiraBookmarkRepository', () {
    test('uses zero-FRB __fira_query__:bookmarks:* protocol when bridge responds', () async {
      final recordedKeys = <String>[];
      final repo = FiraBookmarkRepository(
        querySetting: (key) async {
          recordedKeys.add(key);
          if (key.startsWith(kBookmarksUpsertQueryPrefix)) {
            final req = jsonDecode(key.substring(kBookmarksUpsertQueryPrefix.length))
                as Map<String, dynamic>;
            return jsonEncode({
              'id': req['id'] ?? 42,
              'item_uid': req['item_uid'],
              'profile_id': req['profile_id'],
              'position_ms': req['position_ms'],
              'label': req['label'],
              'note': req['note'],
              'created_at_ms': 123456,
            });
          }
          if (key.startsWith(kBookmarksListQueryPrefix)) {
            return jsonEncode([
              {
                'id': 42,
                'item_uid': 'movie:1',
                'profile_id': 1,
                'position_ms': 60000,
                'label': 'Boss',
                'note': 'Phase 2',
                'created_at_ms': 123456,
              },
              {
                'id': 41,
                'item_uid': 'movie:1',
                'profile_id': 1,
                'position_ms': 15000,
                'label': 'Start',
                'note': '',
                'created_at_ms': 123400,
              },
            ]);
          }
          if (key.startsWith(kBookmarksDeleteQueryPrefix)) {
            return 'ok';
          }
          return null;
        },
      );

      final created = await repo.upsertBookmark(
        itemUid: 'movie:1',
        profileId: 1,
        position: const Duration(minutes: 1),
        label: 'Boss',
        note: 'Phase 2',
      );
      expect(created.id, 42);
      expect(recordedKeys.last.startsWith(kBookmarksUpsertQueryPrefix), isTrue);

      final list = await repo.listBookmarks(itemUid: 'movie:1', profileId: 1);
      expect(list.map((b) => b.id).toList(), [41, 42]); // sorted by positionMs
      expect(recordedKeys.last.startsWith(kBookmarksListQueryPrefix), isTrue);

      final deleted = await repo.deleteBookmark(
        id: 42,
        itemUid: 'movie:1',
        profileId: 1,
      );
      expect(deleted, isTrue);
      expect(recordedKeys.last.startsWith(kBookmarksDeleteQueryPrefix), isTrue);
    });

    test('gracefully falls back to in-memory store with profile isolation when bridge is absent', () async {
      final repo = FiraBookmarkRepository(); // no core / no native bridge

      final bLate = await repo.upsertBookmark(
        itemUid: 'movie:blade',
        profileId: 0,
        position: const Duration(minutes: 4),
        label: 'Rain',
      );
      final bEarly = await repo.upsertBookmark(
        itemUid: 'movie:blade',
        profileId: 0,
        position: const Duration(seconds: 30),
        label: 'Opening',
      );
      await repo.upsertBookmark(
        itemUid: 'movie:blade',
        profileId: 3,
        position: const Duration(seconds: 10),
        label: 'Other Profile',
      );

      final listP0 = await repo.listBookmarks(itemUid: 'movie:blade', profileId: 0);
      expect(listP0.map((b) => b.id).toList(), [bEarly.id, bLate.id]);

      final listP3 = await repo.listBookmarks(itemUid: 'movie:blade', profileId: 3);
      expect(listP3.length, 1);
      expect(listP3.first.label, 'Other Profile');

      // Update label in place
      final edited = await repo.upsertBookmark(
        id: bEarly.id,
        itemUid: 'movie:blade',
        profileId: 0,
        position: bEarly.position,
        label: 'Opening (Edited)',
        note: 'Synth intro',
      );
      expect(edited.id, bEarly.id);
      expect(edited.label, 'Opening (Edited)');

      // Delete
      expect(
        await repo.deleteBookmark(id: bLate.id, itemUid: 'movie:blade', profileId: 0),
        isTrue,
      );
      final afterDel = await repo.listBookmarks(itemUid: 'movie:blade', profileId: 0);
      expect(afterDel.length, 1);
      expect(afterDel.first.label, 'Opening (Edited)');
    });
  });

  group('PlayerBookmarksSheet UI', () {
    testWidgets('adds, jumps, edits, navigates prev/next, and deletes bookmarks', (
      tester,
    ) async {
      final repo = FiraBookmarkRepository();
      await repo.upsertBookmark(
        itemUid: 'movie:sheet',
        position: const Duration(seconds: 30),
        label: 'First Cut',
      );
      await repo.upsertBookmark(
        itemUid: 'movie:sheet',
        position: const Duration(seconds: 200),
        label: 'Climax',
      );

      final jumped = <Duration>[];
      List<FiraVideoBookmark> latestList = const [];

      await tester.pumpWidget(
        _wrapApp(
          PlayerBookmarksSheet(
            itemUid: 'movie:sheet',
            currentPosition: const Duration(seconds: 100),
            repository: repo,
            onJumpTo: jumped.add,
            onBookmarksChanged: (list) => latestList = list,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('First Cut'), findsOneWidget);
      expect(find.text('Climax'), findsOneWidget);
      expect(latestList.length, 2);

      // Prev / Next jump buttons
      await tester.tap(find.byKey(const Key('bookmark_jump_prev_button')));
      await tester.pump();
      expect(jumped.last, const Duration(seconds: 30));

      await tester.tap(find.byKey(const Key('bookmark_jump_next_button')));
      await tester.pump();
      expect(jumped.last, const Duration(seconds: 200));

      // Add a new bookmark at current position (01:40)
      await tester.enterText(
        find.byKey(const Key('bookmark_label_input')),
        'Midpoint',
      );
      await tester.enterText(
        find.byKey(const Key('bookmark_note_input')),
        'Nice lighting',
      );
      await tester.tap(find.byKey(const Key('bookmark_add_button')));
      await tester.pumpAndSettle();

      expect(find.text('Midpoint'), findsOneWidget);
      expect(find.text('Nice lighting'), findsOneWidget);
      expect(latestList.length, 3);

      // Tap newly added bookmark to jump
      final mid = latestList.firstWhere((b) => b.label == 'Midpoint');
      await tester.tap(find.byKey(Key('bookmark_tile_${mid.id}')));
      await tester.pump();
      expect(jumped.last, const Duration(seconds: 100));

      // Edit bookmark label
      await tester.tap(find.byKey(Key('bookmark_edit_${mid.id}')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('bookmark_edit_label_input')),
        'Midpoint Revised',
      );
      await tester.tap(find.byKey(const Key('bookmark_edit_save_button')));
      await tester.pumpAndSettle();
      expect(find.text('Midpoint Revised'), findsOneWidget);

      // Delete bookmark
      await tester.tap(find.byKey(Key('bookmark_delete_${mid.id}')));
      await tester.pumpAndSettle();
      expect(find.text('Midpoint Revised'), findsNothing);
      expect(latestList.length, 2);
    });
  });

  group('ChapterSeekbarTrack A-B Loop & Bookmark Markers', () {
    testWidgets('renders gold A-B markers and cyan bookmark diamond pins with tooltips', (
      tester,
    ) async {
      FiraVideoBookmark? tappedBookmark;
      const bookmarks = [
        FiraVideoBookmark(
          id: 10,
          itemUid: 'm',
          positionMs: 60000,
          label: 'Duel',
        ),
        FiraVideoBookmark(
          id: 11,
          itemUid: 'm',
          positionMs: 180000,
          label: '',
        ),
      ];

      await tester.pumpWidget(
        _wrapApp(
          Center(
            child: SizedBox(
              width: 500,
              child: ChapterSeekbarTrack(
                valueMs: 90000,
                bufferMs: 150000,
                maxMs: 300000,
                chapters: const [],
                activeColor: FiraPalette.darkAccent,
                abLoopStart: const Duration(seconds: 30),
                abLoopEnd: const Duration(seconds: 120),
                bookmarks: bookmarks,
                onTapBookmark: (bm) => tappedBookmark = bm,
                onChangeStart: () {},
                onChanged: (_) {},
                onChangeEnd: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Gold A-B overlay custom paint exists and configures painter
      final abPaintFinder = find.byKey(const Key('seekbar_ab_loop_markers'));
      expect(abPaintFinder, findsOneWidget);
      final abPaint = tester.widget<CustomPaint>(abPaintFinder);
      final painter = abPaint.painter as SeekbarAbLoopPainter;
      expect(painter.abLoopStart, const Duration(seconds: 30));
      expect(painter.abLoopEnd, const Duration(seconds: 120));
      expect(
        painter.shouldRepaint(
          const SeekbarAbLoopPainter(
            abLoopStart: Duration(seconds: 30),
            abLoopEnd: Duration(seconds: 120),
            maxMs: 300000,
          ),
        ),
        isFalse,
      );
      expect(
        painter.shouldRepaint(
          const SeekbarAbLoopPainter(
            abLoopStart: Duration(seconds: 40),
            abLoopEnd: Duration(seconds: 120),
            maxMs: 300000,
          ),
        ),
        isTrue,
      );

      // Cyan bookmark pins exist with formatted tooltips
      expect(find.byKey(const Key('seekbar_bookmark_pin_10')), findsOneWidget);
      expect(find.byKey(const Key('seekbar_bookmark_pin_11')), findsOneWidget);
      final tooltips = tester
          .widgetList<Tooltip>(find.byType(Tooltip))
          .map((t) => t.message)
          .toList();
      expect(tooltips, contains('01:00 · Duel'));
      expect(tooltips, contains('03:00'));

      // Tapping a bookmark pin fires callback
      await tester.tap(find.byKey(const Key('seekbar_bookmark_pin_10')));
      await tester.pump();
      expect(tappedBookmark?.id, 10);
    });

    testWidgets('omits A-B and bookmark overlays by default (backwards compatible)', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          Center(
            child: SizedBox(
              width: 400,
              child: ChapterSeekbarTrack(
                valueMs: 10000,
                bufferMs: 20000,
                maxMs: 100000,
                chapters: const [],
                activeColor: FiraPalette.darkAccent,
                onChangeStart: () {},
                onChanged: (_) {},
                onChangeEnd: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('seekbar_ab_loop_markers')), findsNothing);
      expect(find.byType(Tooltip), findsNothing);
    });
  });

  group('Native libmpv A-B Loop, MKV Editions & Standalone Always-on-Top', () {
    test('MpvProControls.applyMpvAbLoop writes seconds and "no" to NativePlayer', () async {
      final native = _FakeNativePlayer();
      final player = _FakeMpvPlayer(native);

      await MpvProControls.applyMpvAbLoop(
        player,
        const Duration(milliseconds: 12500),
        const Duration(milliseconds: 45250),
      );
      expect(native.writtenProperties['ab-loop-a'], '12.500');
      expect(native.writtenProperties['ab-loop-b'], '45.250');

      // Partial A only clears B
      await MpvProControls.applyMpvAbLoop(
        player,
        const Duration(seconds: 20),
        null,
      );
      expect(native.writtenProperties['ab-loop-a'], '20.000');
      expect(native.writtenProperties['ab-loop-b'], 'no');

      // Invalid b <= a clears B
      await MpvProControls.applyMpvAbLoop(
        player,
        const Duration(seconds: 30),
        const Duration(seconds: 25),
      );
      expect(native.writtenProperties['ab-loop-a'], '30.000');
      expect(native.writtenProperties['ab-loop-b'], 'no');

      // Clear both
      await MpvProControls.applyMpvAbLoop(player, null, null);
      expect(native.writtenProperties['ab-loop-a'], 'no');
      expect(native.writtenProperties['ab-loop-b'], 'no');

      // Non-native player safely no-ops
      await MpvProControls.applyMpvAbLoop(
        _FakeMpvPlayer(null),
        const Duration(seconds: 5),
        const Duration(seconds: 10),
      );
    });

    test('MpvEditionController parses edition-list JSON and switches edition', () async {
      final native = _FakeNativePlayer()
        ..readableProperties['edition-list'] = jsonEncode([
          {
            'id': 0,
            'title': 'Theatrical Cut',
            'default': true,
            'selected': true,
          },
          {
            'id': 1,
            'title': "Director's Cut",
            'default': false,
            'selected': false,
          },
          {
            'id': 2,
            'title': '   ',
            'default': false,
            'selected': false,
          },
        ]);
      final player = _FakeMpvPlayer(native);

      final editions = await MpvEditionController.queryEditions(player);
      expect(editions.length, 3);
      expect(editions[0].title, 'Theatrical Cut');
      expect(editions[0].isDefault, isTrue);
      expect(editions[0].isSelected, isTrue);
      expect(editions[1].title, "Director's Cut");
      expect(editions[2].displayTitle, 'Edition 3');

      expect(await MpvEditionController.setEdition(player, 1), isTrue);
      expect(native.writtenProperties['edition'], '1');
      expect(await MpvEditionController.setEdition(player, -1), isFalse);

      // Malformed JSON and non-native fallback
      expect(MpvEditionController.parseEditionListJson('{broken'), isEmpty);
      expect(await MpvEditionController.queryEditions(_FakeMpvPlayer(null)), isEmpty);
      expect(await MpvEditionController.setEdition(_FakeMpvPlayer(null), 0), isFalse);
    });

    test('DesktopAlwaysOnTopController pins main window without mutating bounds', () async {
      final adapter = _SpyWindowAdapter();
      final ctrl = DesktopAlwaysOnTopController(adapter: adapter);

      expect(ctrl.isSupported, isTrue);
      expect(ctrl.mode, FiraAlwaysOnTopMode.off);
      expect(ctrl.isPinned, isFalse);

      // Ctrl+T toggle -> always on top, ZERO bounds/min-size mutation!
      expect(await ctrl.togglePin(), isTrue);
      expect(ctrl.mode, FiraAlwaysOnTopMode.always);
      expect(ctrl.isPinned, isTrue);
      expect(adapter.alwaysOnTop, isTrue);
      expect(adapter.setBoundsCalls, 0);
      expect(adapter.setMinimumSizeCalls, 0);

      // Pausing in 'always' mode keeps window pinned
      await ctrl.syncPlaybackState(isPlaying: false);
      expect(ctrl.isPinned, isTrue);
      expect(adapter.alwaysOnTop, isTrue);

      // Switch to 'whilePlaying' -> unpins while paused, pins when playing
      await ctrl.setMode(FiraAlwaysOnTopMode.whilePlaying);
      expect(ctrl.isPinned, isFalse);
      expect(adapter.alwaysOnTop, isFalse);

      await ctrl.syncPlaybackState(isPlaying: true);
      expect(ctrl.isPinned, isTrue);
      expect(adapter.alwaysOnTop, isTrue);

      await ctrl.syncPlaybackState(isPlaying: false);
      expect(ctrl.isPinned, isFalse);
      expect(adapter.alwaysOnTop, isFalse);

      // cycleMode: whilePlaying -> off -> always -> whilePlaying
      await ctrl.cycleMode();
      expect(ctrl.mode, FiraAlwaysOnTopMode.off);
      await ctrl.cycleMode();
      expect(ctrl.mode, FiraAlwaysOnTopMode.always);
      expect(ctrl.isPinned, isTrue);

      // restoreIfNeeded unpins cleanly on player exit
      await ctrl.restoreIfNeeded();
      expect(ctrl.mode, FiraAlwaysOnTopMode.off);
      expect(ctrl.isPinned, isFalse);
      expect(adapter.alwaysOnTop, isFalse);
      expect(adapter.setBoundsCalls, 0);
      expect(adapter.setMinimumSizeCalls, 0);

      // Unsupported platform no-ops safely
      final unsupported = DesktopAlwaysOnTopController(
        adapter: _SpyWindowAdapter(supported: false),
      );
      expect(await unsupported.togglePin(), isFalse);
      expect(unsupported.isPinned, isFalse);
    });
  });
}
