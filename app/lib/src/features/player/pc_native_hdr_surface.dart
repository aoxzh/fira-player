// PC (Windows / macOS / Linux) native `vo=gpu-next` True 10-bit HDR & Dolby Vision surface bridge.
//
// Communicates with the host runner's `dev.fira.player/native_hdr_surface` MethodChannel to attach
// a native child rendering surface beneath Flutter's composited UI overlay:
// - Windows: `WS_CHILD | WS_CLIPSIBLINGS | WS_DISABLED` HWND inside FlutterView (DComp + D3D11 PQ HDR)
// - macOS:   `NSView` backed by `CAMetalLayer` (`wantsExtendedDynamicRangeContent = true`)
// - Linux:   X11 native child window when running under X11 (safely returns unsupported on Wayland)
//
// Once attached, the returned native handle (`wid`) is bound directly to the existing `media_kit`
// `NativePlayer` (`vo=gpu-next`, `target-colorspace-hint=yes`, `target-contrast=inf`), preserving
// 100% of libmpv's libass subtitles, Anime4K shaders, Blu-ray menus, audio filters & telemetry.

import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException;
import 'package:media_kit/media_kit.dart';

import 'player_engine.dart';

/// Native desktop HDR surface capabilities reported by the host platform runner.
@immutable
class PcNativeHdrSurfaceAttachment {
  const PcNativeHdrSurfaceAttachment({
    required this.wid,
    required this.backend,
    this.hdrDisplayActive = false,
    this.hdrSupported = false,
    this.acmActive = false,
    this.sdrWhiteNits = 0.0,
    this.maxLuminanceNits = 0.0,
    this.isQualcommAdreno = false,
  });

  /// Native window / view handle passed to libmpv `--wid`.
  final int wid;

  /// Host graphics backend hint (`d3d11`, `metal`, `x11`).
  final String backend;

  /// Whether the active desktop monitor currently has OS HDR / EDR enabled.
  final bool hdrDisplayActive;

  /// Whether the active monitor supports OS HDR activation.
  final bool hdrSupported;

  /// Whether Windows 11 24H2 ACM / WCG is active without HDR.
  final bool acmActive;

  /// Windows SDR white level in nits when HDR is active (0 if unavailable).
  final double sdrWhiteNits;

  /// Reported peak display luminance in nits (0 if unavailable).
  final double maxLuminanceNits;

  /// True on Qualcomm Adreno Windows-on-ARM GPUs where per-frame dynamic LUT churn stalls.
  final bool isQualcommAdreno;
}

/// Per-monitor Windows CCD (`DisplayConfig`) HDR capability & luminance state.
@immutable
class WindowsHdrCapability {
  const WindowsHdrCapability({
    this.supported = false,
    this.active = false,
    this.acmActive = false,
    this.sdrWhiteNits = 0.0,
    this.maxLuminanceNits = 0.0,
  });

  factory WindowsHdrCapability.fromMap(Map<dynamic, dynamic> raw) {
    final sdrRaw = (raw['sdrWhiteNits'] as num?)?.toDouble() ?? 0.0;
    final maxRaw = (raw['maxLuminanceNits'] as num?)?.toDouble() ?? 0.0;
    return WindowsHdrCapability(
      supported: raw['supported'] == true,
      active: raw['active'] == true,
      acmActive: raw['acmActive'] == true,
      sdrWhiteNits: (sdrRaw.isFinite && sdrRaw > 0.0) ? sdrRaw : 0.0,
      maxLuminanceNits: (maxRaw.isFinite && maxRaw > 0.0) ? maxRaw : 0.0,
    );
  }

  final bool supported;
  final bool active;
  final bool acmActive;
  final double sdrWhiteNits;
  final double maxLuminanceNits;

  @override
  bool operator ==(Object other) =>
      other is WindowsHdrCapability &&
      other.supported == supported &&
      other.active == active &&
      other.acmActive == acmActive &&
      other.sdrWhiteNits == sdrWhiteNits &&
      other.maxLuminanceNits == maxLuminanceNits;

  @override
  int get hashCode =>
      Object.hash(supported, active, acmActive, sdrWhiteNits, maxLuminanceNits);
}

/// Result returned when toggling Windows system HDR on the active monitor.
@immutable
class WindowsHdrToggleResult {
  const WindowsHdrToggleResult({
    this.ok = false,
    this.active = false,
    this.changed = false,
    this.strategy = 'unknown',
    this.sdrWhiteNits = 0.0,
  });

