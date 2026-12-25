// 片头/片尾智能跳过胶囊（ENR-08）与下一集倒计时浮窗。
// 支持手动跳过、可选自动跳过倒计时及一键标记当前段落为片头（OP）。
// 全部颜色严格来自 tokens.dart（零硬编码十六进制色值）。

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'player_features.dart';

/// 基于当前播放位置创建用户手动标记的片头区间（默认 90 秒，按总时长裁剪）。
FiraSkipSegment createManualIntroSegment(
  Duration start,
  Duration totalDuration, {
  Duration defaultLength = const Duration(seconds: 90),
}) {
  final safeStart = start.isNegative ? Duration.zero : start;
  var end = safeStart + defaultLength;
  if (totalDuration > safeStart && end > totalDuration) {
    end = totalDuration;
  }
  return FiraSkipSegment(
    kind: FiraSkipSegmentKind.intro,
    title: 'OP (Manual)',
    start: safeStart,
    end: end,
  );
}

/// 浮动「跳过片头 / 跳过片尾」胶囊（兼容旧签名，同时支持自动跳过倒计时与标记按钮）。
class SkipSegmentCapsule extends StatelessWidget {
  const SkipSegmentCapsule({
    super.key,
    required this.segment,
    required this.hasNextEpisode,
    required this.onSkip,
    this.onNextEpisode,
    this.autoSkipSecondsLeft,
    this.onCancelAutoSkip,
  });

