// Explicit Dolby Vision profile (P5 / P7 / P8.1 / P8.4 / P10) & output-path
// badge resolution (`Native DV` / `HDR10` / `HLG` / `Tone-Mapped SDR`) for
// startup format badges, bottom live spec strip, and Media Stats HUD.

import 'package:media_kit/media_kit.dart';

import 'player_engine.dart';

/// Parses an explicit Dolby Vision profile label (`P5`, `P7`, `P8.1`, `P8.4`,
/// `P10`, or `P<N>`) from live libmpv / Media3 telemetry, codec strings
/// (`dvhe.08.01`, `dvh1.05.06`, `dvhe.07.06`, `dvh1.08.04`, `dav1.10.01`),
/// track metadata, or media title.
String? parseDolbyVisionProfileLabel({
  int? dolbyVisionProfile,
  int? dolbyVisionCompatId,
  String? videoCodec,
  String? videoCodecDesc,
  String? videoTitle,
  String? colorMatrix,
  String? videoGamma,
  String? mediaTitle,
}) {
  final combined = [
    videoCodec ?? '',
    videoCodecDesc ?? '',
    videoTitle ?? '',
    mediaTitle ?? '',
  ].join(' ');
  final lower = combined.toLowerCase();
  final gamma = (videoGamma ?? '').trim().toLowerCase();

  // 1. Explicit codec FourCC strings: dvhe.PP.LL / dvh1.PP.LL / dav1.PP.LL / dvav.PP.LL
  final fourCc = RegExp(
    r'\b(?:dvhe|dvh1|dav1|dvav|dva1)[\.\-_](\d{2})[\.\-_](\d{2})\b',
    caseSensitive: false,
  ).firstMatch(lower);
  if (fourCc != null) {
    final profile = int.tryParse(fourCc.group(1) ?? '');
    final sub = int.tryParse(fourCc.group(2) ?? '');
    if (profile == 8) {
      if (dolbyVisionCompatId == 4 ||
          sub == 4 ||
          (dolbyVisionCompatId == null &&
              (gamma.contains('hlg') || gamma.contains('arib-std-b67')))) {
        return 'P8.4';
      }
      return 'P8.1';
    }
    if (profile != null && profile > 0) {
      return 'P$profile';
    }
  }

  // 2. Explicit textual profile hints: "Profile 8.4", "P8.1", "DV P7", "DoVi.P5", "DV10"
  final dottedP8 = RegExp(
    r'(?:dolby[\s._-]*vision|dovi|dv|profile)[\s._-]*p?(8\.(?:1|4))\b|\bp(8\.(?:1|4))\b',
    caseSensitive: false,
  ).firstMatch(lower);
  if (dottedP8 != null) {
    final matched = dottedP8.group(1) ?? dottedP8.group(2);
    if (matched != null) return 'P$matched';
  }

  final namedProfile = RegExp(
    r'(?:dolby[\s._-]*vision|dovi|dv)[\s._-]*(?:profile[\s._-]*)?p?(5|7|8|10)\b|\bprofile[\s._-]*(5|7|8|10)\b',
    caseSensitive: false,
  ).firstMatch(lower);
  if (namedProfile != null) {
    final matched = namedProfile.group(1) ?? namedProfile.group(2);
    if (matched == '8') {
      if (dolbyVisionCompatId == 4) return 'P8.4';
      if (dolbyVisionCompatId == 1) return 'P8.1';
      return (gamma.contains('hlg') || gamma.contains('arib-std-b67'))
          ? 'P8.4'
          : 'P8.1';
    }
    if (matched != null) return 'P$matched';
  }

  // 3. Authoritative integer profile (+ optional compat ID) from container/live telemetry
  if (dolbyVisionProfile != null && dolbyVisionProfile > 0) {
    if (dolbyVisionProfile == 8) {
      if (dolbyVisionCompatId == 4) return 'P8.4';
      if (dolbyVisionCompatId == 1) return 'P8.1';
      if (gamma.contains('hlg') || gamma.contains('arib-std-b67')) {
        return 'P8.4';
      }
      return 'P8.1';
    }
    return 'P$dolbyVisionProfile';
  }

  return null;
}