  factory WindowsHdrToggleResult.fromMap(Map<dynamic, dynamic> raw) {
    final sdrRaw = (raw['sdrWhiteNits'] as num?)?.toDouble() ?? 0.0;
    return WindowsHdrToggleResult(
      ok: raw['ok'] == true,
      active: raw['active'] == true,
      changed: raw['changed'] == true,
      strategy: (raw['strategy'] as String?) ?? 'unknown',
      sdrWhiteNits: (sdrRaw.isFinite && sdrRaw > 0.0) ? sdrRaw : 0.0,
    );
  }

  final bool ok;
  final bool active;
  final bool changed;
  final String strategy;
  final double sdrWhiteNits;

  @override
  bool operator ==(Object other) =>
      other is WindowsHdrToggleResult &&
      other.ok == ok &&
      other.active == active &&
      other.changed == changed &&
      other.strategy == strategy &&
      other.sdrWhiteNits == sdrWhiteNits;

  @override
  int get hashCode => Object.hash(ok, active, changed, strategy, sdrWhiteNits);
}

/// Controller for the PC native `vo=gpu-next` HDR child surface and Windows
/// automatic per-monitor HDR activation/restore.
class PcNativeHdrSurfaceController {
  PcNativeHdrSurfaceController({
    MethodChannel? channel,
    this._isWindowsOverride,
  }) : _channel = channel ?? _defaultChannel;

  static const MethodChannel _defaultChannel = MethodChannel(
    'dev.fira.player/native_hdr_surface',
  );

  final MethodChannel _channel;
  final bool? _isWindowsOverride;
  PcNativeHdrSurfaceAttachment? _attachment;
  bool _disposed = false;
  bool _enabledWindowsHdr = false;
  double _lastSdrWhiteNits = 0.0;

  PcNativeHdrSurfaceAttachment? get attachment => _attachment;
  bool get isAttached => _attachment != null && !_disposed;
  bool get enabledWindowsHdr => _enabledWindowsHdr;
  double get lastSdrWhiteNits => _lastSdrWhiteNits;

  bool get _isWindows => _isWindowsOverride ?? (!kIsWeb && Platform.isWindows);