  final FiraSkipSegment segment;
  final bool hasNextEpisode;
  final VoidCallback onSkip;
  final VoidCallback? onNextEpisode;
  final int? autoSkipSecondsLeft;
  final VoidCallback? onCancelAutoSkip;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isOutroNext =
        segment.kind == FiraSkipSegmentKind.outro &&
        hasNextEpisode &&
        onNextEpisode != null;
    final baseLabel = isOutroNext
        ? '${l10n.skipOutroButton} · Next'
        : segment.kind == FiraSkipSegmentKind.intro
        ? l10n.skipIntroButton
        : l10n.skipOutroButton;
    final label = autoSkipSecondsLeft != null
        ? '$baseLabel (${autoSkipSecondsLeft}s)'
        : baseLabel;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FiraGlassSurface(
          tier: FiraGlassTier.pill,
          enableDesktopBlur: true,
          showSpecularRim: true,
          showShadow: true,
          tintColor: FiraPalette.darkSurfaceElevated,
          opacity: 0.84,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(FiraRadius.pill),
              onTap: isOutroNext ? onNextEpisode : onSkip,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md + 2,
                  vertical: FiraSpacing.sm + 1,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isOutroNext
                          ? Icons.skip_next_rounded
                          : Icons.fast_forward_rounded,
                      color: FiraPalette.darkAccent,
                      size: 19,
                    ),
                    const SizedBox(width: FiraSpacing.xs + 2),
                    Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (autoSkipSecondsLeft != null && onCancelAutoSkip != null) ...[
          const SizedBox(width: FiraSpacing.xs),
          FiraGlassSurface(
            tier: FiraGlassTier.pill,
            enableDesktopBlur: true,
            showSpecularRim: true,
            showShadow: true,
            tintColor: FiraPalette.darkSurfaceElevated,
            opacity: 0.82,
            child: IconButton(
              tooltip: l10n.serverCancel,
              visualDensity: VisualDensity.compact,
              onPressed: onCancelAutoSkip,
              icon: const Icon(
                Icons.close_rounded,
                size: 18,
                color: Colors.white70,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 智能片头/片尾跳过浮层：自动监测命中段落、可选倒计时自动跳过，并提供一键「标记片头」按钮。
class IntroSkipOverlay extends StatefulWidget {
  const IntroSkipOverlay({
    super.key,
    required this.positionListenable,
    required this.skipSegments,
    required this.hasNextEpisode,
    required this.autoSkipEnabled,
    required this.showMarkIntroAction,
    required this.onSkipTo,
    this.onNextEpisode,
    this.onMarkIntroHere,
    this.autoSkipCountdownSeconds = 3,
  });

  final ValueNotifier<Duration> positionListenable;
  final List<FiraSkipSegment> skipSegments;
  final bool hasNextEpisode;
  final bool autoSkipEnabled;
  final bool showMarkIntroAction;
  final ValueChanged<Duration> onSkipTo;
  final VoidCallback? onNextEpisode;
  final VoidCallback? onMarkIntroHere;
  final int autoSkipCountdownSeconds;

  @override
  State<IntroSkipOverlay> createState() => _IntroSkipOverlayState();
}

class _IntroSkipOverlayState extends State<IntroSkipOverlay> {
  Timer? _countdownTimer;
  String? _activeSegmentKey;
  final Set<String> _cancelledKeys = <String>{};
  int? _secondsLeft;

  String _keyOf(FiraSkipSegment s) =>
      '${s.kind.name}:${s.start.inMilliseconds}:${s.end.inMilliseconds}';

  void _resetCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _activeSegmentKey = null;
    _secondsLeft = null;
  }

  void _syncSegment(FiraSkipSegment? seg) {
    if (seg == null) {
      if (_activeSegmentKey != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(_resetCountdown);
        });
      }
      return;
    }
    final key = _keyOf(seg);
    if (!widget.autoSkipEnabled || _cancelledKeys.contains(key)) {
      if (_countdownTimer != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(_resetCountdown);
        });
      }
      return;
    }
    if (_activeSegmentKey == key) return;
    _activeSegmentKey = key;
    _secondsLeft = widget.autoSkipCountdownSeconds;
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final next = (_secondsLeft ?? 1) - 1;
      if (next <= 0) {
        timer.cancel();
        _countdownTimer = null;
        _cancelledKeys.add(key);
        setState(() => _secondsLeft = null);
        if (seg.kind == FiraSkipSegmentKind.outro &&
            widget.hasNextEpisode &&
            widget.onNextEpisode != null) {
          widget.onNextEpisode!();
        } else {
          widget.onSkipTo(seg.end);
        }
      } else {
        setState(() => _secondsLeft = next);
      }
    });
  }

  @override
  void didUpdateWidget(covariant IntroSkipOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.autoSkipEnabled && widget.autoSkipEnabled) {
      _cancelledKeys.clear();
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ValueListenableBuilder<Duration>(
      valueListenable: widget.positionListenable,
      builder: (_, pos, _) {
        final seg = widget.skipSegments
            .where((s) => s.contains(pos))
            .firstOrNull;
        _syncSegment(seg);
        if (seg != null) {
          final key = _keyOf(seg);
          return SkipSegmentCapsule(
            segment: seg,
            hasNextEpisode: widget.hasNextEpisode,
            autoSkipSecondsLeft: _secondsLeft,
            onCancelAutoSkip: () {
              _cancelledKeys.add(key);
              setState(_resetCountdown);
            },
            onSkip: () {
              _cancelledKeys.add(key);
              setState(_resetCountdown);
              widget.onSkipTo(seg.end);
            },
            onNextEpisode: widget.onNextEpisode,
          );
        }
        if (widget.showMarkIntroAction && widget.onMarkIntroHere != null) {
          return FiraGlassSurface(
            tier: FiraGlassTier.pill,
            enableDesktopBlur: true,
            showSpecularRim: true,
            showShadow: true,
            tintColor: FiraPalette.darkSurfaceElevated,
            opacity: 0.78,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(FiraRadius.pill),
                onTap: widget.onMarkIntroHere,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                    vertical: FiraSpacing.xs + 3,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.flag_outlined,
                        size: 15,
                        color: FiraPalette.darkFlameGold,
                      ),
                      const SizedBox(width: FiraSpacing.xs + 2),
                      Text(
                        l10n.skipIntroMarkCurrent,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }
        return const SizedBox.shrink();
      },
    );
  }
}

/// 片尾自动连播下一集倒计时浮窗。
class NextEpisodeCountdownCard extends StatelessWidget {
  const NextEpisodeCountdownCard({
    super.key,
    required this.nextTitle,
    required this.secondsLeft,
    required this.onPlayNow,
    required this.onCancel,
  });

  final String nextTitle;
  final int secondsLeft;
  final VoidCallback onPlayNow;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    return FiraGlassSurface(
      tier: FiraGlassTier.panel,
      enableDesktopBlur: true,
      showSpecularRim: true,
      showShadow: true,
      tintColor: FiraPalette.darkSurfaceElevated,
      opacity: 0.84,
      borderRadius: BorderRadius.circular(FiraRadius.lg),
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              zh
                  ? '$secondsLeft 秒后自动播放下一集'
                  : 'Next episode in ${secondsLeft}s',
              style: const TextStyle(
                color: FiraPalette.darkFlameGold,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text(
                nextTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: FiraPalette.darkAccent,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: onPlayNow,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(zh ? '立即播放' : 'Play Now'),
                ),
                const SizedBox(width: FiraSpacing.xs),
                TextButton(
                  onPressed: onCancel,
                  child: Text(
                    zh ? '取消' : 'Cancel',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ),
              ],
            ),
          ],
        ),
    );
  }
}