/// Returns `true` when the active video stream is Dolby Vision.
bool isDolbyVisionStream({
  required FiraLivePlaybackTelemetry telemetry,
  required VideoParams videoParams,
  required Track activeTrack,
  String? dvProfileLabel,
}) {
  if (dvProfileLabel != null && dvProfileLabel.isNotEmpty) return true;
  if (telemetry.dolbyVisionProfile != null &&
      telemetry.dolbyVisionProfile! > 0) {
    return true;
  }
  final colormatrix = (telemetry.colorMatrix ?? videoParams.colormatrix ?? '')
      .toLowerCase();
  final vCodec = [
    telemetry.videoCodec ?? '',
    telemetry.videoCodecDesc ?? '',
    activeTrack.video.codec ?? '',
  ].join(' ').toLowerCase();
  return colormatrix.contains('dolbyvision') ||
      vCodec.contains('dvhe') ||
      vCodec.contains('dvh1') ||
      vCodec.contains('dav1.10') ||
      vCodec.contains('dolby');
}

/// Resolves the explicit video output-path label (`Native DV` / `HDR10` /
/// `HLG` / `Tone-Mapped SDR`) for HDR and Dolby Vision streams.
///
/// Returns `null` for plain SDR content so SDR streams keep a clean `SDR` pill.
String? resolveVideoOutputPathBadge({
  required FiraLivePlaybackTelemetry telemetry,
  required VideoParams videoParams,
  required Track activeTrack,
  String? dvProfileLabel,
}) {
  final gamma = (telemetry.videoGamma ?? videoParams.gamma ?? '').toLowerCase();
  final primaries = (telemetry.videoPrimaries ?? videoParams.primaries ?? '')
      .toLowerCase();
  final outGamma = (telemetry.videoOutGamma ?? '').toLowerCase();
  final vo = (telemetry.voCurrent ?? '').toLowerCase();
  final kernel = (telemetry.playbackKernel ?? '').toLowerCase();
  final peak = telemetry.hdrPeak ?? 1.0;

  final isDv = isDolbyVisionStream(
    telemetry: telemetry,
    videoParams: videoParams,
    activeTrack: activeTrack,
    dvProfileLabel: dvProfileLabel,
  );
  final isHlg = gamma.contains('hlg') || gamma.contains('arib-std-b67');
  final isHdr10 =
      !isDv &&
      !isHlg &&
      (gamma.contains('pq') ||
          gamma.contains('smpte2084') ||
          (primaries.contains('bt.2020') && peak > 1.2) ||
          peak > 1.5);

  if (!isDv && !isHlg && !isHdr10) return null;

  final outIsPq = outGamma.contains('pq') || outGamma.contains('smpte2084');
  final outIsHlg = outGamma.contains('hlg') || outGamma.contains('arib-std-b67');
  final outIsDv = outGamma.contains('dolby') || outGamma.contains('dovi');
  final isMedia3 = kernel.contains('media3');
  final isNativeHdr = telemetry.isNativeHdrOutput;

  if (isDv) {
    if (outIsDv || (isNativeHdr && (isMedia3 || vo == 'mediacodec_embed'))) {
      return 'Native DV';
    }
    if (outIsHlg || (isNativeHdr && (isHlg || dvProfileLabel == 'P8.4'))) {
      return 'HLG';
    }
    if (outIsPq || isNativeHdr) {
      return 'HDR10';
    }
    if (isMedia3) {
      return 'Unverified DV (Media3)';
    }
    return 'Tone-Mapped SDR';
  }

  if (isHlg) {
    if (outIsHlg || (isNativeHdr && !outIsPq)) {
      return 'HLG';
    }
    if (outIsPq) {
      return 'HDR10';
    }
    return 'Tone-Mapped SDR';
  }

  // HDR10 / PQ source
  if (outIsPq || isNativeHdr) {
    return 'HDR10';
  }
  if (outIsHlg) {
    return 'HLG';
  }
  return 'Tone-Mapped SDR';
}
