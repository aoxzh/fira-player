import 'dart:convert';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_shortcuts_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _MemorySettingsCore extends FiraCoreService {
  final Map<String, String> store = <String, String>{};

  @override
  Future<String?> getSetting(String key) async => store[key];

  @override
  Future<void> setSetting(String key, String value) async {
    store[key] = value;
  }
}

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  ThemeData? theme,
  FiraCoreService? core,
}) {
  return ProviderScope(
    overrides: [if (core != null) firaCoreProvider.overrideWithValue(core)],
    child: MaterialApp(
      locale: locale,
      theme: theme ?? firaDarkTheme(),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: Scaffold(backgroundColor: Colors.black, body: child),
    ),
  );
}

void main() {
  group('1. PlayerHotkeyBindings persistence, normalization & conflict detection', () {
    test('persists custom JSON map at shared key player.custom_hotkeys', () async {
      final core = _MemorySettingsCore();
      const defaults = PlayerHotkeyBindings();
      expect(defaults.hasCustomBindings, isFalse);
      expect(defaults.keySpecFor(PlayerHotkeyAction.playPause), 'Space');
      expect(defaults.keySpecFor(PlayerHotkeyAction.flashTimeHud), 'KeyO');
      expect(defaults.keySpecFor(PlayerHotkeyAction.openQueue), 'KeyQ');

      final custom = defaults
          .withBinding(PlayerHotkeyAction.playPause, 'KeyK')
          .withBinding(PlayerHotkeyAction.flashTimeHud, 'Shift+KeyT')
          .clearBinding(PlayerHotkeyAction.toggleDanmaku);

      expect(custom.hasCustomBindings, isTrue);
      expect(custom.isCustomized(PlayerHotkeyAction.playPause), isTrue);
      expect(custom.keySpecFor(PlayerHotkeyAction.toggleDanmaku), '');

      await custom.save(core);
      expect(core.store.containsKey('player.custom_hotkeys'), isTrue);
      final rawMap =
          jsonDecode(core.store['player.custom_hotkeys']!)
              as Map<String, dynamic>;
      expect(rawMap['play_pause'], 'KeyK');
      expect(rawMap['flash_time_hud'], 'Shift+KeyT');
      expect(rawMap['toggle_danmaku'], '');

      final reloaded = await PlayerHotkeyBindings.load(core);
      expect(reloaded, equals(custom));
      expect(reloaded.keySpecFor(PlayerHotkeyAction.playPause), 'KeyK');
      expect(
        reloaded.keySpecFor(PlayerHotkeyAction.flashTimeHud),
        'Shift+KeyT',
      );
      expect(reloaded.keySpecFor(PlayerHotkeyAction.toggleDanmaku), '');

      final afterSingleReset = reloaded.resetAction(
        PlayerHotkeyAction.playPause,
      );
      expect(
        afterSingleReset.keySpecFor(PlayerHotkeyAction.playPause),
        'Space',
      );
      expect(
        afterSingleReset.isCustomized(PlayerHotkeyAction.playPause),
        isFalse,
      );
      expect(afterSingleReset.hasCustomBindings, isTrue);

      final afterResetAll = afterSingleReset.resetAll();
      expect(afterResetAll.hasCustomBindings, isFalse);
      expect(afterResetAll, equals(const PlayerHotkeyBindings()));
    });

    test('detects conflicts and optionally clears conflicting action', () {
      const defaults = PlayerHotkeyBindings();
      // KeyM is bound to toggleMute by default.
      expect(
        defaults.findConflict(PlayerHotkeyAction.playPause, 'KeyM'),
        PlayerHotkeyAction.toggleMute,
      );
      // Rebinding to its own current key is NOT a conflict.
      expect(
        defaults.findConflict(PlayerHotkeyAction.playPause, 'Space'),
        isNull,
      );

      final replaced = defaults.withBinding(
        PlayerHotkeyAction.playPause,
        'KeyM',
        clearConflicts: true,
      );
      expect(replaced.keySpecFor(PlayerHotkeyAction.playPause), 'KeyM');
      expect(replaced.keySpecFor(PlayerHotkeyAction.toggleMute), '');
    });

    test('formats key specs cleanly for display', () {
      expect(formatKeySpecDisplay('ArrowRight'), '→');
      expect(formatKeySpecDisplay('KeyO'), 'O');
      expect(formatKeySpecDisplay('Ctrl+Shift+KeyK'), 'Ctrl+Shift+K');
      expect(formatKeySpecDisplay('BracketLeft'), '[');
      expect(formatKeySpecDisplay(''), '—');
    });
  });

  group('2. Dynamic dispatchPlayerKeyShortcut integration', () {
    test('routes custom bindings, O-key time HUD flash, Q-key queue, and custom seek step', () {
      var playPauseCount = 0;
      var timeHudFlashes = 0;
      var queueOpens = 0;
      Duration? lastSeek;

      final custom = const PlayerHotkeyBindings()
          .withBinding(PlayerHotkeyAction.playPause, 'KeyK');

      KeyEventResult send(LogicalKeyboardKey key, PhysicalKeyboardKey phys) {
        return dispatchPlayerKeyShortcut(
          KeyDownEvent(
            physicalKey: phys,
            logicalKey: key,
            timeStamp: Duration.zero,
          ),
          locked: false,
          customBindings: custom,
          seekStep: const Duration(seconds: 15),
          onToggleStatsHud: () {},
          onToggleLock: () {},
          onExit: () {},
          onRevealLockHint: () {},
          onPlayOrPause: () => playPauseCount++,
          onSeekRelative: (d) => lastSeek = d,
          onVolumeDelta: (_) {},
          onToggleMute: () {},
          onToggleDanmaku: () {},
          onSkipActiveSegment: () {},
          onNextEpisode: () {},
          onPreviousEpisode: () {},
          onCaptureScreenshot: () {},
          onStepSpeed: (_) {},
          onStepFrame: (_) {},
          onFlashTimeHud: () => timeHudFlashes++,
          onOpenQueue: () => queueOpens++,
        );
      }

      // Old Space binding no longer triggers Play/Pause once rebound to KeyK.
      expect(
        send(LogicalKeyboardKey.space, PhysicalKeyboardKey.space),
        KeyEventResult.ignored,
      );
      expect(playPauseCount, 0);

      // Rebound KeyK triggers Play/Pause.
      expect(
        send(LogicalKeyboardKey.keyK, PhysicalKeyboardKey.keyK),
        KeyEventResult.handled,
      );
      expect(playPauseCount, 1);

      // O key flashes time HUD without opening full OSD.
      expect(
        send(LogicalKeyboardKey.keyO, PhysicalKeyboardKey.keyO),
        KeyEventResult.handled,
      );
      expect(timeHudFlashes, 1);

      // Q key opens queue drawer.
      expect(
        send(LogicalKeyboardKey.keyQ, PhysicalKeyboardKey.keyQ),
        KeyEventResult.handled,
      );
      expect(queueOpens, 1);

      // ArrowRight uses configured 15s seek step.
      expect(
        send(LogicalKeyboardKey.arrowRight, PhysicalKeyboardKey.arrowRight),
        KeyEventResult.handled,
      );
      expect(lastSeek, const Duration(seconds: 15));
    });
  });

  group('3. Interactive PlayerShortcutsSheet recorder UI & conflict flow', () {
    testWidgets('click row -> record key -> conflict warning -> replace -> single & full reset', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final core = _MemorySettingsCore();
      await tester.pumpWidget(
        _wrapApp(
          const Center(child: PlayerShortcutsSheet()),
          core: core,
        ),
      );
      await tester.pumpAndSettle();

      // Default keycap for Play/Pause is Space.
      expect(
        find.descendant(
          of: find.byKey(const Key('shortcut_keycap_play_pause')),
          matching: find.text('Space'),
        ),
        findsOneWidget,
      );

      // 1. Click Play/Pause row to enter live key capture mode.
      await tester.tap(find.byKey(const Key('shortcut_row_play_pause')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('shortcut_recording_play_pause')),
        findsOneWidget,
      );

      // 2. Press unused key 'K' -> binds immediately and persists to SQLite.
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('shortcut_keycap_play_pause')),
          matching: find.text('K'),
        ),
        findsOneWidget,
      );
      final persisted =
          jsonDecode(core.store['player.custom_hotkeys']!)
              as Map<String, dynamic>;
      expect(persisted['play_pause'], 'KeyK');

      // 3. Re-enter recording on Play/Pause and press conflicting key 'M' (Mute).
      await tester.tap(find.byKey(const Key('shortcut_row_play_pause')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('shortcuts_conflict_banner')), findsOneWidget);

      // 4. Confirm Replace -> Play/Pause becomes M, Mute becomes Unbound.
      await tester.tap(find.byKey(const Key('shortcuts_conflict_replace_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('shortcuts_conflict_banner')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('shortcut_keycap_play_pause')),
          matching: find.text('M'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('shortcut_keycap_toggle_mute')),
          matching: find.text('Unbound'),
        ),
        findsOneWidget,
      );

      // 5. Reset single key (Play/Pause) back to Space.
      await tester.tap(find.byKey(const Key('shortcut_reset_play_pause')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('shortcut_keycap_play_pause')),
          matching: find.text('Space'),
        ),
        findsOneWidget,
      );

      // 6. Reset All restores Mute back to M as well.
      await tester.tap(find.byKey(const Key('shortcuts_reset_all_btn')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const Key('shortcut_keycap_toggle_mute')),
          matching: find.text('M'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('showPlayerShortcutsDialog stays backwards-compatible across 4 locales', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(900, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final locale in const [
        Locale('en'),
        Locale('zh'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        Locale('ja'),
      ]) {
        await tester.pumpWidget(
          _wrapApp(
            Builder(
              builder: (ctx) => Center(
                child: FilledButton(
                  key: Key('open_btn_${locale.toLanguageTag()}'),
                  onPressed: () => showPlayerShortcutsDialog(ctx),
                  child: const Text('Open'),
                ),
              ),
            ),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(Key('open_btn_${locale.toLanguageTag()}')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('player_shortcuts_sheet')), findsOneWidget);
        await tester.tap(find.byKey(const Key('shortcuts_sheet_close_btn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  });
}
