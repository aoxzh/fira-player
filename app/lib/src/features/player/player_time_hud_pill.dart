// Speed-Scaled Remaining Time + Wall-Clock Finish Time (mpvKt #323)
// and `O`-Key Non-Intrusive Liquid Glass Time/Progress HUD Flash Pill (IINA #5694).
// Zero hardcoded hex colors; 4-locale copy (en / zh / zh-Hant / ja).

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'player_engine.dart';
import 'player_track_selection.dart';
import 'video_player_hud.dart';

/// 3-state cycle for the right-hand OSD duration label.
enum OsdDurationDisplayMode {
  total,
  remaining,
  endsAt;

  OsdDurationDisplayMode next() => switch (this) {
    OsdDurationDisplayMode.total => OsdDurationDisplayMode.remaining,
    OsdDurationDisplayMode.remaining => OsdDurationDisplayMode.endsAt,
    OsdDurationDisplayMode.endsAt => OsdDurationDisplayMode.total,
  };
}

/// Computes remaining playback duration scaled by the active playback [speed].
/// E.g. 48:15 left at 2.0× playback returns 24:08.
Duration computeSpeedScaledRemaining(
  Duration position,
  Duration duration, {
  double speed = 1.0,
}) {
  final rawRemaining = duration > position ? duration - position : Duration.zero;
  if (rawRemaining == Duration.zero) return Duration.zero;
  final safeSpeed = speed.clamp(0.1, 8.0);
  final scaledMs = (rawRemaining.inMilliseconds / safeSpeed).round();
  return Duration(milliseconds: scaledMs);
}

/// Formats speed-scaled remaining time (e.g. `-24:08` at 2.0×, `-48:15` at 1.0×).
String formatSpeedScaledRemaining(
  Duration position,
  Duration duration, {
  double speed = 1.0,
}) {
  final scaled = computeSpeedScaledRemaining(
    position,
    duration,
    speed: speed,
  );
  final rounded = Duration(seconds: (scaled.inMilliseconds / 1000.0).round());
  return '-${formatPlayerDuration(rounded)}';
}

/// Formats the wall-clock finish time at current playback [speed] (e.g. `Ends 21:45`).
String formatPlayerFinishClock(
  Duration position,
  Duration duration, {
  double speed = 1.0,
  DateTime? now,
  Locale? locale,
}) {
  final base = now ?? DateTime.now();
  final scaled = computeSpeedScaledRemaining(
    position,
    duration,
    speed: speed,
  );
  final finish = base.add(scaled);
  final hh = finish.hour.toString().padLeft(2, '0');
  final mm = finish.minute.toString().padLeft(2, '0');
  final clock = '$hh:$mm';

  if (locale == null) return 'Ends $clock';
  final isHant =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';
  return switch (locale.languageCode) {
    'zh' when isHant => '結束 $clock',
    'zh' => '结束 $clock',
    'ja' => '終了 $clock',
    _ => 'Ends $clock',
  };
}

/// 4-locale tooltip describing the next tap action on [OsdDurationToggleLabel].
String osdDurationModeTooltip(OsdDurationDisplayMode mode, Locale locale) {
  final isHant =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';
  return switch (locale.languageCode) {
    'zh' when isHant => switch (mode) {
      OsdDurationDisplayMode.total => '點擊切換為倍速剩餘時間',
      OsdDurationDisplayMode.remaining => '點擊切換為預計結束時刻',
      OsdDurationDisplayMode.endsAt => '點擊切換為總時長',
    },
    'zh' => switch (mode) {
      OsdDurationDisplayMode.total => '点击切换为倍速剩余时间',
      OsdDurationDisplayMode.remaining => '点击切换为预计结束时刻',
      OsdDurationDisplayMode.endsAt => '点击切换为总时长',
    },
    'ja' => switch (mode) {
      OsdDurationDisplayMode.total => 'タップして残り時間（速度換算）を表示',
      OsdDurationDisplayMode.remaining => 'タップして終了予定時刻を表示',
      OsdDurationDisplayMode.endsAt => 'タップして総再生時間を表示',
    },
    _ => switch (mode) {
      OsdDurationDisplayMode.total => 'Tap for speed-scaled remaining time',
      OsdDurationDisplayMode.remaining => 'Tap for finish clock time',
      OsdDurationDisplayMode.endsAt => 'Tap for total duration',
    },
  };
}

/// Crisp Liquid Glass Time & Progress HUD Pill flashed on `O` key without revealing the full OSD (IINA #5694).
class PlayerTimeHudFlashPill extends StatelessWidget {
  const PlayerTimeHudFlashPill({
    super.key,
    required this.position,
    required this.duration,
    this.speed = 1.0,
    this.chapters = const [],
    this.clock,
  });

