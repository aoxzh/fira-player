// SPDX-License-Identifier: MPL-2.0
// Stateful multi-tier playback & telemetry runner for the built-in Synthetic
// Dolby Vision Profile 5 + RPU On-Device Self-Check Color Card Wizard.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import 'android_media3_engine.dart';
import 'android_mpv_hdr_surface.dart';
import 'dovi_p5_fallback_shader.dart';
import 'dovi_p5_mpv_applier.dart';
import 'dovi_p5_self_check_model.dart';
import 'mpv_dovi_build_capability.dart';
import 'pc_native_hdr_surface.dart';
import 'playback_backend_resolver.dart';
import 'player_engine.dart';

/// Platform descriptor override for deterministic testing.
@immutable
class DoviP5PlatformInfo {
  const DoviP5PlatformInfo({
    required this.name,
    required this.isAndroid,
    required this.isDesktop,
    required this.isWindows,
  });

  factory DoviP5PlatformInfo.current() {
    if (kIsWeb) {
      return const DoviP5PlatformInfo(
        name: 'web', isAndroid: false, isDesktop: false, isWindows: false,
      );
    }
    if (Platform.isAndroid) {
      return const DoviP5PlatformInfo(
        name: 'android', isAndroid: true, isDesktop: false, isWindows: false,
      );
    }
    if (Platform.isWindows) {
      return const DoviP5PlatformInfo(
        name: 'windows', isAndroid: false, isDesktop: true, isWindows: true,
      );
    }
    if (Platform.isMacOS) {
      return const DoviP5PlatformInfo(
        name: 'macos', isAndroid: false, isDesktop: true, isWindows: false,
      );
    }
    if (Platform.isLinux) {
      return const DoviP5PlatformInfo(
        name: 'linux', isAndroid: false, isDesktop: true, isWindows: false,
      );
    }
    if (Platform.isIOS) {
      return const DoviP5PlatformInfo(
        name: 'ios', isAndroid: false, isDesktop: false, isWindows: false,
      );
    }
    return const DoviP5PlatformInfo(
      name: 'unknown', isAndroid: false, isDesktop: false, isWindows: false,
    );
  }

  final String name;
  final bool isAndroid;
  final bool isDesktop;
  final bool isWindows;
}

/// Manages probing, live looping test-card playback, telemetry polling, native
/// surface rect sync, and guaranteed teardown for [DoviP5SelfCheckWizardPage].
class DoviP5SelfCheckRunner extends ChangeNotifier {
  DoviP5SelfCheckRunner({
    DoviP5PlatformInfo? platformInfo,
    this.probeMpvCapabilityOverride,
    this.probeAndroidCapabilitiesOverride,
    this.probeDesktopHdrCapabilityOverride,
    this.loadAssetBytesOverride,
    this.tempDirectoryOverride,
    this.startPlaybackOverride,
    this.stopPlaybackOverride,
    this.androidMedia3FactoryOverride,
    this.pcNativeHdrFactoryOverride,
    this.libmpvFallbackOverride,
    this.telemetryPollInterval = const Duration(milliseconds: 500),
  }) : platformInfo = platformInfo ?? DoviP5PlatformInfo.current();

  final DoviP5PlatformInfo platformInfo;
  final Future<MpvDoviBuildCapability> Function()? probeMpvCapabilityOverride;
  final Future<FiraAndroidDisplayCapabilities> Function()?
  probeAndroidCapabilitiesOverride;
  final Future<DesktopHdrCapability> Function()?
  probeDesktopHdrCapabilityOverride;
  final Future<Uint8List> Function(String assetPath)? loadAssetBytesOverride;
  final Future<Directory> Function()? tempDirectoryOverride;
  final Future<DoviP5LiveTelemetrySnapshot> Function({
    required PlayerEngineSettings settings,
    required FiraActivePlaybackKernel targetKernel,
    required DoviP5EnvironmentSnapshot environment,
  })?
  startPlaybackOverride;
  final Future<void> Function()? stopPlaybackOverride;
  final AndroidMedia3Engine Function()? androidMedia3FactoryOverride;
  final PcNativeHdrSurfaceController Function()? pcNativeHdrFactoryOverride;
  final Future<DoviP5LiveTelemetrySnapshot> Function({
    required PlayerEngineSettings settings,
    required FiraActivePlaybackKernel requestedKernel,
    required DoviP5EnvironmentSnapshot environment,
  })?
  libmpvFallbackOverride;
  final Duration telemetryPollInterval;

