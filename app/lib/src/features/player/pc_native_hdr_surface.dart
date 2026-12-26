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
    this.maxLuminanceNits = 0.0,
    this.isQualcommAdreno = false,
  });

  /// Native window / view handle passed to libmpv `--wid`.
  final int wid;

  /// Host graphics backend hint (`d3d11`, `metal`, `x11`).
  final String backend;

  /// Whether the active desktop monitor currently has OS HDR / EDR enabled.
  final bool hdrDisplayActive;

  /// Reported peak display luminance in nits (0 if unavailable).
  final double maxLuminanceNits;

  /// True on Qualcomm Adreno Windows-on-ARM GPUs where per-frame dynamic LUT churn stalls.
  final bool isQualcommAdreno;
}

/// Controller for the PC native `vo=gpu-next` HDR child surface.
class PcNativeHdrSurfaceController {
  PcNativeHdrSurfaceController({MethodChannel? channel})
    : _channel = channel ?? _defaultChannel;

  static const MethodChannel _defaultChannel = MethodChannel(
    'dev.fira.player/native_hdr_surface',
  );

  final MethodChannel _channel;
  PcNativeHdrSurfaceAttachment? _attachment;
  bool _disposed = false;

  PcNativeHdrSurfaceAttachment? get attachment => _attachment;
  bool get isAttached => _attachment != null && !_disposed;

  static bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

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
    final props = <String, String>{
      'wid': attachment.wid.toString(),
      'vo': 'gpu-next',
      'gpu-api': gpuApi,
      if (attachment.backend == 'd3d11') 'd3d11-output-csp': 'auto',
      'target-colorspace-hint': 'yes',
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
      final att = PcNativeHdrSurfaceAttachment(
        wid: wid,
        backend: (raw['backend'] as String?) ?? 'auto',
        hdrDisplayActive: raw['hdrDisplayActive'] == true,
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

  /// Shows or hides the native child surface (e.g. during modal teardown).
  Future<void> setVisible(bool visible) async {
    if (!isAttached) return;
    try {
      await _channel.invokeMethod<void>('setVisible', {'visible': visible});
    } catch (_) {}
  }

  /// Safely detaches libmpv from `--wid` before destroying the native child surface.
  Future<void> detachFromPlayer(Player? player) async {
    if (_disposed) return;
    _disposed = true;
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
}
