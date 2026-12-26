// 影院播放器实时媒体信息 HUD、手势反馈胶囊与屏幕锁解锁悬浮组件。

import 'package:flutter/gestures.dart' show PointerDeviceKind, PointerScrollEvent;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../theme/theme.dart';
import 'player_dv_badges.dart';
import 'player_engine.dart';
import 'player_platform_session.dart';

/// 格式化播放器时间轴为 `MM:SS` 或 `H:MM:SS`。
String formatPlayerDuration(Duration d) {
  final totalSec = d.inSeconds.clamp(0, 86400 * 10);
  final h = totalSec ~/ 3600;
  final m = (totalSec % 3600) ~/ 60;
  final s = totalSec % 60;
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// 格式化带正负号的快进/快退差值（如 `+00:42` / `-00:15`）。
String formatSignedDuration(Duration delta) {
  final sign = delta.isNegative ? '-' : '+';
  return '$sign${formatPlayerDuration(delta.abs())}';
}

/// 格式化播放器剩余时间（如 `-48:15` / `-1:02:10`，Infuse/IINA 风格）。
String formatPlayerRemainingDuration(Duration position, Duration duration) {
  final remaining = duration > position ? duration - position : Duration.zero;
  return '-${formatPlayerDuration(remaining)}';
}

/// 格式化媒体文件大小。
String formatPlayerBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
  return '$bytes B';
}

/// 格式化码率（Mbps / Kbps）。
String formatBitrateBps(double bps) {
  if (bps >= 1000 * 1000) {
    return '${(bps / (1000 * 1000)).toStringAsFixed(1)} Mbps';
  }
  if (bps >= 1000) {
    return '${(bps / 1000).toStringAsFixed(0)} Kbps';
  }
  return '${bps.round()} bps';
}

