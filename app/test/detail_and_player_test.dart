import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/library/media_detail_page.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapTestApp(Widget child, {Locale locale = const Locale('en')}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: child,
    ),
  );
}

FiraMediaDetail _sampleMovieDetail() {
  const movie = FiraMediaItem(
    id: 101,
    uid: 'movie:dune-part-two',
    kind: 'movie',
    title: 'Dune: Part Two',
    originalTitle: 'Dune: Part Two (2024)',
    year: 2024,
    overview:
        'Paul Atreides unites with the Fremen while on a warpath of revenge '
        'against the conspirators who destroyed his family. Facing a choice '
        'between the love of his life and the fate of the known universe.',
    rating: 8.6,
    durationMs: 9960000, // 166 min
    resolutionBadge: '4K',
    hdrBadge: 'DV',
    videoCodec: 'hevc',
    positionMs: 1245000, // 20:45
    isWatched: false,
    isFavorite: false,
    childCount: 0,
  );

  return const FiraMediaDetail(
    summary: movie,
    container: 'mkv',
    fileSize: 15247133901, // 14.2 GB
    streams: [
      FiraMediaStream(
        index: 0,
        kind: 'video',
        codec: 'hevc',
        width: 3840,
        height: 2160,
        isDefault: true,
        isForced: false,
        isExternal: false,
      ),
      FiraMediaStream(
        index: 1,
        kind: 'audio',
        codec: 'truehd',
        language: 'eng',
        title: 'Dolby Atmos',
        channels: 8,
        isDefault: true,
        isForced: false,
        isExternal: false,
      ),
      FiraMediaStream(
        index: 2,
        kind: 'subtitle',
        codec: 'ass',
        language: 'zho',
        title: '简体中文特效字幕',
        isDefault: false,
        isForced: false,
        isExternal: true,
      ),
    ],
  );
}

