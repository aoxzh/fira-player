import 'dart:typed_data';

import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/live_thumbnail_preview.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_tabletop_deck.dart';
import 'package:fira_player/src/features/player/video_player_osd.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Uint8List _samplePreviewBmp() => encodeBgraToBmp24(
      bgraBytes: Uint8List(4 * 4 * 4)..fillRange(0, 64, 0xCC),
      width: 4,
      height: 4,
      stride: 16,
    )!;

Widget _wrapApp(
  Widget child, {
  TargetPlatform platform = TargetPlatform.windows,
}) {
  return MaterialApp(
    locale: const Locale('en'),
    theme: firaDarkTheme().copyWith(platform: platform),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    home: Scaffold(body: child),
  );
}

/// Walks the RenderObject chain from [bubbleFinder] upward and asserts that
/// [FiraGlassSurface] (and its `RenderClipRRect` / `RenderBackdropFilter`) is
/// NOT a render-tree ancestor of the preview bubble, and no ancestor clip rect
/// slices the preview bubble's visible paint rect.
void _expectNotClippedByGlassOrAncestors(
  WidgetTester tester,
  Finder bubbleFinder,
  Finder glassFinder,
) {
  expect(bubbleFinder, findsOneWidget);
  expect(glassFinder, findsOneWidget);
  expect(
    find.ancestor(of: bubbleFinder, matching: find.byType(Overlay)),
    findsWidgets,
  );

  final bubbleRender = tester.renderObject<RenderBox>(bubbleFinder);
  final glassRender = tester.renderObject(glassFinder);
  final bubbleRect = tester.getRect(bubbleFinder);

  // Render-tree check: OverlayPortal reparents the bubble's RenderObject
  // directly into Overlay's RenderObject (_RenderTheater), completely outside
  // FiraGlassSurface's RenderClipRRect / RenderBackdropFilter subtree.
  RenderObject? parent = bubbleRender.parent;
  var sawGlassAncestorInRenderTree = false;
  while (parent != null) {
    if (identical(parent, glassRender)) {
      sawGlassAncestorInRenderTree = true;
    }
    expect(
      parent,
      isNot(isA<RenderClipRRect>()),
      reason:
          'Preview bubble must not have a RenderClipRRect ancestor clipping it ($parent)',
    );
    expect(
      parent,
      isNot(isA<RenderBackdropFilter>()),
      reason:
          'Preview bubble must not render inside a RenderBackdropFilter ($parent)',
    );
    if (parent is RenderClipRect) {
      final clipRect = parent.localToGlobal(Offset.zero) & parent.size;
      expect(
        clipRect.contains(bubbleRect.topLeft) &&
            clipRect.contains(bubbleRect.bottomRight),
        isTrue,
        reason:
            'Ancestor $parent ($clipRect) must not clip preview bubble ($bubbleRect)',
      );
    }
    parent = parent.parent;
  }

  expect(
    sawGlassAncestorInRenderTree,
    isFalse,
    reason:
        'Preview bubble RenderObject must be outside FiraGlassSurface in the render tree',
  );
}

