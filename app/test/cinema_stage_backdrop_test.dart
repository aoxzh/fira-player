import 'package:fira_player/src/features/home/cinema_stage_backdrop.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: firaDarkTheme(),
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

  testWidgets('CinemaStageBackdrop uses Mode B 2:3 poster card fallback', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        CinemaStageBackdrop(
          posterPath: '/art/portrait.jpg',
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
    // Crisp 2:3 portrait aspect ratio must be preserved (no stretching to 16:9).
    expect((size.width / size.height), closeTo(2 / 3, 0.02));
  });

  testWidgets('CinemaStageBackdrop renders empty obsidian gradient stage', (
    tester,
  ) async {
    await tester.pumpWidget(_wrap(const CinemaStageBackdrop()));
    expect(find.byKey(const Key('cinema_stage_mode_empty')), findsOneWidget);
  });
}