  DoviP5EnvironmentSnapshot? _environment;
  DoviP5LiveTelemetrySnapshot? _telemetry;
  bool _probing = false;
  bool _startingPlayback = false;
  bool _disposed = false;
  int _sessionGeneration = 0;

  Player? _player;
  VideoController? _videoController;
  AndroidMpvHdrSurfaceController? _androidMpvHdr;
  AndroidMedia3Engine? _media3;
  PcNativeHdrSurfaceController? _pcNativeHdr;
  Timer? _telemetryTimer;
  final List<StreamSubscription<dynamic>> _subs = <StreamSubscription<dynamic>>[];
  String? _lastRectSig;
  bool _pollingNow = false;
  DoviP5FixResult _lastFixResult = DoviP5FixResult.none;
  Future<void>? _pendingStop;

  DoviP5EnvironmentSnapshot? get environment => _environment;
  DoviP5LiveTelemetrySnapshot? get telemetry => _telemetry;
  bool get isProbing => _probing;
  bool get isStartingPlayback => _startingPlayback;
  bool get isDisposed => _disposed;
  VideoController? get videoController => _videoController;
  PcNativeHdrSurfaceAttachment? get desktopAttachment =>
      _pcNativeHdr?.attachment;

  bool get isPlaybackActive =>
      !_disposed &&
      (_player != null ||
          _media3 != null ||
          (startPlaybackOverride != null && _telemetry != null));

  /// True when the active Step 2 backend renders on a native underlay surface
  /// beneath Flutter's view (Android Tier 2/3 or macOS/Linux `render_api`).
  bool get usesTransparentViewportCutout {
    final kernel = _telemetry?.activeKernel;
    if (kernel == FiraActivePlaybackKernel.androidMedia3 ||
        kernel == FiraActivePlaybackKernel.androidMpvHdr10) {
      return true;
    }
    if (kernel == FiraActivePlaybackKernel.pcNativeHdrMpv) {
      final att = _pcNativeHdr?.attachment;
      return att != null ? att.isRenderApi : !platformInfo.isWindows;
    }
    return false;
  }

  /// True when any desktop native HDR surface (`d3d11`, `macos_edr_gl`, or
  /// `wayland_cm_egl`) is mounted and should be positioned via `setRect`.
  bool get usesDesktopNativeViewportRect =>
      _telemetry?.activeKernel == FiraActivePlaybackKernel.pcNativeHdrMpv &&
      (_pcNativeHdr?.isAttached ?? false);