  final Duration position;
  final Duration duration;
  final double speed;
  final List<FiraPlayerChapter> chapters;
  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final totalMs = duration.inMilliseconds.clamp(1, 1 << 40);
    final posMs = position.inMilliseconds.clamp(0, totalMs);
    final fraction = (posMs / totalMs).clamp(0.0, 1.0);
    final remainingStr = formatSpeedScaledRemaining(
      position,
      duration,
      speed: speed,
    );
    final endsStr = formatPlayerFinishClock(
      position,
      duration,
      speed: speed,
      now: clock?.call(),
      locale: locale,
    );
    final chIdx =
        chapters.isEmpty ? -1 : resolveActiveChapterIndex(chapters, position);
    final activeChapter = chIdx >= 0 ? chapters[chIdx] : null;
    final hasSpeedScale = (speed - 1.0).abs() > 0.01;

    return IgnorePointer(
      child: ConstrainedBox(
        key: const Key('player_time_hud_flash_pill'),
        constraints: const BoxConstraints(minWidth: 220, maxWidth: 340),
        child: FiraGlassSurface(
          tier: FiraGlassTier.panel,
          enableDesktopBlur: true,
          showSpecularRim: true,
          showShadow: true,
          tintColor: FiraPalette.darkSurfaceElevated,
          opacity: 0.84,
          borderRadius: BorderRadius.circular(FiraRadius.xl),
          padding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.lg,
            vertical: FiraSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.schedule_rounded,
                    size: 16,
                    color: FiraPalette.darkCinemaCyan,
                  ),
                  const SizedBox(width: FiraSpacing.xs + 2),
                  Text(
                    formatPlayerDuration(position),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    ' / ${formatPlayerDuration(duration)}',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const Spacer(),
                  if (hasSpeedScale)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: FiraPalette.darkAccent.withValues(alpha: 0.24),
                        borderRadius: BorderRadius.circular(FiraRadius.pill),
                        border: Border.all(
                          color: FiraPalette.darkAccent.withValues(alpha: 0.45),
                          width: 0.75,
                        ),
                      ),
                      child: Text(
                        '${(speed - speed.roundToDouble()).abs() < 0.01 ? speed.toStringAsFixed(1) : speed.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')}×',
                        style: const TextStyle(
                          color: FiraPalette.darkAccent,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              ClipRRect(
                borderRadius: BorderRadius.circular(FiraRadius.pill),
                child: SizedBox(
                  height: 4,
                  child: LinearProgressIndicator(
                    value: fraction,
                    backgroundColor: Colors.white.withValues(alpha: 0.16),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      FiraPalette.darkAccent,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              Row(
                children: [
                  Text(
                    remainingStr,
                    key: const Key('time_hud_remaining_text'),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.90),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Text(
                    '·',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.42),
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Text(
                    endsStr,
                    key: const Key('time_hud_ends_text'),
                    style: const TextStyle(
                      color: FiraPalette.darkFlameGold,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              if (activeChapter != null) ...[
                const SizedBox(height: FiraSpacing.xs + 2),
                Row(
                  children: [
                    const Icon(
                      Icons.bookmarks_outlined,
                      size: 12,
                      color: FiraPalette.darkCinemaCyan,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        '${chIdx + 1}/${chapters.length} · ${activeChapter.title}',
                        key: const Key('time_hud_chapter_text'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.78),
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Reactive overlay wrapper that animates [PlayerTimeHudFlashPill] without waking the full OSD.
class PlayerTimeHudFlashOverlay extends StatelessWidget {
  const PlayerTimeHudFlashOverlay({
    super.key,
    required this.visibleListenable,
    required this.positionListenable,
    required this.durationListenable,
    required this.topPad,
    this.speed = 1.0,
    this.chapters = const [],
    this.clock,
  });

  final ValueListenable<bool> visibleListenable;
  final ValueListenable<Duration> positionListenable;
  final ValueListenable<Duration> durationListenable;
  final double topPad;
  final double speed;
  final List<FiraPlayerChapter> chapters;
  final DateTime Function()? clock;

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return ValueListenableBuilder<bool>(
      valueListenable: visibleListenable,
      builder: (_, visible, _) {
        return Positioned(
          top: topPad + FiraSpacing.xl,
          left: FiraSpacing.lg,
          right: FiraSpacing.lg,
          child: Center(
            child: RepaintBoundary(
              child: AnimatedSwitcher(
              duration: disableAnimations ? Duration.zero : FiraDurations.fast,
              switchInCurve: FiraSprings.fastSpatialCurve,
              switchOutCurve: FiraSprings.fastEffectsCurve,
              child: visible
                  ? AnimatedBuilder(
                      key: const ValueKey('time_hud_visible'),
                      animation: Listenable.merge([
                        positionListenable,
                        durationListenable,
                      ]),
                      builder: (_, _) => PlayerTimeHudFlashPill(
                        position: positionListenable.value,
                        duration: durationListenable.value,
                        speed: speed,
                        chapters: chapters,
                        clock: clock,
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey('time_hud_hidden')),
              ),
            ),
          ),
        );
      },
    );
  }
}
