// 影院播放器实时媒体信息 HUD、手势反馈胶囊与屏幕锁解锁悬浮组件。

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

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

/// 影院播放器实时媒体信息 HUD 玻璃态浮窗。
///
/// 展示传输链路（127.0.0.1 Range Proxy / Local Direct）、容器与体积、视频实时分辨率
/// 与色彩参数、当前音轨与字幕轨、倍速、音量、缓冲进度与当前时间轴。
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
  final double speed;
  final double volume;
  final Duration position;
  final Duration duration;
  final Duration buffer;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final w = videoWidth ?? videoParams?.w ?? activeTrack.video.w;
    final h = videoHeight ?? videoParams?.h ?? activeTrack.video.h;
    final resolution = (w != null && h != null && w > 0 && h > 0)
        ? '$w×$h'
        : '--';

    final videoDetails = <String>[
      resolution,
      if (activeTrack.video.codec != null &&
          activeTrack.video.codec!.isNotEmpty)
        activeTrack.video.codec!.toUpperCase(),
      if (activeTrack.video.fps != null && activeTrack.video.fps! > 0)
        '${activeTrack.video.fps!.toStringAsFixed(2)} fps',
      if (videoParams?.pixelformat != null &&
          videoParams!.pixelformat!.isNotEmpty)
        videoParams!.pixelformat!,
    ];

    final colorParts = <String>[
      if (videoParams?.primaries != null && videoParams!.primaries!.isNotEmpty)
        videoParams!.primaries!,
      if (videoParams?.gamma != null && videoParams!.gamma!.isNotEmpty)
        videoParams!.gamma!,
    ];

    final audioTrack = activeTrack.audio;
    final audioSummary = _describeTrack(
      id: audioTrack.id,
      codec: audioTrack.codec,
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
    final bufferSummary = bufferAhead > Duration.zero
        ? '${formatPlayerDuration(buffer)} (+${bufferAhead.inSeconds}s)'
        : formatPlayerDuration(buffer);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 344),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xD90E0B12),
          borderRadius: BorderRadius.circular(FiraRadius.md),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x88000000),
              blurRadius: 16,
              offset: Offset(0, 8),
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
                    color: FiraPalette.darkCinemaCyan,
                  ),
                  const SizedBox(width: FiraSpacing.xs + 2),
                  Expanded(
                    child: Text(
                      zh ? '媒体实时统计 HUD' : 'Media Stats HUD',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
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
                  TechBadge(
                    label: viaProxy ? '127.0.0.1 Range Proxy' : 'Local Direct',
                    tone: viaProxy ? TechBadgeTone.cyan : TechBadgeTone.gold,
                  ),
                  if (container.trim().isNotEmpty)
                    TechBadge(
                      label: container.trim().toUpperCase(),
                      tone: TechBadgeTone.neutral,
                    ),
                  if (fileSizeBytes > 0)
                    TechBadge(
                      label: formatPlayerBytes(fileSizeBytes),
                      tone: TechBadgeTone.neutral,
                    ),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              _HudMetricRow(
                label: zh ? '视频' : 'Video',
                value: videoDetails.join(' · '),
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
    final accent = accentColor ?? FiraPalette.darkAccent;
    final hasProgress = progress != null;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xDE120F15),
        borderRadius: BorderRadius.circular(
          hasProgress ? FiraRadius.lg : FiraRadius.pill,
        ),
        border: Border.all(color: accent.withValues(alpha: 0.55), width: 1),
        boxShadow: const [
          BoxShadow(
            color: Color(0x88000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? FiraSpacing.md : FiraSpacing.lg,
          vertical: compact ? FiraSpacing.xs + 2 : FiraSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: compact ? 16 : 20, color: accent),
                const SizedBox(width: FiraSpacing.sm),
                Text(
                  label,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: compact ? 13 : 15,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(width: FiraSpacing.sm),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      color: accent,
                      fontSize: compact ? 12 : 13.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
            if (hasProgress) ...[
              const SizedBox(height: FiraSpacing.sm),
              SizedBox(
                width: 148,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(FiraRadius.pill),
                  child: LinearProgressIndicator(
                    value: progress!.clamp(0.0, 1.0),
                    minHeight: 4,
                    backgroundColor: Colors.white24,
                    valueColor: AlwaysStoppedAnimation(accent),
                  ),
                ),
              ),
            ],
          ],
        ),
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
      color: const Color(0xDE120F15),
      shape: StadiumBorder(
        side: BorderSide(
          color: FiraPalette.darkFlameGold.withValues(alpha: 0.65),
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
                color: FiraPalette.darkFlameGold,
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