FiraMediaDetail _sampleSeriesDetail() {
  const series = FiraMediaItem(
    id: 202,
    uid: 'series:frieren',
    kind: 'series',
    title: 'Frieren: Beyond Journey\'s End',
    originalTitle: '葬送のフリーレン',
    year: 2023,
    overview:
        'After a ten-year quest to defeat the Demon King, the elven mage '
        'Frieren embarks on a quiet journey to understand humanity.',
    rating: 9.2,
    durationMs: 1440000,
    resolutionBadge: '1080p',
    hdrBadge: 'HDR10',
    videoCodec: 'av1',
    positionMs: 0,
    isWatched: false,
    isFavorite: true,
    childCount: 3,
  );

  return const FiraMediaDetail(
    summary: series,
    container: 'mkv',
    fileSize: 4294967296,
    episodes: [
      FiraMediaItem(
        id: 203,
        uid: 'ep:frieren-s01e01',
        kind: 'episode',
        parentId: 202,
        seasonNo: 1,
        episodeNo: 1,
        title: 'The Journey\'s End',
        durationMs: 1440000,
        resolutionBadge: '1080p',
        videoCodec: 'av1',
        positionMs: 1440000,
        isWatched: true,
        isFavorite: false,
        childCount: 0,
      ),
      FiraMediaItem(
        id: 204,
        uid: 'ep:frieren-s01e02',
        kind: 'episode',
        parentId: 202,
        seasonNo: 1,
        episodeNo: 2,
        title: 'It Didn\'t Have to Be Magic...',
        durationMs: 1440000,
        resolutionBadge: '1080p',
        videoCodec: 'av1',
        positionMs: 420000,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
      FiraMediaItem(
        id: 205,
        uid: 'ep:frieren-s00e01',
        kind: 'episode',
        parentId: 202,
        seasonNo: 0,
        episodeNo: 1,
        title: 'Magic of the Mini Frieren',
        durationMs: 300000,
        resolutionBadge: '1080p',
        videoCodec: 'hevc',
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
    ],
  );
}

void main() {
  testWidgets(
    'MediaDetailPage renders movie metadata, tech badges, streams, and CTA without overflow on phone & desktop',
    (tester) async {
      final movieDetail = _sampleMovieDetail();
      var enrichTapped = false;

      for (final size in const [Size(390, 844), Size(1280, 800)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          _wrapTestApp(
            MediaDetailPage(
              initialItem: movieDetail.summary,
              initialDetail: movieDetail,
              onEnrichTap: () => enrichTapped = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Dune: Part Two'), findsOneWidget);
        expect(find.text('2024'), findsOneWidget);
        expect(find.text('8.6'), findsOneWidget);
        expect(find.text('4K'), findsOneWidget);
        expect(find.text('DV'), findsOneWidget);
        expect(find.text('HEVC'), findsWidgets);
        expect(find.text('14.2 GB'), findsOneWidget);
        expect(find.text('Resume · 20:45'), findsOneWidget);

        // Scroll to verify Media Streams & Subtitles section renders cleanly.
        await tester.scrollUntilVisible(
          find.text('Media Streams & Subtitles'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Media Streams & Subtitles'), findsOneWidget);
        expect(find.text('TRUEHD'), findsWidgets);
        expect(find.text('ASS'), findsWidgets);
        expect(find.text('EXT'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Scroll back to top and verify Enrich callback & Favorite optimistic toggle.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('detail_more_actions_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('detail_menu_enrich')));
      await tester.pumpAndSettle();
      expect(enrichTapped, isTrue);

      await tester.tap(find.text('Favorite'));
      await tester.pump();
      expect(find.text('Favorited'), findsOneWidget);
    },
  );

  testWidgets(
    'MediaDetailPage renders multi-season series and switches to Season 0 Specials',
    (tester) async {
      final seriesDetail = _sampleSeriesDetail();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _wrapTestApp(
          MediaDetailPage(
            initialItem: seriesDetail.summary,
            initialDetail: seriesDetail,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Frieren: Beyond Journey\'s End'), findsOneWidget);
      expect(find.text('Resume · S01E02 (07:00)'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Episodes'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Season 1'), findsOneWidget);
      expect(find.text('Specials'), findsOneWidget);
      expect(find.text('S01 · E01'), findsOneWidget);
      expect(find.text('S01 · E02'), findsOneWidget);
      expect(find.text('The Journey\'s End'), findsOneWidget);
      expect(find.text('It Didn\'t Have to Be Magic...'), findsOneWidget);
      expect(find.text('Magic of the Mini Frieren'), findsNothing);

      // Switch to Season 0 (Specials)
      await tester.tap(find.text('Specials'));
      await tester.pumpAndSettle();

      expect(find.text('Magic of the Mini Frieren'), findsOneWidget);
      expect(find.text('The Journey\'s End'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'VideoPlayerStatsHud displays proxy/direct badges and live media telemetry',
    (tester) async {
      var closed = false;
      const track = Track(
        video: VideoTrack('1', 'Main', 'jpn', codec: 'hevc', fps: 23.98),
        audio: AudioTrack(
          '2',
          'Japanese 5.1',
          'jpn',
          codec: 'flac',
          channels: '5.1',
        ),
        subtitle: SubtitleTrack('3', 'CHS ASS', 'zho', codec: 'ass'),
      );

      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: Center(
              child: VideoPlayerStatsHud(
                viaProxy: true,
                container: 'mkv',
                fileSizeBytes: 8589934592, // 8.0 GB
                videoWidth: 3840,
                videoHeight: 2160,
                videoParams: const VideoParams(
                  pixelformat: 'yuv420p10le',
                  primaries: 'bt.2020',
                  gamma: 'pq',
                ),
                activeTrack: track,
                speed: 1.5,
                volume: 85,
                position: const Duration(minutes: 12, seconds: 30),
                duration: const Duration(hours: 1, minutes: 45),
                buffer: const Duration(minutes: 13, seconds: 15),
                onClose: () => closed = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Media Stats HUD'), findsOneWidget);
      expect(find.text('127.0.0.1 Range Proxy'), findsOneWidget);
      expect(find.text('MKV'), findsOneWidget);
      expect(find.text('8.0 GB'), findsOneWidget);
      expect(find.textContaining('3840×2160'), findsOneWidget);
      expect(find.textContaining('HEVC'), findsOneWidget);
      expect(find.textContaining('FLAC'), findsOneWidget);
      expect(find.textContaining('ASS'), findsOneWidget);
      expect(find.textContaining('1.5×'), findsOneWidget);
      expect(find.textContaining('85%'), findsOneWidget);
      expect(find.text('12:30 / 1:45:00'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump();
      expect(closed, isTrue);

      // Verify Local Direct mode badge
      await tester.pumpWidget(
        _wrapTestApp(
          const Scaffold(
            body: Center(
              child: VideoPlayerStatsHud(
                viaProxy: false,
                container: 'mp4',
                fileSizeBytes: 104857600,
                speed: 1.0,
                volume: 100,
                position: Duration(seconds: 10),
                duration: Duration(minutes: 5),
                buffer: Duration(seconds: 25),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Local Direct'), findsOneWidget);
      expect(find.text('MP4'), findsOneWidget);
      expect(find.text('100 MB'), findsOneWidget);
    },
  );

  testWidgets(
    'GestureOverlayPill and ScreenUnlockPill render gesture feedback and unlock action',
    (tester) async {
      var unlocked = false;
      await tester.pumpWidget(
        _wrapTestApp(
          Scaffold(
            body: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const GestureOverlayPill(
                  icon: Icons.wb_sunny_rounded,
                  label: '80%',
                  progress: 0.8,
                ),
                const SizedBox(height: 12),
                const GestureOverlayPill(
                  icon: Icons.fast_forward_rounded,
                  label: '01:24:10',
                  subtitle: '+00:42',
                ),
                const SizedBox(height: 12),
                ScreenUnlockPill(onUnlock: () => unlocked = true),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('80%'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.text('01:24:10'), findsOneWidget);
      expect(find.text('+00:42'), findsOneWidget);
      expect(find.text('Unlock'), findsOneWidget);

      await tester.tap(find.text('Unlock'));
      await tester.pump();
      expect(unlocked, isTrue);
    },
  );
}
