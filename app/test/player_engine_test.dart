import 'dart:io';

import 'package:fira_player/src/features/player/device_memory_profile.dart';
import 'package:fira_player/src/features/player/player_cinema_drawers.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/player_pro_controls.dart';
import 'package:fira_player/src/features/player/player_settings_sheet.dart';
import 'package:fira_player/src/features/player/player_unified_drawer_tabs.dart';
import 'package:fira_player/src/features/player/series_skip_preferences.dart';
import 'package:fira_player/src/features/player/video_player_hud.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

Widget _wrapApp(Widget child, {Locale locale = const Locale('en')}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: firaDarkTheme(),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  test('PlayerEngineSettings serializes and builds platform-tuned libmpv properties', () {
    const base = PlayerEngineSettings(
      hwdecMode: FiraHwdecMode.gpuDirect,
      renderProfile: FiraRenderProfile.cinema,
      hdrToneMapping: FiraHdrToneMapping.spline,
      bufferSizeMb: 300,
      enableLibass: true,
      audioPassthrough: true,
      defaultVideoFit: FiraVideoFit.cover,
    );

    final roundTrip = PlayerEngineSettings.fromJson(base.toJson());
    expect(roundTrip, equals(base));

    final winProps = base.buildMpvProperties(
      isWindows: true,
      isAndroid: false,
      isMacOS: false,
      isIOS: false,
      isLinux: false,
    );
    expect(winProps['hwdec'], 'd3d11va');
    expect(winProps['hwdec-codecs'], 'all');
    expect(winProps['tone-mapping'], 'spline');
    expect(winProps['hdr-compute-peak'], 'yes');
    expect(winProps['scale'], 'ewa_lanczossharp');
    expect(winProps['deband'], 'yes');
    expect(winProps['demuxer-max-bytes'], '300MiB');
    expect(winProps['audio-spdif'], contains('truehd'));
    expect(winProps['embeddedfonts'], 'yes');

    final androidAuto = const PlayerEngineSettings(
      hwdecMode: FiraHwdecMode.auto,
      renderProfile: FiraRenderProfile.smooth,
      hdrToneMapping: FiraHdrToneMapping.passthrough,
    ).buildMpvProperties(
      isWindows: false,
      isAndroid: true,
      isMacOS: false,
      isIOS: false,
      isLinux: false,
    );
    expect(androidAuto['hwdec'], 'mediacodec,mediacodec-copy,auto-safe');
    expect(androidAuto['scale'], 'bilinear');
    expect(androidAuto['vd-lavc-fast'], 'yes');
    expect(androidAuto['hdr-compute-peak'], 'no');
    expect(androidAuto['tone-mapping'], 'clip');
    expect(androidAuto['target-colorspace-hint'], 'yes');
  });

  testWidgets('VideoPlayerStatsHud renders live HW decode, drop count, bitrate and cache speed', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapApp(
        const Center(
          child: VideoPlayerStatsHud(
            viaProxy: true,
            container: 'mkv',
            fileSizeBytes: 25769803776, // 24.0 GB 4K HDR Remux
            videoWidth: 3840,
            videoHeight: 2160,
            videoParams: VideoParams(
              pixelformat: 'p010',
              primaries: 'bt.2020',
              gamma: 'pq',
            ),
            activeTrack: Track(
              video: VideoTrack('1', 'Main', 'eng', codec: 'hevc', fps: 23.976),
            ),
            telemetry: FiraLivePlaybackTelemetry(
              hwdecCurrent: 'd3d11va',
              voCurrent: 'libmpv',
              actualFps: 23.98,
              droppedFrames: 0,
              videoBitrateBps: 52400000,
              cacheSpeedBps: 14680064,
              colorMatrix: 'bt.2020-ncl',
              hdrPeak: 4.9,
            ),
            speed: 1.0,
            volume: 100,
            position: Duration(minutes: 5),
            duration: Duration(hours: 2),
            buffer: Duration(minutes: 5, seconds: 32),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('HW D3D11VA'), findsOneWidget);
    expect(find.textContaining('52.4 Mbps'), findsOneWidget);
    expect(find.textContaining('14.0 MB/s'), findsOneWidget);
    expect(find.textContaining('Drop 0'), findsOneWidget);
    expect(find.textContaining('peak 4.9×'), findsOneWidget);
  });

  testWidgets('PlayerSettingsSheet and PlaybackEngineSettingsCard update engine options cleanly', (
    tester,
  ) async {
    var current = const PlayerEngineSettings();
    var fit = FiraVideoFit.contain;
    var audioDelay = 0.0;

    await tester.pumpWidget(
      _wrapApp(
        PlayerSettingsSheet(
          settings: current,
          videoFit: fit,
          audioDelaySec: audioDelay,
          subDelaySec: 0,
          onSettingsChanged: (next) => current = next,
          onVideoFitChanged: (next) => fit = next,
          onAudioDelayChanged: (next) => audioDelay = next,
          onSubDelayChanged: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Smooth (4K60)'));
    await tester.pump();
    expect(current.renderProfile, FiraRenderProfile.smooth);

    final spline = find.text('Spline');
    await tester.ensureVisible(spline);
    await tester.tap(spline);
    await tester.pump();
    expect(current.hdrToneMapping, FiraHdrToneMapping.spline);

    final fillCrop = find.text('Fill Crop');
    await tester.ensureVisible(fillCrop);
    await tester.tap(fillCrop);
    await tester.pump();
    expect(fit, FiraVideoFit.cover);

    await tester.pumpWidget(
      _wrapApp(
        const SingleChildScrollView(child: PlaybackEngineSettingsCard()),
        locale: const Locale('zh'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('视频引擎 · 4K HDR 与硬解调优'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const Key('playback_engine_advanced_tile')),
    );
    await tester.tap(find.byKey(const Key('playback_engine_advanced_tile')));
    await tester.pumpAndSettle();
    expect(find.text('64 MB'), findsOneWidget);
    expect(find.text('128 MB'), findsOneWidget);
    expect(find.text('256 MB'), findsOneWidget);
    expect(find.text('512 MB'), findsOneWidget);
    expect(find.text('原生 libass 特效字幕与内嵌字体渲染'), findsOneWidget);
  });

  group('Issue #6 — Smart Balanced Defaults, Auto Deinterlace & Opt-in Cinema Quality', () {
    test('fresh install defaults use balanced 4K60 profile, auto deinterlace, HW decode, HDR, 4K cache & AFR', () {
      const defaults = PlayerEngineSettings();
      expect(defaults.renderProfile, FiraRenderProfile.balanced);
      expect(defaults.deinterlaceMode, FiraDeinterlaceMode.auto);
      expect(defaults.hwdecMode, FiraHwdecMode.auto);
      expect(defaults.androidVideoRenderer, FiraAndroidVideoRenderer.auto);
      expect(defaults.hdrToneMapping, FiraHdrToneMapping.bt2446a);
      expect(defaults.bufferSizeMb, 128);
      expect(PlayerEngineSettings.bufferOptionsMb, [64, 128, 256, 512]);
      expect(defaults.deband, isTrue);
      expect(defaults.enableLibass, isTrue);
      expect(defaults.autoFrameRateMatching, isTrue);
      expect(defaults.afrAllowNonSeamless, isFalse);

      // Empty persisted JSON also hydrates to balanced + auto-deinterlace defaults.
      expect(PlayerEngineSettings.fromJson(const {}), equals(defaults));

      final winProps = defaults.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(winProps['hwdec'], 'd3d11va,d3d11va-copy,auto-safe');
      expect(winProps['scale'], 'spline36');
      expect(winProps['dscale'], 'mitchell');
      expect(winProps['cscale'], 'spline36');
      expect(winProps['correct-downscaling'], 'yes');
      expect(winProps['fbo-format'], 'auto');
      expect(winProps['dither'], 'fruit');
      expect(winProps['dither-depth'], 'auto');
      expect(winProps['deinterlace'], 'auto');
      expect(winProps['deband'], 'yes');
      expect(winProps['deband-iterations'], '2');
      expect(winProps['tone-mapping'], 'bt.2446a');
      expect(winProps['gamut-mapping-mode'], 'perceptual');
      expect(winProps['hdr-compute-peak'], 'no');
      expect(winProps['target-colorspace-hint'], 'no');
      expect(winProps['demuxer-max-bytes'], '128MiB');
      expect(winProps['demuxer-max-back-bytes'], '42MiB');
      expect(winProps['demuxer-readahead-secs'], '30');
      expect(winProps['d3d11va-zero-copy'], 'yes');
      expect(winProps['vd-lavc-threads'], '8');
      expect(winProps['stream-lavf-o'], contains('reconnect_on_network_error=1'));
      expect(winProps['stream-lavf-o'], contains('reconnect_on_http_error=[4xx,5xx]'));
      expect(winProps['stream-lavf-o'], contains('http_persistent=1'));
      expect(winProps['sub-codepage'], 'auto');
      expect(winProps['audio-pitch-correction'], 'yes');
      expect(winProps['audio-channels'], 'auto-safe');
      expect(winProps['audio-normalize-downmix'], 'no');
      expect(winProps['audio-resample-filter-size'], '32');
      expect(winProps['audio-resample-cutoff'], '0.97');
      expect(winProps['blend-subtitles'], 'no');
      expect(winProps['sub-scale-by-window'], 'yes');

      // Opt-in cinema profile still unlocks full ewa_lanczossharp + rgba16hf + hdr-compute-peak.
      final cinemaProps = defaults
          .copyWith(renderProfile: FiraRenderProfile.cinema)
          .buildMpvProperties(
            isWindows: true,
            isAndroid: false,
            isMacOS: false,
            isIOS: false,
            isLinux: false,
          );
      expect(cinemaProps['scale'], 'ewa_lanczossharp');
      expect(cinemaProps['cscale'], 'ewa_lanczos');
      expect(cinemaProps['linear-downscaling'], 'yes');
      expect(cinemaProps['sigmoid-upscaling'], 'yes');
      expect(cinemaProps['scale-antiring'], '0.7');
      expect(cinemaProps['cscale-antiring'], '0.7');
      expect(cinemaProps['dscale-antiring'], '0.7');
      expect(cinemaProps['fbo-format'], 'rgba16hf');
      expect(cinemaProps['hdr-compute-peak'], 'yes');
      // 8-bit vo=libmpv Flutter texture must keep target-colorspace-hint='no'
      // unless explicit HDR passthrough is selected (prevents D3D11/libplacebo
      // HDR + PGS black frames).
      expect(cinemaProps['target-colorspace-hint'], 'no');
      final passthroughProps = defaults
          .copyWith(hdrToneMapping: FiraHdrToneMapping.passthrough)
          .buildMpvProperties(
            isWindows: true,
            isAndroid: false,
            isMacOS: false,
            isIOS: false,
            isLinux: false,
          );
      expect(passthroughProps['target-colorspace-hint'], 'yes');

      // Cross-platform hardware-first auto hwdec chains
      expect(
        defaults.resolveHwdecValue(
          isWindows: false,
          isAndroid: false,
          isMacOS: true,
          isIOS: false,
          isLinux: false,
        ),
        'videotoolbox,videotoolbox-copy,auto-safe',
      );
      expect(
        defaults.resolveHwdecValue(
          isWindows: false,
          isAndroid: false,
          isMacOS: false,
          isIOS: false,
          isLinux: true,
        ),
        'vaapi,vaapi-copy,nvdec,nvdec-copy,auto-safe',
      );
    });

    test('explicitly saved user preferences override defaults cleanly on hydration', () {
      final saved = PlayerEngineSettings.fromJson(const {
        'renderProfile': 'balanced',
        'hwdecMode': 'software',
        'bufferSizeMb': 64,
        'deband': false,
        'autoFrameRateMatching': false,
      });
      expect(saved.renderProfile, FiraRenderProfile.balanced);
      expect(saved.hwdecMode, FiraHwdecMode.software);
      expect(saved.bufferSizeMb, 64);
      expect(saved.deband, isFalse);
      expect(saved.autoFrameRateMatching, isFalse);

      final balancedProps = saved.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(balancedProps['hwdec'], 'no');
      expect(balancedProps['scale'], 'spline36');
      expect(balancedProps['cscale'], 'spline36');
      expect(balancedProps['dscale'], 'mitchell');
      expect(balancedProps['deband'], 'no');
      expect(balancedProps['demuxer-max-bytes'], '64MiB');
      expect(balancedProps['demuxer-max-back-bytes'], '24MiB');
      expect(balancedProps.containsKey('d3d11va-zero-copy'), isFalse);
    });
  });

  group('4K HDR Memory Optimization — Cache Caps, D3D11 Zero-Copy & Thread Bounds', () {
    test('caps disk-cache demuxer bounds on desktop/Android and disables disk cache on constrained tiers', () {
      const settings = PlayerEngineSettings(
        diskCacheEnabled: true,
        diskCacheMaxGb: 2,
      );

      final desktopDiskProps = settings.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        demuxerCacheDir: 'C:/Temp/fira_mpv_cache',
      );
      expect(desktopDiskProps['cache-on-disk'], 'yes');
      expect(desktopDiskProps['demuxer-cache-dir'], 'C:/Temp/fira_mpv_cache');
      expect(desktopDiskProps['demuxer-max-bytes'], '384MiB');
      expect(desktopDiskProps['demuxer-max-back-bytes'], '128MiB');
      expect(desktopDiskProps['demuxer-readahead-secs'], '60');

      // Even 10 GB quota stays bounded to 384 MiB forward + 128 MiB back.
      final maxQuotaProps = settings
          .copyWith(diskCacheMaxGb: 10)
          .buildMpvProperties(
            isWindows: true,
            isAndroid: false,
            isMacOS: false,
            isIOS: false,
            isLinux: false,
            demuxerCacheDir: 'C:/Temp/fira_mpv_cache',
          );
      expect(maxQuotaProps['demuxer-max-bytes'], '384MiB');
      expect(maxQuotaProps['demuxer-max-back-bytes'], '128MiB');
      expect(maxQuotaProps['demuxer-readahead-secs'], '60');

      // Standard Android caps disk cache even tighter (256 MiB / 64 MiB).
      final androidDiskProps = settings.buildMpvProperties(
        isWindows: false,
        isAndroid: true,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        demuxerCacheDir: '/data/local/tmp/fira_mpv_cache',
      );
      expect(androidDiskProps['cache-on-disk'], 'yes');
      expect(androidDiskProps['demuxer-max-bytes'], '256MiB');
      expect(androidDiskProps['demuxer-max-back-bytes'], '64MiB');
      expect(androidDiskProps['demuxer-readahead-secs'], '60');

      // Low-RAM constrained Android TV stays in bounded RAM mode even if diskCacheEnabled=true.
      final lowRamTvProps = settings.buildMpvProperties(
        isWindows: false,
        isAndroid: true,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        demuxerCacheDir: '/data/local/tmp/fira_mpv_cache',
        memoryTier: FiraDeviceMemoryTier.lowRamTv,
      );
      expect(lowRamTvProps['cache-on-disk'], 'no');
      expect(lowRamTvProps['demuxer-max-bytes'], '${24 * 1024 * 1024}');
      expect(lowRamTvProps['demuxer-max-back-bytes'], '8MiB');
      expect(lowRamTvProps['demuxer-readahead-secs'], '15');

      // Omitting demuxerCacheDir cleanly falls back to bounded RAM cache.
      final fallbackRamProps = settings.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        demuxerCacheDir: null,
      );
      expect(fallbackRamProps['cache-on-disk'], 'no');
      expect(fallbackRamProps.containsKey('demuxer-cache-dir'), isFalse);
      expect(fallbackRamProps['demuxer-max-bytes'], '128MiB');
      expect(fallbackRamProps['demuxer-max-back-bytes'], '42MiB');
      expect(fallbackRamProps['demuxer-readahead-secs'], '30');
    });

    test('preserves legacy bufferSizeMb=150 in fromJson, clamps desktop back buffer, and caps initial PlayerConfiguration.bufferSize', () {
      final legacy = PlayerEngineSettings.fromJson(const {'bufferSizeMb': 150});
      expect(legacy.bufferSizeMb, 150);

      final bigBufProps = const PlayerEngineSettings(bufferSizeMb: 512)
          .buildMpvProperties(
            isWindows: true,
            isAndroid: false,
            isMacOS: false,
            isIOS: false,
            isLinux: false,
          );
      expect(bigBufProps['demuxer-max-bytes'], '512MiB');
      expect(bigBufProps['demuxer-max-back-bytes'], '128MiB');
      expect(bigBufProps['demuxer-readahead-secs'], '30');

      // Initial PlayerConfiguration caps at 128 MiB so media_kit does not double 512 MiB -> 1024 MiB pre-applySettings.
      final bigCfg = MpvEngineConfigurator.createPlayerConfiguration(
        const PlayerEngineSettings(bufferSizeMb: 512),
        isAndroidOverride: false,
      );
      expect(bigCfg.bufferSize, 128 * 1024 * 1024);

      final smallCfg = MpvEngineConfigurator.createPlayerConfiguration(
        const PlayerEngineSettings(bufferSizeMb: 64),
        isAndroidOverride: false,
      );
      expect(smallCfg.bufferSize, 64 * 1024 * 1024);
    });

    test('enables d3d11va-zero-copy only on Windows auto/gpuDirect and allows customMpvConf override', () {
      for (final mode in [FiraHwdecMode.auto, FiraHwdecMode.gpuDirect]) {
        final props = PlayerEngineSettings(hwdecMode: mode).buildMpvProperties(
          isWindows: true,
          isAndroid: false,
          isMacOS: false,
          isIOS: false,
          isLinux: false,
        );
        expect(props['d3d11va-zero-copy'], 'yes', reason: 'mode=$mode');
      }

      for (final mode in [FiraHwdecMode.gpuCopy, FiraHwdecMode.software]) {
        final props = PlayerEngineSettings(hwdecMode: mode).buildMpvProperties(
          isWindows: true,
          isAndroid: false,
          isMacOS: false,
          isIOS: false,
          isLinux: false,
        );
        expect(
          props.containsKey('d3d11va-zero-copy'),
          isFalse,
          reason: 'mode=$mode should not enable d3d11va-zero-copy',
        );
      }

      // Non-Windows platforms never emit d3d11va-zero-copy.
      for (final platform in [
        (android: true, mac: false, ios: false, linux: false),
        (android: false, mac: true, ios: false, linux: false),
        (android: false, mac: false, ios: true, linux: false),
        (android: false, mac: false, ios: false, linux: true),
      ]) {
        final props = const PlayerEngineSettings(hwdecMode: FiraHwdecMode.auto)
            .buildMpvProperties(
              isWindows: false,
              isAndroid: platform.android,
              isMacOS: platform.mac,
              isIOS: platform.ios,
              isLinux: platform.linux,
            );
        expect(props.containsKey('d3d11va-zero-copy'), isFalse);
      }

      // customMpvConf overrides d3d11va-zero-copy, vd-lavc-threads, and demuxer caps.
      final overridden = const PlayerEngineSettings(
        hwdecMode: FiraHwdecMode.auto,
        diskCacheEnabled: true,
        customMpvConf: '''
d3d11va-zero-copy=no
vd-lavc-threads=12
demuxer-max-bytes=500MiB
demuxer-readahead-secs=90
''',
      ).buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        demuxerCacheDir: 'C:/Temp/fira_mpv_cache',
      );
      expect(overridden['d3d11va-zero-copy'], 'no');
      expect(overridden['vd-lavc-threads'], '12');
      expect(overridden['demuxer-max-bytes'], '500MiB');
      expect(overridden['demuxer-readahead-secs'], '90');
    });

    test('bounds vd-lavc-threads by platform, memory tier, and processorCount', () {
      const defaults = PlayerEngineSettings();
      expect(
        defaults.buildMpvProperties(
          isWindows: true,
          isAndroid: false,
          isMacOS: false,
          isIOS: false,
          isLinux: false,
        )['vd-lavc-threads'],
        '8',
      );
      expect(
        defaults.buildMpvProperties(
          isWindows: true,
          isAndroid: false,
          isMacOS: false,
          isIOS: false,
          isLinux: false,
          processorCount: 24,
        )['vd-lavc-threads'],
        '8',
      );
      expect(
        defaults.buildMpvProperties(
          isWindows: true,
          isAndroid: false,
          isMacOS: false,
          isIOS: false,
          isLinux: false,
          processorCount: 4,
        )['vd-lavc-threads'],
        '4',
      );
      expect(
        defaults.buildMpvProperties(
          isWindows: false,
          isAndroid: true,
          isMacOS: false,
          isIOS: false,
          isLinux: false,
        )['vd-lavc-threads'],
        '6',
      );
      expect(
        defaults.buildMpvProperties(
          isWindows: false,
          isAndroid: true,
          isMacOS: false,
          isIOS: false,
          isLinux: false,
          memoryTier: FiraDeviceMemoryTier.lowRamTv,
        )['vd-lavc-threads'],
        '4',
      );
      expect(
        defaults.buildMpvProperties(
          isWindows: false,
          isAndroid: true,
          isMacOS: false,
          isIOS: false,
          isLinux: false,
          memoryTier: FiraDeviceMemoryTier.lowRam,
          processorCount: 8,
        )['vd-lavc-threads'],
        '4',
      );
    });

    test('resolveDemuxerCacheDir guards against low disk space and unwritable targets while falling back cleanly when space is unqueryable', () async {
      final tempRoot = await Directory.systemTemp.createTemp('fira_mpv_guard_');
      addTearDown(() async {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });

      // 1. Critically low free space -> returns null without even creating fira_mpv_cache.
      final lowDiskDir = await MpvEngineConfigurator.resolveDemuxerCacheDir(
        tempDirProvider: () async => tempRoot,
        freeSpaceBytesProvider: (_) async => 512 * 1024 * 1024,
      );
      expect(lowDiskDir, isNull);
      expect(
        Directory('${tempRoot.path}${Platform.pathSeparator}fira_mpv_cache')
            .existsSync(),
        isFalse,
      );

      // 2. Sufficient free space + writable -> returns cache dir and cleans probe file.
      final okDir = await MpvEngineConfigurator.resolveDemuxerCacheDir(
        tempDirProvider: () async => tempRoot,
        freeSpaceBytesProvider: (_) async => 8 * 1024 * 1024 * 1024,
      );
      expect(okDir, isNotNull);
      expect(Directory(okDir!).existsSync(), isTrue);
      expect(Directory(okDir).listSync(), isEmpty);

      // 3. Free space query unavailable (null) + writable -> safe fallback returns dir.
      final unknownSpaceDir = await MpvEngineConfigurator.resolveDemuxerCacheDir(
        tempDirProvider: () async => tempRoot,
        freeSpaceBytesProvider: (_) async => null,
      );
      expect(unknownSpaceDir, okDir);

      // 4. Temp dir provider throws -> returns null safely.
      final failedDir = await MpvEngineConfigurator.resolveDemuxerCacheDir(
        tempDirProvider: () async => throw const FileSystemException('full'),
      );
      expect(failedDir, isNull);

      // 5. Real platform free-space query never throws (and returns >0 on Windows).
      final probedFree = await MpvEngineConfigurator.queryFreeDiskSpaceBytes(
        tempRoot.path,
      );
      if (Platform.isWindows) {
        expect(probedFree, isNotNull);
        expect(probedFree!, greaterThan(0));
      }
    });

    test('applySettings omits demuxer-cache-dir and uses RAM cache when cache-dir guard rejects low disk space', () async {
      final written = <String, String>{};
      final dummy = _FakeApplyPlayer();

      await MpvEngineConfigurator.applySettings(
        dummy,
        const PlayerEngineSettings(diskCacheEnabled: true, diskCacheMaxGb: 5),
        isAndroidOverride: false,
        setPropertyOverride: (k, v) async => written[k] = v,
        resolveCacheDirsOverride: () async => (null, '/cache/shaders'),
      );

      expect(written['cache-on-disk'], 'no');
      expect(written.containsKey('demuxer-cache-dir'), isFalse);
      expect(written['gpu-shader-cache-dir'], '/cache/shaders');
      expect(written['demuxer-max-bytes'], '128MiB');
      expect(written['demuxer-max-back-bytes'], '42MiB');
      expect(written['demuxer-readahead-secs'], '30');
    });

    testWidgets('PlaybackDrawerTab highlights >=128 MiB buffer pill as accent and restores to 128 MiB', (
      tester,
    ) async {
      var current = const PlayerEngineSettings(
        renderProfile: FiraRenderProfile.cinema,
        bufferSizeMb: 64,
      );

      await tester.pumpWidget(
        _wrapApp(
          SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => PlaybackDrawerTab(
                copy: PlayerDrawerCopy.of(context),
                settings: current,
                speed: 1.0,
                speedSteps: const [1.0, 1.5, 2.0],
                abRepeat: const PlayerAbRepeatState(),
                sleepTimer: null,
                seriesSkip: const SeriesSkipPreference(),
                onSettingsChanged: (next) => setState(() => current = next),
                onSelectSpeed: (_) {},
                onSetPointA: () {},
                onSetPointB: () {},
                onClearAb: () {},
                onSeriesSkipChanged: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      PlayerTrackBadgePill findBufferPill(String label) => tester
          .widgetList<PlayerTrackBadgePill>(find.byType(PlayerTrackBadgePill))
          .firstWhere((p) => p.label == label);

      expect(findBufferPill('64 MiB').tone, PlayerTrackBadgeTone.neutral);
      expect(
        find.byKey(const Key('drawer_restore_max_quality_btn')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('drawer_restore_max_quality_btn')));
      await tester.pumpAndSettle();

      expect(current.bufferSizeMb, 128);
      expect(findBufferPill('128 MiB').tone, PlayerTrackBadgeTone.accent);
      expect(
        find.byKey(const Key('drawer_restore_max_quality_btn')),
        findsNothing,
      );
    });
  });
}

class _FakeApplyPlayer extends Fake implements Player {
  @override
  PlatformPlayer? get platform => null;
}
