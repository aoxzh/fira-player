import 'package:fira_player/src/app.dart';
import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/library/media_detail_sections.dart';
import 'package:fira_player/src/features/library/person_detail_page.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_features.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/features/settings/settings_page.dart';
import 'package:fira_player/src/features/settings/tv_external_player_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/platform/external_player.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:fira_player/src/theme/theme_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _wrapApp(
  Widget child, {
  Locale locale = const Locale('en'),
  ProviderContainer? container,
}) {
  final app = MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: child,
  );
  if (container != null) {
    return UncontrolledProviderScope(container: container, child: app);
  }
  return ProviderScope(child: app);
}

class _FakeWindowAdapter implements DesktopWindowAdapter {
  _FakeWindowAdapter(this.bounds);

  @override
  bool isSupported = true;
  Rect bounds;
  bool alwaysOnTop = false;
  Size? minSize;

  @override
  Future<Rect> getBounds() async => bounds;

  @override
  Future<void> setBounds(Rect next) async => bounds = next;

  @override
  Future<void> setAlwaysOnTop(bool value) async => alwaysOnTop = value;

  @override
  Future<void> setMinimumSize(Size size) async => minSize = size;
}

void main() {
  group('Wave 2 App Shell, TV Mode & Settings Wiring', () {
    testWidgets('FiraApp switches to TvNavRail when UiProfile.tv override is set', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: const FiraApp()),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TvNavRail), findsNothing);

      container.read(uiProfileOverrideProvider.notifier).setOverride(UiProfile.tv);
      await tester.pumpAndSettle();

      expect(find.byType(TvNavRail), findsOneWidget);
    });

    testWidgets('SettingsPage switches to zh_Hant and shows TV + External Player card', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(body: SettingsPage()),
          locale: const Locale('zh'),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('繁體中文'));
      await tester.pumpAndSettle();
      expect(container.read(localeProvider), kTraditionalChineseLocale);

      await tester.scrollUntilVisible(
        find.byType(TvAndExternalPlayerSettingsCard),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.byType(TvAndExternalPlayerSettingsCard), findsOneWidget);
    });

    testWidgets('TvAndExternalPlayerSettingsCard toggles TV mode and selects player', (
      tester,
    ) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrapApp(
          const Scaffold(
            body: SingleChildScrollView(
              child: TvAndExternalPlayerSettingsCard(
                platformOverride: ExternalPlayerPlatform.windows,
              ),
            ),
          ),
          container: container,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('TV 10-Foot Mode'), findsOneWidget);
      expect(find.text('External Player'), findsOneWidget);
      expect(find.text('mpv'), findsOneWidget);
      expect(find.text('PotPlayer'), findsOneWidget);
      expect(find.text('VLC'), findsOneWidget);

      await tester.tap(find.text('Force TV Mode'));
      await tester.pumpAndSettle();
      expect(container.read(uiProfileOverrideProvider), UiProfile.tv);

      await tester.tap(find.text('PotPlayer'));
      await tester.pumpAndSettle();
      expect(
        container.read(preferredExternalPlayerProvider),
        ExternalPlayerId.potPlayer,
      );
    });
  });

  group('Wave 2 MediaDetailPage Cast & External Player Wiring', () {
    testWidgets('shows External Player button and navigates to PersonDetailPage on cast tap', (
      tester,
    ) async {
      const movie = FiraMediaItem(
        id: 101,
        uid: 'movie:dune-2',
        kind: 'movie',
        title: 'Dune: Part Two',
        year: 2024,
        rating: 8.6,
        durationMs: 9960000,
        resolutionBadge: '4K',
        hdrBadge: 'DV',
        videoCodec: 'hevc',
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      );

      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapApp(
          const MediaDetailPage(
            initialItem: movie,
            initialDetail: FiraMediaDetail(summary: movie, container: 'mkv'),
            initialCredits: [
              MediaCreditPerson(
                name: 'Denis Villeneuve',
                role: PersonRole.director,
              ),
              MediaCreditPerson(
                name: 'Timothee Chalamet',
                role: PersonRole.actor,
                character: 'Paul Atreides',
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open in External Player lives cleanly inside MediaDetailActionBar ••• overflow menu
      await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Open in External Player'), findsOneWidget);
      Navigator.of(
        tester.element(find.text('Open in External Player')),
      ).pop();
      await tester.pumpAndSettle();

      expect(find.text('Denis Villeneuve'), findsOneWidget);
      expect(find.text('Timothee Chalamet'), findsOneWidget);

      await tester.tap(find.text('Denis Villeneuve'));
      await tester.pumpAndSettle();

      expect(find.byType(PersonDetailPage), findsOneWidget);
      expect(find.text('Denis Villeneuve'), findsOneWidget);
      expect(find.text('Dune: Part Two'), findsOneWidget);
    });
  });

  group('Wave 2 Pro Player Controls (PLY-06 / PLY-08 / PLY-09 / PLY-11 / ENR-08)', () {
    test('PlayerAbRepeatState enforces loop range and ordering', () {
      var ab = const PlayerAbRepeatState();
      expect(ab.isActive, isFalse);

      ab = ab.setA(const Duration(seconds: 30));
      expect(ab.hasA, isTrue);
      expect(ab.isActive, isFalse);

      ab = ab.setB(const Duration(seconds: 60));
      expect(ab.isActive, isTrue);
      expect(ab.shouldLoop(const Duration(seconds: 45)), isFalse);
      expect(ab.shouldLoop(const Duration(seconds: 60)), isTrue);
      expect(ab.formatLabel(), 'A 00:30 ↔ B 01:00');

      // Setting B before A swaps into valid ascending interval
      final swapped = const PlayerAbRepeatState()
          .setA(const Duration(seconds: 50))
          .setB(const Duration(seconds: 20));
      expect(swapped.pointA, const Duration(seconds: 20));
      expect(swapped.pointB, const Duration(seconds: 50));

      expect(ab.clear().hasA, isFalse);
    });

    test('PlayerVideoTransform cycles 0/90/180/270 and mirrors cleanly', () {
      var t = const PlayerVideoTransform();
      expect(t.isIdentity, isTrue);
      expect(t.rotationDegrees, 0);

      t = t.rotateNext();
      expect(t.rotationDegrees, 90);
      t = t.rotateNext().rotateNext();
      expect(t.rotationDegrees, 270);
      t = t.rotateNext();
      expect(t.rotationDegrees, 0);

      t = t.toggleMirrorHorizontal().toggleMirrorVertical();
      expect(t.mirrorHorizontal, isTrue);
      expect(t.mirrorVertical, isTrue);
      expect(t.isIdentity, isFalse);

      expect(t.reset().isIdentity, isTrue);
    });

    test('PlayerAudioEnhanceState builds mpv af filter chains and clamps gain', () {
      const base = PlayerAudioEnhanceState();
      expect(base.buildMpvAudioFilter(), isEmpty);

      final night = base.copyWith(gainPercent: 250, nightModeDrc: true);
      expect(night.clampedGain, 200.0);
      expect(night.buildMpvAudioFilter(), contains('dynaudnorm'));

      final combined = night.copyWith(voiceBoost: true);
      final af = combined.buildMpvAudioFilter();
      expect(af.startsWith('lavfi=['), isTrue);
      expect(af, contains('dynaudnorm'));
      expect(af, contains('equalizer='));
    });

    test('DesktopMiniWindowController pins mini bounds and restores on exit', () async {
      const original = Rect.fromLTWH(100, 80, 1400, 860);
      final adapter = _FakeWindowAdapter(original);
      final ctrl = DesktopMiniWindowController(adapter: adapter);

      expect(await ctrl.enterMiniMode(), isTrue);
      expect(ctrl.isMiniMode, isTrue);
      expect(adapter.alwaysOnTop, isTrue);
      expect(adapter.bounds.size, const Size(512, 288));

      await ctrl.restoreIfNeeded();
      expect(ctrl.isMiniMode, isFalse);
      expect(adapter.alwaysOnTop, isFalse);
      expect(adapter.bounds, original);
    });

    testWidgets('VideoTransformWrapper applies RotatedBox and Transform.flip', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          const VideoTransformWrapper(
            transform: PlayerVideoTransform(
              rotationQuarterTurns: 1,
              mirrorHorizontal: true,
            ),
            child: SizedBox(width: 200, height: 100, child: Text('Video')),
          ),
        ),
      );
      final rotated = tester.widget<RotatedBox>(find.byType(RotatedBox));
      expect(rotated.quarterTurns, 1);
      expect(find.byType(Transform), findsOneWidget);
    });

    testWidgets('PlayerProControlsSheet triggers A-B, transform, audio DRC & mini window', (
      tester,
    ) async {
      var ab = const PlayerAbRepeatState();
      var transform = const PlayerVideoTransform();
      var audio = const PlayerAudioEnhanceState();
      var mini = false;
      var autoSkip = false;

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (ctx, setState) => Scaffold(
              body: PlayerProControlsSheet(
                abRepeat: ab,
                videoTransform: transform,
                audioEnhance: audio,
                isMiniWindow: mini,
                canMiniWindow: true,
                autoSkipIntro: autoSkip,
                onAutoSkipIntroChanged: (v) => setState(() => autoSkip = v),
                onSetPointA: () => setState(
                  () => ab = ab.setA(const Duration(seconds: 10)),
                ),
                onSetPointB: () => setState(
                  () => ab = ab.setB(const Duration(seconds: 40)),
                ),
                onClearAb: () => setState(() => ab = ab.clear()),
                onTransformChanged: (t) => setState(() => transform = t),
                onAudioEnhanceChanged: (a) => setState(() => audio = a),
                onToggleMiniWindow: () => setState(() => mini = !mini),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Set A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set B'));
      await tester.pumpAndSettle();
      expect(ab.isActive, isTrue);

      await tester.tap(find.widgetWithText(ActionChip, '0°'));
      await tester.pumpAndSettle();
      expect(transform.rotationDegrees, 90);

      await tester.tap(find.text('Mirror H'));
      await tester.pumpAndSettle();
      expect(transform.mirrorHorizontal, isTrue);

      await tester.tap(find.text('Night Mode (DRC)'));
      await tester.pumpAndSettle();
      expect(audio.nightModeDrc, isTrue);

      await tester.tap(find.text('Auto-skip intro & credits'));
      await tester.pumpAndSettle();
      expect(autoSkip, isTrue);

      await tester.tap(find.text('Always-on-Top Mini Window'));
      await tester.pumpAndSettle();
      expect(mini, isTrue);
    });

    testWidgets('ChapterSeekbarTrack renders slider with chapter tick overlay', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: Center(
              child: ChapterSeekbarTrack(
                valueMs: 120000,
                bufferMs: 240000,
                maxMs: 1200000,
                chapters: const [
                  FiraPlayerChapter(
                    index: 0,
                    title: 'OP',
                    start: Duration(seconds: 60),
                  ),
                  FiraPlayerChapter(
                    index: 1,
                    title: 'Part A',
                    start: Duration(minutes: 5),
                  ),
                ],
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

      expect(find.byType(Slider), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ChapterSeekbarTrack),
          matching: find.byType(CustomPaint),
        ),
        findsAtLeastNWidgets(1),
      );
    });

    testWidgets('IntroSkipOverlay skips intro on tap, supports auto-skip and mark OP', (
      tester,
    ) async {
      final posVN = ValueNotifier<Duration>(const Duration(seconds: 25));
      addTearDown(posVN.dispose);
      Duration? skippedTo;
      var marked = false;

      final segments = [
        const FiraSkipSegment(
          kind: FiraSkipSegmentKind.intro,
          title: 'OP',
          start: Duration(seconds: 10),
          end: Duration(seconds: 100),
        ),
      ];

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: IntroSkipOverlay(
              positionListenable: posVN,
              skipSegments: segments,
              hasNextEpisode: false,
              autoSkipEnabled: false,
              showMarkIntroAction: true,
              onSkipTo: (d) => skippedTo = d,
              onMarkIntroHere: () => marked = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Skip Intro'), findsOneWidget);
      await tester.tap(find.text('Skip Intro'));
      await tester.pumpAndSettle();
      expect(skippedTo, const Duration(seconds: 100));

      // Move outside skip segment -> Mark Intro button appears when OSD is visible
      posVN.value = const Duration(seconds: 200);
      await tester.pumpAndSettle();
      expect(find.text('Mark current segment as Intro'), findsOneWidget);
      await tester.tap(find.text('Mark current segment as Intro'));
      await tester.pumpAndSettle();
      expect(marked, isTrue);

      // Verify auto-skip countdown triggers automatically
      Duration? autoSkippedTo;
      posVN.value = const Duration(seconds: 30);
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: IntroSkipOverlay(
              key: const ValueKey('auto-skip'),
              positionListenable: posVN,
              skipSegments: segments,
              hasNextEpisode: false,
              autoSkipEnabled: true,
              autoSkipCountdownSeconds: 2,
              showMarkIntroAction: false,
              onSkipTo: (d) => autoSkippedTo = d,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Skip Intro (2s)'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(autoSkippedTo, const Duration(seconds: 100));
    });
  });
}
