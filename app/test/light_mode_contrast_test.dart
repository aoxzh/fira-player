// WCAG AA (>= 4.5:1) contrast regression guard for Warm Ivory Light Mode,
// Obsidian Dark Mode, and Pure Black OLED themes (ported from lekis-music).

import 'dart:math' as math;

import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  test(
    'Warm Ivory Light Mode primary tokens satisfy WCAG AA (>= 4.5:1) contrast',
    () {
      // Primary & secondary text on light surfaces
      expect(
        _contrastRatio(
          FiraPalette.lightOnSurface,
          FiraPalette.lightBackground,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(
          FiraPalette.lightOnSurface,
          FiraPalette.lightSurfaceVariant,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(
          FiraPalette.lightOnSurfaceVariant,
          FiraPalette.lightBackground,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(
          FiraPalette.lightOnSurfaceVariant,
          FiraPalette.lightSurfaceVariant,
        ),
        greaterThanOrEqualTo(4.5),
      );

      // Accent text on light surfaces, accentSoft chip background, and white onAccent
      expect(
        _contrastRatio(FiraPalette.lightAccent, FiraPalette.lightSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(FiraPalette.lightAccent, FiraPalette.lightBackground),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(FiraPalette.lightAccent, FiraPalette.lightAccentSoft),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(FiraColors.light.onAccent, FiraPalette.lightAccent),
        greaterThanOrEqualTo(4.5),
      );

      // Key semantic accents on light surface / background
      expect(
        _contrastRatio(FiraPalette.lightDanger, FiraPalette.lightSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(FiraPalette.lightCinemaCyan, FiraPalette.lightSurface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(FiraPalette.lightFlameGold, FiraPalette.lightBackground),
        greaterThanOrEqualTo(4.5),
      );
    },
  );

  testWidgets(
    'ChoiceChip selected and unselected labels meet WCAG AA (>= 4.5:1) across Light, Dark, and OLED themes',
    (tester) async {
      for (final (name, theme, surface, selectedBg, unselectedBg) in [
        (
          'light',
          firaLightTheme(),
          FiraPalette.lightSurface,
          FiraPalette.lightAccentSoft,
          FiraPalette.lightSurfaceVariant,
        ),
        (
          'dark',
          firaDarkTheme(),
          FiraPalette.darkSurface,
          Color.alphaBlend(
            FiraPalette.darkAccent.withValues(alpha: 0.18),
            FiraPalette.darkSurface,
          ),
          FiraPalette.darkSurfaceVariant,
        ),
        (
          'oled',
          firaDarkTheme(oled: true),
          FiraPalette.oledSurface,
          Color.alphaBlend(
            FiraPalette.darkAccent.withValues(alpha: 0.18),
            FiraPalette.oledSurface,
          ),
          FiraPalette.oledSurfaceVariant,
        ),
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              backgroundColor: surface,
              body: Row(
                children: [
                  ChoiceChip(
                    label: const Text('Selected'),
                    selected: true,
                    onSelected: (_) {},
                  ),
                  ChoiceChip(
                    label: const Text('Unselected'),
                    selected: false,
                    onSelected: (_) {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Color colorOf(String text) {
          final ctx = tester.element(find.text(text));
          return DefaultTextStyle.of(ctx).style.color!;
        }

        final selectedFg = colorOf('Selected');
        final unselectedFg = colorOf('Unselected');

        expect(
          _contrastRatio(selectedFg, selectedBg),
          greaterThanOrEqualTo(4.5),
          reason:
              '$name selected ChoiceChip contrast too low: $selectedFg on $selectedBg',
        );
        expect(
          _contrastRatio(unselectedFg, unselectedBg),
          greaterThanOrEqualTo(4.5),
          reason:
              '$name unselected ChoiceChip contrast too low: $unselectedFg on $unselectedBg',
        );
        if (name == 'light') {
          expect(selectedFg, isNot(Colors.white));
          expect(unselectedFg, isNot(Colors.white));
        }
      }
    },
  );

  testWidgets(
    'FiraMetaTag neutral, accent, and danger tones stay readable in Warm Ivory Light Mode',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: firaLightTheme(),
          home: const Scaffold(
            body: Row(
              children: [
                FiraMetaTag(label: '4K'),
                FiraMetaTag(label: 'ACTIVE', tone: FiraMetaTagTone.accent),
                FiraMetaTag(label: 'ERROR', tone: FiraMetaTagTone.danger),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Text textWidget(String label) => tester.widget<Text>(find.text(label));

      final neutralColor = textWidget('4K').style!.color!;
      final accentColor = textWidget('ACTIVE').style!.color!;
      final dangerColor = textWidget('ERROR').style!.color!;

      expect(
        _contrastRatio(neutralColor, FiraPalette.lightSurfaceVariant),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(
          accentColor,
          Color.alphaBlend(
            FiraPalette.lightAccent.withValues(alpha: 0.10),
            FiraPalette.lightSurface,
          ),
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        _contrastRatio(
          dangerColor,
          Color.alphaBlend(
            FiraPalette.lightDanger.withValues(alpha: 0.10),
            FiraPalette.lightSurface,
          ),
        ),
        greaterThanOrEqualTo(4.5),
      );
    },
  );
}