/// 格式化缓冲读取速率（MB/s / KB/s）。
String formatTransferBytesPerSec(double bytesPerSec) {
  if (bytesPerSec >= 1024 * 1024) {
    return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  if (bytesPerSec >= 1024) {
    return '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
  }
  return '${bytesPerSec.round()} B/s';
}

/// 影院播放器实时媒体信息 HUD 玻璃态浮窗。
///
/// 展示传输链路（127.0.0.1 Range Proxy / Local Direct）、硬件解码器状态、容器与体积、
/// 视频实时分辨率、色彩/HDR、帧率与丢帧、码率、缓冲速率、音字幕轨与时间轴。
class VideoPlayerStatsHud extends StatelessWidget {
  const VideoPlayerStatsHud({
    super.key,
    required this.viaProxy,
    required this.container,
    required this.fileSizeBytes,
    this.videoWidth,
    this.videoHeight,
    this.videoParams,
    this.activeTrack = const Track(),
    this.telemetry,
    this.afrStatus,
    required this.speed,
    required this.volume,
    required this.position,
    required this.duration,
    required this.buffer,
    this.onClose,
  });

  final bool viaProxy;
  final String container;
  final int fileSizeBytes;
  final int? videoWidth;
  final int? videoHeight;
  final VideoParams? videoParams;
  final Track activeTrack;
  final FiraLivePlaybackTelemetry? telemetry;
  final FiraAfrStatus? afrStatus;
  final double speed;
  final double volume;
  final Duration position;
  final Duration duration;
  final Duration buffer;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final w =
        videoWidth ??
        videoParams?.w ??
        telemetry?.videoWidth ??
        activeTrack.video.w;
    final h =
        videoHeight ??
        videoParams?.h ??
        telemetry?.videoHeight ??
        activeTrack.video.h;
    final resolution = (w != null && h != null && w > 0 && h > 0)
        ? '$w×$h'
        : '--';

    final liveFps = telemetry?.actualFps ?? activeTrack.video.fps;
    final codecLabel = (activeTrack.video.codec?.isNotEmpty ?? false)
        ? activeTrack.video.codec!.toUpperCase()
        : (telemetry?.videoCodec?.isNotEmpty ?? false)
        ? telemetry!.videoCodec!.toUpperCase()
        : null;

    final videoDetails = <String>[
      resolution,
      ?codecLabel,
      if (liveFps != null && liveFps > 0) '${liveFps.toStringAsFixed(2)} fps',
      if (videoParams?.pixelformat != null &&
          videoParams!.pixelformat!.isNotEmpty)
        videoParams!.pixelformat!,
    ];

    final dvProfile = telemetry == null
        ? null
        : parseDolbyVisionProfileLabel(
            dolbyVisionProfile: telemetry!.dolbyVisionProfile,
            videoCodec: telemetry!.videoCodec ?? activeTrack.video.codec,
            videoCodecDesc: telemetry!.videoCodecDesc,
            videoTitle: activeTrack.video.title,
            colorMatrix: telemetry!.colorMatrix ?? videoParams?.colormatrix,
            videoGamma: telemetry!.videoGamma ?? videoParams?.gamma,
          );
    final outputPath = telemetry == null
        ? null
        : resolveVideoOutputPathBadge(
            telemetry: telemetry!,
            videoParams: videoParams ?? const VideoParams(),
            activeTrack: activeTrack,
            dvProfileLabel: dvProfile,
          );

    final colorParts = <String>[
      if (dvProfile != null) 'DV $dvProfile',
      ?outputPath,
      if (videoParams?.primaries != null && videoParams!.primaries!.isNotEmpty)
        videoParams!.primaries!,
      if (videoParams?.gamma != null && videoParams!.gamma!.isNotEmpty)
        videoParams!.gamma!,
      if (telemetry?.colorMatrix != null && telemetry!.colorMatrix!.isNotEmpty)
        telemetry!.colorMatrix!,
      if (telemetry?.hdrPeak != null && telemetry!.hdrPeak! > 1.05)
        'peak ${telemetry!.hdrPeak!.toStringAsFixed(1)}×',
    ];

    final decodeParts = <String>[
      if (telemetry != null)
        telemetry!.isHardwareDecoding
            ? 'HW (${telemetry!.hwdecCurrent})'
            : (zh ? 'SW 软件解码' : 'SW Software'),
      if (telemetry?.voCurrent != null) 'VO ${telemetry!.voCurrent}',
      if (telemetry != null)
        '${zh ? '丢帧' : 'Drop'} ${telemetry!.droppedFrames}',
      if (telemetry?.videoBitrateBps != null && telemetry!.videoBitrateBps! > 0)
        formatBitrateBps(telemetry!.videoBitrateBps!),
    ];

    final audioTrack = activeTrack.audio;
    final audioSummary = _describeTrack(
      id: audioTrack.id,
      codec: (audioTrack.codec?.isNotEmpty ?? false)
          ? audioTrack.codec
          : telemetry?.audioCodec,
      language: audioTrack.language,
      title: audioTrack.title,
      extra: audioTrack.channels,
      zh: zh,
    );

    final subTrack = activeTrack.subtitle;
    final subSummary = _describeTrack(
      id: subTrack.id,
      codec: subTrack.codec,
      language: subTrack.language,
      title: subTrack.title,
      zh: zh,
    );

    final bufferAhead = buffer > position ? buffer - position : Duration.zero;
    final cacheSpeedStr =
        telemetry?.cacheSpeedBps != null && telemetry!.cacheSpeedBps! > 0
        ? ' · ${formatTransferBytesPerSec(telemetry!.cacheSpeedBps!)}'
        : '';
    final bufferSummary = bufferAhead > Duration.zero
        ? '${formatPlayerDuration(buffer)} (+${bufferAhead.inSeconds}s)$cacheSpeedStr'
        : '${formatPlayerDuration(buffer)}$cacheSpeedStr';

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 344),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: FiraPalette.darkSurfaceElevated.withValues(alpha: 0.90),
          borderRadius: BorderRadius.circular(FiraRadius.card),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          boxShadow: [
            BoxShadow(
              color: FiraPalette.oledBackground.withValues(alpha: 0.50),
              blurRadius: 14,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.query_stats_rounded,
                    size: 16,
                    color: Colors.white70,
                  ),
                  const SizedBox(width: FiraSpacing.xs + 2),
                  Expanded(
                    child: Text(
                      zh ? '媒体实时统计 HUD' : 'Media Stats HUD',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                  if (onClose != null)
                    InkWell(
                      onTap: onClose,
                      borderRadius: BorderRadius.circular(FiraRadius.pill),
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              Wrap(
                spacing: FiraSpacing.xs + 2,
                runSpacing: FiraSpacing.xs,
                children: [
                  FiraMetaTag(
                    label: viaProxy ? '127.0.0.1 Range Proxy' : 'Local Direct',
                  ),
                  if (telemetry != null)
                    FiraMetaTag(
                      label: telemetry!.isHardwareDecoding
                          ? 'HW ${telemetry!.hwdecCurrent!.toUpperCase()}'
                          : 'SW DECODE',
                    ),
                  if (container.trim().isNotEmpty)
                    FiraMetaTag(label: container.trim().toUpperCase()),
                  if (fileSizeBytes > 0)
                    FiraMetaTag(label: formatPlayerBytes(fileSizeBytes)),
                  if (dvProfile != null)
                    FiraMetaTag(label: 'DV $dvProfile'),
                  if (outputPath != null)
                    FiraMetaTag(label: outputPath),
                  if (afrStatus?.badgeLabel != null)
                    FiraMetaTag(label: afrStatus!.badgeLabel!),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              _HudMetricRow(
                label: zh ? '视频' : 'Video',
                value: videoDetails.join(' · '),
              ),
              if (afrStatus?.hudLabel != null)
                _HudMetricRow(
                  label: 'AFR',
                  value: afrStatus!.hudLabel!,
                ),
              if (decodeParts.isNotEmpty)
                _HudMetricRow(
                  label: zh ? '解码' : 'Decode',
                  value: decodeParts.join(' · '),
                ),
              if (colorParts.isNotEmpty)
                _HudMetricRow(
                  label: zh ? '色彩' : 'Color',
                  value: colorParts.join(' / '),
                ),
              _HudMetricRow(
                label: zh ? '音轨' : 'Audio',
                value: audioSummary,
              ),
              _HudMetricRow(
                label: zh ? '字幕' : 'Sub',
                value: subSummary,
              ),
              _HudMetricRow(
                label: zh ? '播放' : 'Rate',
                value:
                    '${_formatSpeed(speed)}× · ${zh ? '音量' : 'Vol'} ${volume.round()}%',
              ),
              _HudMetricRow(
                label: zh ? '缓冲' : 'Buffer',
                value: bufferSummary,
              ),
              _HudMetricRow(
                label: zh ? '进度' : 'Time',
                value:
                    '${formatPlayerDuration(position)} / ${formatPlayerDuration(duration)}',
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _describeTrack({
    required String id,
    String? codec,
    String? language,
    String? title,
    String? extra,
    required bool zh,
  }) {
    if (id == 'no') return zh ? '关闭' : 'Off';
    final parts = <String>[
      if (codec != null && codec.isNotEmpty) codec.toUpperCase(),
      if (extra != null && extra.isNotEmpty) extra,
      if (language != null && language.isNotEmpty) language.toUpperCase(),
      if (title != null && title.isNotEmpty) title,
    ];
    if (parts.isEmpty) {
      return id == 'auto' ? (zh ? '自动' : 'Auto') : '#$id';
    }
    return parts.join(' · ');
  }

  String _formatSpeed(double value) =>
      value == value.roundToDouble() ? value.toStringAsFixed(1) : '$value';
}

class _HudMetricRow extends StatelessWidget {
  const _HudMetricRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 52,
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.white60,
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 播放器中央/顶部手势反馈胶囊（亮度、音量、拖拽进度预览、双击快进退、长按倍速）。
class GestureOverlayPill extends StatelessWidget {
  const GestureOverlayPill({
    super.key,
    required this.icon,
    required this.label,
    this.subtitle,
    this.progress,
    this.accentColor,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final double? progress;
  final Color? accentColor;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final accent = accentColor ?? FiraPalette.cinemaWhiteButton;
    final hasProgress = progress != null;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final radius = BorderRadius.circular(
      hasProgress ? FiraRadius.lg : FiraRadius.pill,
    );

    return FiraGlassSurface(
      tier: hasProgress ? FiraGlassTier.bar : FiraGlassTier.pill,
      enableDesktopBlur: true,
      showSpecularRim: true,
      showShadow: true,
      tintColor: FiraPalette.darkSurfaceElevated,
      opacity: 0.84,
      borderRadius: radius,
      padding: EdgeInsets.symmetric(
        horizontal: compact ? FiraSpacing.md : FiraSpacing.lg,
        vertical: compact ? FiraSpacing.xs + 3 : FiraSpacing.md - 1,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: compact ? 22 : 28,
                height: compact ? 22 : 28,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: compact ? 14 : 17, color: accent),
              ),
              const SizedBox(width: FiraSpacing.sm),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: compact ? 13 : 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.1,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(width: FiraSpacing.sm),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                    border: Border.all(
                      color: accent.withValues(alpha: 0.32),
                      width: 0.65,
                    ),
                  ),
                  child: Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: accent,
                      fontSize: compact ? 11.5 : 12.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (hasProgress) ...[
            const SizedBox(height: FiraSpacing.sm + 1),
            SizedBox(
              width: compact ? 132 : 164,
              height: 5.5,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.pill),
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: progress!.clamp(0.0, 1.0)),
                  duration: disableAnimations
                      ? Duration.zero
                      : FiraDurations.micro,
                  curve: FiraCurves.standard,
                  builder: (_, animatedValue, _) => LinearProgressIndicator(
                    value: animatedValue,
                    minHeight: 5.5,
                    backgroundColor: Colors.white.withValues(alpha: 0.18),
                    valueColor: AlwaysStoppedAnimation<Color>(accent),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 锁屏状态侧边解锁悬浮按钮。
class ScreenUnlockPill extends StatelessWidget {
  const ScreenUnlockPill({
    super.key,
    required this.onUnlock,
  });

  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    return Material(
      color: FiraPalette.darkSurface.withValues(alpha: 0.87),
      shape: StadiumBorder(
        side: BorderSide(
          color: Colors.white.withValues(alpha: 0.22),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onUnlock,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.md,
            vertical: FiraSpacing.sm,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.lock_open_rounded,
                size: 18,
                color: Colors.white,
              ),
              const SizedBox(width: FiraSpacing.xs + 2),
              Text(
                zh ? '点击解锁' : 'Unlock',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 播放器触摸拖拽手势类型。
enum FiraDragGestureMode { none, brightness, volume, seek, zoom }

/// 播放器中央短时反馈提示数据。
class FiraTransientFeedback {
  const FiraTransientFeedback({
    required this.icon,
    required this.label,
    this.subtitle,
    this.progress,
    this.accentColor,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final double? progress;
  final Color? accentColor;
}

/// 构建当前手势拖拽或短时操作的中央胶囊反馈组件。
Widget? buildPlayerCenterFeedbackPill({
  required FiraDragGestureMode dragMode,
  required double brightness,
  required double volume,
  required Duration seekOrigin,
  Duration? scrubPreviewPos,
  double zoomScale = 1.0,
  FiraTransientFeedback? transientFeedback,
}) {
  if (dragMode == FiraDragGestureMode.zoom) {
    return GestureOverlayPill(
      key: const ValueKey('gesture_hud_zoom'),
      icon: Icons.pinch_rounded,
      label: '${(zoomScale * 100).round()}%',
      progress: ((zoomScale - 0.5) / 2.5).clamp(0.0, 1.0),
      accentColor: FiraPalette.cinemaWhiteButton,
    );
  }
  if (dragMode == FiraDragGestureMode.brightness) {
    final icon = brightness < 0.35
        ? Icons.brightness_low_rounded
        : (brightness < 0.72
            ? Icons.brightness_medium_rounded
            : Icons.wb_sunny_rounded);
    return GestureOverlayPill(
      key: const ValueKey('gesture_hud_brightness'),
      icon: icon,
      label: '${(brightness * 100).round()}%',
      progress: brightness,
      accentColor: FiraPalette.darkFlameGold,
    );
  }
  if (dragMode == FiraDragGestureMode.volume) {
    final icon = volume <= 0
        ? Icons.volume_off_rounded
        : (volume < 50
            ? Icons.volume_down_rounded
            : Icons.volume_up_rounded);
    final boosted = volume > 100.5;
    return GestureOverlayPill(
      key: const ValueKey('gesture_hud_volume'),
      icon: icon,
      label: '${volume.round()}%',
      progress: (volume / (boosted ? 200.0 : 100.0)).clamp(0.0, 1.0),
      accentColor: volume <= 0
          ? FiraPalette.darkOnSurfaceVariant
          : (boosted ? FiraPalette.darkFlameGold : FiraPalette.darkCinemaCyan),
    );
  }
  if (dragMode == FiraDragGestureMode.seek && scrubPreviewPos != null) {
    final delta = scrubPreviewPos - seekOrigin;
    return GestureOverlayPill(
      key: const ValueKey('gesture_hud_seek'),
      icon: delta.isNegative
          ? Icons.fast_rewind_rounded
          : Icons.fast_forward_rounded,
      label: formatPlayerDuration(scrubPreviewPos),
      subtitle: formatSignedDuration(delta),
      accentColor: FiraPalette.darkAccent,
    );
  }
  if (transientFeedback case final fb?) {
    return GestureOverlayPill(
      key: ValueKey('gesture_hud_transient_${fb.label}'),
      icon: fb.icon,
      label: fb.label,
      subtitle: fb.subtitle,
      progress: fb.progress,
      accentColor: fb.accentColor,
    );
  }
  return null;
}

/// 播放器手势交互层（鼠标滚轮调音、桌面双击全屏、触控双击快进/快退/暂停、长按倍速、左右滑进度、上下滑亮度/音量）。
class VideoPlayerGestureLayer extends StatefulWidget {
  const VideoPlayerGestureLayer({
    super.key,
    this.locked = false,
    this.gesturesDisabled = false,
    required this.volume,
    required this.brightness,
    this.volumeVN,
    this.brightnessVN,
    required this.speed,
    this.zoomScale = 1.0,
    this.doubleTapSeekSec = 10,
    this.holdBoostSpeed = 2.0,
    this.swipeVolumeMax = 150.0,
    required this.positionVN,
    required this.durationVN,
    required this.onHover,
    required this.onTapToggleOsd,
    required this.onRevealLockHint,
    required this.onSeekRelative,
    required this.onSeekCommit,
    required this.onDoubleTapPlayPause,
    this.onMouseWheelVolumeDelta,
    this.onDoubleClickToggleFullscreen,
    this.onZoomChanged,
    this.onZoomEnd,
    required this.onBrightnessChanged,
    required this.onVolumeChanged,
    required this.onDragStateChanged,
    required this.onSpeedBoostChanged,
    required this.child,
  });

  final bool locked;
  final bool gesturesDisabled;
  final double volume;
  final double brightness;
  final ValueNotifier<double>? volumeVN;
  final ValueNotifier<double>? brightnessVN;
  final double speed;
  final double zoomScale;
  final int doubleTapSeekSec;
  final double holdBoostSpeed;
  final double swipeVolumeMax;
  final ValueNotifier<Duration> positionVN;
  final ValueNotifier<Duration> durationVN;
  final VoidCallback onHover;
  final VoidCallback onTapToggleOsd;
  final VoidCallback onRevealLockHint;
  final ValueChanged<Duration> onSeekRelative;
  final ValueChanged<Duration> onSeekCommit;
  final VoidCallback onDoubleTapPlayPause;
  final ValueChanged<double>? onMouseWheelVolumeDelta;
  final VoidCallback? onDoubleClickToggleFullscreen;
  final ValueChanged<double>? onZoomChanged;
  final ValueChanged<double>? onZoomEnd;
  final ValueChanged<double> onBrightnessChanged;
  final ValueChanged<double> onVolumeChanged;
  final void Function(
    FiraDragGestureMode mode,
    Duration seekOrigin,
    Duration? scrubPreview,
  ) onDragStateChanged;
  final void Function(bool active, double rate) onSpeedBoostChanged;
  final Widget child;

  @override
  State<VideoPlayerGestureLayer> createState() =>
      _VideoPlayerGestureLayerState();
}

class _VideoPlayerGestureLayerState extends State<VideoPlayerGestureLayer> {
  Offset? _lastTapDownPos;
  PointerDeviceKind? _lastTapKind;
  FiraDragGestureMode _dragMode = FiraDragGestureMode.none;
  Offset _scaleStartFocal = Offset.zero;
  Duration _seekOrigin = Duration.zero;
  Duration? _scrubPreviewPos;
  double _dragBrightness = 1.0;
  double _dragVolume = 100.0;
  double _pinchStartZoom = 1.0;
  double _currentZoom = 1.0;
  bool _boostActive = false;
  double _speedBeforeBoost = 1.0;

  void _resetDrag() {
    if (_dragMode == FiraDragGestureMode.none && _scrubPreviewPos == null) {
      return;
    }
    _dragMode = FiraDragGestureMode.none;
    _scrubPreviewPos = null;
    widget.onDragStateChanged(_dragMode, _seekOrigin, null);
  }

  void _endSpeedBoost() {
    if (!_boostActive) return;
    _boostActive = false;
    widget.onSpeedBoostChanged(false, _speedBeforeBoost);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.gesturesDisabled) {
      return widget.child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: (signal) {
        if (signal is PointerScrollEvent &&
            !widget.locked &&
            widget.onMouseWheelVolumeDelta != null &&
            signal.scrollDelta.dy != 0) {
          widget.onMouseWheelVolumeDelta!(signal.scrollDelta.dy < 0 ? 5.0 : -5.0);
        }
      },
      child: MouseRegion(
        onHover: (_) => widget.onHover(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            _lastTapDownPos = d.localPosition;
            _lastTapKind = d.kind;
          },
          onDoubleTapDown: (d) {
            _lastTapDownPos = d.localPosition;
            _lastTapKind = d.kind;
          },
          onTap: () => widget.locked
              ? widget.onRevealLockHint()
              : widget.onTapToggleOsd(),
          onDoubleTap: () {
            if (widget.locked) {
              widget.onRevealLockHint();
              return;
            }
            if (_lastTapKind == PointerDeviceKind.mouse &&
                widget.onDoubleClickToggleFullscreen != null) {
              widget.onDoubleClickToggleFullscreen!();
              return;
            }
            final w = MediaQuery.sizeOf(context).width;
            final dx = _lastTapDownPos?.dx ?? (w / 2);
            final stepSec = widget.doubleTapSeekSec.clamp(1, 120);
            if (dx < w * 0.30) {
              widget.onSeekRelative(Duration(seconds: -stepSec));
            } else if (dx > w * 0.70) {
              widget.onSeekRelative(Duration(seconds: stepSec));
            } else {
              widget.onDoubleTapPlayPause();
            }
          },
        onLongPressStart: (_) {
          if (widget.locked) {
            widget.onRevealLockHint();
            return;
          }
          _speedBeforeBoost = widget.speed;
          _boostActive = true;
          final targetBoost = widget.holdBoostSpeed.clamp(1.25, 4.0);
          final effectiveBoost = widget.speed >= targetBoost
              ? (widget.speed + 1.0).clamp(targetBoost, 4.0)
              : targetBoost;
          widget.onSpeedBoostChanged(true, effectiveBoost);
        },
        onLongPressEnd: (_) => _endSpeedBoost(),
        onLongPressCancel: _endSpeedBoost,
        onScaleStart: (d) {
          if (widget.locked) {
            widget.onRevealLockHint();
            return;
          }
          _scaleStartFocal = d.localFocalPoint;
          _dragBrightness = widget.brightnessVN?.value ?? widget.brightness;
          final maxVol = widget.swipeVolumeMax.clamp(100.0, 200.0);
          _dragVolume =
              (widget.volumeVN?.value ?? widget.volume).clamp(0.0, maxVol);
          _pinchStartZoom = widget.zoomScale;
          _currentZoom = widget.zoomScale;
          if (d.pointerCount >= 2 && widget.onZoomChanged != null) {
            _dragMode = FiraDragGestureMode.zoom;
            _scrubPreviewPos = null;
            widget.onDragStateChanged(_dragMode, _seekOrigin, null);
          } else {
            _dragMode = FiraDragGestureMode.none;
          }
        },
        onScaleUpdate: (d) {
          if (widget.locked) return;
          if (d.pointerCount >= 2 && widget.onZoomChanged != null) {
            if (_dragMode != FiraDragGestureMode.zoom) {
              _dragMode = FiraDragGestureMode.zoom;
              _scrubPreviewPos = null;
              _pinchStartZoom = widget.zoomScale;
            }
            _currentZoom = (_pinchStartZoom * d.scale).clamp(0.5, 3.0);
            widget.onZoomChanged!(_currentZoom);
            widget.onDragStateChanged(_dragMode, _seekOrigin, null);
            return;
          }
          if (_dragMode == FiraDragGestureMode.zoom) return;

          if (_dragMode == FiraDragGestureMode.none) {
            final total = d.localFocalPoint - _scaleStartFocal;
            if (total.distance < 3.0) return;
            if (total.dx.abs() > total.dy.abs()) {
              _dragMode = FiraDragGestureMode.seek;
              _seekOrigin = widget.positionVN.value;
              _scrubPreviewPos = _seekOrigin;
            } else {
              _dragMode =
                  _scaleStartFocal.dx < MediaQuery.sizeOf(context).width / 2
                      ? FiraDragGestureMode.brightness
                      : FiraDragGestureMode.volume;
            }
            widget.onDragStateChanged(_dragMode, _seekOrigin, _scrubPreviewPos);
          }

          final delta = d.focalPointDelta;
          if (_dragMode == FiraDragGestureMode.brightness) {
            final h = MediaQuery.sizeOf(context).height.clamp(240.0, 2000.0);
            final step = -delta.dy / (h * 0.65);
            _dragBrightness = (_dragBrightness + step).clamp(0.05, 1.0);
            widget.onBrightnessChanged(_dragBrightness);
          } else if (_dragMode == FiraDragGestureMode.volume) {
            final h = MediaQuery.sizeOf(context).height.clamp(240.0, 2000.0);
            final maxVol = widget.swipeVolumeMax.clamp(100.0, 200.0);
            final step = -delta.dy / (h * 0.65);
            _dragVolume = (_dragVolume + step * maxVol).clamp(0.0, maxVol);
            widget.onVolumeChanged(_dragVolume);
          } else if (_dragMode == FiraDragGestureMode.seek) {
            final w = MediaQuery.sizeOf(context).width.clamp(300.0, 2000.0);
            final deltaMs = (delta.dx / w * 120000).round();
            final dur = widget.durationVN.value;
            final maxPos = dur > Duration.zero ? dur : const Duration(hours: 24);
            final raw =
                (_scrubPreviewPos ?? _seekOrigin) +
                Duration(milliseconds: deltaMs);
            _scrubPreviewPos = raw.isNegative
                ? Duration.zero
                : (raw > maxPos ? maxPos : raw);
            widget.onDragStateChanged(_dragMode, _seekOrigin, _scrubPreviewPos);
          }
        },
        onScaleEnd: (_) {
          if (_dragMode == FiraDragGestureMode.seek &&
              _scrubPreviewPos != null) {
            widget.onSeekCommit(_scrubPreviewPos!);
          } else if (_dragMode == FiraDragGestureMode.zoom) {
            widget.onZoomEnd?.call(_currentZoom);
          }
          _resetDrag();
        },
        child: widget.child,
      ),
      ),
    );
  }
}
