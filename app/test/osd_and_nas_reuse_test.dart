import 'dart:convert';
import 'dart:io';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/sources/network_source_dialog.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Player OSD auto-hide timing & ~50% translucent glass', () {
    test('FiraDurations.osdAutoHide and FiraGlassTokens.osdOpacity match design/tokens.json', () {
      expect(FiraDurations.osdAutoHide, const Duration(milliseconds: 1500));
      expect(FiraGlassTokens.osdOpacity, 0.50);

      final map =
          jsonDecode(File('../design/tokens.json').readAsStringSync())
              as Map<String, dynamic>;
      final motion = (map['motion'] as Map)['durationMs'] as Map;
      final glass = map['glass'] as Map;
      expect(motion['osdAutoHide'], 1500);
      expect(glass['osdOpacity'], 0.5);
    });

    testWidgets('VideoPlayerBottomBar renders 50% glass capsule without interior shadow darkening', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(const Duration(minutes: 20));
      final durVN = ValueNotifier<Duration>(const Duration(minutes: 24));
      final bufVN = ValueNotifier<Duration>(const Duration(minutes: 22));
      addTearDown(() {
        posVN.dispose();
        durVN.dispose();
        bufVN.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: firaDarkTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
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
                onSelectSpeed: (_) {},
                onOpenAudioTracks: () {},
                onOpenSubtitleTracks: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final glass = tester.widget<FiraGlassSurface>(
        find.byKey(const Key('osd_bottom_glass_capsule')),
      );
      expect(glass.opacity, FiraGlassTokens.osdOpacity);
      expect(glass.showShadow, isFalse);
    });
  });

  group('Saved NAS host & credential reuse helpers', () {
    FiraSource makeSource({
      required int id,
      String kind = 'smb',
      String name = 'MediaShare',
      List<String> addresses = const ['smb://192.0.2.10/MediaShare'],
      String rootPath = '',
      String? username = 'alice',
      String? credentialRef = 'src_1',
    }) => FiraSource(
      id: id,
      kind: kind,
      name: name,
      addresses: addresses,
      rootPath: rootPath,
      username: username,
      credentialRef: credentialRef,
      enabled: true,
    );

    test('dedupeSavedNetworkHostTemplates collapses sibling folders on same NAS host & skips local', () {
      final templates = dedupeSavedNetworkHostTemplates([
        makeSource(id: 1, kind: 'local', addresses: const ['/media/local'], username: null, credentialRef: null),
        makeSource(id: 6, rootPath: 'Movies/SciFi', credentialRef: 'src_nas_1'),
        makeSource(id: 7, rootPath: 'Anime/SeriesA', credentialRef: 'src_nas_1'),
        makeSource(id: 8, rootPath: 'Shows/Season1', credentialRef: 'src_nas_1'),
        makeSource(id: 9, kind: 'webdav', addresses: const ['https://nas.example.invalid/dav'], username: 'bob', credentialRef: 'src_dav'),
      ]);

      expect(templates.length, 2);
      expect(templates[0].id, 6);
      expect(templates[0].credentialRef, 'src_nas_1');
      expect(templates[1].id, 9);
    });

    test('suggestFolderSourceName prefers leaf folder name over generic share name', () {
      expect(
        suggestFolderSourceName('Movies/SciFi/4K', share: 'MediaShare'),
        '4K',
      );
      expect(
        suggestFolderSourceName('Anime/SeriesA', share: 'MediaShare'),
        'SeriesA',
      );
      expect(
        suggestFolderSourceName('', share: 'MediaShare'),
        'MediaShare',
      );
    });

    testWidgets(
      'showNetworkSourceDialog clears reused keychain credential when host changes',
      (tester) async {
        final existingNas = makeSource(
          id: 42,
          name: 'Movies',
          addresses: const ['smb://192.0.2.10/MediaShare'],
          rootPath: 'Movies/SciFi',
          username: 'alice',
          credentialRef: 'src_nas_42',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sourcesProvider.overrideWith((ref) async => [existingNas]),
            ],
            child: MaterialApp(
              theme: firaDarkTheme(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => FilledButton(
                    onPressed: () => showNetworkSourceDialog(ctx),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        final chip = find.byKey(const Key('network_saved_host_chip_42'));
        expect(chip, findsOneWidget);
        await tester.tap(chip);
        await tester.pumpAndSettle();

        // Keychain credential is reused without showing password field.
        expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);

        // Changing host to a different server must immediately clear reused credentialRef.
        await tester.enterText(
          find.byKey(const Key('network_source_host_field')),
          '192.0.2.99',
        );
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.lock_outline_rounded), findsNothing);
      },
    );
  });
}
