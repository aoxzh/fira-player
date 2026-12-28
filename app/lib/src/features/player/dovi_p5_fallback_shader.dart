// SPDX-License-Identifier: MPL-2.0
// Clean-room portable Dolby Vision Profile 5 (IPT-PQ-c2 -> LMS -> BT.2020 ->
// BT.709 SDR) GLSL user shader generator and strict eligibility guardrails.
//
// Intended strictly for `vo=gpu` / OpenGL ES / ANGLE renderers where
// `vo=gpu-next` (`libplacebo`) is unavailable. Excludes HDR10, HLG, Profile 7,
// Profile 8, and 8-bit sources so normal videos are never mis-converted.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:path_provider/path_provider.dart';

/// Outcome of cross-platform Dolby Vision Profile 5 remediation on `libmpv`.
enum DoviP5FixResult {
  /// No change was required (non-P5 stream, already configured, or skipped).
  none,

  /// Switched to `vo=gpu-next` (`libplacebo`) + SW HEVC decode for native RPU reshaping.
  libplaceboGpuNext,

  /// Attached the portable clean-room `//!HOOK MAIN` IPT-PQ-c2 GLSL shader on `vo=gpu`.
  portableGlslShader,

  /// Removed stale `fira_dovi_p5_*` shader(s) after stream switch or toggle-off.
  cleanedUp,
}

/// Reason explaining why [DoviP5FallbackShader] accepted or rejected a stream.
enum DoviP5EligibilityReason {
  eligible,
  disabledBySetting,
  nativeLibplaceboSupported,
  nativeMediaCodecSurface,
  excludedProfile7,
  excludedProfile8,
  excludedNonProfile5,
  excludedHlg,
  excludedHdr10,
  excluded8BitSource,
  notDolbyVisionProfile5,
}

/// Evaluation result returned by [DoviP5FallbackShader.evaluateEligibility].
@immutable
class DoviP5ShaderEligibility {
  const DoviP5ShaderEligibility({
    required this.shouldApply,
    required this.reason,
    required this.assumedInputMatrix,
  });

  final bool shouldApply;
  final DoviP5EligibilityReason reason;

  /// Matrix (`bt2020` or `bt709`) that `vo=gpu` used when decoding raw
  /// IPT-PQ-c2 YUV planes into `MAIN` RGB, so the shader can invert it cleanly.
  final DoviP5InputMatrix assumedInputMatrix;
}

/// Assumed YCbCr->RGB matrix applied by `vo=gpu` before `//!HOOK MAIN`.
enum DoviP5InputMatrix {
  bt2020,
  bt709,
}

/// Tunable parameters for the clean-room DoVi P5 GLSL fallback shader.
@immutable
class DoviP5ShaderOptions {
  const DoviP5ShaderOptions({
    this.targetPeakNits = 203.0,
    this.inputMatrix = DoviP5InputMatrix.bt2020,
    this.saturationScale = 1.0,
  });

  /// Reference SDR white peak luminance in nits (ITU-R BT.2408 default 203).
  final double targetPeakNits;

  /// Matrix inverted before applying IPT-PQ-c2 -> LMS.
  final DoviP5InputMatrix inputMatrix;

  /// Mild post-conversion chroma adjustment (`0.80`..`1.20`).
  final double saturationScale;
}

/// Clean-room portable Dolby Vision Profile 5 GLSL shader generator and
/// eligibility guardrail helper.
abstract final class DoviP5FallbackShader {
  static const String shaderFileName = 'fira_dovi_p5_ipt_bt709_v1.glsl';
  static const String shaderFilePrefix = 'fira_dovi_p5_';

  static final Expando<String> _activeShaderByPlayer = Expando<String>(
    'fira_dovi_p5_active_shader',
  );

  /// Returns the currently tracked DoVi P5 fallback shader path for [player], if any.
  static String? activeShaderPathFor(Object player) =>
      _activeShaderByPlayer[player];

