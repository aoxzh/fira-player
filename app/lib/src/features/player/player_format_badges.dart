// Ported from yaozhil/mpv-Yaozhi (YaoPlayer):
// 1. Startup Format Badges (`起播格式标签`): Dolby Vision / HDR10+ / HDR10 / HLG / SDR
//    + Dolby Atmos / DTS:X / TrueHD / DTS-HD / DD+ / FLAC / PCM / AAC / OPUS.
//    Auto-displays in the top-right safe area on playback start & audio switch.
// 2. Seekbar Bottom-Left Live Spec Strip (`进度条左下角视频标签`):
//    Lightweight HW decode, resolution, codec, FPS, audio & bitrate pills
//    so users never need to open the full Stats HUD just to check 4K HW decode.

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../theme/theme.dart';
import 'player_engine.dart';

/// Visual semantic tone for a detected cinema media format badge.
enum FiraFormatBadgeTone {
  dolbyVision,
  hdr,
  audioImmersive,
  hwDecode,
  neutral,
}

/// Single detected media format badge (e.g. `Dolby Vision`, `HDR10`, `TrueHD Atmos`).
@immutable
class FiraMediaFormatBadge {
  const FiraMediaFormatBadge({
    required this.label,
    required this.tone,
    this.icon,
  });

  final String label;
  final FiraFormatBadgeTone tone;
  final IconData? icon;
}

/// Detects YaoPlayer-style cinema format badges (Dynamic Range, Resolution,
/// Immersive Audio) from live libmpv telemetry, `VideoParams`, and active `Track`.
List<FiraMediaFormatBadge> detectPlayerMediaFormatBadges({
  required FiraLivePlaybackTelemetry telemetry,
  required VideoParams videoParams,
  required Track activeTrack,
  int? videoWidth,
  int? videoHeight,
}) {
  final badges = <FiraMediaFormatBadge>[];
  final w = videoWidth ?? telemetry.videoWidth ?? videoParams.dw ?? 0;
  final h = videoHeight ?? telemetry.videoHeight ?? videoParams.dh ?? 0;

  // 1. Dynamic Range: Dolby Vision / HDR10+ / HDR10 / HLG / SDR
  final gamma = (telemetry.videoGamma ?? '').toLowerCase();
  final primaries = (telemetry.videoPrimaries ?? '').toLowerCase();
  final colormatrix = (telemetry.colorMatrix ?? videoParams.colormatrix ?? '')
      .toLowerCase();
  final vCodec = (telemetry.videoCodec ?? activeTrack.video.codec ?? '')
      .toLowerCase();
  final peak = telemetry.hdrPeak ?? 1.0;

  if (colormatrix.contains('dolbyvision') ||
      vCodec.contains('dvhe') ||
      vCodec.contains('dvh1') ||
      vCodec.contains('dolby')) {
    badges.add(
      const FiraMediaFormatBadge(
        label: 'Dolby Vision',
        tone: FiraFormatBadgeTone.dolbyVision,
        icon: Icons.hd_rounded,
      ),
    );
  } else if (gamma.contains('hlg') || gamma.contains('arib-std-b67')) {
    badges.add(
      const FiraMediaFormatBadge(
        label: 'HLG HDR',
        tone: FiraFormatBadgeTone.hdr,
      ),
    );
  } else if (gamma.contains('pq') ||
      gamma.contains('smpte2084') ||
      (primaries.contains('bt.2020') && peak > 1.2) ||
      peak > 1.5) {
    badges.add(
      const FiraMediaFormatBadge(
        label: 'HDR10',
        tone: FiraFormatBadgeTone.hdr,
      ),
    );
  } else if (w > 0 && h > 0) {
    badges.add(
      const FiraMediaFormatBadge(
        label: 'SDR',
        tone: FiraFormatBadgeTone.neutral,
      ),
    );
  }

  // 2. Resolution tier
  if (w >= 3600 || h >= 2000) {
    badges.add(
      const FiraMediaFormatBadge(
        label: '4K UHD',
        tone: FiraFormatBadgeTone.hdr,
      ),
    );
  } else if (w >= 2400 || h >= 1350) {
    badges.add(
      const FiraMediaFormatBadge(
        label: '2K QHD',
        tone: FiraFormatBadgeTone.neutral,
      ),
    );
  } else if (w >= 1800 || h >= 1000) {
    badges.add(
      const FiraMediaFormatBadge(
        label: '1080p',
        tone: FiraFormatBadgeTone.neutral,
      ),
    );
  }

  // 3. Audio codec & immersive metadata (Atmos / DTS:X / TrueHD / DTS-HD / FLAC / AAC)
  final audioRaw = [
    telemetry.audioCodec ?? '',
    telemetry.audioCodecDesc ?? '',
    activeTrack.audio.codec ?? '',
    activeTrack.audio.title ?? '',
  ].join(' ').toLowerCase();

  String? audioLabel;
  var immersive = false;
  if (audioRaw.contains('atmos')) {
    audioLabel = audioRaw.contains('truehd') ? 'TrueHD Atmos' : 'Dolby Atmos';
    immersive = true;
  } else if (audioRaw.contains('dts:x') || audioRaw.contains('dtsx')) {
    audioLabel = 'DTS:X';
    immersive = true;
  } else if (audioRaw.contains('truehd')) {
    audioLabel = 'Dolby TrueHD';
    immersive = true;
  } else if (audioRaw.contains('dts-hd') || audioRaw.contains('dtshd')) {
    audioLabel = 'DTS-HD MA';
    immersive = true;
  } else if (audioRaw.contains('av3a') || audioRaw.contains('vivid')) {
    audioLabel = 'Audio Vivid';
    immersive = true;
  } else if (audioRaw.contains('eac3') || audioRaw.contains('e-ac-3')) {
    audioLabel = 'Dolby Digital+';
  } else if (audioRaw.contains('ac3') || audioRaw.contains('ac-3')) {
    audioLabel = 'Dolby Digital';
  } else if (audioRaw.contains('dts')) {
    audioLabel = 'DTS';
  } else if (audioRaw.contains('flac')) {
    audioLabel = 'FLAC';
  } else if (audioRaw.contains('pcm')) {
    audioLabel = 'LPCM';
  } else if (audioRaw.contains('opus')) {
    audioLabel = 'OPUS';
  } else if (audioRaw.contains('aac')) {
    audioLabel = 'AAC';
  }

  if (audioLabel != null) {
    final ch = telemetry.audioChannels;
    final chTag = ch != null && ch > 2
        ? (ch >= 8 ? ' 7.1' : (ch >= 6 ? ' 5.1' : ' ${ch}ch'))
        : '';
    badges.add(
      FiraMediaFormatBadge(
        label: '$audioLabel$chTag',
        tone: immersive
            ? FiraFormatBadgeTone.audioImmersive
            : FiraFormatBadgeTone.neutral,
        icon: immersive ? Icons.surround_sound_rounded : Icons.audiotrack_rounded,
      ),
    );
  }

  return badges;
}

