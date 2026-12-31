import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/settings/storage_cache_card.dart';
import 'package:fira_player/src/shared/widgets/shimmer_skeleton.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/fira_list_motion.dart';
import 'package:fira_player/src/widgets/fira_marquee_text.dart';
import 'package:fira_player/src/widgets/fira_progress_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StubCore extends FiraCoreService {
  final Map<String, String> settings = <String, String>{};

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }
}

void main() {
  group('FiraSystemFonts & FiraPageTransitionsBuilder', () {
    test('resolves uniform Linux sans-serif + CJK fallback and Windows CJK/Emoji fallbacks', () {
      expect(FiraSystemFonts.familyFor(TargetPlatform.linux), 'sans-serif');
      final linuxFallback = FiraSystemFonts.fallbackFor(TargetPlatform.linux)!;
      expect(linuxFallback, contains('Noto Sans CJK SC'));
      expect(linuxFallback, contains('WenQuanYi Micro Hei'));
      expect(linuxFallback, contains('sans-serif'));
      expect(linuxFallback, contains('Noto Color Emoji'));

      expect(
        FiraSystemFonts.familyFor(TargetPlatform.windows),
        'Segoe UI Variable Text',
      );
      final winFallback = FiraSystemFonts.fallbackFor(TargetPlatform.windows)!;
      expect(winFallback, contains('Microsoft YaHei UI'));
      expect(winFallback, contains('Yu Gothic UI'));
      expect(winFallback, contains('Segoe UI Emoji'));

      expect(
        FiraSystemFonts.familyFor(TargetPlatform.macOS),
        '.AppleSystemUIFont',
      );
      expect(FiraSystemFonts.familyFor(TargetPlatform.android), isNull);
    });

    test('ThemeData wires FiraPageTransitionsBuilder on Android, Windows, and Linux', () {
      for (final theme in [firaLightTheme(), firaDarkTheme(), firaDarkTheme(oled: true)]) {
        final builders = theme.pageTransitionsTheme.builders;
        expect(builders[TargetPlatform.android], isA<FiraPageTransitionsBuilder>());
        expect(builders[TargetPlatform.windows], isA<FiraPageTransitionsBuilder>());
        expect(builders[TargetPlatform.linux], isA<FiraPageTransitionsBuilder>());
      }
      const builder = FiraPageTransitionsBuilder();
      expect(builder.transitionDuration, const Duration(milliseconds: 380));
      expect(builder.reverseTransitionDuration, const Duration(milliseconds: 320));
    });

    testWidgets('FiraPageTransitionsBuilder uses reduced-motion cross-fade when animations disabled', (
      tester,
    ) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            theme: firaDarkTheme(),
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const Scaffold(body: Text('Second')),
                    ),
                  ),
                  child: const Text('Push'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Push'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Second'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
    });
  });

  group('FiraMarqueeText', () {
    testWidgets('renders plain Text when short, scrolls with ShaderMask when overflowing, and respects reduced motion', (
      tester,
    ) async {
      // Short text -> plain Text, zero ShaderMask
      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: const Scaffold(
            body: SizedBox(
              width: 300,
              child: FiraMarqueeText('Short'),
            ),
          ),
        ),
      );
      expect(find.byType(ShaderMask), findsNothing);
      expect(find.text('Short'), findsOneWidget);

      // Long overflowing text + active -> ShaderMask marquee
      const longTitle =
          'Blade Runner 2049 Directors Cut Ultra HD Remastered Extended Edition';
      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: const Scaffold(
            body: SizedBox(
              width: 120,
              child: FiraMarqueeText(
                longTitle,
                startPause: Duration(milliseconds: 50),
                loopPause: Duration(milliseconds: 50),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(ShaderMask), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 300));

      // Reduced motion -> static plain Text, zero ShaderMask
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            theme: firaDarkTheme(),
            home: const Scaffold(
              body: SizedBox(
                width: 120,
                child: FiraMarqueeText(longTitle),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(ShaderMask), findsNothing);
    });

    testWidgets(
      'widening an actively scrolling FiraMarqueeText mid-scroll (120 -> 400) throws zero layout/build exceptions',
      (tester) async {
        var boxWidth = 120.0;
        var title = 'Blade Runner 2049 Directors Cut Ultra HD Edition';
        late StateSetter update;

        await tester.pumpWidget(
          MaterialApp(
            theme: firaDarkTheme(),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (_, setState) {
                  update = setState;
                  return SizedBox(
                    width: boxWidth,
                    child: FiraMarqueeText(
                      title,
                      startPause: const Duration(milliseconds: 20),
                      loopPause: const Duration(milliseconds: 20),
                    ),
                  );
                },
              ),
            ),
          ),
        );

        expect(find.byType(ShaderMask), findsOneWidget);
        // Advance past startPause so _controller is actively animating (value > 0).
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.takeException(), isNull);

        // Resize wider so overflows flips true -> false mid-scroll.
        update(() => boxWidth = 900.0);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
        expect(find.byType(ShaderMask), findsNothing);

        // Shrink back so it starts scrolling again, then change text mid-scroll.
        update(() => boxWidth = 120.0);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byType(ShaderMask), findsOneWidget);

        update(() => title = 'Another Very Long Movie Title That Also Overflows Cleanly');
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('FiraLoadingSwitcher', () {
    testWidgets('skips skeleton on fast load (<150ms) and reveals skeleton on slow load', (
      tester,
    ) async {
      var loading = true;
      late StateSetter update;

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return FiraLoadingSwitcher(
                  loading: loading,
                  skeleton: const Text('SKELETON'),
                  child: const Text('REAL CONTENT'),
                );
              },
            ),
          ),
        ),
      );

      // Immediately after mount (<150ms): neither skeleton nor content shown
      expect(find.text('SKELETON'), findsNothing);
      expect(find.text('REAL CONTENT'), findsNothing);

      // Finish within 80ms -> content appears immediately without ever flashing skeleton
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.text('SKELETON'), findsNothing);
      update(() => loading = false);
      await tester.pump();
      expect(find.text('REAL CONTENT'), findsOneWidget);
      expect(find.text('SKELETON'), findsNothing);

      // Start a slow refresh (>150ms): keeps previous content during delay, then shows skeleton
      update(() => loading = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.text('REAL CONTENT'), findsOneWidget);
      expect(find.text('SKELETON'), findsNothing);

      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('SKELETON'), findsOneWidget);

      // Finish slow load -> cross-fades to content
      update(() => loading = false);
      await tester.pumpAndSettle();
      expect(find.text('REAL CONTENT'), findsOneWidget);
      expect(find.text('SKELETON'), findsNothing);
    });

    testWidgets('AsyncValue.whenSkeleton delegates cleanly to FiraLoadingSwitcher', (
      tester,
    ) async {
      AsyncValue<String> value = const AsyncLoading<String>();
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setState) {
                update = setState;
                return value.whenSkeleton(
                  skeleton: const Text('SKEL'),
                  data: (d) => Text('DATA:$d'),
                  error: (e, _) => Text('ERR:$e'),
                );
              },
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 180));
      expect(find.text('SKEL'), findsOneWidget);

      update(() => value = const AsyncData<String>('ok'));
      await tester.pumpAndSettle();
      expect(find.text('DATA:ok'), findsOneWidget);
    });
  });

  group('showFiraProgressPanel', () {
    testWidgets('updates reactively, closes idempotently, and handles early close safely', (
      tester,
    ) async {
      late Future<void> Function() close;
      final progress = ValueNotifier<int>(0);

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  close = showFiraProgressPanel<int>(
                    context,
                    title: 'Syncing Metadata',
                    progress: progress,
                    builder: (_, done) => Text('Done: $done'),
                  );
                },
                child: const Text('Start'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      expect(find.text('Syncing Metadata'), findsOneWidget);
      expect(find.text('Done: 0'), findsOneWidget);

      progress.value = 5;
      await tester.pump();
      expect(find.text('Done: 5'), findsOneWidget);

      // Idempotent double close
      final f1 = close();
      final f2 = close();
      await tester.pumpAndSettle();
      await Future.wait([f1, f2]);
      expect(find.text('Syncing Metadata'), findsNothing);
    });
  });

  group('FiraListMotion & FiraListRowCollapse', () {
    test('firaOccurrenceKeys disambiguates duplicate keys deterministically', () {
      expect(
        firaOccurrenceKeys(['a', 'b', 'a', 'a'], (x) => x),
        ['a', 'b', 'a#1', 'a#2'],
      );
    });

    testWidgets('FiraListMotion animates reorder and converges under pumpAndSettle', (
      tester,
    ) async {
      var items = ['A', 'B', 'C'];
      late StateSetter update;

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return _MotionTestList(items: items);
              },
            ),
          ),
        ),
      );
      expect(find.text('A'), findsOneWidget);

      update(() => items = ['B', 'A', 'C', 'D']);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      await tester.pumpAndSettle();
      expect(find.text('D'), findsOneWidget);
    });

    testWidgets('FiraListRowCollapse shrinks height when collapsed and restores on undo', (
      tester,
    ) async {
      var collapsed = false;
      late StateSetter update;

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return FiraListRowCollapse(
                  collapsed: collapsed,
                  child: const SizedBox(height: 50, child: Text('Row')),
                );
              },
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(FiraListRowCollapse)).height, 50);

      update(() => collapsed = true);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(FiraListRowCollapse)).height, 0);

      update(() => collapsed = false);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(FiraListRowCollapse)).height, 50);

      // Verify clean unmount + reduced-motion collapse/expand throws zero errors.
      var reducedCollapsed = false;
      late StateSetter updateReduced;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp(
            theme: firaDarkTheme(),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  updateReduced = setState;
                  return FiraListRowCollapse(
                    collapsed: reducedCollapsed,
                    child: const SizedBox(height: 50, child: Text('ReducedRow')),
                  );
                },
              ),
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(FiraListRowCollapse)).height, 50);
      updateReduced(() => reducedCollapsed = true);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(FiraListRowCollapse)).height, 0);
    });
  });

  group('StorageCacheSettingsCard Overview Bar & Clear All Caches', () {
    testWidgets(
      'renders proportional storage segments and clears all caches in one tap while keeping offline downloads',
      (tester) async {
        tester.view.physicalSize = const Size(960, 960);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var imageCleared = false;
        var shaderCleared = false;
        final core = _StubCore();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [firaCoreProvider.overrideWithValue(core)],
            child: MaterialApp(
              locale: const Locale('en'),
              theme: firaDarkTheme(),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: StorageCacheSettingsCard(
                    loadCacheStats: () async => const FiraCacheStats(
                      imageMemoryBytes: 4 * 1024 * 1024,
                      diskCacheBytes: 16 * 1024 * 1024,
                      diskFileCount: 40,
                    ),
                    clearCache: () async {
                      imageCleared = true;
                      return 20 * 1024 * 1024;
                    },
                    loadShaderCacheStats: () async => const FiraShaderCacheStats(
                      bytes: 10 * 1024 * 1024,
                      fileCount: 8,
                    ),
                    clearShaderCache: () async {
                      shaderCleared = true;
                      return 10 * 1024 * 1024;
                    },
                    offlineBytesOverride: 50 * 1024 * 1024,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('settings_storage_overview_bar')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('storage_bar_seg_image_cache')), findsOneWidget);
        expect(find.byKey(const Key('storage_bar_seg_shader_cache')), findsOneWidget);
        expect(
          find.byKey(const Key('storage_bar_seg_offline_downloads')),
          findsOneWidget,
        );
        expect(find.text('Total 80.0 MB'), findsOneWidget);

        // One-tap Clear All Caches clears both image + shader caches while preserving offline downloads (50 MB).
        await tester.tap(find.byKey(const Key('settings_clear_all_caches_btn')));
        await tester.pumpAndSettle();

        expect(imageCleared, isTrue);
        expect(shaderCleared, isTrue);
        expect(find.text('Total 50.0 MB'), findsOneWidget);
        expect(find.byKey(const Key('storage_bar_seg_image_cache')), findsNothing);
        expect(find.byKey(const Key('storage_bar_seg_shader_cache')), findsNothing);
        expect(
          find.byKey(const Key('storage_bar_seg_offline_downloads')),
          findsOneWidget,
        );
        expect(find.byType(SnackBar), findsOneWidget);
      },
    );
  });
}

class _MotionTestList extends StatefulWidget {
  const _MotionTestList({required this.items});

  final List<String> items;

  @override
  State<_MotionTestList> createState() => _MotionTestListState();
}

class _MotionTestListState extends State<_MotionTestList>
    with SingleTickerProviderStateMixin {
  late final FiraListMotion _motion = FiraListMotion(vsync: this);
  late List<Object> _keys = firaOccurrenceKeys(widget.items, (s) => s);

  @override
  void didUpdateWidget(covariant _MotionTestList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldKeys = _keys;
    final nextKeys = firaOccurrenceKeys(widget.items, (s) => s);
    _keys = nextKeys;
    _motion.listChanged(
      old: (i) => oldKeys[i],
      oldLength: oldKeys.length,
      now: (i) => nextKeys[i],
      nowLength: nextKeys.length,
    );
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: widget.items.length,
      itemBuilder: (context, i) => FiraListMotionRow(
        motion: _motion,
        index: i,
        child: SizedBox(height: 40, child: Text(widget.items[i])),
      ),
    );
  }
}