  /// Records or clears the active DoVi P5 fallback shader path for [player].
  static void setActiveShaderPathFor(Object player, String? path) {
    final trimmed = path?.trim();
    _activeShaderByPlayer[player] =
        (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  /// Normalizes a shader path for cross-platform deduplication.
  static String normalizeShaderPath(String path) =>
      path.trim().replaceAll('\\', '/');

  /// Returns `true` when [path] points to a Fira portable DoVi P5 shader.
  static bool isDoviP5ShaderPath(String path) =>
      normalizeShaderPath(path).contains(shaderFilePrefix);

  /// Parses libmpv's `glsl-shaders` property (JSON list or `;`/`:`-delimited string).
  static List<String> parseMpvShaderList(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return const [];
    if (trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is List) {
          return decoded
              .map((e) => e?.toString().trim() ?? '')
              .where((s) => s.isNotEmpty)
              .toList(growable: false);
        }
      } catch (_) {}
    }
    if (trimmed.contains(';')) {
      return trimmed
          .split(';')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
    }
    final hasWindowsDrive = RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(trimmed);
    if (!hasWindowsDrive && trimmed.contains(':')) {
      return trimmed
          .split(':')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
    }
    return [trimmed];
  }

  static final RegExp _eightBitPixFmtRe = RegExp(
    r'^(?:yuvj?420p|yuvj?422p|yuvj?444p|nv12|nv21|rgb24|bgr24|rgba|bgra|argb|abgr|rgb0|bgr0|uyvy422|yuyv422)$',
    caseSensitive: false,
  );

  static final RegExp _highBitPixFmtRe = RegExp(
    r'(?:p010|p016|p210|p410|p10|p12|p14|p16|gray10|gray12|gray16|rgb48|rgba64|xyz12|gbrpf32)',
    caseSensitive: false,
  );

  /// Infers bit depth from an FFmpeg/mpv `pixelformat` string when known.
  static int? inferBitDepthFromPixelFormat(String? pixelFormat) {
    final fmt = (pixelFormat ?? '').trim().toLowerCase();
    if (fmt.isEmpty) return null;
    if (_eightBitPixFmtRe.hasMatch(fmt)) return 8;
    if (_highBitPixFmtRe.hasMatch(fmt)) {
      if (fmt.contains('16') || fmt.contains('p016') || fmt.contains('64')) {
        return 16;
      }
      if (fmt.contains('12') || fmt.contains('48')) return 12;
      return 10;
    }
    return null;
  }

