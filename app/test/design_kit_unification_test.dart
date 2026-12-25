import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/home/home_hero_banner.dart';
import 'package:fira_player/src/features/home/home_page.dart';
import 'package:fira_player/src/features/home/home_quickstart_hero.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/widgets/fira_mascot.dart';
import 'package:fira_player/src/widgets/fira_motion.dart' as motion;
import 'package:fira_player/src/widgets/tech_badge.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  bool dark = true,
}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      theme: dark ? firaDarkTheme() : firaLightTheme(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  group('Obsidian Cinema Tokens & Theme Unification', () {
    test('4-stop radius scale, semantic colors, and glass restraint tokens stay synced', () {
      expect(FiraRadius.tag, 6);
      expect(FiraRadius.control, 10);
      expect(FiraRadius.card, 14);
      expect(FiraRadius.pill, 999);

      expect(FiraGlassTokens.darkRimTopAlpha, 0.14);
      expect(FiraPalette.darkGlassSheen, const Color(0x0AFFFFFF));
      expect(FiraPalette.darkSuccess, const Color(0xFF34C759));
      expect(FiraPalette.darkWarning, const Color(0xFFE5A93C));
      expect(FiraPalette.lightSuccess, const Color(0xFF1B8A3E));
      expect(FiraPalette.lightWarning, const Color(0xFFB4690E));

      expect(FiraColors.dark.success, FiraPalette.darkSuccess);
      expect(FiraColors.dark.warning, FiraPalette.darkWarning);
      expect(FiraColors.light.success, FiraPalette.lightSuccess);
      expect(FiraColors.light.warning, FiraPalette.lightWarning);

      final lerped = FiraColors.light.lerp(FiraColors.dark, 1.0);
      expect(lerped.success, FiraPalette.darkSuccess);
      expect(lerped.warning, FiraPalette.darkWarning);

      final jsonFile = File('../design/tokens.json');
      expect(jsonFile.existsSync(), isTrue);
      final map = jsonDecode(jsonFile.readAsStringSync()) as Map<String, dynamic>;
      final radius = map['radius'] as Map<String, dynamic>;
      expect(radius['tag'], FiraRadius.tag);
      expect(radius['control'], FiraRadius.control);
      expect(radius['card'], FiraRadius.card);

      final glass = map['glass'] as Map<String, dynamic>;
      expect(glass['darkRimTopAlpha'], FiraGlassTokens.darkRimTopAlpha);

      final darkColors = (map['color'] as Map<String, dynamic>)['dark']
          as Map<String, dynamic>;
      expect(darkColors['success'], '#34C759');
      expect(darkColors['warning'], '#E5A93C');
      expect(darkColors['glassSheen'], '#0AFFFFFF');
    });

    test('firaDarkTheme unifies button, card, chip, and input radii to control=10 / card=14', () {
      final theme = firaDarkTheme();

      final filledShape =
          theme.filledButtonTheme.style?.shape?.resolve(const {})
              as RoundedRectangleBorder?;
      expect(
        filledShape?.borderRadius,
        BorderRadius.circular(FiraRadius.control),
      );

      final outlinedShape =
          theme.outlinedButtonTheme.style?.shape?.resolve(const {})
              as RoundedRectangleBorder?;
      expect(
        outlinedShape?.borderRadius,
        BorderRadius.circular(FiraRadius.control),
      );

      final cardShape = theme.cardTheme.shape as RoundedRectangleBorder?;
      expect(cardShape?.borderRadius, BorderRadius.circular(FiraRadius.card));

      final chipShape = theme.chipTheme.shape as RoundedRectangleBorder?;
      expect(chipShape?.borderRadius, BorderRadius.circular(FiraRadius.control));

      final inputBorder = theme.inputDecorationTheme.border as OutlineInputBorder?;
      expect(
        inputBorder?.borderRadius,
        BorderRadius.circular(FiraRadius.control),
      );
      expect(theme.colorScheme.secondaryContainer, FiraColors.dark.surfaceVariant);
    });
  });

  group('Fira UI Kit Primitives', () {
    testWidgets('FiraPageHeader renders title, subtitle, leading, and actions cleanly', (
      tester,
    ) async {
      var actionTapped = false;
      await tester.pumpWidget(
        _wrapApp(
          FiraPageHeader(
            title: 'Library',
            subtitle: '248 movies & shows',
            leading: const Icon(Icons.movie_outlined),
            padding: const EdgeInsets.all(16),
            actions: [
              OutlinedButton(
                onPressed: () => actionTapped = true,
                child: const Text('Tools'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Library'), findsOneWidget);
      expect(find.text('248 movies & shows'), findsOneWidget);
      expect(find.byIcon(Icons.movie_outlined), findsOneWidget);
      await tester.tap(find.text('Tools'));
      expect(actionTapped, isTrue);
    });

    testWidgets('FiraSectionHeader has no orange vertical bar and is re-exported by fira_motion', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const Padding(
            padding: EdgeInsets.all(16),
            child: motion.FiraSectionHeader(
              title: 'Continue Watching',
              count: 12,
              subtitle: 'Synced',
              trailing: Text('See all'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FiraSectionHeader), findsOneWidget);
      expect(find.text('Continue Watching'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      expect(find.text('Synced'), findsOneWidget);
      expect(find.text('See all'), findsOneWidget);

      // No orange decorative vertical bar or boxed count pill inside header.
      final containers = tester.widgetList<Container>(
        find.descendant(
          of: find.byType(FiraSectionHeader),
          matching: find.byType(Container),
        ),
      );
      expect(containers, isEmpty);
    });

    testWidgets('FiraSurfaceCard supports neutral, selected, error, and interactive modes', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        _wrapApp(
          Column(
            children: [
              const FiraSurfaceCard(
                key: Key('neutral_card'),
                child: Text('Neutral Card'),
              ),
              const FiraSurfaceCard(
                key: Key('selected_card'),
                selected: true,
                child: Text('Selected Card'),
              ),
              const FiraSurfaceCard(
                key: Key('error_card'),
                isError: true,
                child: Text('Error Card'),
              ),
              FiraSurfaceCard(
                key: const Key('tap_card'),
                onTap: () => tapped = true,
                child: const Text('Interactive Card'),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Neutral Card'), findsOneWidget);
      expect(find.text('Selected Card'), findsOneWidget);
      expect(find.text('Error Card'), findsOneWidget);

      final neutralBox = tester.widget<Container>(
        find.descendant(
          of: find.byKey(const Key('neutral_card')),
          matching: find.byType(Container),
        ),
      );
      final neutralDec = neutralBox.decoration! as BoxDecoration;
      expect(neutralDec.borderRadius, BorderRadius.circular(FiraRadius.card));
      expect(neutralDec.gradient, isNull);
      expect(neutralDec.boxShadow, isNull);

      await tester.tap(find.byKey(const Key('tap_card')));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });

    testWidgets('FiraMetaTag renders all semantic tones and TechBadge delegates to monochrome neutral', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const Wrap(
            spacing: 8,
            children: [
              FiraMetaTag(label: '4K'),
              FiraMetaTag(label: 'NEW', tone: FiraMetaTagTone.accent),
              FiraMetaTag(label: 'ONLINE', tone: FiraMetaTagTone.success),
              FiraMetaTag(
                label: 'OFFLINE',
                tone: FiraMetaTagTone.danger,
                icon: Icons.error_outline,
              ),
              TechBadge(label: 'LEGACY CYAN', tone: TechBadgeTone.cyan),
              TechBadge(label: 'LEGACY GOLD', tone: TechBadgeTone.gold),
              TechBadge(label: 'LEGACY FLAME', tone: TechBadgeTone.flame),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FiraMetaTag), findsNWidgets(7));

      for (final legacyLabel in ['LEGACY CYAN', 'LEGACY GOLD', 'LEGACY FLAME']) {
        final delegatedTag = tester.widget<FiraMetaTag>(
          find.ancestor(
            of: find.text(legacyLabel),
            matching: find.byType(FiraMetaTag),
          ),
        );
        expect(delegatedTag.tone, FiraMetaTagTone.neutral);
      }
    });

    testWidgets('FiraGroupedList and FiraListRow render inset grouped rows with bare monochrome icons', (
      tester,
    ) async {
      var primaryTapped = false;
      var disabledTapped = false;
      await tester.pumpWidget(
        _wrapApp(
          FiraGroupedList(
            children: [
              FiraListRow(
                icon: Icons.dns_rounded,
                title: 'Media Servers',
                subtitle: 'Jellyfin, Emby, Plex',
                badge: const FiraMetaTag(label: '2'),
                onTap: () => primaryTapped = true,
              ),
              FiraListRow(
                icon: Icons.lock_outline_rounded,
                title: 'Locked Option',
                enabled: false,
                onTap: () => disabledTapped = true,
              ),
              FiraListRow(
                icon: Icons.delete_outline_rounded,
                title: 'Clear Cache',
                destructive: true,
                onTap: () {},
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FiraSurfaceCard), findsOneWidget);
      expect(find.byType(Divider), findsNWidgets(2));
      expect(find.text('Media Servers'), findsOneWidget);
      expect(find.text('Jellyfin, Emby, Plex'), findsOneWidget);
      expect(find.text('Clear Cache'), findsOneWidget);

      await tester.tap(find.text('Media Servers'));
      await tester.pumpAndSettle();
      expect(primaryTapped, isTrue);

      await tester.tap(find.text('Locked Option'));
      await tester.pumpAndSettle();
      expect(disabledTapped, isFalse);
    });

    testWidgets('FiraEmptyState has no radial-gradient neon halo', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const FiraEmptyState(
            pose: FiraMascotPose.happy,
            title: 'Nothing Here',
            body: 'Add a source to populate your library.',
          ),
        ),
      );
      await tester.pumpAndSettle();

      final containers = tester.widgetList<Container>(
        find.descendant(
          of: find.byType(FiraEmptyState),
          matching: find.byType(Container),
        ),
      );
      for (final c in containers) {
        final dec = c.decoration;
        if (dec is BoxDecoration) {
          expect(dec.gradient, isNull);
        }
      }
    });
  });

  group('De-Slopped Home Screens', () {
    testWidgets('HomeQuickStartHero uses FiraSurfaceCard, accent CTA, no gradients/eyebrow, and preserves all keys', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var openSources = 0;
      var autoScan = 0;
      var openLocal = 0;
      var openDisc = 0;
      var openUrl = 0;

      await tester.pumpWidget(
        _wrapApp(
          HomeQuickStartHero(
            onOpenSources: () => openSources++,
            onAutoScanLocal: () => autoScan++,
            onOpenLocalVideo: () => openLocal++,
            onOpenDisc: () => openDisc++,
            onOpenUrl: () => openUrl++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Preserved keys
      expect(find.byKey(const Key('home_cinema_setup_hero')), findsOneWidget);
      expect(
        find.byKey(const Key('home_quickstart_add_source_cta')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('home_quickstart_lan_nas')), findsOneWidget);
      expect(
        find.byKey(const Key('home_quickstart_media_server')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('home_quickstart_local_folder')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('home_quickstart_bluray_file')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('home_open_disc_btn')), findsOneWidget);
      expect(find.byKey(const Key('home_open_url_btn')), findsOneWidget);
      expect(find.byKey(const Key('home_auto_scan_btn')), findsOneWidget);

      // Anti-slop checks: no CINEMA SETUP eyebrow pill, no gradients, no OutlinedButton wall
      expect(find.text('CINEMA SETUP'), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.byType(FiraSurfaceCard), findsNWidgets(5));

      for (final c in tester.widgetList<Container>(
        find.descendant(
          of: find.byType(HomeQuickStartHero),
          matching: find.byType(Container),
        ),
      )) {
        final dec = c.decoration;
        if (dec is BoxDecoration) {
          expect(dec.gradient, isNull);
        }
      }

      await tester.tap(find.byKey(const Key('home_quickstart_add_source_cta')));
      await tester.tap(find.byKey(const Key('home_open_url_btn')));
      await tester.tap(find.byKey(const Key('home_open_disc_btn')));
      await tester.tap(find.byKey(const Key('home_auto_scan_btn')));
      await tester.pumpAndSettle();

      expect(openSources, 1);
      expect(openUrl, 1);
      expect(openDisc, 1);
      expect(autoScan, 1);
      expect(openLocal, 0);
    });

    testWidgets('HomeHeroBanner strips neon dot and ALL-CAPS eyebrow while preserving keys', (
      tester,
    ) async {
      const item = FiraMediaItem(
        id: 1,
        uid: 'movie:blade_runner',
        kind: 'movie',
        title: 'Blade Runner 2049',
        year: 2017,
        rating: 8.4,
        overview: 'A young blade runner discovers a long-buried secret.',
        durationMs: 9840000,
        resolutionBadge: '4K',
        hdrBadge: 'HDR10',
        positionMs: 0,
        isWatched: false,
        isFavorite: true,
        childCount: 0,
      );

      await tester.pumpWidget(
        _wrapApp(
          HomeHeroBanner(
            items: const [item],
            onPlay: (_) {},
            onOpenDetail: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home_hero_stage')), findsOneWidget);
      expect(find.byKey(const Key('hero_play_cta')), findsOneWidget);
      expect(find.byKey(const Key('hero_details_cta')), findsOneWidget);
      expect(find.text('FEATURED'), findsNothing);
      expect(find.text('Featured'), findsOneWidget);
      expect(find.byType(FiraMetaTag), findsNWidgets(2));
    });

    testWidgets('HomePage uses FiraPageHeader when hero shelf is disabled', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const sample = FiraMediaItem(
        id: 2,
        uid: 'movie:arrival',
        kind: 'movie',
        title: 'Arrival',
        year: 2016,
        rating: 8.0,
        durationMs: 6960000,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );

      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container
          .read(homeShelvesConfigProvider.notifier)
          .toggleShelf(HomeShelfKind.heroBanner.wireValue, false);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            theme: firaDarkTheme(),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: HomePage(
                onOpenSources: () {},
                initialContinueWatching: const [],
                initialNextUp: const [],
                initialRecent: const [sample],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FiraPageHeader), findsOneWidget);
      expect(find.byKey(const Key('home_top_actions_capsule')), findsOneWidget);
      expect(
        find.byKey(const Key('home_customize_shelves_btn')),
        findsOneWidget,
      );
    });
  });
}