  static bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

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
  }) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    final lum = computeSubtitleLuminanceForSdrWhite(
      baseLuminance: baseLuminance,
      sdrWhiteNits: sdrWhiteNits,
    );
    try {
      await platform.setProperty('sub-color', formatMpvSubColor(lum));
    } catch (_) {}
  }

  /// Evaluates Windows Auto-HDR on open/probe/switch via a single entry point,
  /// invoking [onChanged] when OS HDR transitioned from OFF -> ON.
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
    if (res.changed && isActive()) onChanged();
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

  /// Queries per-monitor Windows HDR capability, ACM state, and SDR white level.
  Future<WindowsHdrCapability> queryHdrCapability() async {
    if (!_isWindows) return const WindowsHdrCapability();
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'queryHdrCapability',
      );
      if (raw == null) return const WindowsHdrCapability();
      final cap = WindowsHdrCapability.fromMap(raw);
      if (cap.sdrWhiteNits > 0.0) {
        _lastSdrWhiteNits = cap.sdrWhiteNits;
      }
      return cap;
    } on MissingPluginException {
      return const WindowsHdrCapability();
    } catch (_) {
      return const WindowsHdrCapability();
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

  /// Polls `video-params/gamma` and `colormatrix` briefly after open and
  /// activates per-monitor Windows HDR if HDR/DV metadata is detected.
  Future<({bool active, bool changed, double sdrWhiteNits})>
  probeAndEnableForHdrPlayback({
    required Player player,
    required bool Function() isActive,
    String? Function()? gammaHint,
    String? Function()? colorMatrixHint,
    bool Function()? updateColorspaceHint,
    void Function(double sdrWhiteNits)? onSdrWhiteNits,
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
      if (!isActive() || _enabledWindowsHdr) {
        return (active: _enabledWindowsHdr, changed: false, sdrWhiteNits: 0.0);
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
      if (!isHdr) return (active: false, changed: false, sdrWhiteNits: 0.0);
      return ensureEnabledForHdrPlayback(
        trigger: 'probed',
        isActive: isActive,
        player: player,
        updateColorspaceHint: updateColorspaceHint?.call() ?? false,
        onSdrWhiteNits: onSdrWhiteNits,
        onLog: onLog,
      );
    }
    return (active: false, changed: false, sdrWhiteNits: 0.0);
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
    if (sdrWhiteNits <= 0) {
      final refreshed = await queryHdrCapability();
      if (!isActive()) {
        return (active: toggle.active, changed: toggle.changed, sdrWhiteNits: 0.0);
      }
      sdrWhiteNits = refreshed.sdrWhiteNits;
    }
    if (sdrWhiteNits > 0) onSdrWhiteNits?.call(sdrWhiteNits);
    if (updateColorspaceHint) {
      final platform = player?.platform;
      if (platform is NativePlayer) {
        try {
          await platform.setProperty('target-colorspace-hint', 'yes');
        } catch (_) {}
      }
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

  /// Requests the desktop host runner to create and mount the native HDR child surface.
  /// Returns `null` when the platform/session does not support native embedding (e.g. Wayland or tests).
  Future<PcNativeHdrSurfaceAttachment?> attach({
    int width = 1280,
    int height = 720,
    bool hdrEnabled = true,
  }) async {
    if (_disposed || !isDesktopPlatform) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('attach', {
        'width': width.clamp(1, 16384),
        'height': height.clamp(1, 16384),
        'hdrEnabled': hdrEnabled,
      });
      if (raw == null || raw['supported'] != true) return null;
      final wid = (raw['wid'] as num?)?.toInt() ?? 0;
      if (wid == 0) return null;
      final sdrRaw = (raw['sdrWhiteNits'] as num?)?.toDouble() ?? 0.0;
      final sdrWhiteNits = (sdrRaw.isFinite && sdrRaw > 0.0) ? sdrRaw : 0.0;
      if (sdrWhiteNits > 0.0) {
        _lastSdrWhiteNits = sdrWhiteNits;
      }
      final att = PcNativeHdrSurfaceAttachment(
        wid: wid,
        backend: (raw['backend'] as String?) ?? 'auto',
        hdrDisplayActive: raw['hdrDisplayActive'] == true,
        hdrSupported: raw['hdrSupported'] == true,
        acmActive: raw['acmActive'] == true,
        sdrWhiteNits: sdrWhiteNits,
        maxLuminanceNits: (raw['maxLuminanceNits'] as num?)?.toDouble() ?? 0.0,
        isQualcommAdreno: raw['isQualcommAdreno'] == true,
      );
      _attachment = att;
      return att;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Binds an attached native surface (`wid`) directly to the live `media_kit` `NativePlayer`.
  Future<bool> bindToPlayer(
    Player player, {
    required PlayerEngineSettings settings,
  }) async {
    final att = _attachment;
    if (att == null || _disposed) return false;
    final platform = player.platform;
    if (platform is! NativePlayer) return false;
    final props = buildNativeHdrMpvProperties(
      attachment: att,
      settings: settings,
    );
    try {
      // Order matters: set wid & gpu-api before activating vo=gpu-next.
      await platform.setProperty('vo', 'null');
      for (final entry in props.entries) {
        if (entry.key == 'vo') continue;
        try {
          await platform.setProperty(entry.key, entry.value);
        } catch (_) {}
      }
      await platform.setProperty('vo', props['vo'] ?? 'gpu-next');
      if (player.platform != null &&
          !(player.platform!.videoControllerCompleter.isCompleted)) {
        player.platform!.videoControllerCompleter.complete();
      }
      return true;
    } catch (_) {
      return false;
    }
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

  /// Safely detaches libmpv from `--wid` before destroying the native child surface
  /// and restores Windows system HDR when this controller enabled it.
  Future<void> detachFromPlayer(Player? player) async {
    if (_disposed) return;
    _disposed = true;
    final hadAttachment = _attachment != null;
    if (hadAttachment) {
      final platform = player?.platform;
      if (platform is NativePlayer) {
        try {
          await platform.setProperty('vo', 'null');
        } catch (_) {}
        try {
          await platform.setProperty('wid', '0');
        } catch (_) {}
      }
      _attachment = null;
      try {
        await _channel.invokeMethod<void>('detach');
      } catch (_) {}
    }
    if (_enabledWindowsHdr) {
      await restoreWindowsHdr();
    }
  }
}