  /// Evaluates strict guardrails before attaching the portable DoVi P5 shader.
  ///
  /// Only returns `shouldApply == true` when ALL conditions hold:
  /// 1. [enabled] is `true`.
  /// 2. Current renderer [voCurrent] cannot natively reshape IPT-PQ-c2
  ///    (i.e. NOT `gpu-next` and NOT `mediacodec_embed`).
  /// 3. Source is Dolby Vision Profile 5 (explicit `dolbyVisionProfile == 5` or
  ///    explicit `dolbyvision`/`ipt-pq-c2` colormatrix with no conflicting profile).
  /// 4. Source is NOT Profile 7, Profile 8, HLG, HDR10, or 8-bit.
  static DoviP5ShaderEligibility evaluateEligibility({
    required bool enabled,
    int? dolbyVisionProfile,
    String? voCurrent,
    String? colorMatrix,
    String? videoPrimaries,
    String? videoGamma,
    String? pixelFormat,
    int? bitDepth,
    bool isHdr10Compatible = false,
  }) {
    final matrixNorm = (colorMatrix ?? '').trim().toLowerCase();
    final assumedMatrix = matrixNorm.contains('709')
        ? DoviP5InputMatrix.bt709
        : DoviP5InputMatrix.bt2020;

    if (!enabled) {
      return DoviP5ShaderEligibility(
        shouldApply: false,
        reason: DoviP5EligibilityReason.disabledBySetting,
        assumedInputMatrix: assumedMatrix,
      );
    }

    final vo = (voCurrent ?? '').trim().toLowerCase();
    if (vo == 'gpu-next') {
      return DoviP5ShaderEligibility(
        shouldApply: false,
        reason: DoviP5EligibilityReason.nativeLibplaceboSupported,
        assumedInputMatrix: assumedMatrix,
      );
    }
    if (vo == 'mediacodec_embed') {
      return DoviP5ShaderEligibility(
        shouldApply: false,
        reason: DoviP5EligibilityReason.nativeMediaCodecSurface,
        assumedInputMatrix: assumedMatrix,
      );
    }

    // Strict profile exclusions: never touch Profile 7, Profile 8, or other non-P5 profiles.
    if (dolbyVisionProfile == 7) {
      return DoviP5ShaderEligibility(
        shouldApply: false,
        reason: DoviP5EligibilityReason.excludedProfile7,
        assumedInputMatrix: assumedMatrix,
      );
    }
    if (dolbyVisionProfile == 8) {
      return DoviP5ShaderEligibility(
        shouldApply: false,
        reason: DoviP5EligibilityReason.excludedProfile8,
        assumedInputMatrix: assumedMatrix,
      );
    }
    if (dolbyVisionProfile != null && dolbyVisionProfile != 5) {
      return DoviP5ShaderEligibility(
        shouldApply: false,
        reason: DoviP5EligibilityReason.excludedNonProfile5,
        assumedInputMatrix: assumedMatrix,
      );
    }

    // Strict HLG exclusion (Profile 5 never uses HLG transfer).
    final gamma = (videoGamma ?? '').trim().toLowerCase();
    if (gamma == 'hlg' || gamma.contains('arib-std-b67')) {
      return DoviP5ShaderEligibility(
        shouldApply: false,
        reason: DoviP5EligibilityReason.excludedHlg,
        assumedInputMatrix: assumedMatrix,
      );
    }

    // Strict 8-bit source exclusion (Profile 5 is strictly 10-bit IPT-PQ-c2).
    final effectiveBitDepth =
        bitDepth ?? inferBitDepthFromPixelFormat(pixelFormat);
    if (effectiveBitDepth != null && effectiveBitDepth < 10) {
      return DoviP5ShaderEligibility(
        shouldApply: false,
        reason: DoviP5EligibilityReason.excluded8BitSource,
        assumedInputMatrix: assumedMatrix,
      );
    }

    // Explicit HDR10 compatibility layer exclusion (e.g. Profile 8.1 or plain HDR10).
    if (isHdr10Compatible) {
      return DoviP5ShaderEligibility(
        shouldApply: false,
        reason: DoviP5EligibilityReason.excludedHdr10,
        assumedInputMatrix: assumedMatrix,
      );
    }

    final isExplicitIptMatrix =
        matrixNorm == 'dolbyvision' ||
        matrixNorm.contains('ipt-pq') ||
        matrixNorm.contains('iptpq');

    if (dolbyVisionProfile == 5 || isExplicitIptMatrix) {
      return DoviP5ShaderEligibility(
        shouldApply: true,
        reason: DoviP5EligibilityReason.eligible,
        assumedInputMatrix: assumedMatrix,
      );
    }

    // Plain HDR10 (PQ + BT.2020 without DoVi P5 metadata) must be excluded.
    final primaries = (videoPrimaries ?? '').trim().toLowerCase();
    final isPq = gamma == 'pq' || gamma.contains('smpte2084') || gamma == 'st2084';
    if (isPq || primaries.contains('2020') || matrixNorm.contains('2020')) {
      return DoviP5ShaderEligibility(
        shouldApply: false,
        reason: DoviP5EligibilityReason.excludedHdr10,
        assumedInputMatrix: assumedMatrix,
      );
    }

    return DoviP5ShaderEligibility(
      shouldApply: false,
      reason: DoviP5EligibilityReason.notDolbyVisionProfile5,
      assumedInputMatrix: assumedMatrix,
    );
  }

