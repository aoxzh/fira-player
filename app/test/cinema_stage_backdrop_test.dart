import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/home/cinema_stage_backdrop.dart';
import 'package:fira_player/src/features/home/tv_spotlight_header.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? firaDarkTheme(),
  home: Scaffold(body: Center(child: SizedBox(width: 640, child: child))),
);

void main() {
  test('resolveCinemaStageBackdropMode selects expected mode', () {
    expect(
      resolveCinemaStageBackdropMode(
        backdropPath: '/art/bg.jpg',
        posterPath: '/art/poster.jpg',
      ),
      CinemaStageBackdropMode.featheredLandscape,
    );
    expect(
      resolveCinemaStageBackdropMode(
        backdropPath: '  ',
        posterPath: '/art/poster.jpg',
      ),
      CinemaStageBackdropMode.ambientPosterFallback,
    );
    expect(
      resolveCinemaStageBackdropMode(backdropPath: null, posterPath: ''),
      CinemaStageBackdropMode.empty,
    );
  });

  testWidgets('CinemaStageBackdrop renders landscape mode when backdrop exists', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        CinemaStageBackdrop(
          backdropPath: '/art/wide.jpg',
          posterPath: '/art/poster.jpg',
          imageBuilder: (_, path, fit) => ColoredBox(
            key: Key('img_${path}_$fit'),
            color: FiraPalette.darkSurfaceElevated,
          ),
          child: const Text('Featured Title'),
        ),
      ),
    );

    expect(find.byKey(const Key('cinema_stage_mode_landscape')), findsOneWidget);
    expect(find.byKey(const Key('cinema_stage_poster_card')), findsNothing);
    expect(find.text('Featured Title'), findsOneWidget);
  });

  testWidgets('CinemaStageBackdrop uses Mode B 2:3 poster card above feathers and clamps to height', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        CinemaStageBackdrop(
          posterPath: '/art/portrait.jpg',
          maxHeight: 252, // 720p TV TvSpotlightHeader height
          imageBuilder: (_, path, fit) => ColoredBox(
            key: Key('img_${path}_$fit'),
            color: FiraPalette.darkSurfaceVariant,
          ),
        ),
      ),
    );

    expect(
      find.byKey(const Key('cinema_stage_mode_poster_fallback')),
      findsOneWidget,
    );
    final card = find.byKey(const Key('cinema_stage_poster_card'));
    expect(card, findsOneWidget);
    final size = tester.getSize(card);
    // Crisp 2:3 portrait aspect ratio must be preserved and fit within maxHeight - 32.
    expect((size.width / size.height), closeTo(2 / 3, 0.02));
    expect(size.height, lessThanOrEqualTo(252 - 32 + 0.5));
    expect(tester.takeException(), isNull);

    // Poster overlay must be painted AFTER the 3 IgnorePointer S-curve feathers in the Stack.
    final stageStack = tester.widget<Stack>(
      find
          .descendant(
            of: find.byKey(const Key('cinema_stage_backdrop')),
            matching: find.byType(Stack),
          )
          .first,
    );
    final lastFeatherIdx = stageStack.children.lastIndexWhere(
      (w) => w is IgnorePointer,
    );
    final posterOverlayIdx = stageStack.children.indexWhere(
      (w) => w is LayoutBuilder,
    );
    expect(lastFeatherIdx, greaterThanOrEqualTo(0));
    expect(posterOverlayIdx, greaterThan(lastFeatherIdx));
  });

  testWidgets('CinemaStageBackdrop renders empty obsidian gradient stage', (
    tester,
  ) async {
    await tester.pumpWidget(_wrap(const CinemaStageBackdrop()));
    expect(find.byKey(const Key('cinema_stage_mode_empty')), findsOneWidget);
  });

  testWidgets('TvSpotlightHeader renders cleanly on 720p TV in Light and Dark without duplicate scrims', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    const item = FiraMediaItem(
      id: 7,
      uid: 'm:7',
      kind: 'movie',
      title: 'Blade Runner 2049',
      year: 2017,
      rating: 8.1,
      overview: 'A young blade runner unearths a long-buried secret.',
      durationMs: 9800000,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    );

    for (final theme in [firaDarkTheme(), firaLightTheme()]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Scaffold(
            body: TvSpotlightHeader(item: item),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final headerStack = tester.widget<Stack>(
        find
            .descendant(
              of: find.byKey(const Key('tv_spotlight_header')),
              matching: find.byType(Stack),
            )
            .first,
      );
      // No duplicate DecoratedBox scrims directly inside TvSpotlightHeader's root Stack.
      expect(headerStack.children.whereType<DecoratedBox>(), isEmpty);
      expect(tester.takeException(), isNull);
    }
  });
}
