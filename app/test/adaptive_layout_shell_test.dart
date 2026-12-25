import 'dart:convert';
import 'dart:io';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/adaptive_layout.dart';
import 'package:fira_player/src/shell/app_shell.dart';
import 'package:fira_player/src/shell/floating_nav_bar.dart';
import 'package:fira_player/src/shell/glass_sidebar.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/fira_adaptive_sheet.dart';
import 'package:fira_player/src/widgets/fira_motion.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapTestApp(
  Widget child, {
  TargetPlatform platform = TargetPlatform.android,
  bool oled = false,
  bool light = false,
  List<DisplayFeature> displayFeatures = const [],
  Size? mediaSize,
}) {
  final baseTheme = light ? firaLightTheme() : firaDarkTheme(oled: oled);
  return ProviderScope(
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: baseTheme.copyWith(platform: platform),
      builder: (context, inner) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(
            size: mediaSize ?? mq.size,
            displayFeatures: displayFeatures,
          ),
          child: inner ?? const SizedBox.shrink(),
        );
      },
      home: child,
    ),
  );
}

void main() {
  group('Design Tokens Sync, Concentric Radii & M3E Springs', () {
    test('design/tokens.json stays synced with FiraPalette, FiraRadius & FiraSizes', () {
      final jsonFile = File('../design/tokens.json');
      expect(jsonFile.existsSync(), isTrue);
      final map = jsonDecode(jsonFile.readAsStringSync()) as Map<String, dynamic>;

      final dark = (map['color'] as Map)['dark'] as Map;
      expect(dark['background'], '#07070A');
      expect(dark['surface'], '#101015');
      expect(dark['surfaceVariant'], '#181820');
      expect(dark['accent'], '#FF6B1A');

      final sizes = map['size'] as Map;
      expect(sizes['desktopSidebarWidth'], FiraSizes.desktopSidebarWidth);
      expect(
        sizes['desktopSidebarCompactWidth'],
        FiraSizes.desktopSidebarCompactWidth,
      );
      expect(sizes['mediumRailWidth'], FiraSizes.mediumRailWidth);
      expect(sizes['floatingNavHeight'], FiraSizes.floatingNavHeight);
      expect(
        sizes['floatingNavCollapsedHeight'],
        FiraSizes.floatingNavCollapsedHeight,
      );

      final radius = map['radius'] as Map;
      expect(radius['button'], FiraRadius.button);
      expect(radius['panel'], FiraRadius.panel);
      expect(radius['concentricMin'], FiraRadius.concentricMin);
    });

    test('concentricRadius enforces max(minRadius, outer - padding)', () {
      expect(concentricRadius(24, 8), 16);
      expect(concentricRadius(20, 8), 12);
      expect(concentricRadius(10, 8), 4);
      expect(concentricRadius(6, 12), 4);
      expect(
        FiraRadius.concentricBorderRadius(20, 8),
        BorderRadius.circular(12),
      );
    });

    test('FiraSprings Spatial curves bounce while Effects curves are critically damped', () {
      expect(FiraSprings.fastSpatialCurve.transform(0.0), 0.0);
      expect(FiraSprings.fastSpatialCurve.transform(1.0), 1.0);
      expect(FiraSprings.defaultSpatialCurve.transform(1.0), 1.0);
      expect(FiraSprings.fastEffectsCurve.transform(0.0), 0.0);
      expect(FiraSprings.fastEffectsCurve.transform(1.0), 1.0);

      // Spatial fast spring (dampingRatio 0.68) exhibits subtle overshoot > 1.0
      final spatialSamples = [
        for (var i = 1; i < 40; i++)
          FiraSprings.fastSpatialCurve.transform(i / 40.0),
      ];
      expect(spatialSamples.any((v) => v > 1.0), isTrue);

      // Critically damped Effects spring (dampingRatio 1.0) never overshoots > 1.001
      final effectSamples = [
        for (var i = 1; i < 40; i++)
          FiraSprings.fastEffectsCurve.transform(i / 40.0),
      ];
      expect(effectSamples.every((v) => v <= 1.001), isTrue);
    });
  });

  group('Liquid Glass Surface Primitives', () {
    testWidgets('FiraGlassSurface renders specular rim and enforces GPU blur budget', (
      tester,
    ) async {
      expect(
        FiraGlassSurface.shouldUseBlur(
          enableDesktopBlur: true,
          platform: TargetPlatform.android,
        ),
        isFalse,
      );
      expect(
        FiraGlassSurface.shouldUseBlur(
          enableDesktopBlur: true,
          platform: TargetPlatform.iOS,
        ),
        isTrue,
      );
      expect(
        FiraGlassSurface.shouldUseBlur(
          enableDesktopBlur: true,
          platform: TargetPlatform.macOS,
        ),
        isTrue,
      );

      await tester.pumpWidget(
        _wrapTestApp(
          const Scaffold(
            body: Column(
              children: [
                FiraGlassSurface(
                  tier: FiraGlassTier.pill,
                  enableDesktopBlur: true,
                  showShadow: true,
                  child: Text('Pill Glass'),
                ),
                FiraScrollEdgeScrim(),
              ],
            ),
          ),
          platform: TargetPlatform.android,
          oled: true,
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is CustomPaint && w.foregroundPainter is FiraSpecularRimPainter,
        ),
        findsOneWidget,
      );
      expect(find.byType(FiraScrollEdgeScrim), findsOneWidget);

      await tester.pumpWidget(
        _wrapTestApp(
          const Scaffold(
            body: FiraGlassSurface(
              tier: FiraGlassTier.bar,
              enableDesktopBlur: true,
              showShadow: true,
              child: Text('Light Glass'),
            ),
          ),
          platform: TargetPlatform.windows,
          light: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsOneWidget);
    });
  });

  group('Android 16 Adaptive Breakpoints & Foldable Posture Engine', () {
    test('5-tier WindowWidthClass and 3-tier WindowHeightClass classify boundaries accurately', () {
      expect(WindowWidthClass.fromWidth(360), WindowWidthClass.compact);
      expect(WindowWidthClass.fromWidth(599.9), WindowWidthClass.compact);
      expect(WindowWidthClass.fromWidth(600), WindowWidthClass.medium);
      expect(WindowWidthClass.fromWidth(839.9), WindowWidthClass.medium);
      expect(WindowWidthClass.fromWidth(840), WindowWidthClass.expanded);
      expect(WindowWidthClass.fromWidth(1199.9), WindowWidthClass.expanded);
      expect(WindowWidthClass.fromWidth(1200), WindowWidthClass.large);
      expect(WindowWidthClass.fromWidth(1599.9), WindowWidthClass.large);
      expect(WindowWidthClass.fromWidth(1600), WindowWidthClass.extraLarge);

      expect(WindowHeightClass.fromHeight(420), WindowHeightClass.compact);
      expect(WindowHeightClass.fromHeight(480), WindowHeightClass.medium);
      expect(WindowHeightClass.fromHeight(899), WindowHeightClass.medium);
      expect(WindowHeightClass.fromHeight(900), WindowHeightClass.expanded);
    });

    test('detects horizontal tabletop hinge and computes hinge-safe vertical split', () {
      const hingeRect = Rect.fromLTWH(0, 390, 840, 20);
      final info = FiraAdaptiveInfo.fromMedia(
        size: const Size(840, 800),
        displayFeatures: const [
          DisplayFeature(
            bounds: hingeRect,
            type: DisplayFeatureType.hinge,
            state: DisplayFeatureState.postureHalfOpened,
          ),
        ],
      );

      expect(info.posture, FoldablePosture.tabletop);
      expect(info.isTabletop, isTrue);
      expect(info.hasHorizontalHinge, isTrue);
      expect(info.isTabletOrFoldable, isTrue);
      expect(info.hingeBounds, hingeRect);
      expect(info.topPaneHeight, 390);
      expect(info.bottomPaneHeight, 390);

      final (topH, gapH, bottomH) = info.hingeSafeVerticalSplit(800);
      expect(topH, closeTo(390, 0.5));
      expect(gapH, closeTo(20, 0.5));
      expect(bottomH, closeTo(390, 0.5));
    });

    test('detects vertical book hinge and zero-width spanned vertical fold', () {
      const bookHinge = Rect.fromLTWH(350, 0, 24, 820);
      final book = FiraAdaptiveInfo.fromMedia(
        size: const Size(724, 820),
        displayFeatures: const [
          DisplayFeature(
            bounds: bookHinge,
            type: DisplayFeatureType.hinge,
            state: DisplayFeatureState.postureHalfOpened,
          ),
        ],
      );
      expect(book.posture, FoldablePosture.book);
      expect(book.isBookPosture, isTrue);
      expect(book.shouldUseTwoPane, isTrue);
      expect(book.leftPaneWidth, 350);
      expect(book.rightPaneWidth, 350);

      // Zero-width vertical fold (bounds.isEmpty == true in dart:ui) still recognized!
      const zeroWidthFold = Rect.fromLTWH(360, 0, 0, 800);
      final spanned = FiraAdaptiveInfo.fromMedia(
        size: const Size(720, 800),
        displayFeatures: const [
          DisplayFeature(
            bounds: zeroWidthFold,
            type: DisplayFeatureType.fold,
            state: DisplayFeatureState.postureFlat,
          ),
        ],
      );
      expect(spanned.posture, FoldablePosture.spannedVertical);
      expect(spanned.hasVerticalHinge, isTrue);
      expect(spanned.shouldUseTwoPane, isTrue);
      final (leftW, gapW, rightW) = spanned.hingeSafeHorizontalSplit(720);
      expect(gapW, greaterThanOrEqualTo(16));
      expect(leftW + gapW + rightW, closeTo(720, 0.1));
    });

    testWidgets('FiraTwoPane aligns panes around vertical hinge and collapses on compact width', (
      tester,
    ) async {
      // 1. Vertical book hinge on 740px foldable: activates two-pane and avoids hinge rect [356..384]
      tester.view.physicalSize = const Size(740, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const hinge = Rect.fromLTWH(356, 0, 28, 800);
      await tester.pumpWidget(
        _wrapTestApp(
          const Scaffold(
            body: FiraTwoPane(
              startPane: ColoredBox(
                key: Key('start_pane'),
                color: Colors.red,
                child: SizedBox.expand(),
              ),
              endPane: ColoredBox(
                key: Key('end_pane'),
                color: Colors.blue,
                child: SizedBox.expand(),
              ),
            ),
          ),
          mediaSize: const Size(740, 800),
          displayFeatures: const [
            DisplayFeature(
              bounds: hinge,
              type: DisplayFeatureType.hinge,
              state: DisplayFeatureState.postureHalfOpened,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final startRect = tester.getRect(find.byKey(const Key('start_pane')));
      final endRect = tester.getRect(find.byKey(const Key('end_pane')));
      expect(startRect.right, lessThanOrEqualTo(hinge.left + 0.5));
      expect(endRect.left, greaterThanOrEqualTo(hinge.right - 0.5));

      // 2. Compact phone width (400px flat): collapses smoothly via compactBuilder
      tester.view.physicalSize = const Size(400, 800);
      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: FiraTwoPane(
              startPane: const Text('Start Pane'),
              endPane: const Text('End Pane'),
              compactBuilder: (_, start, _) => Container(
                key: const Key('compact_fallback'),
                child: start,
              ),
            ),
          ),
          mediaSize: const Size(400, 800),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('compact_fallback')), findsOneWidget);
      expect(find.text('End Pane'), findsNothing);
    });
  });

  group('Hinge-Safe Adaptive Sheets & Dialogs', () {
    testWidgets('showFiraAdaptiveSheet uses bottom sheet on compact and glass side-sheet on expanded', (
      tester,
    ) async {
      // Compact phone -> rounded glass bottom sheet
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => FilledButton(
                onPressed: () => showFiraAdaptiveSheet<void>(
                  context: ctx,
                  title: 'Track Picker',
                  builder: (_) => const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Audio Track 1'),
                  ),
                ),
                child: const Text('Open Sheet'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fira_adaptive_bottom_sheet')), findsOneWidget);
      expect(find.text('Audio Track 1'), findsOneWidget);

      // Dismiss and switch to expanded tablet -> right-anchored Floating Glass Side Sheet
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(1100, 800);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fira_adaptive_side_sheet')), findsOneWidget);
      expect(find.byType(DisplayFeatureSubScreen), findsWidgets);

      await tester.tap(find.byKey(const Key('fira_adaptive_sheet_close_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fira_adaptive_side_sheet')), findsNothing);
    });
  });

  group('Refined Floating Liquid Glass Shell Across Breakpoints', () {
    testWidgets('compact phone renders floating capsule nav bar, detached Search orb, and collapses on downward scroll', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final scrollCollapse = FiraScrollCollapseController();
      addTearDown(scrollCollapse.dispose);

      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            extendBody: true,
            body: NotificationListener<ScrollNotification>(
              onNotification: scrollCollapse.handleScrollNotification,
              child: ListView.builder(
                key: const Key('compact_scroll_list'),
                itemCount: 40,
                itemBuilder: (_, i) => SizedBox(
                  height: 64,
                  child: Text('Cinema Row $i'),
                ),
              ),
            ),
            bottomNavigationBar: ListenableBuilder(
              listenable: scrollCollapse,
              builder: (context, _) => FiraFloatingNavBar(
                destinations: const [
                  FiraFloatingNavDestination(
                    icon: Icons.explore_outlined,
                    selectedIcon: Icons.explore_rounded,
                    label: 'Home',
                  ),
                  FiraFloatingNavDestination(
                    icon: Icons.video_library_outlined,
                    selectedIcon: Icons.video_library_rounded,
                    label: 'Library',
                  ),
                  FiraFloatingNavDestination(
                    icon: Icons.live_tv_outlined,
                    selectedIcon: Icons.live_tv_rounded,
                    label: 'Anime',
                  ),
                  FiraFloatingNavDestination(
                    icon: Icons.tv_outlined,
                    selectedIcon: Icons.tv_rounded,
                    label: 'Live TV',
                  ),
                  FiraFloatingNavDestination(
                    icon: Icons.settings_outlined,
                    selectedIcon: Icons.settings_rounded,
                    label: 'Settings',
                  ),
                ],
                selectedIndex: 0,
                isBarDestinationActive: true,
                onDestinationSelected: (_) {},
                onOpenSearch: () {},
                searchLabel: 'Search',
                isSearchActive: false,
                collapsed: scrollCollapse.isCollapsed,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fira_floating_nav_capsule')), findsOneWidget);
      expect(find.byKey(const Key('mobile_nav_search_btn')), findsOneWidget);
      expect(scrollCollapse.isCollapsed, isFalse);
      expect(
        tester.getSize(find.byKey(const Key('fira_floating_nav_capsule'))).height,
        FiraSizes.floatingNavHeight,
      );

      // Scroll downward -> bar minimizes with spring animation
      await tester.drag(
        find.byKey(const Key('compact_scroll_list')),
        const Offset(0, -320),
      );
      await tester.pumpAndSettle();
      expect(scrollCollapse.isCollapsed, isTrue);
      expect(
        tester.getSize(find.byKey(const Key('fira_floating_nav_capsule'))).height,
        FiraSizes.floatingNavCollapsedHeight,
      );

      // Scroll upward -> bar expands back cleanly
      await tester.drag(
        find.byKey(const Key('compact_scroll_list')),
        const Offset(0, 180),
      );
      await tester.pumpAndSettle();
      expect(scrollCollapse.isCollapsed, isFalse);
      expect(
        tester.getSize(find.byKey(const Key('fira_floating_nav_capsule'))).height,
        FiraSizes.floatingNavHeight,
      );
    });

    testWidgets('medium unfolded foldable renders FiraMediumGlassRail with zero overflow and tools menu', (
      tester,
    ) async {
      // Short unfolded square foldable viewport (680 x 560)
      tester.view.physicalSize = const Size(680, 560);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapTestApp(const FiraAppShell(), platform: TargetPlatform.android),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FiraMediumGlassRail), findsOneWidget);
      expect(find.byKey(const Key('fira_medium_glass_rail')), findsOneWidget);
      expect(find.byKey(const Key('medium_rail_tools_btn')), findsOneWidget);

      // Open quick tools overflow menu (URL / Downloads / Plugins)
      await tester.tap(find.byKey(const Key('medium_rail_tools_btn')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(PopupMenuItem<String>),
          matching: find.text('Open URL'),
        ),
        findsOneWidget,
      );
      expect(find.byType(PopupMenuItem<String>), findsNWidgets(3));
    });

    testWidgets('expanded & large tablet/desktop renders inset FiraGlassSidebar', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapTestApp(const FiraAppShell(), platform: TargetPlatform.windows),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FiraGlassSidebar), findsOneWidget);
      expect(find.byKey(const Key('fira_glass_sidebar')), findsOneWidget);
      expect(find.byKey(const Key('cinema_rail_collapse_btn')), findsOneWidget);
    });

    testWidgets('FiraScrollCollapseController ignores horizontal shelf scrolling', (
      tester,
    ) async {
      final ctrl = FiraScrollCollapseController();
      addTearDown(ctrl.dispose);

      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: NotificationListener<ScrollNotification>(
              onNotification: ctrl.handleScrollNotification,
              child: ListView.builder(
                key: const Key('horizontal_shelf_list'),
                scrollDirection: Axis.horizontal,
                itemCount: 20,
                itemBuilder: (_, i) => SizedBox(width: 140, child: Text('P$i')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(
        find.byKey(const Key('horizontal_shelf_list')),
        const Offset(-400, 0),
      );
      await tester.pumpAndSettle();
      expect(ctrl.isCollapsed, isFalse);
    });
  });
}