  /// Generates clean-room MPL-2.0 GLSL (`//!HOOK MAIN`) implementing:
  ///   `MAIN RGB -> IPT-PQ-c2 -> LMS' -> ST.2084 PQ EOTF -> linear LMS ->
  ///    linear BT.2020 -> linear BT.709 -> Hable tone map -> BT.709/sRGB OETF`.
  ///
  /// Uses GLSL ES 3.0 / ANGLE-safe arithmetic (no `const mat3` initializers,
  /// explicit float literals, and `max(..., 1e-6)` NaN guards).
  static String generateGlsl({
    DoviP5ShaderOptions options = const DoviP5ShaderOptions(),
  }) {
    final peakNits = options.targetPeakNits.isFinite
        ? options.targetPeakNits.clamp(80.0, 1000.0)
        : 203.0;
    final sat = options.saturationScale.isFinite
        ? options.saturationScale.clamp(0.8, 1.2)
        : 1.0;

    // ITU-R BT.2020 vs BT.709 luma coefficients for recovering raw Y/Cb/Cr
    // (which carry IPT-PQ-c2 channels before vo=gpu's YUV->RGB conversion).
    final (double kr, double kg, double kb) = switch (options.inputMatrix) {
      DoviP5InputMatrix.bt2020 => (0.2627, 0.6780, 0.0593),
      DoviP5InputMatrix.bt709 => (0.2126, 0.7152, 0.0722),
    };
    final inv2OneMinusKb = 1.0 / (2.0 * (1.0 - kb));
    final inv2OneMinusKr = 1.0 / (2.0 * (1.0 - kr));
    final hdrScale = 10000.0 / peakNits;

    return '''
// SPDX-License-Identifier: MPL-2.0
// Fira Player Clean-Room Portable Dolby Vision Profile 5 Fallback Shader
// Pipeline: MAIN RGB -> IPT-PQ-c2 -> LMS' -> ST.2084 PQ EOTF -> linear LMS -> BT.2020 -> BT.709 SDR
//!DESC Fira Dolby Vision Profile 5 (IPT-PQ-c2 to BT.709 SDR)
//!HOOK MAIN
//!BIND HOOKED

float fira_pq_eotf(float v) {
    float x = clamp(v, 0.0, 1.0);
    float m1 = 0.1593017578125;
    float m2 = 78.84375;
    float c1 = 0.8359375;
    float c2 = 18.8515625;
    float c3 = 18.6875;
    float p = pow(x, 1.0 / m2);
    float num = max(p - c1, 0.0);
    float den = max(c2 - c3 * p, 1e-6);
    return pow(num / den, 1.0 / m1);
}

vec3 fira_pq_eotf_vec3(vec3 v) {
    return vec3(fira_pq_eotf(v.x), fira_pq_eotf(v.y), fira_pq_eotf(v.z));
}

float fira_hable_curve(float x) {
    float A = 0.15;
    float B = 0.50;
    float C = 0.10;
    float D = 0.20;
    float E = 0.02;
    float F = 0.30;
    return ((x * (A * x + C * B) + D * E) / max(x * (A * x + B) + D * F, 1e-6)) - E / F;
}

vec3 fira_tonemap_hdr_to_sdr(vec3 linearRgb) {
    vec3 scaled = max(linearRgb, vec3(0.0)) * ${hdrScale.toStringAsFixed(4)};
    float luma = dot(scaled, vec3(0.2126, 0.7152, 0.0722));
    if (luma <= 1e-6) {
        return vec3(0.0);
    }
    float whiteScale = 1.0 / max(fira_hable_curve(11.2), 1e-6);
    float mappedLuma = clamp(fira_hable_curve(luma) * whiteScale, 0.0, 1.0);
    vec3 mapped = scaled * (mappedLuma / luma);
    return clamp(mapped, 0.0, 1.0);
}

vec3 fira_bt709_oetf(vec3 linearRgb) {
    vec3 c = clamp(linearRgb, 0.0, 1.0);
    vec3 low = c * 4.5;
    vec3 high = 1.099 * pow(max(c, vec3(1e-6)), vec3(0.45)) - 0.099;
    return mix(low, high, step(vec3(0.018), c));
}

vec4 hook() {
    vec4 src = HOOKED_tex(HOOKED_pos);
    vec3 rgb = clamp(src.rgb, 0.0, 1.0);

    // 1. Recover normalized IPT-PQ-c2 channels from vo=gpu YUV->RGB output.
    float I = clamp(dot(rgb, vec3(${kr.toStringAsFixed(4)}, ${kg.toStringAsFixed(4)}, ${kb.toStringAsFixed(4)})), 0.0, 1.0);
    float P = (rgb.b - I) * ${inv2OneMinusKb.toStringAsFixed(6)};
    float T = (rgb.r - I) * ${inv2OneMinusKr.toStringAsFixed(6)};

    // 2. IPT-PQ-c2 -> PQ-encoded LMS' (standard IPT inverse matrix).
    vec3 lmsPq = vec3(
        I + 0.097569 * P + 0.205226 * T,
        I - 0.113880 * P + 0.133217 * T,
        I + 0.032615 * P - 0.676890 * T
    );

    // 3. ST.2084 PQ EOTF -> linear LMS.
    vec3 lmsLin = fira_pq_eotf_vec3(lmsPq);

    // 4. Linear LMS -> linear BT.2020 RGB (ITU-R BT.2100 inverse LMS matrix).
    vec3 bt2020 = vec3(
         3.43661 * lmsLin.x - 2.50645 * lmsLin.y + 0.06984 * lmsLin.z,
        -0.79133 * lmsLin.x + 1.98360 * lmsLin.y - 0.19227 * lmsLin.z,
        -0.02595 * lmsLin.x - 0.09891 * lmsLin.y + 1.12486 * lmsLin.z
    );
    bt2020 = max(bt2020, vec3(0.0));

    // 5. Linear BT.2020 -> linear BT.709 RGB (ITU-R BT.2020/BT.709 chromaticity matrix).
    vec3 bt709Lin = vec3(
         1.660491 * bt2020.r - 0.587641 * bt2020.g - 0.072850 * bt2020.b,
        -0.124550 * bt2020.r + 1.132900 * bt2020.g - 0.008349 * bt2020.b,
        -0.018151 * bt2020.r - 0.100579 * bt2020.g + 1.118730 * bt2020.b
    );

    // 6. Luminance-preserving HDR -> SDR tone mapping + optional chroma tweak.
    vec3 sdrLin = fira_tonemap_hdr_to_sdr(bt709Lin);
    float sdrLuma = dot(sdrLin, vec3(0.2126, 0.7152, 0.0722));
    sdrLin = clamp(mix(vec3(sdrLuma), sdrLin, ${sat.toStringAsFixed(4)}), 0.0, 1.0);

    // 7. BT.709 OETF transfer.
    vec3 outRgb = fira_bt709_oetf(sdrLin);
    return vec4(outRgb, src.a);
}
''';
  }

  /// Writes the generated GLSL shader into [cacheDir] (or the system temp dir)
  /// and returns its absolute file path. Reuses existing identical file content
  /// to avoid unnecessary disk churn.
  static Future<String?> materializeShaderFile({
    DoviP5ShaderOptions options = const DoviP5ShaderOptions(),
    Directory? cacheDir,
  }) async {
    if (kIsWeb) return null;
    try {
      final baseDir = cacheDir ?? await getTemporaryDirectory();
      final shaderDir = Directory(
        '${baseDir.path}${Platform.pathSeparator}fira_dovi_shaders',
      );
      if (!shaderDir.existsSync()) {
        await shaderDir.create(recursive: true);
      }
      final matrixTag = options.inputMatrix.name;
      final peakTag = options.targetPeakNits.round().clamp(80, 1000);
      final file = File(
        '${shaderDir.path}${Platform.pathSeparator}'
        'fira_dovi_p5_${matrixTag}_${peakTag}nits.glsl',
      );
      final glsl = generateGlsl(options: options);
      if (!file.existsSync() || file.readAsStringSync() != glsl) {
        await file.writeAsString(glsl, flush: true);
      }
      return file.path;
    } catch (_) {
      return null;
    }
  }
}
