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

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'dovi_p5_mpv_applier.dart';
import 'mpv_dovi_build_capability.dart';
import 'playback_backend_types.dart';
import 'player_dv_badges.dart';
import 'player_engine.dart';

export 'player_dv_badges.dart';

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
  String? mediaTitle,
  int? dolbyVisionCompatId,
  MpvDoviBuildCapability? doviBuildCapability,
  DoviP5MitigationTier? doviP5MitigationTier,
  DoviP5FixOutcome? doviP5FixOutcome,
  FiraPlaybackRoutingDecision? routingDecision,
  bool? isExperimentalCompatibilityAttempt,
}) {
  final badges = <FiraMediaFormatBadge>[];
  final w = videoWidth ?? telemetry.videoWidth ?? videoParams.dw ?? 0;
  final h = videoHeight ?? telemetry.videoHeight ?? videoParams.dh ?? 0;

  // 1. Dynamic Range: Dolby Vision (+ explicit profile P5/P7/P8.1/P8.4/P10) /
  //    HDR10 / HLG / SDR + explicit output path (`Native DV` / `HDR10` / `HLG` / `Tone-Mapped SDR`
  //    or granular DoVi P5 mitigation/verification tier badge)
  final gamma = (telemetry.videoGamma ?? videoParams.gamma ?? '').toLowerCase();
  final primaries = (telemetry.videoPrimaries ?? videoParams.primaries ?? '')
      .toLowerCase();
  final peak = telemetry.hdrPeak ?? 1.0;

  final dvProfileLabel = parseDolbyVisionProfileLabel(
    dolbyVisionProfile: telemetry.dolbyVisionProfile,
    dolbyVisionCompatId: dolbyVisionCompatId,
    videoCodec: telemetry.videoCodec ?? activeTrack.video.codec,
    videoCodecDesc: telemetry.videoCodecDesc,
    videoTitle: activeTrack.video.title,
    colorMatrix: telemetry.colorMatrix ?? videoParams.colormatrix,
    videoGamma: telemetry.videoGamma ?? videoParams.gamma,
    mediaTitle: mediaTitle,
  );
  final isDv = isDolbyVisionStream(
    telemetry: telemetry,
    videoParams: videoParams,
    activeTrack: activeTrack,
    dvProfileLabel: dvProfileLabel,
  );
  final outputPath = resolveVideoOutputPathBadge(
    telemetry: telemetry,
    videoParams: videoParams,
    activeTrack: activeTrack,
    dvProfileLabel: dvProfileLabel,
    doviBuildCapability: doviBuildCapability,
    doviP5MitigationTier: doviP5MitigationTier,
    doviP5FixOutcome: doviP5FixOutcome,
    routingDecision: routingDecision,
    isExperimentalCompatibilityAttempt: isExperimentalCompatibilityAttempt,
  );

  if (isDv) {
    badges.add(
      const FiraMediaFormatBadge(
        label: 'Dolby Vision',
        tone: FiraFormatBadgeTone.dolbyVision,
        icon: Icons.hd_rounded,
      ),
    );
    if (dvProfileLabel != null) {
      badges.add(
        FiraMediaFormatBadge(
          label: dvProfileLabel,
          tone: FiraFormatBadgeTone.dolbyVision,
        ),
      );
    }
    if (outputPath != null) {
      final isPlatformNativeBadge =
          outputPath == 'Native DV' ||
          outputPath == kDoviP5BadgePlatformNative;
      final isNeutralOutputBadge =
          outputPath == 'Tone-Mapped SDR' ||
          outputPath.startsWith('Unverified') ||
          outputPath.startsWith('Experimental') ||
          outputPath.contains('unverified');
      badges.add(
        FiraMediaFormatBadge(
          label: outputPath,
          tone: isPlatformNativeBadge
              ? FiraFormatBadgeTone.dolbyVision
              : (isNeutralOutputBadge
                    ? FiraFormatBadgeTone.neutral
                    : FiraFormatBadgeTone.hdr),
        ),
      );
    }
  } else if (gamma.contains('hlg') || gamma.contains('arib-std-b67')) {
    badges.add(
      const FiraMediaFormatBadge(
        label: 'HLG HDR',
        tone: FiraFormatBadgeTone.hdr,
      ),
    );
    if (outputPath != null) {
      badges.add(
        FiraMediaFormatBadge(
          label: outputPath,
          tone: outputPath == 'Tone-Mapped SDR'
              ? FiraFormatBadgeTone.neutral
              : FiraFormatBadgeTone.hdr,
        ),
      );
    }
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
    if (outputPath != null && outputPath != 'HDR10') {
      badges.add(
        FiraMediaFormatBadge(
          label: outputPath,
          tone: outputPath == 'Tone-Mapped SDR'
              ? FiraFormatBadgeTone.neutral
              : FiraFormatBadgeTone.hdr,
        ),
      );
    }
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
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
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
                child: RepaintBoundary(
                  child: Align(
                    alignment: Alignment.topRight,
                    child: AnimatedOpacity(
                      key: const Key('startup_format_badges_overlay'),
                      opacity: visible ? 1.0 : 0.0,
                      duration: disableAnimations
                          ? Duration.zero
                          : FiraDurations.normal,
                      curve: FiraSprings.fastEffectsCurve,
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
    this.doviBuildCapability,
    this.doviP5MitigationTier,
    this.doviP5FixOutcome,
    this.routingDecision,
    this.isExperimentalCompatibilityAttempt,
  });

  final ValueListenable<FiraLivePlaybackTelemetry> telemetryListenable;
  final int? videoWidth;
  final int? videoHeight;
  final VideoParams videoParams;
  final Track activeTrack;
  final MpvDoviBuildCapability? doviBuildCapability;
  final DoviP5MitigationTier? doviP5MitigationTier;
  final DoviP5FixOutcome? doviP5FixOutcome;
  final FiraPlaybackRoutingDecision? routingDecision;
  final bool? isExperimentalCompatibilityAttempt;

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
          doviBuildCapability: doviBuildCapability,
          doviP5MitigationTier: doviP5MitigationTier,
          doviP5FixOutcome: doviP5FixOutcome,
          routingDecision: routingDecision,
          isExperimentalCompatibilityAttempt:
              isExperimentalCompatibilityAttempt,
        );
        for (final fb in formatBadges) {
          if (fb.tone == FiraFormatBadgeTone.dolbyVision ||
              fb.tone == FiraFormatBadgeTone.hdr ||
              fb.tone == FiraFormatBadgeTone.audioImmersive ||
              fb.label == 'Tone-Mapped SDR' ||
              fb.label.startsWith('Unverified') ||
              fb.label.startsWith('Experimental') ||
              fb.label.contains('libdovi')) {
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
    final fg = Colors.white.withValues(alpha: compact ? 0.90 : 0.94);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 7 : 10,
        vertical: compact ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: FiraPalette.oledBackground.withValues(alpha: compact ? 0.38 : 0.80),
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        border: Border.all(
          color: Colors.white.withValues(alpha: compact ? 0.16 : 0.22),
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compact && badge.icon != null) ...[
            Icon(badge.icon, size: 13, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            badge.label,
            style: TextStyle(
              color: fg,
              fontSize: compact ? 10.5 : 11.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Categorized playback failure classification for the error recovery card.
enum PlaybackErrorCategory {
  network,
  decoder,
  notFound,
  permission,
  generic,
}

/// Classifies raw libmpv / Media3 error strings into actionable UX categories.
PlaybackErrorCategory classifyPlaybackError(String rawError) {
  final s = rawError.toLowerCase();
  if (s.contains('401') ||
      s.contains('403') ||
      s.contains('unauthorized') ||
      s.contains('forbidden') ||
      s.contains('permission denied') ||
      s.contains('access denied')) {
    return PlaybackErrorCategory.permission;
  }
  if (s.contains('404') ||
      s.contains('not found') ||
      s.contains('no such file') ||
      s.contains('does not exist')) {
    return PlaybackErrorCategory.notFound;
  }
  if (s.contains('codec') ||
      s.contains('hwdec') ||
      s.contains('mediacodec') ||
      s.contains('d3d11') ||
      s.contains('vulkan') ||
      s.contains('decode') ||
      s.contains('unsupported format') ||
      s.contains('failed to initialize video')) {
    return PlaybackErrorCategory.decoder;
  }
  if (s.contains('timeout') ||
      s.contains('timed out') ||
      s.contains('connection') ||
      s.contains('network') ||
      s.contains('http') ||
      s.contains('eof') ||
      s.contains('dns') ||
      s.contains('socket') ||
      s.contains('tls') ||
      s.contains('ssl')) {
    return PlaybackErrorCategory.network;
  }
  return PlaybackErrorCategory.generic;
}

/// Pure 2-second TV double-Back exit guard state machine.
class TvDoubleBackGuard {
  TvDoubleBackGuard({this.window = const Duration(seconds: 2)});

  final Duration window;
  DateTime? _lastBackAt;

  /// Records a Back press at [now] and returns `true` if exit should proceed
  /// (second Back within [window]), or `false` if a toast should be shown first.
  bool handleBackPress(DateTime now) {
    final prev = _lastBackAt;
    if (prev != null && !now.isBefore(prev) && now.difference(prev) <= window) {
      _lastBackAt = null;
      return true;
    }
    _lastBackAt = now;
    return false;
  }

  void reset() => _lastBackAt = null;
}

/// DPAD-focusable categorized playback error recovery card with Retry,
/// Switch to SW Decode (`hwdec=no`), Exit, and Dismiss actions.
class PlayerErrorRecoveryOverlay extends StatelessWidget {
  const PlayerErrorRecoveryOverlay({
    super.key,
    required this.errorListenable,
    required this.topPad,
    required this.onRetry,
    required this.onSwitchSwDecode,
    required this.onDismiss,
    required this.onExit,
  });

  final ValueListenable<String?> errorListenable;
  final double topPad;
  final VoidCallback onRetry;
  final VoidCallback onSwitchSwDecode;
  final VoidCallback onDismiss;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';

    final (String retryLabel, String swLabel) = switch (locale.languageCode) {
      'zh' when isHant => ('重試', '切換軟解'),
      'zh' => ('重试', '切换软解'),
      'ja' => ('再試行', 'ソフトウェアデコード'),
      _ => ('Retry', 'Switch to SW Decode'),
    };

    (IconData, String) categoryMeta(PlaybackErrorCategory cat) => switch (cat) {
      PlaybackErrorCategory.network => (
        Icons.wifi_off_rounded,
        switch (locale.languageCode) {
          'zh' when isHant => '網路串流中斷',
          'zh' => '网络串流中断',
          'ja' => 'ネットワーク接続エラー',
          _ => 'Network Stream Interrupted',
        },
      ),
      PlaybackErrorCategory.decoder => (
        Icons.memory_rounded,
        switch (locale.languageCode) {
          'zh' when isHant => '硬體解碼失敗',
          'zh' => '硬件解码失败',
          'ja' => 'ハードウェアデコードエラー',
          _ => 'Hardware Decoder Error',
        },
      ),
      PlaybackErrorCategory.notFound => (
        Icons.broken_image_outlined,
        switch (locale.languageCode) {
          'zh' when isHant => '找不到媒體檔案或連結已失效',
          'zh' => '未找到媒体文件或链接已失效',
          'ja' => 'メディアが見つかりません',
          _ => 'Media Not Found or Link Expired',
        },
      ),
      PlaybackErrorCategory.permission => (
        Icons.lock_outline_rounded,
        switch (locale.languageCode) {
          'zh' when isHant => '存取權限遭拒',
          'zh' => '访问权限被拒绝',
          'ja' => 'アクセス権限エラー',
          _ => 'Access Denied',
        },
      ),
      PlaybackErrorCategory.generic => (
        Icons.error_outline_rounded,
        switch (locale.languageCode) {
          'zh' when isHant => '播放發生錯誤',
          'zh' => '播放发生错误',
          'ja' => '再生エラー',
          _ => 'Playback Error',
        },
      ),
    };

    return ValueListenableBuilder<String?>(
      valueListenable: errorListenable,
      builder: (_, error, _) {
        if (error == null) return const SizedBox.shrink();
        final category = classifyPlaybackError(error);
        final (icon, categoryTitle) = categoryMeta(category);
        final accent = category == PlaybackErrorCategory.decoder
            ? FiraPalette.darkCinemaCyan
            : FiraPalette.darkAccent;
        return Positioned(
          left: FiraSpacing.lg,
          right: FiraSpacing.lg,
          top: topPad + 72,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: RepaintBoundary(
                child: FocusTraversalGroup(
                  child: FiraGlassSurface(
                    key: const Key('player_error_banner'),
                    tier: FiraGlassTier.panel,
                    enableDesktopBlur: true,
                    showSpecularRim: true,
                    showShadow: true,
                    tintColor: FiraPalette.darkSurfaceElevated,
                    opacity: 0.92,
                    borderRadius: BorderRadius.circular(FiraRadius.card),
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.control,
                                  ),
                                  border: Border.all(
                                    color: accent.withValues(alpha: 0.32),
                                    width: 0.8,
                                  ),
                                ),
                                child: Icon(icon, color: accent, size: 19),
                              ),
                              const SizedBox(width: FiraSpacing.sm),
                              Expanded(
                                child: Text(
                                  categoryTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              IconButton(
                                key: const Key('player_error_dismiss_btn'),
                                constraints: const BoxConstraints(
                                  minWidth: FiraSizes.touchTargetMin,
                                  minHeight: FiraSizes.touchTargetMin,
                                ),
                                onPressed: onDismiss,
                                icon: const Icon(
                                  Icons.close_rounded,
                                  color: Colors.white70,
                                  size: 19,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: FiraSpacing.xs),
                          Text(
                            l10n.playerPlaybackError(error),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12.5,
                              height: 1.38,
                            ),
                          ),
                          const SizedBox(height: FiraSpacing.md),
                          Wrap(
                            spacing: FiraSpacing.xs + 2,
                            runSpacing: FiraSpacing.xs + 2,
                            children: [
                              FilledButton.tonalIcon(
                                key: const Key('player_error_retry_btn'),
                                autofocus: true,
                                onPressed: onRetry,
                                icon: const Icon(Icons.refresh_rounded, size: 16),
                                label: Text(retryLabel),
                              ),
                              OutlinedButton.icon(
                                key: const Key('player_error_sw_decode_btn'),
                                onPressed: onSwitchSwDecode,
                                icon: const Icon(Icons.memory_rounded, size: 16),
                                label: Text(swLabel),
                              ),
                              TextButton(
                                key: const Key('player_error_exit_btn'),
                                onPressed: onExit,
                                child: Text(l10n.playerErrorExit),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// DPAD-focusable post-playback completion overlay (**Replay** / **Exit**)
/// shown when playback ends with no queued next episode.
class PlayerEndOverlay extends StatelessWidget {
  const PlayerEndOverlay({
    super.key,
    required this.visibleListenable,
    required this.title,
    required this.onReplay,
    required this.onExit,
  });

  final ValueListenable<bool> visibleListenable;
  final String title;
  final VoidCallback onReplay;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    final (String heading, String replayLabel, String exitLabel) =
        switch (locale.languageCode) {
          'zh' when isHant => ('播放完畢', '重新播放', '退出播放'),
          'zh' => ('播放完毕', '重新播放', '退出播放'),
          'ja' => ('再生完了', 'もう一度再生', '終了'),
          _ => ('Playback Finished', 'Replay', 'Exit'),
        };

    return ValueListenableBuilder<bool>(
      valueListenable: visibleListenable,
      builder: (_, visible, _) {
        if (!visible) return const SizedBox.shrink();
        return Positioned.fill(
          child: ColoredBox(
            key: const Key('player_end_overlay'),
            color: FiraPalette.oledBackground.withValues(alpha: 0.78),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.lg),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: RepaintBoundary(
                    child: FocusTraversalGroup(
                      child: FiraGlassSurface(
                        tier: FiraGlassTier.panel,
                        enableDesktopBlur: true,
                        showSpecularRim: true,
                        showShadow: true,
                        tintColor: FiraPalette.darkSurfaceElevated,
                        opacity: 0.90,
                        borderRadius: BorderRadius.circular(FiraRadius.xl - 4),
                        padding: const EdgeInsets.all(FiraSpacing.xl),
                        child: Material(
                          type: MaterialType.transparency,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 56,
                                height: 56,
                                decoration: BoxDecoration(
                                  color: FiraPalette.darkFlameGold.withValues(
                                    alpha: 0.14,
                                  ),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: FiraPalette.darkFlameGold.withValues(
                                      alpha: 0.34,
                                    ),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.check_circle_outline_rounded,
                                  color: FiraPalette.darkFlameGold,
                                  size: 30,
                                ),
                              ),
                              const SizedBox(height: FiraSpacing.md),
                              Text(
                                heading,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (title.trim().isNotEmpty) ...[
                                const SizedBox(height: FiraSpacing.xs),
                                Text(
                                  title,
                                  maxLines: 2,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 13.5,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                              const SizedBox(height: FiraSpacing.lg),
                              Wrap(
                                spacing: FiraSpacing.md,
                                runSpacing: FiraSpacing.sm,
                                alignment: WrapAlignment.center,
                                children: [
                                  FilledButton.icon(
                                    key: const Key('player_end_replay_btn'),
                                    autofocus: true,
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(124, 44),
                                    ),
                                    onPressed: onReplay,
                                    icon: const Icon(
                                      Icons.replay_rounded,
                                      size: 18,
                                    ),
                                    label: Text(replayLabel),
                                  ),
                                  OutlinedButton.icon(
                                    key: const Key('player_end_exit_btn'),
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(112, 44),
                                    ),
                                    onPressed: onExit,
                                    icon: const Icon(
                                      Icons.exit_to_app_rounded,
                                      size: 18,
                                    ),
                                    label: Text(exitLabel),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
