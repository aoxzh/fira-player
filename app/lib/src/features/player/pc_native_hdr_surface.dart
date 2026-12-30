// PC (Windows / macOS / Linux) native HDR10/EDR & Dolby Vision surface bridge.
//
// Communicates with the host runner's `dev.fira.player/native_hdr_surface` MethodChannel to attach
// a native rendering surface beneath Flutter's composited UI overlay:
// - Windows (`wid` mode, `d3d11`): `WS_CHILD | WS_CLIPSIBLINGS | WS_DISABLED` HWND inside FlutterView
//   driven by `vo=gpu-next` + `target-colorspace-hint=yes` (DComp + D3D11 PQ HDR10)
// - macOS (`render_api` mode, `macos_edr_gl`): 16-bit float `CAOpenGLLayer` (`wantsExtendedDynamicRangeContent`)
//   beneath a transparent `FlutterView` driven by `vo=libmpv` + `mpv_render_context` (`videotoolbox-gl`)
// - Linux Wayland (`render_api` mode, `wayland_cm_egl`): 10-bit/FP16 `wl_subsurface` (`place_below`) +
//   `wp_color_management_v1` (PQ BT.2020) driven by `vo=libmpv` + `mpv_render_context` (`libmpv_gpu_next`)

import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart'
    show MethodCall, MethodChannel, MissingPluginException;
import 'package:media_kit/media_kit.dart';

import 'pc_native_hdr_types.dart';
import 'player_engine.dart';
import 'player_video_dsp.dart';

export 'pc_native_hdr_types.dart';

/// Controller for the PC native HDR surface and Windows automatic per-monitor
/// HDR activation/restore.
class PcNativeHdrSurfaceController {
  PcNativeHdrSurfaceController({
    MethodChannel? channel,
    this._isWindowsOverride,
    this._isDesktopOverride,
    this.onHdrCapabilityChanged,
    this.setPropertyOverride,
  }) : _channel = channel ?? _defaultChannel {
    if (onHdrCapabilityChanged != null) {
      _channel.setMethodCallHandler(_handleIncomingCall);
      _registeredCallbackHandler = true;
    }
  }

  static const MethodChannel _defaultChannel = MethodChannel(
    'dev.fira.player/native_hdr_surface',
  );

  final MethodChannel _channel;
  final bool? _isWindowsOverride;
  final bool? _isDesktopOverride;
  final void Function(DesktopHdrCapability cap)? onHdrCapabilityChanged;
  final MpvPropertySetter? setPropertyOverride;
  PcNativeHdrSurfaceAttachment? _attachment;
  bool _disposed = false;
  bool _enabledWindowsHdr = false;
  bool _hdrEnabledOnAttach = true;
  bool _hdrOutputVerified = false;
  bool _registeredCallbackHandler = false;
  double _lastSdrWhiteNits = 0.0;

  PcNativeHdrSurfaceAttachment? get attachment => _attachment;
  bool get isAttached => _attachment != null && !_disposed;
  bool get enabledWindowsHdr => _enabledWindowsHdr;
  bool get hdrOutputVerified => _hdrOutputVerified && isAttached;
  double get lastSdrWhiteNits => _lastSdrWhiteNits;

  bool get _isWindows => _isWindowsOverride ?? (!kIsWeb && Platform.isWindows);
  bool get _isDesktop =>
      _isDesktopOverride ?? (_isWindowsOverride == true || isDesktopPlatform);

  static bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Future<dynamic> _handleIncomingCall(MethodCall call) async {
    if (_disposed) return null;
    if (call.method == 'onHdrCapabilityChanged' && call.arguments is Map) {
      final cap = DesktopHdrCapability.fromMap(call.arguments as Map);
      if (cap.sdrWhiteNits > 0.0) {
        _lastSdrWhiteNits = cap.sdrWhiteNits;
      }
      final prev = _attachment;
      if (prev != null) {
        _attachment = PcNativeHdrSurfaceAttachment(
          wid: prev.wid,
          backend: cap.backend.isNotEmpty ? cap.backend : prev.backend,
          renderMode: cap.renderMode.isNotEmpty ? cap.renderMode : prev.renderMode,
          bitDepth: prev.bitDepth,
          protocol: cap.protocol ?? prev.protocol,
          hdrDisplayActive: cap.active,
          hdrSupported: cap.supported,
          acmActive: cap.acmActive,
          sdrWhiteNits: cap.sdrWhiteNits > 0.0 ? cap.sdrWhiteNits : prev.sdrWhiteNits,
          maxLuminanceNits:
              cap.maxLuminanceNits > 0.0 ? cap.maxLuminanceNits : prev.maxLuminanceNits,
          isQualcommAdreno: prev.isQualcommAdreno,
        );
        if (!prev.isRenderApi) {
          _hdrOutputVerified = cap.active && _hdrEnabledOnAttach;
        }
      }
      onHdrCapabilityChanged?.call(cap);
    }
    return null;
  }

