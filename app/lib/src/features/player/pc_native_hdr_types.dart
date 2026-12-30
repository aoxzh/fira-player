// SPDX-License-Identifier: MPL-2.0
// Data models for PC (Windows / macOS / Linux) native HDR surfaces and
// per-monitor HDR capability/toggle reporting. Re-exported by
// `pc_native_hdr_surface.dart`.

import 'package:flutter/foundation.dart' show immutable;

/// Native desktop HDR surface capabilities reported by the host platform runner.
@immutable
class PcNativeHdrSurfaceAttachment {
  const PcNativeHdrSurfaceAttachment({
    required this.wid,
    required this.backend,
    this.renderMode = 'wid',
    this.bitDepth = 0,
    this.protocol,
    this.hdrDisplayActive = false,
    this.hdrSupported = false,
    this.acmActive = false,
    this.sdrWhiteNits = 0.0,
    this.maxLuminanceNits = 0.0,
    this.isQualcommAdreno = false,
  });

  /// Native window / view handle passed to libmpv `--wid` (`0` in `render_api` mode).
  final int wid;

  /// Host graphics backend (`d3d11`, `macos_edr_gl`, `wayland_cm_egl`, `metal`, `x11`).
  final String backend;

  /// Native rendering strategy: `'wid'` (Windows D3D11 HWND) or `'render_api'` (macOS/Linux).
  final String renderMode;

  /// Output framebuffer bit depth reported by the runner (e.g. `10` or `16`, `0` if unspecified).
  final int bitDepth;

  /// Optional compositor HDR protocol name (e.g. `'wp_color_management_v1'`).
  final String? protocol;

  /// Whether the active desktop monitor currently has OS HDR / EDR enabled.
  final bool hdrDisplayActive;

  /// Whether the active monitor supports OS HDR / EDR activation.
  final bool hdrSupported;

  /// Whether Windows 11 24H2 ACM / WCG is active without HDR.
  final bool acmActive;

  /// Windows SDR white level in nits when HDR is active (0 if unavailable).
  final double sdrWhiteNits;

  /// Reported peak display luminance in nits (0 if unavailable).
  final double maxLuminanceNits;

  /// True on Qualcomm Adreno Windows-on-ARM GPUs where per-frame dynamic LUT churn stalls.
  final bool isQualcommAdreno;

  /// True when the native runner drives `mpv_render_context` (`vo=libmpv`) instead of `--wid`.
  bool get isRenderApi => renderMode == 'render_api';

  /// True only for opaque child-HWND surfaces (`d3d11`) that require Windows inset/hide chrome sync.
  bool get requiresOpaqueChromeSync => backend == 'd3d11';
}

/// Backward-compatible alias for per-monitor desktop HDR capability state.
typedef WindowsHdrCapability = DesktopHdrCapability;

/// Cross-platform desktop HDR capability & luminance state (`Windows` CCD /
/// `macOS` NSScreen EDR / `Linux` Wayland `wp_color_management_v1`).
@immutable
class DesktopHdrCapability {
  const DesktopHdrCapability({
    this.supported = false,
    this.active = false,
    this.acmActive = false,
    this.sdrWhiteNits = 0.0,
    this.maxLuminanceNits = 0.0,
    this.backend = '',
    this.renderMode = '',
    this.protocol,
    this.edrPotential = 0.0,
    this.edrCurrent = 0.0,
    this.edrReference = 0.0,
  });

  static double _cleanPos(dynamic v) {
    final d = (v as num?)?.toDouble() ?? 0.0;
    return (d.isFinite && d > 0.0) ? d : 0.0;
  }

  factory DesktopHdrCapability.fromMap(Map<dynamic, dynamic> raw) {
    final protoRaw = raw['protocol']?.toString().trim();
    return DesktopHdrCapability(
      supported: raw['supported'] == true,
      active: raw['active'] == true,
      acmActive: raw['acmActive'] == true,
      sdrWhiteNits: _cleanPos(raw['sdrWhiteNits']),
      maxLuminanceNits: _cleanPos(raw['maxLuminanceNits']),
      backend: (raw['backend'] as String?)?.trim() ?? '',
      renderMode: (raw['renderMode'] as String?)?.trim() ?? '',
      protocol: (protoRaw != null && protoRaw.isNotEmpty) ? protoRaw : null,
      edrPotential: _cleanPos(raw['edrPotential']),
      edrCurrent: _cleanPos(raw['edrCurrent']),
      edrReference: _cleanPos(raw['edrReference']),
    );
  }

  final bool supported;
  final bool active;
  final bool acmActive;
  final double sdrWhiteNits;
  final double maxLuminanceNits;
  final String backend;
  final String renderMode;
  final String? protocol;
  final double edrPotential;
  final double edrCurrent;
  final double edrReference;

  bool get isRenderApi => renderMode == 'render_api';

  @override
  bool operator ==(Object other) =>
      other is DesktopHdrCapability &&
      other.supported == supported &&
      other.active == active &&
      other.acmActive == acmActive &&
      other.sdrWhiteNits == sdrWhiteNits &&
      other.maxLuminanceNits == maxLuminanceNits &&
      other.backend == backend &&
      other.renderMode == renderMode &&
      other.protocol == protocol &&
      other.edrPotential == edrPotential &&
      other.edrCurrent == edrCurrent &&
      other.edrReference == edrReference;

  @override
  int get hashCode => Object.hash(
    supported,
    active,
    acmActive,
    sdrWhiteNits,
    maxLuminanceNits,
    backend,
    renderMode,
    protocol,
    edrPotential,
    edrCurrent,
    edrReference,
  );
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
