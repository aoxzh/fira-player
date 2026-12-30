import 'package:fira_player/src/features/player/device_memory_profile.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:fira_player/src/features/player/subtitle_pgs_probe.dart';
import 'package:fira_player/src/features/settings/playback_engine_card.dart';
import 'package:fira_player/src/l10n/generated/app_localizations.dart';
import 'package:fira_player/src/platform/memory_budget.dart';
import 'package:fira_player/src/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  setUp(() {
    FiraDeviceProfileClient.resetCacheForTest();
  });

  group('FiraDeviceProfile & adaptive memory tiers', () {
    test('classifies 2GB Android TV, 2GB low-RAM phone, 8GB phone, and desktop tiers accurately', () {
      final tv2Gb = FiraDeviceProfile.fromMap(const {
        'isTv': true,
        'totalRamMb': 2048,
        'availRamMb': 410,
        'isLowRam': true,
        'primaryAbi': 'armeabi-v7a',
        'sdkInt': 28,
        'model': 'Xiaomi MiBox4',
      });
      expect(tv2Gb.memoryTier, FiraDeviceMemoryTier.lowRamTv);
      expect(tv2Gb.isConstrained, isTrue);
      expect(tv2Gb.budget.mpvDemuxerMaxMb, 24);
      expect(tv2Gb.budget.mpvReadaheadSecs, 15);
      expect(tv2Gb.budget.imageCacheMaxBytes, 24 * 1024 * 1024);
      expect(tv2Gb.budget.useLightweightScaling, isTrue);
      expect(tv2Gb.formatCompactHardwareSummary(), contains('TV'));
      expect(tv2Gb.formatCompactHardwareSummary(), contains('2.0 GB'));

      final phone2Gb = FiraDeviceProfile.fromMap(const {
        'isTv': false,
        'totalRamMb': 2048,
        'availRamMb': 600,
        'isLowRam': true,
        'primaryAbi': 'arm64-v8a',
        'sdkInt': 30,
        'model': 'Generic Go Phone',
      });
      expect(phone2Gb.memoryTier, FiraDeviceMemoryTier.lowRam);
      expect(phone2Gb.isConstrained, isTrue);
      expect(phone2Gb.budget.mpvDemuxerMaxMb, 32);
      expect(phone2Gb.budget.imageCacheMaxBytes, 32 * 1024 * 1024);

      final phone8Gb = FiraDeviceProfile.fromMap(const {
        'isTv': false,
        'totalRamMb': 8192,
        'availRamMb': 3900,
        'isLowRam': false,
        'primaryAbi': 'arm64-v8a',
        'sdkInt': 35,
        'model': 'Pixel 9',
      });
      expect(phone8Gb.memoryTier, FiraDeviceMemoryTier.standard);
      expect(phone8Gb.isConstrained, isFalse);
      expect(phone8Gb.budget.mpvDemuxerMaxMb, 128);
      expect(phone8Gb.budget.imageCacheMaxBytes, 80 * 1024 * 1024);
      expect(phone8Gb.budget.useLightweightScaling, isFalse);

      final desktop = FiraDeviceProfile.fallback(isAndroid: false);
      expect(desktop.memoryTier, FiraDeviceMemoryTier.highRam);
      expect(desktop.isConstrained, isFalse);
      expect(desktop.budget.mpvDemuxerMaxMb, 256);
      expect(
        desktop.budget.imageCacheMaxBytes,
        FiraMemoryBudget.desktopImageCacheMaxBytes,
      );
      expect(
        desktop.budget.imageCacheMaxEntries,
        FiraMemoryBudget.desktopImageCacheMaxEntries,
      );

      final desktopCache = ImageCache();
      FiraMemoryBudget.configureImageCache(
        cache: desktopCache,
        isDesktopOverride: true,
      );
      FiraDeviceProfileClient.applyImageCacheBudget(
        desktop,
        imageCacheOverride: desktopCache,
      );
      expect(desktopCache.maximumSizeBytes, 44 << 20);
      expect(desktopCache.maximumSize, 180);
    });

    test('FiraDeviceProfileClient.probe falls back safely on non-Android and channel failures', () async {
      final nonAndroid = await FiraDeviceProfileClient.probe(
        isAndroidOverride: false,
      );
      expect(nonAndroid.memoryTier, FiraDeviceMemoryTier.highRam);
      expect(nonAndroid.probed, isFalse);

      final channelFailure = await FiraDeviceProfileClient.probe(
        forceRefresh: true,
        isAndroidOverride: true,
        invokeOverride: () async => throw StateError('MissingPluginException'),
      );
      expect(channelFailure.memoryTier, FiraDeviceMemoryTier.standard);
      expect(channelFailure.probed, isFalse);

      final probedTv = await FiraDeviceProfileClient.probe(
        forceRefresh: true,
        isAndroidOverride: true,
        invokeOverride: () async => const {
          'probed': true,
          'isTv': true,
          'totalRamMb': 1920,
          'availRamMb': 320,
          'isLowRam': true,
          'primaryAbi': 'armeabi-v7a',
          'sdkInt': 28,
          'model': 'Fire TV Stick',
        },
      );
      expect(probedTv.probed, isTrue);
      expect(probedTv.memoryTier, FiraDeviceMemoryTier.lowRamTv);

      final cache = ImageCache();
      FiraDeviceProfileClient.applyImageCacheBudget(
        probedTv,
        imageCacheOverride: cache,
      );
      expect(cache.maximumSizeBytes, 24 * 1024 * 1024);
      expect(cache.maximumSize, 60);
    });

    test('FiraDeviceProfileClient.probe does not permanently cache unprobed Android fallback', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel(FiraDeviceProfileClient.channelName);
      var callCount = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            callCount++;
            if (callCount == 1) {
              throw PlatformException(code: 'BOOT_RACE', message: 'not ready');
            }
            if (callCount == 2) {
              return <String, Object?>{
                'probed': false,
                'isTv': false,
                'totalRamMb': 0,
                'availRamMb': 0,
                'isLowRam': false,
                'primaryAbi': '',
                'sdkInt': 34,
                'model': '',
              };
            }
            return <String, Object?>{
              'probed': true,
              'isTv': true,
              'totalRamMb': 2048,
              'availRamMb': 512,
              'isLowRam': true,
              'primaryAbi': 'armeabi-v7a',
              'sdkInt': 28,
              'model': 'MiBox',
            };
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      // 1. Transient failure returns fallback without caching.
      final first = await FiraDeviceProfileClient.probe(isAndroidOverride: true);
      expect(first.probed, isFalse);
      expect(FiraDeviceProfileClient.cachedProfile, isNull);
      expect(callCount, 1);

      // 2. Native payload with probed=false is also NOT permanently cached.
      final second = await FiraDeviceProfileClient.probe(isAndroidOverride: true);
      expect(second.probed, isFalse);
      expect(FiraDeviceProfileClient.cachedProfile, isNull);
      expect(callCount, 2);

      // 3. Subsequent probe without forceRefresh recovers and caches probed=true profile.
      final third = await FiraDeviceProfileClient.probe(isAndroidOverride: true);
      expect(third.probed, isTrue);
      expect(third.memoryTier, FiraDeviceMemoryTier.lowRamTv);
      expect(FiraDeviceProfileClient.cachedProfile, third);
      expect(callCount, 3);

      // 4. Fourth call uses cached probed profile without invoking channel again.
      final fourth = await FiraDeviceProfileClient.probe(isAndroidOverride: true);
      expect(fourth, third);
      expect(callCount, 3);

      // 5. Non-Android desktop fallback IS cached.
      FiraDeviceProfileClient.resetCacheForTest();
      final desktop = await FiraDeviceProfileClient.probe(isAndroidOverride: false);
      expect(desktop.memoryTier, FiraDeviceMemoryTier.highRam);
      expect(FiraDeviceProfileClient.cachedProfile, desktop);
    });
  });

  group('PlayerEngineSettings adaptive TV properties & gpu-dumb-mode', () {
    test('enables gpu-dumb-mode=yes only on Android + software hwdec + vo=gpu', () {
      const swGpu = PlayerEngineSettings(
        hwdecMode: FiraHwdecMode.software,
        androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
      );
      final androidGpuProps = swGpu.buildMpvProperties(
        isWindows: false,
        isAndroid: true,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(androidGpuProps['hwdec'], 'no');
      expect(androidGpuProps['gpu-dumb-mode'], 'yes');

      // Also activates when androidVideoRenderer=auto resolves to gpu on API < 29.
      final api28SwProps = const PlayerEngineSettings(
        hwdecMode: FiraHwdecMode.software,
        androidVideoRenderer: FiraAndroidVideoRenderer.auto,
      ).buildMpvProperties(
        isWindows: false,
        isAndroid: true,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        androidSdkVersion: 28,
      );
      expect(api28SwProps['gpu-dumb-mode'], 'yes');

      // NOT set on gpu-next (API 34 auto), NOT on HW decode, NOT on Windows.
      final api34SwProps = const PlayerEngineSettings(
        hwdecMode: FiraHwdecMode.software,
        androidVideoRenderer: FiraAndroidVideoRenderer.auto,
      ).buildMpvProperties(
        isWindows: false,
        isAndroid: true,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        androidSdkVersion: 34,
      );
      expect(api34SwProps.containsKey('gpu-dumb-mode'), isFalse);

      final androidHwGpuProps = const PlayerEngineSettings(
        hwdecMode: FiraHwdecMode.auto,
        androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
      ).buildMpvProperties(
        isWindows: false,
        isAndroid: true,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(androidHwGpuProps.containsKey('gpu-dumb-mode'), isFalse);

      final winSwProps = swGpu.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
      );
      expect(winSwProps.containsKey('gpu-dumb-mode'), isFalse);
    });

    test('applies tight buffer & lightweight bilinear scaling on lowRamTv while preserving desktop defaults', () {
      const cinema = PlayerEngineSettings(
        renderProfile: FiraRenderProfile.cinema,
        bufferSizeMb: 256,
      );

      final tvProps = cinema.buildMpvProperties(
        isWindows: false,
        isAndroid: true,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        memoryTier: FiraDeviceMemoryTier.lowRamTv,
      );
      expect(tvProps['demuxer-max-bytes'], '${24 * 1024 * 1024}');
      expect(tvProps['demuxer-max-back-bytes'], '8MiB');
      expect(tvProps['demuxer-readahead-secs'], '15');
      expect(tvProps['scale'], 'bilinear');
      expect(tvProps['dscale'], 'bilinear');
      expect(tvProps['cscale'], 'bilinear');
      expect(tvProps['fbo-format'], 'auto');
      expect(tvProps['dither'], 'no');
      expect(tvProps['hdr-compute-peak'], 'no');
      expect(tvProps['vd-lavc-fast'], 'yes');
      expect(tvProps.containsKey('scale-antiring'), isFalse);

      // PlayerConfiguration bufferSize also respects lowRamTv tier.
      final tvPlayerCfg = MpvEngineConfigurator.createPlayerConfiguration(
        cinema,
        isAndroidOverride: true,
        memoryTier: FiraDeviceMemoryTier.lowRamTv,
      );
      expect(tvPlayerCfg.bufferSize, 24 * 1024 * 1024);

      // Desktop highRam preserves full 256 MiB & cinema ewa_lanczossharp.
      final desktopProps = cinema.buildMpvProperties(
        isWindows: true,
        isAndroid: false,
        isMacOS: false,
        isIOS: false,
        isLinux: false,
        memoryTier: FiraDeviceMemoryTier.highRam,
      );
      expect(desktopProps['demuxer-max-bytes'], '256MiB');
      expect(desktopProps['demuxer-readahead-secs'], '30');
      expect(desktopProps['scale'], 'ewa_lanczossharp');
      expect(desktopProps['fbo-format'], 'rgba16hf');
      expect(desktopProps['hdr-compute-peak'], 'yes');
    });
  });

  group('subtitle_pgs_probe & mutual exclusion', () {
    test('hasPgsDecoderInList parses libmpv JSON and plain-text decoder-list accurately', () {
      const jsonWithPgs =
          '[{"codec":"subrip","driver":"subrip","description":"SubRip subtitle"},'
          '{"codec":"hdmv_pgs_subtitle","driver":"pgssub","description":"HDMV Presentation Graphic Stream subtitles"}]';
      const jsonWithoutPgs =
          '[{"codec":"subrip","driver":"subrip","description":"SubRip subtitle"},'
          '{"codec":"ass","driver":"ass","description":"ASS subtitle"}]';

      expect(hasPgsDecoderInList(jsonWithPgs), isTrue);
      expect(hasPgsDecoderInList(jsonWithoutPgs), isFalse);
      expect(hasPgsDecoderInList('subrip, ass, pgssub, webvtt'), isTrue);
      expect(hasPgsDecoderInList('subrip, ass, webvtt'), isFalse);
      expect(hasPgsDecoderInList(''), isFalse);
      expect(hasPgsDecoderInList(null), isFalse);

      expect(
        extractSubtitleDecodersFromList(jsonWithPgs),
        containsAll(['pgssub', 'hdmv_pgs_subtitle', 'subrip']),
      );
    });

    test('MpvEngineConfigurator.probePgsDecoderSupport queries decoder-list safely', () async {
      final dummy = _DummyPlayer();
      expect(
        await MpvEngineConfigurator.probePgsDecoderSupport(
          dummy,
          getPropertyOverride: (_) async => '[{"codec":"hdmv_pgs_subtitle","driver":"pgssub"}]',
        ),
        isTrue,
      );
      expect(
        await MpvEngineConfigurator.probePgsDecoderSupport(
          dummy,
          getPropertyOverride: (_) async => '[{"codec":"ass","driver":"ass"}]',
        ),
        isFalse,
      );
      expect(
        await MpvEngineConfigurator.probePgsDecoderSupport(
          dummy,
          getPropertyOverride: (_) async => null,
        ),
        isNull,
      );
    });

    test('resolveSubtitleRenderDecision enforces bitmap-vs-text mutual exclusion and warns on unsupported PGS', () {
      // Supported PGS bitmap track -> native mpv bitmap ONLY.
      final pgsOk = resolveSubtitleRenderDecision(
        hasSelectedSubtitle: true,
        codec: 'hdmv_pgs_subtitle',
        pgsDecoderAvailable: true,
        preferFlutterTextOverlay: true,
      );
      expect(pgsOk.pipeline, FiraSubtitleRenderPipeline.mpvNativeBitmap);
      expect(pgsOk.enableMpvSubVisibility, isTrue);
      expect(pgsOk.enableFlutterTextOverlay, isFalse);
      expect(pgsOk.pgsUnsupportedWarning, isFalse);

      // Stripped libmpv without pgssub -> warns cleanly and disables both renderers.
      final pgsUnsupported = resolveSubtitleRenderDecision(
        hasSelectedSubtitle: true,
        filePathOrUri: '/movies/movie.sup',
        pgsDecoderAvailable: false,
        preferFlutterTextOverlay: true,
      );
      expect(pgsUnsupported.pipeline, FiraSubtitleRenderPipeline.none);
      expect(pgsUnsupported.enableMpvSubVisibility, isFalse);
      expect(pgsUnsupported.enableFlutterTextOverlay, isFalse);
      expect(pgsUnsupported.pgsUnsupportedWarning, isTrue);

      // Text SRT track with Flutter overlay preferred -> Flutter ONLY (mpv sub-visibility=no).
      final textOverlay = resolveSubtitleRenderDecision(
        hasSelectedSubtitle: true,
        codec: 'subrip',
        preferFlutterTextOverlay: true,
      );
      expect(textOverlay.pipeline, FiraSubtitleRenderPipeline.flutterCustomText);
      expect(textOverlay.enableMpvSubVisibility, isFalse);
      expect(textOverlay.enableFlutterTextOverlay, isTrue);

      // Text ASS track with libass -> mpv ONLY (Flutter overlay OFF).
      final assNative = resolveSubtitleRenderDecision(
        hasSelectedSubtitle: true,
        codec: 'ass',
        preferFlutterTextOverlay: false,
      );
      expect(assNative.pipeline, FiraSubtitleRenderPipeline.mpvLibassText);
      expect(assNative.enableMpvSubVisibility, isTrue);
      expect(assNative.enableFlutterTextOverlay, isFalse);
    });
  });

  group('PlaybackEngineSettingsCard Low-RAM pill & DoVi P5 shader toggle', () {
    testWidgets('shows Low-RAM adaptive profile pill and persists DoVi P5 shader toggle', (
      tester,
    ) async {
      final lowRamTvProfile = FiraDeviceProfile.fromMap(const {
        'probed': true,
        'isTv': true,
        'totalRamMb': 2048,
        'availRamMb': 380,
        'isLowRam': true,
        'primaryAbi': 'armeabi-v7a',
        'sdkInt': 28,
        'model': 'Android TV Box',
      });

      final container = ProviderContainer(
        overrides: [
          deviceProfileProvider.overrideWith(
            () => _FixedDeviceProfileNotifier(lowRamTvProfile),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            theme: firaDarkTheme(),
            home: const Scaffold(
              body: SingleChildScrollView(child: PlaybackEngineSettingsCard()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Low-RAM adaptive profile pill is rendered with detected TV info.
      expect(
        find.byKey(const Key('playback_engine_low_ram_profile_pill')),
        findsOneWidget,
      );
      expect(find.textContaining('Low-RAM Adaptive Profile'), findsOneWidget);
      expect(find.textContaining('TV · 2.0 GB'), findsOneWidget);

      // DoVi P5 fallback shader is opt-in because the static transform does
      // not consume frame-by-frame RPU metadata.
      final switchFinder = find.byKey(
        const Key('settings_dovi_p5_shader_switch'),
      );
      await tester.ensureVisible(switchFinder);
      expect(switchFinder, findsOneWidget);
      expect(
        container.read(playerEngineSettingsProvider).enableDoviP5ShaderFallback,
        isFalse,
      );

      await tester.tap(switchFinder);
      await tester.pumpAndSettle();
      expect(
        container.read(playerEngineSettingsProvider).enableDoviP5ShaderFallback,
        isTrue,
      );
    });
  });
}

class _FixedDeviceProfileNotifier extends DeviceProfileNotifier {
  _FixedDeviceProfileNotifier(this._profile);
  final FiraDeviceProfile _profile;

  @override
  FiraDeviceProfile build() => _profile;
}

class _DummyPlayer implements Player {
  @override
  PlatformPlayer? get platform => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
