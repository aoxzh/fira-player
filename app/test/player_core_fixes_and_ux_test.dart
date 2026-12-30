import 'package:fira_player/src/bridge/fira_core_service.dart';
import 'package:fira_player/src/features/player/live_thumbnail_preview.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_format_badges.dart';
import 'package:fira_player/src/features/player/player_platform_session.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_unified_drawer_tabs.dart';
import 'package:fira_player/src/features/player/series_skip_preferences.dart';
import 'package:fira_player/src/features/player/subtitle_style_sheet.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/layout/tv_focus.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

class _TrackingFakeCore extends FiraCoreService {
  final Map<String, String> settings = {};
  final List<String> savedProgressUids = [];

  @override
  Future<String?> getSetting(String key) async => settings[key];

  @override
  Future<void> setSetting(String key, String value) async {
    settings[key] = value;
  }

  @override
  Future<void> saveWatchProgress({
    required String itemUid,
    required int positionMs,
    required int durationMs,
  }) async {
    savedProgressUids.add(itemUid);
  }
}

Widget _wrapTestApp(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: firaDarkTheme(),
    home: Scaffold(body: child),
  );
}

void main() {
  group('#20 P0 #4 — Blu-ray/DVD HDMV menu auto-exit logic', () {
    test('auto-exits non-BD-J HDMV/DVD menu when disc-menu-active=no and duration >= 35m', () {
      expect(
        shouldAutoExitDiscMenu(
          discMenuActive: false,
          isBdj: false,
          discMenuPinned: false,
          duration: const Duration(minutes: 95),
        ),
        isTrue,
      );
      expect(
        shouldAutoExitDiscMenu(
          discMenuActive: false,
          isBdj: false,
          discMenuPinned: false,
          duration: const Duration(minutes: 35),
        ),
        isTrue,
      );
    });

    test('stays in menu for BD-J, pinned menu, active menu, or short menu loops (<35m)', () {
      expect(
        shouldAutoExitDiscMenu(
          discMenuActive: false,
          isBdj: true,
          discMenuPinned: false,
          duration: const Duration(hours: 2),
        ),
        isFalse,
      );
      expect(
        shouldAutoExitDiscMenu(
          discMenuActive: false,
          isBdj: false,
          discMenuPinned: true,
          duration: const Duration(hours: 2),
        ),
        isFalse,
      );
      expect(
        shouldAutoExitDiscMenu(
          discMenuActive: true,
          isBdj: false,
          discMenuPinned: false,
          duration: const Duration(hours: 2),
        ),
        isFalse,
      );
      expect(
        shouldAutoExitDiscMenu(
          discMenuActive: false,
          isBdj: false,
          discMenuPinned: false,
          duration: const Duration(minutes: 2),
        ),
        isFalse,
      );
    });
  });

  group('#20 P1 #5 — Post-kernel-switch ASS subtitle track matcher', () {
    test('matches Media3 s_N ASS track to libmpv numeric track by title/lang/codec', () {
      final libmpvTracks = [
        SubtitleTrack.auto(),
        SubtitleTrack.no(),
        const SubtitleTrack('1', 'English SRT', 'eng', codec: 'subrip'),
        const SubtitleTrack('2', 'Chinese Simplified', 'chi', codec: 'ass'),
        const SubtitleTrack('3', 'Japanese Signs', 'jpn', codec: 'ass'),
      ];
      const media3Requested = SubtitleTrack(
        's_1',
        'Chinese Simplified',
        'chi',
        codec: 'ass',
      );
      final matched = matchSubtitleTrackAfterKernelSwitch(
        libmpvTracks,
        media3Requested,
      );
      expect(matched?.id, '2');
    });

    test('falls back to ASS track when title/language are absent', () {
      final libmpvTracks = [
        const SubtitleTrack('1', 'English', 'eng', codec: 'subrip'),
        const SubtitleTrack('2', 'Track 2', null, codec: 'ssa'),
      ];
      const requested = SubtitleTrack('s_0', null, null, codec: 'ass');
      final matched = matchSubtitleTrackAfterKernelSwitch(
        libmpvTracks,
        requested,
      );
      expect(matched?.id, '2');
    });
  });

  group('#20 P1 #8(a) — NSFW privacy isolation in player session', () {
    test('detects all isolated NSFW itemUid prefixes case-insensitively', () {
      expect(isIsolatedNsfwItemUid('surfsave:abc123'), isTrue);
      expect(isIsolatedNsfwItemUid('  NSFW_OFFLINE:clip42 '), isTrue);
      expect(isIsolatedNsfwItemUid('nsfw_online:site:99'), isTrue);
      expect(isIsolatedNsfwItemUid('local:movie:100'), isFalse);
      expect(isIsolatedNsfwItemUid('direct:jellyfin:1:abc'), isFalse);
    });

    test('reportPlaybackProgressToCore skips SQLite saveWatchProgress for NSFW prefixes', () async {
      final core = _TrackingFakeCore();
      for (final uid in const [
        'surfsave:123',
        'nsfw_offline:456',
        'nsfw_online:789',
      ]) {
        final target = FiraPlaybackTarget(
          itemId: 0,
          itemUid: uid,
          title: 'Private Clip',
          subtitle: '',
          uri: 'file:///private.mp4',
          viaProxy: false,
          container: 'mp4',
          sizeBytes: 1024,
          resumePositionMs: 0,
          durationMs: 60000,
        );
        final sentDirect = await reportPlaybackProgressToCore(
          core: core,
          target: target,
          positionMs: 15000,
          durationMs: 60000,
          isPaused: false,
          isStopped: true,
        );
        expect(sentDirect, isFalse);
      }
      expect(core.savedProgressUids, isEmpty);

      // Normal library item still saves watch progress.
      const normalTarget = FiraPlaybackTarget(
        itemId: 42,
        itemUid: 'lib:42',
        title: 'Normal Movie',
        subtitle: '',
        uri: 'file:///movie.mkv',
        viaProxy: false,
        container: 'mkv',
        sizeBytes: 1024,
        resumePositionMs: 0,
        durationMs: 60000,
      );
      await reportPlaybackProgressToCore(
        core: core,
        target: normalTarget,
        positionMs: 25000,
        durationMs: 60000,
        isPaused: true,
        isStopped: true,
      );
      expect(core.savedProgressUids, ['lib:42']);
    });
  });

  group('#20 P2 #15 — MpvLiveThumbnailExtractor header encoding & safe dispose', () {
    test('buildMpvThumbnailHeaderOptions preserves commas in Cookie/Accept via append options', () {
      final opts = buildMpvThumbnailHeaderOptions({
        'User-Agent': 'FiraPlayer/0.3.6',
        'Referer': 'https://example.com/watch?id=1',
        'Cookie': 'session=abc, theme=dark; token=xyz,123',
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'X-Custom': 'line1\r\nInjected: bad',
      });
      expect(
        opts.any((e) => e.key == 'user-agent' && e.value == 'FiraPlayer/0.3.6'),
        isTrue,
      );
      expect(
        opts.any(
          (e) =>
              e.key == 'referrer' &&
              e.value == 'https://example.com/watch?id=1',
        ),
        isTrue,
      );
      // Never joins headers into comma-split http-header-fields.
      expect(opts.any((e) => e.key == 'http-header-fields'), isFalse);
      final appends = opts
          .where((e) => e.key == 'http-header-fields-append')
          .map((e) => e.value)
          .toList();
      expect(appends, hasLength(3));
      expect(appends[0], 'Cookie: session=abc, theme=dark; token=xyz,123');
      expect(
        appends[1],
        'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      );
      expect(appends[2], isNot(contains('\r')));
      expect(appends[2], isNot(contains('\n')));
    });

    test('MpvLiveThumbnailExtractor dispose is safe and idempotent', () async {
      final extractor = MpvLiveThumbnailExtractor(libmpvPath: null);
      await extractor.ensureOpened('https://example.com/video.mp4');
      await extractor.dispose();
      await extractor.dispose();
      expect(await extractor.extractFrame(const Duration(seconds: 5)), isNull);
    });
  });

  group('Playback disk cache wiring into libmpv (player_engine.dart)', () {
    test('wires playback.cache_enabled and playback.cache_max_gb into cache-on-disk & demuxer sizes', () async {
      final core = _TrackingFakeCore()
        ..settings[PlayerEngineSettings.playbackCacheEnabledSettingKey] = 'true'
        ..settings[PlayerEngineSettings.playbackCacheMaxGbSettingKey] = '5';

      final resolved = await PlayerEngineSettings.resolveWithDiskCacheSettings(
        core,
        const PlayerEngineSettings(),
      );
      expect(resolved.diskCacheEnabled, isTrue);
      expect(resolved.diskCacheMaxGb, 5);

      final props = resolved.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        demuxerCacheDir: '/tmp/fira_mpv_cache',
      );
      expect(props['cache-on-disk'], 'yes');
      expect(props['demuxer-cache-dir'], '/tmp/fira_mpv_cache');
      // 5 GB disk quota is bounded to 384 MiB forward / 128 MiB back / 60s readahead
      // to avoid runaway RAM fallback and multi-GB append-only temp bloat.
      expect(props['demuxer-max-bytes'], '384MiB');
      expect(props['demuxer-max-back-bytes'], '128MiB');
      expect(props['demuxer-readahead-secs'], '60');

      // Disabled keeps safe RAM defaults (128 MiB forward, 42 MiB back, 30s readahead).
      final disabledProps = resolved
          .copyWith(diskCacheEnabled: false)
          .buildMpvProperties(
            isWindows: true,
            isAndroid: false,
            isMacOS: false,
            isIOS: false,
            isLinux: false,
            demuxerCacheDir: '/tmp/fira_mpv_cache',
          );
      expect(disabledProps['cache-on-disk'], 'no');
      expect(disabledProps['demuxer-max-bytes'], '128MiB');
      expect(disabledProps['demuxer-max-back-bytes'], '42MiB');
      expect(disabledProps['demuxer-readahead-secs'], '30');
    });

    test('withPlaybackDiskCachePrefs defaults unset keys to enabled=true, maxGb=2 and parses false-like values', () async {
      final core = _TrackingFakeCore();
      final unsetResolved = await PlayerEngineSettings.resolveWithDiskCacheSettings(
        core,
        const PlayerEngineSettings(),
      );
      expect(unsetResolved.diskCacheEnabled, isTrue);
      expect(unsetResolved.diskCacheMaxGb, 2);

      for (final falsy in ['false', 'FALSE', '0', 'no', ' off ']) {
        final disabled = const PlayerEngineSettings().withPlaybackDiskCachePrefs(
          enabledRaw: falsy,
          maxGbRaw: '4',
        );
        expect(disabled.diskCacheEnabled, isFalse, reason: 'falsy="$falsy"');
        expect(disabled.diskCacheMaxGb, 4);
      }

      final clamped = const PlayerEngineSettings().withPlaybackDiskCachePrefs(
        enabledRaw: '1',
        maxGbRaw: '99',
      );
      expect(clamped.diskCacheEnabled, isTrue);
      expect(clamped.diskCacheMaxGb, 10);
    });

    test('buildMpvProperties dims sub-color when subtitleLuminance < 1.0', () {
      final dimmed = const PlayerEngineSettings().buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        subtitleLuminance: 0.75,
      );
      expect(dimmed['sub-color'], '#BFBFBF');
    });
  });

  group('Categorized error recovery, End overlay & TV double-Back guard', () {
    test('classifyPlaybackError categorizes network, decoder, notFound, permission, generic', () {
      expect(
        classifyPlaybackError('HTTP 403 Forbidden'),
        PlaybackErrorCategory.permission,
      );
      expect(
        classifyPlaybackError('404 Not Found: /media/movie.mkv'),
        PlaybackErrorCategory.notFound,
      );
      expect(
        classifyPlaybackError('MediaCodec hwdec initialization failed'),
        PlaybackErrorCategory.decoder,
      );
      expect(
        classifyPlaybackError('Connection timed out reading stream'),
        PlaybackErrorCategory.network,
      );
      expect(
        classifyPlaybackError('Unexpected unknown failure'),
        PlaybackErrorCategory.generic,
      );
    });

    test('TvDoubleBackGuard requires second Back within 2 seconds', () {
      final guard = TvDoubleBackGuard(window: const Duration(seconds: 2));
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);
      expect(guard.handleBackPress(t0), isFalse);
      // Within 2s -> exit allowed
      expect(
        guard.handleBackPress(t0.add(const Duration(milliseconds: 1500))),
        isTrue,
      );
      // State resets after allowed exit; pressing >2s apart does not exit
      expect(guard.handleBackPress(t0.add(const Duration(seconds: 5))), isFalse);
      expect(guard.handleBackPress(t0.add(const Duration(seconds: 8))), isFalse);
      expect(guard.handleBackPress(t0.add(const Duration(seconds: 9))), isTrue);
    });

    testWidgets(
      'TV PopScope(canPop: false) double-Back and direct Exit pop cleanly without double-checking guard',
      (tester) async {
        final guard = TvDoubleBackGuard(window: const Duration(seconds: 2));
        var now = DateTime(2026, 1, 1, 12, 0, 0);
        var toastCount = 0;

        Widget buildTvPlayerHarness() {
          return Builder(
            builder: (ctx) {
              final isTv = ctx.uiProfile.isTv;
              void exitDirect() {
                final nav = Navigator.of(ctx);
                if (nav.canPop()) nav.pop();
              }

              void handleBack() {
                if (!guard.handleBackPress(now)) {
                  toastCount++;
                  return;
                }
                exitDirect();
              }

              return PopScope(
                canPop: !isTv,
                onPopInvokedWithResult: (didPop, _) {
                  if (didPop) return;
                  if (isTv) handleBack();
                },
                child: Scaffold(
                  body: Column(
                    children: [
                      const Text('TV Player Active'),
                      TextButton(
                        key: const Key('tv_direct_exit_btn'),
                        onPressed: exitDirect,
                        child: const Text('Exit'),
                      ),
                      TextButton(
                        key: const Key('tv_back_key_btn'),
                        onPressed: handleBack,
                        child: const Text('Back'),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        }

        final navKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          UiProfileScope(
            profile: UiProfile.tv,
            child: MaterialApp(
              navigatorKey: navKey,
              theme: firaDarkTheme(),
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => TextButton(
                    key: const Key('open_tv_player'),
                    onPressed: () => Navigator.of(ctx).push(
                      MaterialPageRoute<void>(
                        builder: (_) => buildTvPlayerHarness(),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        // 1) Double-Back within 2s pops on the 2nd press without re-triggering PopScope guard.
        await tester.tap(find.byKey(const Key('open_tv_player')));
        await tester.pumpAndSettle();
        expect(find.text('TV Player Active'), findsOneWidget);

        await tester.tap(find.byKey(const Key('tv_back_key_btn')));
        await tester.pump();
        expect(toastCount, 1);
        expect(find.text('TV Player Active'), findsOneWidget);

        now = now.add(const Duration(milliseconds: 800));
        await tester.tap(find.byKey(const Key('tv_back_key_btn')));
        await tester.pumpAndSettle();
        expect(toastCount, 1);
        expect(find.text('TV Player Active'), findsNothing);

        // 2) Direct Exit button pops immediately even on TV (never blocked by PopScope).
        await tester.tap(find.byKey(const Key('open_tv_player')));
        await tester.pumpAndSettle();
        expect(find.text('TV Player Active'), findsOneWidget);

        await tester.tap(find.byKey(const Key('tv_direct_exit_btn')));
        await tester.pumpAndSettle();
        expect(toastCount, 1);
        expect(find.text('TV Player Active'), findsNothing);
      },
    );

    testWidgets('PlayerErrorRecoveryOverlay exposes Retry, SW Decode, Exit and Dismiss', (
      tester,
    ) async {
      final errorVN = ValueNotifier<String?>('MediaCodec hwdec decode failure');
      var retried = 0;
      var swDecoded = 0;
      var exited = 0;
      var dismissed = 0;

      await tester.pumpWidget(
        _wrapTestApp(
          Stack(
            children: [
              PlayerErrorRecoveryOverlay(
                errorListenable: errorVN,
                topPad: 0,
                onRetry: () => retried++,
                onSwitchSwDecode: () => swDecoded++,
                onExit: () => exited++,
                onDismiss: () => dismissed++,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('player_error_banner')), findsOneWidget);
      expect(find.text('Hardware Decoder Error'), findsOneWidget);

      await tester.tap(find.byKey(const Key('player_error_retry_btn')));
      await tester.tap(find.byKey(const Key('player_error_sw_decode_btn')));
      await tester.tap(find.byKey(const Key('player_error_exit_btn')));
      await tester.tap(find.byKey(const Key('player_error_dismiss_btn')));
      expect(retried, 1);
      expect(swDecoded, 1);
      expect(exited, 1);
      expect(dismissed, 1);

      errorVN.dispose();
    });

    testWidgets('PlayerEndOverlay renders Replay & Exit when playback finishes', (
      tester,
    ) async {
      final visibleVN = ValueNotifier<bool>(true);
      var replayed = 0;
      var exited = 0;

      await tester.pumpWidget(
        _wrapTestApp(
          Stack(
            children: [
              PlayerEndOverlay(
                visibleListenable: visibleVN,
                title: 'Dune: Part Two',
                onReplay: () => replayed++,
                onExit: () => exited++,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('player_end_overlay')), findsOneWidget);
      expect(find.text('Dune: Part Two'), findsOneWidget);

      await tester.tap(find.byKey(const Key('player_end_replay_btn')));
      await tester.tap(find.byKey(const Key('player_end_exit_btn')));
      expect(replayed, 1);
      expect(exited, 1);

      visibleVN.value = false;
      await tester.pump();
      expect(find.byKey(const Key('player_end_overlay')), findsNothing);
      visibleVN.dispose();
    });
  });

  group('Player Drawer Polish — HDR luminance, 0.1x speed slider & Mark Outro', () {
    test('SubtitleStyleConfig dims sub-color by luminance and round-trips JSON', () {
      const full = SubtitleStyleConfig(luminance: 1.0);
      expect(full.toMpvProperties()['sub-color'], '#FFFFFF');

      const dim75 = SubtitleStyleConfig(luminance: 0.75);
      expect(dim75.toMpvProperties()['sub-color'], '#BFBFBF');

      const dim50 = SubtitleStyleConfig(luminance: 0.5);
      expect(dim50.toMpvProperties()['sub-color'], '#808080');

      final parsed = SubtitleStyleConfig.fromJson(dim75.toJson());
      expect(parsed.luminance, closeTo(0.75, 0.001));
    });

    testWidgets('SubtitleStyleSheet & SubtitlesDrawerTab expose HDR luminance slider', (
      tester,
    ) async {
      var latest = const SubtitleStyleConfig();
      await tester.pumpWidget(
        _wrapTestApp(
          SubtitleStyleSheet(
            config: latest,
            onChanged: (next) => latest = next,
            onReset: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      final sliderFinder = find.byKey(const Key('subtitle_luminance_slider'));
      await tester.ensureVisible(sliderFinder);
      expect(sliderFinder, findsOneWidget);
      final slider = tester.widget<Slider>(sliderFinder);
      expect(slider.min, 0.5);
      expect(slider.max, 1.0);
      slider.onChanged!(0.7);
      expect(latest.luminance, closeTo(0.7, 0.01));
    });

    testWidgets('PlaybackDrawerTab exposes 0.1x fine speed, >2.0x warning, and Mark Intro/Outro', (
      tester,
    ) async {
      var speed = 2.4;
      var markedIntro = 0;
      var markedOutro = 0;

      await tester.pumpWidget(
        _wrapTestApp(
          SingleChildScrollView(
            child: Builder(
              builder: (ctx) => PlaybackDrawerTab(
                copy: PlayerDrawerCopy.of(ctx),
                settings: const PlayerEngineSettings(),
                speed: speed,
                speedSteps: const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0],
                abRepeat: const PlayerAbRepeatState(),
                sleepTimer: null,
                seriesSkip: const SeriesSkipPreference(),
                onSettingsChanged: (_) {},
                onSelectSpeed: (next) => speed = next,
                onSetPointA: () {},
                onSetPointB: () {},
                onClearAb: () {},
                onSeriesSkipChanged: (_) {},
                onMarkIntroHere: () => markedIntro++,
                onMarkOutroHere: () => markedOutro++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Fine speed controls & >2.0x warning note
      expect(find.byKey(const Key('drawer_speed_fine_slider')), findsOneWidget);
      expect(find.byKey(const Key('drawer_speed_high_warning')), findsOneWidget);

      await tester.tap(find.byKey(const Key('drawer_speed_plus_btn')));
      expect(speed, closeTo(2.5, 0.001));
      await tester.tap(find.byKey(const Key('drawer_speed_minus_btn')));
      expect(speed, closeTo(2.3, 0.001));

      // Mark Intro Here & Mark Remaining Time as Outro buttons
      final introBtn = find.byKey(const Key('drawer_mark_intro_here_btn'));
      final outroBtn = find.byKey(const Key('drawer_mark_outro_here_btn'));
      await tester.ensureVisible(outroBtn);
      expect(introBtn, findsOneWidget);
      expect(outroBtn, findsOneWidget);

      await tester.tap(introBtn);
      await tester.tap(outroBtn);
      expect(markedIntro, 1);
      expect(markedOutro, 1);
    });
  });
}