void main() {
  const chapters = [
    FiraPlayerChapter(index: 0, title: 'Intro', start: Duration.zero),
    FiraPlayerChapter(index: 1, title: 'Act I', start: Duration(minutes: 15)),
    FiraPlayerChapter(index: 2, title: 'Act II', start: Duration(minutes: 45)),
  ];

  group('Issue #3 — Seekbar preview bubble renders unclipped in Overlay', () {
    testWidgets(
      'mouse hover over VideoPlayerBottomBar renders preview bubble outside and above FiraGlassSurface',
      (tester) async {
        final posVN = ValueNotifier<Duration>(const Duration(minutes: 5));
        final durVN = ValueNotifier<Duration>(const Duration(hours: 1));
        final bufVN = ValueNotifier<Duration>(const Duration(minutes: 20));
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
        });

        await tester.pumpWidget(
          _wrapApp(
            Align(
              alignment: Alignment.bottomCenter,
              child: VideoPlayerBottomBar(
                timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
                positionVN: posVN,
                durationVN: durVN,
                bufferVN: bufVN,
                playing: true,
                volume: 100,
                speed: 1.0,
                speedSteps: const [1.0, 2.0],
                chapters: chapters,
                onRequestTrickplayFrame: (pos) async => TrickplayPreviewFrame(
                  position: pos,
                  imageBytes: _samplePreviewBmp(),
                ),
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
        );
        await tester.pumpAndSettle();

        final trackRect = tester.getRect(find.byType(ChapterSeekbarTrack));
        final glassFinder = find.byKey(const Key('osd_bottom_glass_capsule'));
        final glassRect = tester.getRect(glassFinder);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);

        await mouse.moveTo(trackRect.center);
        await tester.pumpAndSettle();

        final bubbleFinder = find.byKey(const Key('seekbar_thumbnail_bubble'));
        _expectNotClippedByGlassOrAncestors(tester, bubbleFinder, glassFinder);

        final bubbleRect = tester.getRect(bubbleFinder);
        expect(
          bubbleRect.bottom,
          lessThanOrEqualTo(glassRect.top),
          reason: 'Floating preview bubble must float completely above the glass capsule top edge',
        );
        expect(find.byKey(const Key('seek_preview_bif_image')), findsOneWidget);

        // Moving pointer away cleanly dismisses the overlay preview bubble.
        await mouse.moveTo(const Offset(4, 4));
        await tester.pumpAndSettle();
        expect(bubbleFinder, findsNothing);
      },
    );

    testWidgets(
      'touch drag (onChangeStart / onChanged / onChangeEnd) on VideoPlayerBottomBar shows unclipped preview bubble and hides on release',
      (tester) async {
        final posVN = ValueNotifier<Duration>(const Duration(minutes: 5));
        final durVN = ValueNotifier<Duration>(const Duration(hours: 1));
        final bufVN = ValueNotifier<Duration>(const Duration(minutes: 20));
        final dragVN = ValueNotifier<double?>(null);
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
          dragVN.dispose();
        });

        await tester.pumpWidget(
          _wrapApp(
            Align(
              alignment: Alignment.bottomCenter,
              child: VideoPlayerBottomBar(
                timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
                positionVN: posVN,
                durationVN: durVN,
                bufferVN: bufVN,
                sliderDragMsListenable: dragVN,
                playing: true,
                volume: 100,
                speed: 1.0,
                speedSteps: const [1.0, 2.0],
                chapters: chapters,
                onRequestTrickplayFrame: (pos) async => TrickplayPreviewFrame(
                  position: pos,
                  imageBytes: _samplePreviewBmp(),
                ),
                onSliderStart: () {},
                onSliderChange: (v) => dragVN.value = v,
                onSliderEnd: (v) {
                  dragVN.value = null;
                  posVN.value = Duration(milliseconds: v.round());
                },
                onSeekRelative: (_) {},
                onPlayOrPause: () {},
                onToggleMute: () {},
                onSelectSpeed: (_) {},
                onOpenAudioTracks: () {},
                onOpenSubtitleTracks: () {},
              ),
            ),
            platform: TargetPlatform.android,
          ),
        );
        await tester.pumpAndSettle();

        final sliderFinder = find.descendant(
          of: find.byType(ChapterSeekbarTrack),
          matching: find.byType(Slider),
        );
        final sliderRect = tester.getRect(sliderFinder);
        final glassFinder = find.byKey(const Key('osd_bottom_glass_capsule'));
        final glassRect = tester.getRect(glassFinder);

        // Touch down + drag from 20% to 80% of the seekbar.
        final touch = await tester.startGesture(
          Offset(sliderRect.left + sliderRect.width * 0.25, sliderRect.center.dy),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump();
        await touch.moveTo(
          Offset(sliderRect.left + sliderRect.width * 0.80, sliderRect.center.dy),
        );
        await tester.pumpAndSettle();

        final bubbleFinder = find.byKey(const Key('seekbar_thumbnail_bubble'));
        _expectNotClippedByGlassOrAncestors(tester, bubbleFinder, glassFinder);
        final bubbleRect = tester.getRect(bubbleFinder);
        expect(bubbleRect.bottom, lessThanOrEqualTo(glassRect.top));
        expect(find.text('Act II'), findsOneWidget);

        // Releasing finger calls onChangeEnd and dismisses the preview bubble.
        await touch.up();
        await tester.pumpAndSettle();
        expect(bubbleFinder, findsNothing);
      },
    );

    testWidgets(
      'PlayerTabletopDeck seekbar preview renders outside FiraGlassSurface without clipping',
      (tester) async {
        final posVN = ValueNotifier<Duration>(const Duration(minutes: 20));
        final durVN = ValueNotifier<Duration>(const Duration(hours: 1));
        final bufVN = ValueNotifier<Duration>(const Duration(minutes: 30));
        final playingVN = ValueNotifier<bool>(true);
        final volumeVN = ValueNotifier<double>(100);
        final brightnessVN = ValueNotifier<double>(1.0);
        final dragVN = ValueNotifier<double?>(null);
        addTearDown(() {
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
          playingVN.dispose();
          volumeVN.dispose();
          brightnessVN.dispose();
          dragVN.dispose();
        });

        await tester.pumpWidget(
          _wrapApp(
            Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                height: 300,
                child: PlayerTabletopDeck(
                  target: const FiraPlaybackTarget(
                    itemId: 1,
                    itemUid: 'tabletop-1',
                    title: 'Demo Cinema',
                    uri: 'file:///demo.mkv',
                    viaProxy: false,
                    container: 'mkv',
                    durationMs: 3600000,
                    resumePositionMs: 0,
                    sizeBytes: 1024,
                  ),
                  timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
                  positionVN: posVN,
                  durationVN: durVN,
                  bufferVN: bufVN,
                  sliderDragMsListenable: dragVN,
                  playingListenable: playingVN,
                  volumeListenable: volumeVN,
                  brightnessListenable: brightnessVN,
                  speed: 1.0,
                  speedSteps: const [1.0, 2.0],
                  videoFit: FiraVideoFit.contain,
                  tracks: const Tracks(),
                  activeTrack: const Track(),
                  chapters: chapters,
                  videoEq: const FiraVideoEqState(),
                  onRequestTrickplayFrame: (pos) async => TrickplayPreviewFrame(
                    position: pos,
                    imageBytes: _samplePreviewBmp(),
                  ),
                  onPlayOrPause: () {},
                  onSeekRelative: (_) {},
                  onSliderStart: () {},
                  onSliderChange: (v) => dragVN.value = v,
                  onSliderEnd: (_) => dragVN.value = null,
                  onSelectSpeed: (_) {},
                  onToggleFitCrop: () {},
                  onBrightnessChanged: (_) {},
                  onVolumeChanged: (_) {},
                  onToggleMute: () {},
                  onSelectAudioTrack: (_) {},
                  onSelectSubtitleTrack: (_) {},
                  onSeekChapter: (_) {},
                  onVideoEqChanged: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final trackRect = tester.getRect(find.byType(ChapterSeekbarTrack));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);

        await mouse.moveTo(trackRect.center);
        await tester.pumpAndSettle();

        _expectNotClippedByGlassOrAncestors(
          tester,
          find.byKey(const Key('seekbar_thumbnail_bubble')),
          find.byKey(const Key('tabletop_glass_deck_surface')),
        );
      },
    );

    testWidgets(
      'preview bubble stays inside viewport across compact mobile, fullscreen, and mini-window sizes',
      (tester) async {
        final viewports = <Size>[
          const Size(390, 844), // compact mobile portrait
          const Size(1920, 1080), // desktop fullscreen
          const Size(320, 180), // desktop always-on-top mini-window
        ];

        for (final size in viewports) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          final posVN = ValueNotifier<Duration>(const Duration(minutes: 10));
          final durVN = ValueNotifier<Duration>(const Duration(hours: 1));
          final bufVN = ValueNotifier<Duration>(const Duration(minutes: 25));

          await tester.pumpWidget(
            _wrapApp(
              Align(
                alignment: Alignment.bottomCenter,
                child: VideoPlayerBottomBar(
                  timelineListenable: Listenable.merge([posVN, durVN, bufVN]),
                  positionVN: posVN,
                  durationVN: durVN,
                  bufferVN: bufVN,
                  playing: true,
                  volume: 100,
                  speed: 1.0,
                  speedSteps: const [1.0, 2.0],
                  chapters: chapters,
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
          );
          await tester.pumpAndSettle();

          final trackRect = tester.getRect(find.byType(ChapterSeekbarTrack));
          final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer(location: Offset.zero);

          // Test far-left and far-right hover edges.
          for (final x in [trackRect.left + 4, trackRect.right - 4]) {
            await mouse.moveTo(Offset(x, trackRect.center.dy));
            await tester.pumpAndSettle();

            final bubbleFinder = find.byKey(const Key('seekbar_thumbnail_bubble'));
            expect(bubbleFinder, findsOneWidget);
            final bubbleRect = tester.getRect(bubbleFinder);
            expect(
              bubbleRect.left,
              greaterThanOrEqualTo(0.0),
              reason: 'Bubble left clipped on viewport $size: $bubbleRect',
            );
            expect(
              bubbleRect.right,
              lessThanOrEqualTo(size.width),
              reason: 'Bubble right clipped on viewport $size: $bubbleRect',
            );
            expect(
              bubbleRect.top,
              greaterThanOrEqualTo(0.0),
              reason: 'Bubble top clipped on viewport $size: $bubbleRect',
            );
          }

          await mouse.removePointer();
          posVN.dispose();
          durVN.dispose();
          bufVN.dispose();
        }

        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
      },
    );

    testWidgets(
      'hovering across ChapterSeekbarTrack updates overlay bubble without rebuilding Slider',
      (tester) async {
        await tester.pumpWidget(
          _wrapApp(
            Center(
              child: SizedBox(
                width: 480,
                height: 64,
                child: ChapterSeekbarTrack(
                  valueMs: 120000,
                  bufferMs: 300000,
                  maxMs: 3600000,
                  chapters: chapters,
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

        final sliderWidgetBefore = tester.widget<Slider>(find.byType(Slider));
        final trackRect = tester.getRect(find.byType(ChapterSeekbarTrack));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);

        await mouse.moveTo(
          Offset(trackRect.left + trackRect.width * 0.30, trackRect.center.dy),
        );
        await tester.pump();
        expect(find.byKey(const Key('seekbar_thumbnail_bubble')), findsOneWidget);

        await mouse.moveTo(
          Offset(trackRect.left + trackRect.width * 0.75, trackRect.center.dy),
        );
        await tester.pump();
        expect(find.byKey(const Key('seekbar_thumbnail_bubble')), findsOneWidget);

        // The Slider instance inside ChapterSeekbarTrack must remain identical
        // (zero rebuilds of the Slider widget during hover movement).
        expect(
          identical(tester.widget<Slider>(find.byType(Slider)), sliderWidgetBefore),
          isTrue,
        );
      },
    );
  });
}