/// Top-right safe-area Startup Format Badge banner (YaoPlayer `起播格式标签`),
/// fading in cleanly for a few seconds on playback start or audio track switch.
class StartupFormatBadgeOverlay extends StatelessWidget {
  const StartupFormatBadgeOverlay({
    super.key,
    required this.visibleListenable,
    required this.badgesListenable,
    required this.topPad,
  });

  final ValueListenable<bool> visibleListenable;
  final ValueListenable<List<FiraMediaFormatBadge>> badgesListenable;
  final double topPad;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: visibleListenable,
      builder: (_, visible, _) {
        return ValueListenableBuilder<List<FiraMediaFormatBadge>>(
          valueListenable: badgesListenable,
          builder: (_, badges, _) {
            if (badges.isEmpty) return const SizedBox.shrink();
            return Positioned(
              top: topPad + 68,
              left: FiraSpacing.lg,
              right: FiraSpacing.lg,
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment.topRight,
                  child: AnimatedOpacity(
                    key: const Key('startup_format_badges_overlay'),
                    opacity: visible ? 1.0 : 0.0,
                    duration: FiraDurations.normal,
                    child: Wrap(
                      spacing: FiraSpacing.xs,
                      runSpacing: FiraSpacing.xxs,
                      alignment: WrapAlignment.end,
                      children: [
                        for (final b in badges) _CinemaFormatPill(badge: b),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// Compact live media spec strip placed on the bottom-left above the seekbar
/// (YaoPlayer `进度条左下角视频标签`: HW decode / resolution / codec / FPS / audio / bitrate).
class PlayerLiveSpecStrip extends StatelessWidget {
  const PlayerLiveSpecStrip({
    super.key,
    required this.telemetryListenable,
    required this.videoWidth,
    required this.videoHeight,
    required this.videoParams,
    required this.activeTrack,
  });

  final ValueListenable<FiraLivePlaybackTelemetry> telemetryListenable;
  final int? videoWidth;
  final int? videoHeight;
  final VideoParams videoParams;
  final Track activeTrack;

  static String _shortCodec(String? raw) {
    if (raw == null || raw.trim().isEmpty) return '';
    final lower = raw.trim().toLowerCase();
    if (lower.contains('hevc') || lower.contains('h265')) return 'HEVC';
    if (lower.contains('av1')) return 'AV1';
    if (lower.contains('h264') || lower.contains('avc')) return 'H.264';
    if (lower.contains('vp9')) return 'VP9';
    return raw.trim().split(RegExp(r'[\s(/]')).first.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<FiraLivePlaybackTelemetry>(
      valueListenable: telemetryListenable,
      builder: (_, t, _) {
        final pills = <FiraMediaFormatBadge>[];
        final hw = t.hwdecCurrent;
        if (hw != null && hw.isNotEmpty) {
          pills.add(
            FiraMediaFormatBadge(
              label: hw == 'no' ? 'SW' : 'HW · $hw',
              tone: hw == 'no'
                  ? FiraFormatBadgeTone.neutral
                  : FiraFormatBadgeTone.hwDecode,
            ),
          );
        }

        final w = videoWidth ?? t.videoWidth ?? videoParams.dw ?? 0;
        final h = videoHeight ?? t.videoHeight ?? videoParams.dh ?? 0;
        final codec = _shortCodec(t.videoCodec ?? activeTrack.video.codec);
        if (w > 0 && h > 0) {
          final res = (w >= 3600 || h >= 2000)
              ? '4K'
              : (w >= 2400 || h >= 1350)
              ? '2K'
              : '${h}p';
          pills.add(
            FiraMediaFormatBadge(
              label: codec.isNotEmpty ? '$res $codec' : res,
              tone: FiraFormatBadgeTone.neutral,
            ),
          );
        } else if (codec.isNotEmpty) {
          pills.add(
            FiraMediaFormatBadge(
              label: codec,
              tone: FiraFormatBadgeTone.neutral,
            ),
          );
        }

        final formatBadges = detectPlayerMediaFormatBadges(
          telemetry: t,
          videoParams: videoParams,
          activeTrack: activeTrack,
          videoWidth: videoWidth,
          videoHeight: videoHeight,
        );
        for (final fb in formatBadges) {
          if (fb.tone == FiraFormatBadgeTone.dolbyVision ||
              fb.tone == FiraFormatBadgeTone.hdr ||
              fb.tone == FiraFormatBadgeTone.audioImmersive) {
            if (!pills.any((p) => p.label == fb.label) &&
                fb.label != '4K UHD') {
              pills.add(fb);
            }
          }
        }

        if (t.actualFps != null && t.actualFps! > 1) {
          pills.add(
            FiraMediaFormatBadge(
              label: '${t.actualFps!.toStringAsFixed(1)} fps',
              tone: FiraFormatBadgeTone.neutral,
            ),
          );
        }

        if (t.videoBitrateBps != null && t.videoBitrateBps! > 10000) {
          final mbps = t.videoBitrateBps! / 1000000.0;
          pills.add(
            FiraMediaFormatBadge(
              label: '${mbps.toStringAsFixed(1)} Mbps',
              tone: FiraFormatBadgeTone.neutral,
            ),
          );
        }

        if (pills.isEmpty) return const SizedBox.shrink();

        return Align(
          key: const Key('player_live_spec_strip'),
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(bottom: FiraSpacing.xxs),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < pills.length; i++) ...[
                    if (i > 0) const SizedBox(width: 5),
                    _CinemaFormatPill(badge: pills[i], compact: true),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CinemaFormatPill extends StatelessWidget {
  const _CinemaFormatPill({required this.badge, this.compact = false});

  final FiraMediaFormatBadge badge;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final Color accent = switch (badge.tone) {
      FiraFormatBadgeTone.dolbyVision => FiraPalette.darkFlameGold,
      FiraFormatBadgeTone.hdr => FiraPalette.darkAccent,
      FiraFormatBadgeTone.audioImmersive => FiraPalette.darkCinemaCyan,
      FiraFormatBadgeTone.hwDecode => FiraPalette.darkCinemaCyan,
      FiraFormatBadgeTone.neutral => Colors.white.withValues(alpha: 0.84),
    };
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 10,
        vertical: compact ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: FiraPalette.oledBackground.withValues(alpha: compact ? 0.62 : 0.82),
        borderRadius: BorderRadius.circular(FiraRadius.xs),
        border: Border.all(
          color: accent.withValues(alpha: compact ? 0.35 : 0.6),
          width: 0.9,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact && badge.icon != null) ...[
            Icon(badge.icon, size: 13, color: accent),
            const SizedBox(width: 4),
          ],
          Text(
            badge.label,
            style: TextStyle(
              color: accent,
              fontSize: compact ? 10.5 : 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