  @visibleForTesting
  void attachDesktopControllerForTest(
    PcNativeHdrSurfaceController controller,
    DoviP5LiveTelemetrySnapshot telemetry,
  ) {
    _pcNativeHdr = controller;
    _telemetry = telemetry;
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  bool _isStale(int gen) => _disposed || gen != _sessionGeneration;

  /// Step 1: Probes bundled `libmpv`/`libdovi` capability manifest, Android
  /// display/MediaCodec DV support or Desktop HDR/EDR capability, and resolves
  /// the expected Dolby Vision Profile 5 playback kernel.
  Future<DoviP5EnvironmentSnapshot> probeEnvironment(
    PlayerEngineSettings settings,
  ) async {
    _probing = true;
    _safeNotify();
    try {
      final mpvCapFuture = probeMpvCapabilityOverride != null
          ? probeMpvCapabilityOverride!()
          : MpvDoviCapabilityProbe.query(
              forceRefresh: true,
              isAndroidOverride: platformInfo.isAndroid,
            );
      final androidCapFuture = platformInfo.isAndroid
          ? (probeAndroidCapabilitiesOverride != null
                ? probeAndroidCapabilitiesOverride!()
                : FiraPlaybackBackendResolver.probeAndroidCapabilities(
                    forceRefresh: true,
                    isAndroidOverride: true,
                  ))
          : Future<FiraAndroidDisplayCapabilities>.value(
              const FiraAndroidDisplayCapabilities.unknown(),
            );
      final desktopCapFuture = platformInfo.isDesktop
          ? (probeDesktopHdrCapabilityOverride != null
                ? probeDesktopHdrCapabilityOverride!()
                : PcNativeHdrSurfaceController(
                    isWindowsOverride: platformInfo.isWindows,
                    isDesktopOverride: true,
                  ).queryHdrCapability())
          : Future<DesktopHdrCapability>.value(const DesktopHdrCapability());

      final mpvCap = await mpvCapFuture;
      final androidCap = await androidCapFuture;
      final desktopCap = await desktopCapFuture;

      final winNativeHdrAvailable =
          platformInfo.isWindows &&
          (desktopCap.active ||
              (settings.autoWindowsHdr && desktopCap.supported));

      final FiraPlaybackRoutingDecision routingDecision;
      if (platformInfo.isAndroid && probeAndroidCapabilitiesOverride != null) {
        routingDecision = FiraPlaybackBackendResolver.resolveInitialKernelDecision(
          mode: settings.playbackBackendMode,
          isAndroid: true,
          isDesktop: false,
          title: 'Fira Dolby Vision Profile 5 Color Card',
          uri: kDoviP5ColorCardAssetPath,
          container: 'mp4',
          hasHdrOrDvHint: true,
          dolbyVisionProfile: 5,
          dolbyVisionCompatId: 0,
          androidCapabilities: androidCap,
          doviBuildCapability: mpvCap,
        );
      } else {
        routingDecision =
            await FiraPlaybackBackendResolver.resolveInitialKernelDecisionAsync(
              mode: settings.playbackBackendMode,
              isAndroid: platformInfo.isAndroid,
              isDesktop: platformInfo.isDesktop,
              isWindows: platformInfo.isWindows,
              title: 'Fira Dolby Vision Profile 5 Color Card',
              uri: kDoviP5ColorCardAssetPath,
              container: 'mp4',
              hasHdrOrDvHint: true,
              dolbyVisionProfile: 5,
              dolbyVisionCompatId: 0,
              autoWindowsHdr: settings.autoWindowsHdr,
              doviBuildCapability: mpvCap,
              doviCapabilityProbe: () async => mpvCap,
              windowsNativeHdrAvailable:
                  platformInfo.isWindows ? winNativeHdrAvailable : null,
              windowsNativeHdrProbe: platformInfo.isWindows
                  ? () async => winNativeHdrAvailable
                  : null,
              desktopHdrProbe:
                  (platformInfo.isDesktop && !platformInfo.isWindows)
                  ? () async => desktopCap
                  : null,
            );
      }

      final snapshot = DoviP5EnvironmentSnapshot(
        platform: platformInfo.name,
        isAndroid: platformInfo.isAndroid,
        isDesktop: platformInfo.isDesktop,
        isWindows: platformInfo.isWindows,
        mpvBuildCapability: mpvCap,
        androidCapabilities: androidCap,
        desktopHdrCapability: desktopCap,
        resolvedKernel: routingDecision.kernel,
        routingDecision: routingDecision,
        engineSettings: settings,
      );
      if (!_disposed) _environment = snapshot;
      return snapshot;
    } finally {
      _probing = false;
      _safeNotify();
    }
  }

  /// Materializes `assets/diagnostics/dovi_p5_color_card.mp4` into a temporary
  /// cache file readable by `libmpv` and Android `Media3`.
  Future<String> materializeColorCardAsset() async {
    final bytes = loadAssetBytesOverride != null
        ? await loadAssetBytesOverride!(kDoviP5ColorCardAssetPath)
        : (await rootBundle.load(
            kDoviP5ColorCardAssetPath,
          )).buffer.asUint8List();
    final baseDir = tempDirectoryOverride != null
        ? await tempDirectoryOverride!()
        : await getTemporaryDirectory();
    final diagDir = Directory(
      '${baseDir.path}${Platform.pathSeparator}fira_diagnostics',
    );
    if (!diagDir.existsSync()) await diagDir.create(recursive: true);
    final outFile = File(
      '${diagDir.path}${Platform.pathSeparator}dovi_p5_color_card.mp4',
    );
    if (!outFile.existsSync() || outFile.lengthSync() != bytes.length) {
      await outFile.writeAsBytes(bytes, flush: true);
    }
    return outFile.path;
  }

  /// Starts muted looping playback of `dovi_p5_color_card.mp4` on the requested
  /// (or probed default) kernel and begins live telemetry polling.
  Future<void> startPlayback({
    required PlayerEngineSettings settings,
    FiraActivePlaybackKernel? kernelOverride,
  }) async {
    if (_disposed) return;
    await stopPlayback();
    if (_disposed) return;

    final gen = ++_sessionGeneration;
    _startingPlayback = true;
    _lastFixResult = DoviP5FixResult.none;
    _lastRectSig = null;

    final env = _environment ?? await probeEnvironment(settings);
    if (_isStale(gen)) return;

    final targetKernel = kernelOverride ?? env.resolvedKernel;
    _telemetry = DoviP5LiveTelemetrySnapshot(
      activeKernel: targetKernel,
      requestedKernel: targetKernel,
      desktopBackend: platformInfo.isDesktop
          ? env.desktopHdrCapability.backend
          : null,
      desktopRenderMode: platformInfo.isDesktop
          ? env.desktopHdrCapability.renderMode
          : null,
      playbackStarted: false,
    );
    _safeNotify();

    try {
      if (startPlaybackOverride != null) {
        final simulated = await startPlaybackOverride!(
          settings: settings,
          targetKernel: targetKernel,
          environment: env,
        );
        if (!_isStale(gen)) _telemetry = simulated;
        return;
      }

      final filePath = await materializeColorCardAsset();
      if (_isStale(gen)) return;

      var started = false;
      switch (targetKernel) {
        case FiraActivePlaybackKernel.androidMedia3:
          started = await _startAndroidMedia3(
            gen: gen, filePath: filePath, requestedKernel: targetKernel, env: env,
          );
        case FiraActivePlaybackKernel.androidMpvHdr10:
          started = await _startAndroidMpvHdr10(
            gen: gen, filePath: filePath, settings: settings,
            requestedKernel: targetKernel, env: env,
          );
        case FiraActivePlaybackKernel.pcNativeHdrMpv:
          started = await _startPcNativeHdrMpv(
            gen: gen, filePath: filePath, settings: settings,
            requestedKernel: targetKernel, env: env,
          );
        case FiraActivePlaybackKernel.libmpvTexture:
          started = false;
      }
      if (!started && !_isStale(gen)) {
        if (libmpvFallbackOverride != null) {
          final fallbackTelemetry = await libmpvFallbackOverride!(
            settings: settings,
            requestedKernel: targetKernel,
            environment: env,
          );
          if (!_isStale(gen)) _telemetry = fallbackTelemetry;
        } else {
          await _startLibmpvTexture(
            gen: gen, filePath: filePath, settings: settings,
            requestedKernel: targetKernel, env: env,
          );
        }
      }
    } catch (e) {
      if (!_isStale(gen)) {
        _telemetry = (_telemetry ??
                DoviP5LiveTelemetrySnapshot(
                  activeKernel: targetKernel,
                  requestedKernel: targetKernel,
                ))
            .copyWith(playbackError: e.toString());
      }
    } finally {
      if (!_disposed && gen == _sessionGeneration) {
        _startingPlayback = false;
        _safeNotify();
      }
    }
  }

  Future<void> _configureLoopAndMute(Player player) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty('loop-file', 'inf');
        await platform.setProperty('mute', 'yes');
        await platform.setProperty('aid', 'no');
      } catch (_) {}
    }
    try {
      await player.setVolume(0);
      await player.setPlaylistMode(PlaylistMode.single);
    } catch (_) {}
  }

  Future<void> _startLibmpvTexture({
    required int gen,
    required String filePath,
    required PlayerEngineSettings settings,
    required FiraActivePlaybackKernel requestedKernel,
    required DoviP5EnvironmentSnapshot env,
  }) async {
    final player = Player(
      configuration: MpvEngineConfigurator.createPlayerConfiguration(
        settings, isAndroidOverride: platformInfo.isAndroid,
      ),
    );
    final controller = VideoController(
      player,
      configuration: MpvEngineConfigurator.createVideoControllerConfiguration(
        settings, isAndroidOverride: platformInfo.isAndroid,
      ),
    );
    if (_isStale(gen)) {
      await player.dispose();
      return;
    }
    _player = player;
    _videoController = controller;
    _telemetry = DoviP5LiveTelemetrySnapshot(
      activeKernel: FiraActivePlaybackKernel.libmpvTexture,
      requestedKernel: requestedKernel,
    );
    _safeNotify();

    await MpvEngineConfigurator.applySettings(
      player, settings, isAndroidOverride: platformInfo.isAndroid,
    );
    if (_isStale(gen)) return;
    await _configureLoopAndMute(player);
    if (_isStale(gen)) return;

    _attachMpvErrorListener(player, gen);
    await player.open(Media(filePath), play: true);
    if (_isStale(gen)) return;

    _telemetry = _telemetry?.copyWith(playbackStarted: true);
    _safeNotify();
    _startMpvTelemetryPolling(gen, requestedKernel);
    unawaited(_applyPostOpenDoviP5Fix(
      gen: gen, player: player, settings: settings,
      preferHdr10Output: false, env: env,
    ));
  }

  Future<bool> _startAndroidMpvHdr10({
    required int gen,
    required String filePath,
    required PlayerEngineSettings settings,
    required FiraActivePlaybackKernel requestedKernel,
    required DoviP5EnvironmentSnapshot env,
  }) async {
    if (!platformInfo.isAndroid) return false;
    final player = Player(
      configuration: MpvEngineConfigurator.createPlayerConfiguration(
        settings, isAndroidOverride: true,
      ),
    );
    final ctrl = AndroidMpvHdrSurfaceController(isAndroidOverride: true);
    if (_isStale(gen)) {
      await ctrl.dispose();
      await player.dispose();
      return false;
    }
    final attached = await ctrl.attachAndConfigureMpv(player);
    if (!attached || _isStale(gen)) {
      await ctrl.dispose();
      await player.dispose();
      return false;
    }
    _player = player;
    _androidMpvHdr = ctrl;
    _telemetry = DoviP5LiveTelemetrySnapshot(
      activeKernel: FiraActivePlaybackKernel.androidMpvHdr10,
      requestedKernel: requestedKernel,
      androidHdrColorModeActive: ctrl.state.hdrColorModeActive,
    );
    _safeNotify();

    await MpvEngineConfigurator.applySettings(
      player, settings, preserveNativeHdrSurfaceProps: true, isAndroidOverride: true,
    );
    if (_isStale(gen)) return true;
    await _configureLoopAndMute(player);
    if (_isStale(gen)) return true;

    _attachMpvErrorListener(player, gen);
    await player.open(Media(filePath), play: true);
    if (_isStale(gen)) return true;

    _telemetry = _telemetry?.copyWith(playbackStarted: true);
    _safeNotify();
    _startMpvTelemetryPolling(gen, requestedKernel);

    unawaited(() async {
      final voOk = await ctrl.verifyGpuNextActive(player);
      if (_isStale(gen)) return;
      if (!voOk) {
        _telemetry = _telemetry?.copyWith(
          androidHdrColorModeActive: false,
          playbackError: 'vo=gpu-next failed to initialize on Vulkan',
        );
        _safeNotify();
        return;
      }
      await _applyPostOpenDoviP5Fix(
        gen: gen, player: player, settings: settings,
        preferHdr10Output: true, env: env,
      );
    }());
    return true;
  }

  Future<bool> _startPcNativeHdrMpv({
    required int gen,
    required String filePath,
    required PlayerEngineSettings settings,
    required FiraActivePlaybackKernel requestedKernel,
    required DoviP5EnvironmentSnapshot env,
  }) async {
    if (!platformInfo.isDesktop) return false;
    final player = Player(
      configuration: MpvEngineConfigurator.createPlayerConfiguration(
        settings, isAndroidOverride: false,
      ),
    );
    int? mpvHandle;
    String? libmpvPath;
    if (!platformInfo.isWindows) {
      final platform = player.platform;
      if (platform is NativePlayer) {
        try {
          await platform.setProperty('vo', 'libmpv');
          await platform.setProperty('vid', 'auto');
        } catch (_) {}
      }
      final params =
          await PcNativeHdrSurfaceController.resolvePlayerRenderApiParams(player);
      if (params == null || _isStale(gen)) {
        await player.dispose();
        return false;
      }
      mpvHandle = params.handle;
      libmpvPath = params.libmpvPath;
    }

    final ctrl =
        pcNativeHdrFactoryOverride?.call() ??
        PcNativeHdrSurfaceController(
          isWindowsOverride: platformInfo.isWindows,
          isDesktopOverride: true,
        );
    Future<void> abortPcAttach() async {
      try {
        await ctrl
            .detachFromPlayer(player)
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
      try {
        await player.dispose();
      } catch (_) {}
    }

    if (platformInfo.isWindows && settings.autoWindowsHdr) {
      await ctrl.ensureEnabledForHdrPlayback(
        trigger: 'dovi_p5_self_check',
        isActive: () => !_isStale(gen),
        player: player,
      );
      if (_isStale(gen)) {
        await abortPcAttach();
        return false;
      }
    }

    final att = await ctrl.attach(
      hdrEnabled: true, mpvHandle: mpvHandle, libmpvPath: libmpvPath,
    );
    if (att == null || _isStale(gen)) {
      await abortPcAttach();
      return false;
    }
    final bound = await ctrl.bindToPlayer(
      player, settings: settings, hdrOutputEnabled: true,
    );
    if (!bound || _isStale(gen)) {
      await abortPcAttach();
      return false;
    }

    _player = player;
    _pcNativeHdr = ctrl;
    _telemetry = DoviP5LiveTelemetrySnapshot(
      activeKernel: FiraActivePlaybackKernel.pcNativeHdrMpv,
      requestedKernel: requestedKernel,
      desktopBackend: att.backend,
      desktopRenderMode: att.renderMode,
      desktopHdrOutputActive: att.hdrDisplayActive,
    );
    _safeNotify();

    await MpvEngineConfigurator.applySettings(
      player, settings,
      preservePcNativeHdrSurfaceProps: true,
      preserveAdrenoHdrComputePeak: att.isQualcommAdreno,
      isAndroidOverride: false,
    );
    if (_isStale(gen)) return true;
    await _configureLoopAndMute(player);
    if (_isStale(gen)) return true;

    if (att.isRenderApi) {
      await ctrl.configureHdrOutput(
        enabled: att.hdrDisplayActive,
        primaries: 'bt.2020',
        transfer: 'pq',
        maxLuminanceNits: att.maxLuminanceNits > 0 ? att.maxLuminanceNits : null,
        player: player,
        settings: settings,
      );
      if (_isStale(gen)) return true;
    }

    _attachMpvErrorListener(player, gen);
    await player.open(Media(filePath), play: true);
    if (_isStale(gen)) return true;

    _telemetry = _telemetry?.copyWith(playbackStarted: true);
    _safeNotify();
    _startMpvTelemetryPolling(gen, requestedKernel);
    unawaited(_applyPostOpenDoviP5Fix(
      gen: gen, player: player, settings: settings,
      preferHdr10Output: att.hdrDisplayActive, env: env,
    ));
    return true;
  }

  Future<bool> _startAndroidMedia3({
    required int gen,
    required String filePath,
    required FiraActivePlaybackKernel requestedKernel,
    required DoviP5EnvironmentSnapshot env,
  }) async {
    if (!platformInfo.isAndroid) return false;
    final engine =
        androidMedia3FactoryOverride?.call() ?? AndroidMedia3Engine();
    if (!(await engine.initialize()) || _isStale(gen)) {
      try {
        await engine.dispose().timeout(const Duration(seconds: 2));
      } catch (_) {}
      return false;
    }
    _media3 = engine;
    _subs.add(engine.telemetryStream.listen((snap) {
      if (_isStale(gen)) return;
      _telemetry = deriveMedia3DoviTelemetry(
        media3Telemetry: snap,
        androidCapabilities: env.androidCapabilities,
        requestedKernel: requestedKernel,
        playbackStarted: true,
        playbackError: _telemetry?.playbackError,
      );
      _safeNotify();
    }));
    _subs.add(engine.completedStream.listen((completed) {
      if (!completed || _isStale(gen)) return;
      unawaited(() async {
        await engine.seek(Duration.zero);
        if (!_isStale(gen)) await engine.play();
      }());
    }));
    _subs.add(engine.errorStream.listen((message) {
      if (_isStale(gen)) return;
      _telemetry = _telemetry?.copyWith(playbackError: message);
      _safeNotify();
    }));

    await engine.setVolume(0);
    final opened = await engine.open(
      uri: Uri.file(filePath).toString(), autoPlay: true, cacheEnabled: false,
    );
    if (!opened || _isStale(gen)) {
      // Do NOT call stopPlayback() here (which would bump `_sessionGeneration`
      // and cancel startPlayback()'s Tier 1 `libmpvTexture` fallback).
      final subsToCancel = List<StreamSubscription<dynamic>>.of(_subs);
      _subs.clear();
      for (final sub in subsToCancel) {
        unawaited(sub.cancel());
      }
      if (identical(_media3, engine)) {
        _media3 = null;
      }
      try {
        await engine.dispose().timeout(const Duration(seconds: 2));
      } catch (_) {}
      return false;
    }
    _telemetry = deriveMedia3DoviTelemetry(
      media3Telemetry: engine.telemetry,
      androidCapabilities: env.androidCapabilities,
      requestedKernel: requestedKernel,
      playbackStarted: true,
    );
    _safeNotify();
    return true;
  }

  void _attachMpvErrorListener(Player player, int gen) {
    _subs.add(player.stream.error.listen((msg) {
      final trimmed = msg.trim();
      if (trimmed.isEmpty || _isStale(gen)) return;
      _telemetry = _telemetry?.copyWith(playbackError: trimmed);
      _safeNotify();
    }));
  }

  Future<void> _applyPostOpenDoviP5Fix({
    required int gen,
    required Player player,
    required PlayerEngineSettings settings,
    required bool preferHdr10Output,
    required DoviP5EnvironmentSnapshot env,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (_isStale(gen) || !identical(player, _player)) return;
    try {
      final outcome = await DoviP5MpvApplier.applyFixDetailed(
        player,
        settings: settings,
        isAndroidOverride: platformInfo.isAndroid,
        preOpenDolbyVisionProfile: 5,
        preferHdr10Output: preferHdr10Output,
        buildCapabilityOverride: env.mpvBuildCapability,
        isCancelled: () => _isStale(gen) || !identical(player, _player),
      );
      if (_isStale(gen) || !identical(player, _player)) return;
      _lastFixResult = outcome.result;
      await _pollMpvTelemetryOnce(
        gen, _telemetry?.requestedKernel ?? env.resolvedKernel,
      );
    } catch (_) {}
  }

  void _startMpvTelemetryPolling(
    int gen,
    FiraActivePlaybackKernel requestedKernel,
  ) {
    _telemetryTimer?.cancel();
    _telemetryTimer = Timer.periodic(telemetryPollInterval, (_) {
      if (!_isStale(gen)) unawaited(_pollMpvTelemetryOnce(gen, requestedKernel));
    });
    unawaited(_pollMpvTelemetryOnce(gen, requestedKernel));
  }

  Future<void> _pollMpvTelemetryOnce(
    int gen,
    FiraActivePlaybackKernel requestedKernel,
  ) async {
    if (_pollingNow || _isStale(gen)) return;
    final player = _player;
    final platform = player?.platform;
    if (player == null || platform is! NativePlayer) return;
    _pollingNow = true;
    try {
      final values = await Future.wait<String?>(
        kDoviP5TelemetryMpvProperties.map((prop) async {
          try {
            return await platform.getProperty(prop);
          } catch (_) {
            return null;
          }
        }),
      );
      if (_isStale(gen) || !identical(player, _player)) return;
      final rawProps = <String, String?>{
        for (var i = 0; i < kDoviP5TelemetryMpvProperties.length; i++)
          kDoviP5TelemetryMpvProperties[i]: values[i],
      };
      final pcAtt = _pcNativeHdr?.attachment;
      final pcHdrActive =
          pcAtt != null &&
          ((_pcNativeHdr?.hdrOutputVerified ?? false) ||
              (!pcAtt.isRenderApi && pcAtt.hdrDisplayActive));
      _telemetry = deriveMpvDoviTelemetry(
        rawProps: rawProps,
        activeKernel:
            _telemetry?.activeKernel ?? FiraActivePlaybackKernel.libmpvTexture,
        requestedKernel: requestedKernel,
        desktopBackend: pcAtt?.backend,
        desktopRenderMode: pcAtt?.renderMode,
        desktopHdrOutputActive: pcHdrActive,
        androidHdrColorModeActive:
            _androidMpvHdr?.state.hdrColorModeActive ?? false,
        fixResult: _lastFixResult,
        playbackStarted: true,
        playbackError: _telemetry?.playbackError,
      );
      _safeNotify();
    } finally {
      _pollingNow = false;
    }
  }

  /// Syncs the physical-pixel viewport rect of any attached desktop native HDR
  /// surface (Windows `d3d11`, macOS `macos_edr_gl`, Linux `wayland_cm_egl`)
  /// during Step 2, hiding the surface if the viewport collapses.
  Future<void> updateNativeViewportRect({
    required int left,
    required int top,
    required int width,
    required int height,
  }) async {
    final ctrl = _pcNativeHdr;
    if (_disposed || ctrl == null || !ctrl.isAttached) return;
    if (width <= 0 || height <= 0) {
      if (_lastRectSig == 'hidden') return;
      _lastRectSig = 'hidden';
      await ctrl.setVisible(false);
      return;
    }
    final safeLeft = left < 0 ? 0 : left;
    final safeTop = top < 0 ? 0 : top;
    final safeW = width.clamp(1, 16384);
    final safeH = height.clamp(1, 16384);
    final sig = '$safeLeft:$safeTop:$safeW:$safeH';
    if (_lastRectSig == sig) return;
    final wasHidden = _lastRectSig == 'hidden';
    _lastRectSig = sig;
    await ctrl.setRect(left: safeLeft, top: safeTop, width: safeW, height: safeH);
    if (wasHidden) {
      await ctrl.setVisible(true);
    }
  }

  /// Shows or hides any active native surface (e.g. while switching steps).
  Future<void> setNativeSurfaceVisible(bool visible) async {
    if (_disposed) return;
    await _pcNativeHdr?.setVisible(visible);
    await _media3?.setVisible(visible);
  }

  /// Forwards app lifecycle transitions to the Android Tier 2 Vulkan surface.
  Future<void> handleAppLifecycleState(AppLifecycleState state) async {
    if (_disposed) return;
    await _androidMpvHdr?.handleAppLifecycleState(state);
  }

  /// Stops active test-card playback, detaches all native HDR/Media3 surfaces,
  /// restores Windows Auto-HDR if enabled, and disposes the libmpv `Player`.
  ///
  /// Coalesces concurrent calls so native `mpv_render_context_free` always
  /// completes strictly before `mpv_terminate_destroy` (`player.dispose()`).
  Future<void> stopPlayback() {
    final inFlight = _pendingStop;
    if (inFlight != null) {
      _sessionGeneration++;
      return inFlight;
    }
    final future = _stopPlaybackImpl();
    _pendingStop = future;
    future.whenComplete(() {
      if (identical(_pendingStop, future)) {
        _pendingStop = null;
      }
    });
    return future;
  }

  Future<void> _stopPlaybackImpl() async {
    _sessionGeneration++;
    _startingPlayback = false;
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
    _lastRectSig = null;

    final subsToCancel = List<StreamSubscription<dynamic>>.of(_subs);
    _subs.clear();
    for (final sub in subsToCancel) {
      unawaited(sub.cancel());
    }

    final pcHdr = _pcNativeHdr;
    _pcNativeHdr = null;
    final androidHdr = _androidMpvHdr;
    _androidMpvHdr = null;
    final media3 = _media3;
    _media3 = null;
    final player = _player;
    _player = null;
    _videoController = null;

    if (stopPlaybackOverride != null) {
      try {
        await stopPlaybackOverride!();
      } catch (_) {}
    }

    // Detach native surfaces (with bounded timeout) strictly BEFORE disposing
    // `player` so `mpv_render_context_free` always completes before
    // `mpv_terminate_destroy`.
    if (pcHdr != null) {
      try {
        await pcHdr
            .detachFromPlayer(player)
            .timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (androidHdr != null) {
      try {
        await androidHdr.dispose().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (media3 != null) {
      try {
        await media3.dispose().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (player != null) {
      try {
        await player.dispose();
      } catch (_) {}
    }
    _safeNotify();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(stopPlayback());
    super.dispose();
  }
}