  /// Extracts `(mpvHandle, libmpvPath)` from a live `media_kit` `NativePlayer`
  /// for macOS EDR and Linux Wayland `mpv_render_context` (`render_api`) attach.
  static Future<({int handle, String libmpvPath})?> resolvePlayerRenderApiParams(
    Player player,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return null;
    try {
      final handle = await player.handle;
      final path = platform.nativeLibraryPath.trim();
      if (handle == 0 || path.isEmpty) return null;
      return (handle: handle, libmpvPath: path);
    } catch (_) {
      return null;
    }
  }

  /// Computes a comfortable live HDR subtitle luminance multiplier (`0.5..1.0`)
  /// using the Windows SDR white level relative to ITU-R BT.2408 (203 nits).
  static double computeSubtitleLuminanceForSdrWhite({
    required double baseLuminance,
    required double sdrWhiteNits,
  }) {
    final safeBase = baseLuminance.isFinite
        ? baseLuminance.clamp(0.5, 1.0)
        : 1.0;
    if (!sdrWhiteNits.isFinite || sdrWhiteNits <= 203.0) {
      return safeBase;
    }
    return (safeBase * (203.0 / sdrWhiteNits)).clamp(0.5, 1.0);
  }

  /// Applies SDR-white-adjusted `sub-color` to [player] without mutating
  /// persisted subtitle preferences.
  static Future<void> applySubtitleLuminanceToPlayer({
    required Player player,
    required double baseLuminance,
    required double sdrWhiteNits,
    required String Function(double effectiveLuminance) formatMpvSubColor,
    MpvPropertySetter? setPropertyOverride,
  }) async {
    final lum = computeSubtitleLuminanceForSdrWhite(
      baseLuminance: baseLuminance,
      sdrWhiteNits: sdrWhiteNits,
    );
    if (setPropertyOverride != null) {
      try {
        await setPropertyOverride('sub-color', formatMpvSubColor(lum));
      } catch (_) {}
      return;
    }
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty('sub-color', formatMpvSubColor(lum));
    } catch (_) {}
  }

  /// Evaluates Windows Auto-HDR on open/probe/switch via a single entry point,
  /// invoking [onChanged] when OS HDR transitioned from OFF -> ON, or
  /// [onRestoredToSdr] when a probed SDR stream restored OS HDR from ON -> OFF.
  Future<bool> runWindowsAutoHdr({
    required String trigger,
    required bool autoWindowsHdr,
    required bool Function() isActive,
    required Player player,
    required bool Function() updateColorspaceHint,
    required double Function() baseSubtitleLuminance,
    required String Function(double effectiveLuminance) formatMpvSubColor,
    required void Function(String level, String message) onLog,
    required void Function() onChanged,
    void Function()? onRestoredToSdr,
    bool probe = false,
    String? Function()? gammaHint,
    String? Function()? colorMatrixHint,
  }) async {
    if (!_isWindows || !autoWindowsHdr || !isActive()) {
      return false;
    }
    void onWhite(double nits) => unawaited(
      applySubtitleLuminanceToPlayer(
        player: player,
        baseLuminance: baseSubtitleLuminance(),
        sdrWhiteNits: nits,
        formatMpvSubColor: formatMpvSubColor,
        setPropertyOverride: setPropertyOverride,
      ),
    );
    final res = probe
        ? await probeAndEnableForHdrPlayback(
            player: player,
            isActive: isActive,
            gammaHint: gammaHint,
            colorMatrixHint: colorMatrixHint,
            updateColorspaceHint: updateColorspaceHint,
            onSdrWhiteNits: onWhite,
            baseSubtitleLuminance: baseSubtitleLuminance,
            formatMpvSubColor: formatMpvSubColor,
            onLog: onLog,
          )
        : await ensureEnabledForHdrPlayback(
            trigger: trigger,
            isActive: isActive,
            player: player,
            updateColorspaceHint: updateColorspaceHint(),
            onSdrWhiteNits: onWhite,
            onLog: onLog,
          );
    if (res.changed && isActive()) {
      if (res.active) {
        onChanged();
      } else {
        onRestoredToSdr?.call();
      }
    }
    return res.active;
  }

  /// Pure property builder configuring libmpv's `vo=gpu-next` for true desktop 10-bit HDR
  /// and Dolby Vision output onto a native host surface (`wid`).
  static Map<String, String> buildNativeHdrMpvProperties({
    required PcNativeHdrSurfaceAttachment attachment,
    required PlayerEngineSettings settings,
  }) {
    final gpuApi = switch (attachment.backend) {
      'd3d11' => 'd3d11',
      'metal' => 'vulkan,opengl',
      'x11' => 'vulkan,opengl',
      _ => 'auto',
    };
    final colorspaceHint =
        (attachment.backend == 'd3d11' && !attachment.hdrDisplayActive)
        ? 'no'
        : 'yes';
    final props = <String, String>{
      'wid': attachment.wid.toString(),
      'vo': 'gpu-next',
      'gpu-api': gpuApi,
      if (attachment.backend == 'd3d11') 'd3d11-output-csp': 'auto',
      'target-colorspace-hint': colorspaceHint,
      'target-contrast': 'inf',
      if (attachment.isQualcommAdreno) 'hdr-compute-peak': 'no',
      'input-vo-keyboard': 'no',
      'input-default-bindings': 'no',
      'input-cursor': 'no',
      'osc': 'no',
      'vid': 'auto',
    };
    // Allow power-user mpv.conf overrides to win cleanly except wid.
    final custom = parseCustomMpvConf(settings.customMpvConf);
    for (final entry in custom.entries) {
      if (entry.key == 'wid') continue;
      props[entry.key] = entry.value;
    }
    return props;
  }

  /// Pure property builder configuring libmpv's `vo=libmpv` (`mpv_render_context`)
  /// for macOS 16-bit float EDR (`macos_edr_gl`) and Linux Wayland
  /// `wp_color_management_v1` (`wayland_cm_egl`) native PQ HDR10 output.
  ///
  /// Preserves user `mpv.conf` overrides except `wid` and `vo` (which must
  /// remain `libmpv` for `mpv_render_context`).
  static Map<String, String> buildRenderApiHdrMpvProperties({
    required PcNativeHdrSurfaceAttachment attachment,
    required PlayerEngineSettings settings,
    bool hdrOutputEnabled = true,
    String primaries = 'bt.2020',
    String transfer = 'pq',
    double? maxLuminanceNits,
  }) {
    final hdrActive = hdrOutputEnabled && attachment.hdrDisplayActive;
    final rawPeak = maxLuminanceNits ?? attachment.maxLuminanceNits;
    final peakProp = (rawPeak.isFinite && rawPeak >= 100.0)
        ? rawPeak.round().clamp(100, 10000).toString()
        : 'auto';
    final props = <String, String>{
      'vo': 'libmpv',
      'target-contrast': 'inf',
      'vid': 'auto',
      'osc': 'no',
      'input-vo-keyboard': 'no',
      'input-default-bindings': 'no',
      'input-cursor': 'no',
      if (hdrActive) ...<String, String>{
        'target-prim': primaries,
        'target-trc': transfer,
        'target-peak': peakProp,
        'icc-profile-auto': 'no',
        'icc-profile': '',
      } else ...<String, String>{
        'target-prim': 'auto',
        'target-trc': 'auto',
        'target-peak': 'auto',
      },
    };
    final custom = parseCustomMpvConf(settings.customMpvConf);
    for (final entry in custom.entries) {
      if (entry.key == 'wid' || entry.key == 'vo') continue;
      props[entry.key] = entry.value;
    }
    return props;
  }

  /// Queries per-monitor desktop HDR capability across Windows (CCD), macOS (EDR),
  /// and Linux Wayland (`wp_color_management_v1`).
  Future<DesktopHdrCapability> queryHdrCapability() async {
    if (!_isDesktop) return const DesktopHdrCapability();
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'queryHdrCapability',
      );
      if (raw == null) return const DesktopHdrCapability();
      final cap = DesktopHdrCapability.fromMap(raw);
      if (cap.sdrWhiteNits > 0.0) {
        _lastSdrWhiteNits = cap.sdrWhiteNits;
      }
      return cap;
    } on MissingPluginException {
      return const DesktopHdrCapability();
    } catch (_) {
      return const DesktopHdrCapability();
    }
  }

  /// Toggles Windows system HDR on the monitor hosting the player window.
  /// Tracks ownership ONLY when this call actually flipped HDR from OFF -> ON.
  Future<WindowsHdrToggleResult> setWindowsHdr(bool enable) async {
    if (!_isWindows) {
      return const WindowsHdrToggleResult(strategy: 'unsupported_platform');
    }
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'setWindowsHdr',
        {'enable': enable},
      );
      if (raw == null) {
        return const WindowsHdrToggleResult(strategy: 'empty_response');
      }
      final result = WindowsHdrToggleResult.fromMap(raw);
      if (result.sdrWhiteNits > 0.0) {
        _lastSdrWhiteNits = result.sdrWhiteNits;
      }
      if (enable) {
        if (result.ok && result.changed) {
          _enabledWindowsHdr = true;
        }
      } else if (result.ok) {
        _enabledWindowsHdr = false;
      }
      return result;
    } on MissingPluginException {
      return const WindowsHdrToggleResult(strategy: 'missing_plugin');
    } catch (_) {
      return const WindowsHdrToggleResult(strategy: 'error');
    }
  }

  /// Restores Windows system HDR if (and only if) this controller enabled it.
  Future<bool> restoreWindowsHdr() async {
    if (!_isWindows || !_enabledWindowsHdr) return false;
    _enabledWindowsHdr = false;
    try {
      final ok = await _channel.invokeMethod<bool>('restoreWindowsHdr');
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Probes whether the active `libmpv` video stream reports HDR/DV transfer
  /// or matrix metadata (`true` = HDR/DV, `false` = SDR, `null` = not ready).
  static Future<bool?> probeVideoHdrSignal(
    Player player, {
    String? gammaHint,
    String? colorMatrixHint,
  }) async {
    var gamma = (gammaHint ?? '').trim().toLowerCase();
    var matrix = (colorMatrixHint ?? '').trim().toLowerCase();
    final platform = player.platform;
    if (gamma.isEmpty && platform is NativePlayer) {
      try {
        gamma = (await platform.getProperty('video-params/gamma'))
            .trim()
            .toLowerCase();
      } catch (_) {}
    }
    if (matrix.isEmpty && platform is NativePlayer) {
      try {
        matrix = (await platform.getProperty('video-params/colormatrix'))
            .trim()
            .toLowerCase();
      } catch (_) {}
    }
    if (gamma.isEmpty && matrix.isEmpty) return null;
    if (matrix.contains('dolbyvision') ||
        gamma.contains('pq') ||
        gamma.contains('smpte2084') ||
        gamma.contains('hlg') ||
        gamma.contains('arib-std-b67')) {
      return true;
    }
    return false;
  }

  void _updateWindowsAttachmentHdrState({
    required bool hdrDisplayActive,
    double? sdrWhiteNits,
    bool resetSdrWhite = false,
    double? maxLuminanceNits,
    bool? hdrSupported,
    bool? acmActive,
  }) {
    final prev = _attachment;
    if (prev == null || _disposed) return;
    final nextSdrWhite = resetSdrWhite
        ? 0.0
        : (sdrWhiteNits != null && sdrWhiteNits.isFinite && sdrWhiteNits > 0.0)
        ? sdrWhiteNits
        : prev.sdrWhiteNits;
    final nextMaxNits =
        (maxLuminanceNits != null &&
            maxLuminanceNits.isFinite &&
            maxLuminanceNits > 0.0)
        ? maxLuminanceNits
        : prev.maxLuminanceNits;
    _attachment = PcNativeHdrSurfaceAttachment(
      wid: prev.wid,
      backend: prev.backend,
      renderMode: prev.renderMode,
      bitDepth: prev.bitDepth,
      protocol: prev.protocol,
      hdrDisplayActive: hdrDisplayActive,
      hdrSupported: hdrSupported ?? prev.hdrSupported,
      acmActive: acmActive ?? prev.acmActive,
      sdrWhiteNits: nextSdrWhite,
      maxLuminanceNits: nextMaxNits,
      isQualcommAdreno: prev.isQualcommAdreno,
    );
    if (!prev.isRenderApi) {
      _hdrOutputVerified = hdrDisplayActive && _hdrEnabledOnAttach;
    }
  }

  bool _shouldSyncWindowsSwapchain(bool updateColorspaceHint) {
    final att = _attachment;
    if (att != null && !att.isRenderApi) return _hdrEnabledOnAttach;
    return updateColorspaceHint;
  }

  Future<void> _syncWindowsHdrSwapchainProperties(Player player) async {
    await _setMpvProp(player, 'd3d11-output-csp', 'auto');
    await _setMpvProp(player, 'target-colorspace-hint', 'yes');
  }

  /// Restores Windows system HDR back to OFF for SDR playback ONLY when this
  /// controller enabled it (`_enabledWindowsHdr == true`), synchronizes
  /// `_attachment` / `_hdrOutputVerified`, sets `target-colorspace-hint=no` on
  /// [player], and restores base subtitle luminance.
  Future<bool> restoreForSdrPlayback({
    Player? player,
    bool updateColorspaceHint = true,
    double? baseSubtitleLuminance,
    String Function(double effectiveLuminance)? formatMpvSubColor,
    void Function(String level, String message)? onLog,
    String trigger = 'sdr',
  }) async {
    if (!_isWindows || _disposed || !_enabledWindowsHdr) {
      return false;
    }
    final restored = await restoreWindowsHdr();
    if (!restored) {
      onLog?.call(
        'warn',
        'Windows Auto-HDR restore for SDR failed ($trigger)',
      );
      return false;
    }
    _lastSdrWhiteNits = 0.0;
    _updateWindowsAttachmentHdrState(
      hdrDisplayActive: false,
      resetSdrWhite: true,
    );
    _hdrOutputVerified = false;
    if (updateColorspaceHint && player != null) {
      await _setMpvProp(player, 'target-colorspace-hint', 'no');
    }
    if (player != null &&
        baseSubtitleLuminance != null &&
        formatMpvSubColor != null) {
      await applySubtitleLuminanceToPlayer(
        player: player,
        baseLuminance: baseSubtitleLuminance,
        sdrWhiteNits: 0.0,
        formatMpvSubColor: formatMpvSubColor,
        setPropertyOverride: setPropertyOverride,
      );
    }
    onLog?.call('info', 'Windows Auto-HDR restored to SDR ($trigger)');
    return true;
  }

  /// Polls `video-params/gamma` and `colormatrix` briefly after open:
  /// - activates per-monitor Windows HDR when HDR/DV metadata is detected
  /// - restores Windows HDR back to OFF when SDR metadata is confirmed after
  ///   this controller previously enabled Windows HDR (e.g., false filename hint
  ///   or HDR -> SDR stream reopen).
  Future<({bool active, bool changed, double sdrWhiteNits})>
  probeAndEnableForHdrPlayback({
    required Player player,
    required bool Function() isActive,
    String? Function()? gammaHint,
    String? Function()? colorMatrixHint,
    bool Function()? updateColorspaceHint,
    void Function(double sdrWhiteNits)? onSdrWhiteNits,
    double Function()? baseSubtitleLuminance,
    String Function(double effectiveLuminance)? formatMpvSubColor,
    void Function(String level, String message)? onLog,
    List<Duration> delays = const [
      Duration(milliseconds: 900),
      Duration(milliseconds: 1800),
    ],
  }) async {
    if (!_isWindows || !isActive()) {
      return (active: false, changed: false, sdrWhiteNits: 0.0);
    }
    for (final delay in delays) {
      await Future<void>.delayed(delay);
      if (!isActive()) {
        return (active: false, changed: false, sdrWhiteNits: 0.0);
      }
      final isHdr = await probeVideoHdrSignal(
        player,
        gammaHint: gammaHint?.call(),
        colorMatrixHint: colorMatrixHint?.call(),
      );
      if (!isActive()) {
        return (active: false, changed: false, sdrWhiteNits: 0.0);
      }
      if (isHdr == null) continue;
      if (!isHdr) {
        if (_enabledWindowsHdr) {
          final restored = await restoreForSdrPlayback(
            player: player,
            updateColorspaceHint: updateColorspaceHint?.call() ?? true,
            baseSubtitleLuminance: baseSubtitleLuminance?.call(),
            formatMpvSubColor: formatMpvSubColor,
            onLog: onLog,
            trigger: 'probed_sdr',
          );
          return (active: false, changed: restored, sdrWhiteNits: 0.0);
        }
        return (active: false, changed: false, sdrWhiteNits: 0.0);
      }
      if (_enabledWindowsHdr) {
        final att = _attachment;
        if (att != null && !att.isRenderApi && !att.hdrDisplayActive) {
          _updateWindowsAttachmentHdrState(
            hdrDisplayActive: true,
            hdrSupported: true,
            acmActive: false,
            sdrWhiteNits: _lastSdrWhiteNits,
          );
          if (_shouldSyncWindowsSwapchain(updateColorspaceHint?.call() ?? false)) {
            await _syncWindowsHdrSwapchainProperties(player);
          }
        }
        return (active: true, changed: false, sdrWhiteNits: _lastSdrWhiteNits);
      }
      return ensureEnabledForHdrPlayback(
        trigger: 'probed',
        isActive: isActive,
        player: player,
        updateColorspaceHint: updateColorspaceHint?.call() ?? false,
        onSdrWhiteNits: onSdrWhiteNits,
        onLog: onLog,
      );
    }
    return (
      active: _enabledWindowsHdr,
      changed: false,
      sdrWhiteNits: _enabledWindowsHdr ? _lastSdrWhiteNits : 0.0,
    );
  }

  /// Ensures per-monitor Windows HDR is active for HDR playback when opted in.
  /// Returns `(active, changed, sdrWhiteNits)` and restores automatically if
  /// `isActive()` turns false while the toggle call is in flight.
  Future<({bool active, bool changed, double sdrWhiteNits})>
  ensureEnabledForHdrPlayback({
    required String trigger,
    required bool Function() isActive,
    Player? player,
    bool updateColorspaceHint = false,
    void Function(double sdrWhiteNits)? onSdrWhiteNits,
    void Function(String level, String message)? onLog,
  }) async {
    if (!_isWindows || !isActive()) {
      return (active: false, changed: false, sdrWhiteNits: 0.0);
    }
    final cap = await queryHdrCapability();
    if (!isActive()) {
      return (active: false, changed: false, sdrWhiteNits: 0.0);
    }
    if (!cap.supported) {
      onLog?.call(
        'info',
        'Windows Auto-HDR skipped ($trigger): monitor does not report HDR support (acm=${cap.acmActive})',
      );
      return (active: false, changed: false, sdrWhiteNits: cap.sdrWhiteNits);
    }
    if (cap.active) {
      if (cap.sdrWhiteNits > 0) onSdrWhiteNits?.call(cap.sdrWhiteNits);
      final wasAttachedSdr =
          _attachment != null &&
          !_attachment!.isRenderApi &&
          !_attachment!.hdrDisplayActive;
      _updateWindowsAttachmentHdrState(
        hdrDisplayActive: true,
        hdrSupported: true,
        acmActive: cap.acmActive,
        sdrWhiteNits: cap.sdrWhiteNits,
        maxLuminanceNits: cap.maxLuminanceNits,
      );
      if (_shouldSyncWindowsSwapchain(updateColorspaceHint) &&
          wasAttachedSdr &&
          player != null) {
        await _syncWindowsHdrSwapchainProperties(player);
      }
      return (active: true, changed: false, sdrWhiteNits: cap.sdrWhiteNits);
    }
    final toggle = await setWindowsHdr(true);
    if (!isActive()) {
      if (toggle.ok && toggle.changed) await restoreWindowsHdr();
      return (active: false, changed: false, sdrWhiteNits: 0.0);
    }
    if (!toggle.ok) {
      onLog?.call(
        'warn',
        'Windows Auto-HDR failed ($trigger, strategy=${toggle.strategy})',
      );
      return (active: false, changed: false, sdrWhiteNits: toggle.sdrWhiteNits);
    }
    var sdrWhiteNits = toggle.sdrWhiteNits;
    var maxLuminanceNits = cap.maxLuminanceNits;
    if (sdrWhiteNits <= 0) {
      final refreshed = await queryHdrCapability();
      if (!isActive()) {
        if (toggle.changed) await restoreWindowsHdr();
        return (active: false, changed: false, sdrWhiteNits: 0.0);
      }
      sdrWhiteNits = refreshed.sdrWhiteNits;
      if (refreshed.maxLuminanceNits > 0) {
        maxLuminanceNits = refreshed.maxLuminanceNits;
      }
    }
    if (sdrWhiteNits > 0) onSdrWhiteNits?.call(sdrWhiteNits);
    _updateWindowsAttachmentHdrState(
      hdrDisplayActive: toggle.active,
      hdrSupported: true,
      acmActive: false,
      sdrWhiteNits: sdrWhiteNits,
      maxLuminanceNits: maxLuminanceNits,
    );
    if (_shouldSyncWindowsSwapchain(updateColorspaceHint) &&
        toggle.active &&
        player != null) {
      await _syncWindowsHdrSwapchainProperties(player);
    }
    onLog?.call(
      'info',
      'Windows Auto-HDR enabled ($trigger, strategy=${toggle.strategy}, changed=${toggle.changed}, sdrWhite=${sdrWhiteNits.toStringAsFixed(0)} nits)',
    );
    return (
      active: toggle.active,
      changed: toggle.changed,
      sdrWhiteNits: sdrWhiteNits,
    );
  }

  /// Requests the desktop host runner to create and mount the native HDR surface.
  ///
  /// On Windows (`wid` mode), requires a non-zero `wid`. On macOS/Linux
  /// (`render_api` mode), passes [mpvHandle] & [libmpvPath] and accepts `wid == 0`.
  /// Returns `null` when the platform/session does not support native HDR.
  Future<PcNativeHdrSurfaceAttachment?> attach({
    int width = 1280,
    int height = 720,
    bool hdrEnabled = true,
    int? mpvHandle,
    String? libmpvPath,
  }) async {
    if (_disposed || !_isDesktop) return null;
    try {
      final args = <String, dynamic>{
        'width': width.clamp(1, 16384),
        'height': height.clamp(1, 16384),
        'hdrEnabled': hdrEnabled,
        if (mpvHandle != null && mpvHandle != 0) 'mpvHandle': mpvHandle,
        if (libmpvPath != null && libmpvPath.isNotEmpty)
          'libmpvPath': libmpvPath,
      };
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'attach',
        args,
      );
      if (raw == null || raw['supported'] != true) return null;
      final renderMode = (raw['renderMode'] as String?)?.trim() ?? 'wid';
      final wid = (raw['wid'] as num?)?.toInt() ?? 0;
      if (renderMode != 'render_api' && wid == 0) return null;
      final sdrRaw = (raw['sdrWhiteNits'] as num?)?.toDouble() ?? 0.0;
      final sdrWhiteNits = (sdrRaw.isFinite && sdrRaw > 0.0) ? sdrRaw : 0.0;
      if (sdrWhiteNits > 0.0) {
        _lastSdrWhiteNits = sdrWhiteNits;
      }
      final maxRaw = (raw['maxLuminanceNits'] as num?)?.toDouble() ?? 0.0;
      final protoRaw = raw['protocol']?.toString().trim();
      final att = PcNativeHdrSurfaceAttachment(
        wid: wid,
        backend: (raw['backend'] as String?) ?? 'auto',
        renderMode: renderMode,
        bitDepth: (raw['bitDepth'] as num?)?.toInt() ?? 0,
        protocol: (protoRaw != null && protoRaw.isNotEmpty) ? protoRaw : null,
        hdrDisplayActive: raw['hdrDisplayActive'] == true,
        hdrSupported: raw['hdrSupported'] == true,
        acmActive: raw['acmActive'] == true,
        sdrWhiteNits: sdrWhiteNits,
        maxLuminanceNits: (maxRaw.isFinite && maxRaw > 0.0) ? maxRaw : 0.0,
        isQualcommAdreno: raw['isQualcommAdreno'] == true,
      );
      _attachment = att;
      _hdrEnabledOnAttach = hdrEnabled;
      _hdrOutputVerified = att.hdrDisplayActive && hdrEnabled;
      return att;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _setMpvProp(Player player, String key, String value) async {
    final override = setPropertyOverride;
    if (override != null) {
      try {
        await override(key, value);
        return true;
      } catch (_) {
        return false;
      }
    }
    final platform = player.platform;
    if (platform is! NativePlayer) return false;
    try {
      await platform.setProperty(key, value);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Binds an attached native surface directly to the live `media_kit` `NativePlayer`.
  ///
  /// - In `'wid'` mode (Windows D3D11): sets `vo=null`, configures `wid`/`gpu-api`,
  ///   then activates `vo=gpu-next`.
  /// - In `'render_api'` mode (macOS EDR / Linux Wayland): configures `vo=libmpv`
  ///   color-space properties without resetting `vo=null` (which would detach the
  ///   active `mpv_render_context`).
  Future<bool> bindToPlayer(
    Player player, {
    required PlayerEngineSettings settings,
    bool hdrOutputEnabled = true,
  }) async {
    final att = _attachment;
    if (att == null || _disposed) return false;
    final hasOverride = setPropertyOverride != null;
    if (!hasOverride && player.platform is! NativePlayer) return false;
    try {
      if (att.isRenderApi) {
        final props = buildRenderApiHdrMpvProperties(
          attachment: att,
          settings: settings,
          hdrOutputEnabled: hdrOutputEnabled,
        );
        for (final entry in props.entries) {
          await _setMpvProp(player, entry.key, entry.value);
        }
      } else {
        final props = buildNativeHdrMpvProperties(
          attachment: att,
          settings: settings,
        );
        // Order matters: set wid & gpu-api before activating vo=gpu-next.
        await _setMpvProp(player, 'vo', 'null');
        for (final entry in props.entries) {
          if (entry.key == 'vo') continue;
          await _setMpvProp(player, entry.key, entry.value);
        }
        await _setMpvProp(player, 'vo', props['vo'] ?? 'gpu-next');
      }
      if (player.platform != null &&
          !(player.platform!.videoControllerCompleter.isCompleted)) {
        player.platform!.videoControllerCompleter.complete();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Dynamically configures native HDR/SDR color description on macOS EDR /
  /// Linux Wayland `wp_color_management_v1` (safe no-op returning `true` on Windows),
  /// and updates `render_api` libmpv target properties when [player] is provided.
  Future<bool> configureHdrOutput({
    required bool enabled,
    String? primaries,
    String? transfer,
    double? maxLuminanceNits,
    double? maxCll,
    double? maxFall,
    Player? player,
    PlayerEngineSettings? settings,
  }) async {
    final att = _attachment;
    if (!isAttached || att == null) return false;
    bool ok = false;
    try {
      final args = <String, dynamic>{
        'enabled': enabled,
        if (primaries != null && primaries.isNotEmpty) 'primaries': primaries,
        if (transfer != null && transfer.isNotEmpty) 'transfer': transfer,
        if (maxLuminanceNits != null &&
            maxLuminanceNits.isFinite &&
            maxLuminanceNits > 0)
          'maxLuminanceNits': maxLuminanceNits,
        if (maxCll != null && maxCll.isFinite && maxCll > 0) 'maxCll': maxCll,
        if (maxFall != null && maxFall.isFinite && maxFall > 0)
          'maxFall': maxFall,
      };
      ok = (await _channel.invokeMethod<bool>('configureHdrOutput', args)) ==
          true;
    } on MissingPluginException {
      ok = false;
    } catch (_) {
      ok = false;
    }
    _hdrOutputVerified = ok && enabled && att.hdrDisplayActive;
    if (player != null && att.isRenderApi && !_disposed) {
      final effectiveEnabled = ok && enabled;
      final props = buildRenderApiHdrMpvProperties(
        attachment: att,
        settings: settings ?? const PlayerEngineSettings(),
        hdrOutputEnabled: effectiveEnabled,
        primaries: primaries ?? 'bt.2020',
        transfer: transfer ?? 'pq',
        maxLuminanceNits: maxLuminanceNits,
      );
      for (final key in const [
        'target-prim',
        'target-trc',
        'target-peak',
        'icc-profile-auto',
        'icc-profile',
      ]) {
        final v = props[key];
        if (v != null) {
          await _setMpvProp(player, key, v);
        }
      }
    }
    return ok;
  }

  /// Updates the native child surface rect (physical pixels inside the Flutter view).
  Future<void> setRect({
    required int left,
    required int top,
    required int width,
    required int height,
  }) async {
    if (!isAttached) return;
    try {
      await _channel.invokeMethod<void>('setRect', {
        'left': left,
        'top': top,
        'width': width.clamp(1, 16384),
        'height': height.clamp(1, 16384),
      });
    } catch (_) {}
  }

  /// Sets physical-pixel edge insets on the Windows native HDR child `HWND` so
  /// `OnParentResize` keeps Flutter chrome uncovered during `WM_SIZE`/`WM_DPICHANGED`.
  Future<void> setInsets({
    int left = 0,
    int top = 0,
    int right = 0,
    int bottom = 0,
  }) async {
    if (!isAttached) return;
    try {
      await _channel.invokeMethod<void>('setInsets', {
        'left': left < 0 ? 0 : left,
        'top': top < 0 ? 0 : top,
        'right': right < 0 ? 0 : right,
        'bottom': bottom < 0 ? 0 : bottom,
      });
    } catch (_) {}
  }

  /// Clears edge insets so the Windows native HDR child `HWND` fills its parent.
  Future<void> clearInsets() async {
    if (!isAttached) return;
    try {
      await _channel.invokeMethod<void>('clearInsets');
    } catch (_) {}
  }

  /// Displays transient OSD feedback directly inside `libmpv` (`show-text`)
  /// so full-screen HDR10 playback shows pills with zero Flutter occlusion.
  static Future<bool> showNativeOsdText(
    Player player,
    String text, {
    Duration duration = const Duration(milliseconds: 1200),
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    final platform = player.platform;
    if (platform is! NativePlayer) return false;
    try {
      await platform.command([
        'show-text',
        trimmed,
        '${duration.inMilliseconds.clamp(100, 10000)}',
      ]);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Shows or hides the native child surface (e.g. during modal teardown).
  Future<void> setVisible(bool visible) async {
    if (!isAttached) return;
    try {
      await _channel.invokeMethod<void>('setVisible', {'visible': visible});
    } catch (_) {}
  }

  /// Safely detaches libmpv from the native surface (`wid` or `mpv_render_context`)
  /// and restores Windows system HDR when this controller enabled it.
  Future<void> detachFromPlayer(Player? player) async {
    if (_disposed) return;
    _disposed = true;
    _hdrOutputVerified = false;
    if (_registeredCallbackHandler) {
      _registeredCallbackHandler = false;
      try {
        _channel.setMethodCallHandler(null);
      } catch (_) {}
    }
    final att = _attachment;
    _attachment = null;
    if (att != null) {
      if (att.isRenderApi) {
        // Free native mpv_render_context FIRST while the mpv handle is alive.
        try {
          await _channel.invokeMethod<void>('detach');
        } catch (_) {}
        if (player != null) {
          await _setMpvProp(player, 'vo', 'null');
        }
      } else {
        if (player != null) {
          await _setMpvProp(player, 'vo', 'null');
          await _setMpvProp(player, 'wid', '0');
        }
        try {
          await _channel.invokeMethod<void>('detach');
        } catch (_) {}
      }
    }
    if (_enabledWindowsHdr) {
      await restoreWindowsHdr();
    }
  }
}
