// 播放器 OSD 动效、触觉按钮与叠加层组件（从 video_player_osd.dart 拆分以严守 <=1000 行架构守卫）。
// 全部动效均有限时长并尊重 MediaQuery.disableAnimationsOf(context)，全部颜色来自 tokens.dart。

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import 'intro_skip_overlay.dart';
import 'player_cinema_drawers.dart';
import 'player_engine.dart';
import 'player_features.dart';
import 'player_platform_session.dart';
import 'player_pro_controls.dart';
import 'player_time_hud_pill.dart';
import 'player_track_selection.dart';
import 'up_next_overlay.dart';
import 'video_player_hud.dart';

/// 播放器顶部/底部控制栏的平滑淡入淡出与滑动进出场容器。
class OsdAnimatedChrome extends StatelessWidget {
  const OsdAnimatedChrome({
    super.key,
    required this.visible,
    required this.hiddenOffset,
    required this.child,
  });

  final bool visible;
  final Offset hiddenOffset;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final slideDuration = disableAnimations
        ? Duration.zero
        : (visible ? FiraDurations.normal : FiraDurations.fast);
    final fadeDuration = disableAnimations
        ? Duration.zero
        : (visible ? FiraDurations.fast : FiraDurations.micro);
    return ExcludeFocus(
      excluding: !visible,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : hiddenOffset,
          duration: slideDuration,
          curve: FiraSprings.fastSpatialCurve,
          child: AnimatedOpacity(
            opacity: visible ? 1.0 : 0.0,
            duration: fadeDuration,
            curve: FiraSprings.fastEffectsCurve,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// 播放器传输按钮（播放/暂停、快进/快退、切集等）的按压微缩与桌面悬停轻浮反馈。
class OsdTactileButton extends StatefulWidget {
  const OsdTactileButton({
    super.key,
    required this.child,
    this.pressedScale = 0.90,
    this.hoverScale = 1.06,
  });

  final Widget child;
  final double pressedScale;
  final double hoverScale;

  @override
  State<OsdTactileButton> createState() => _OsdTactileButtonState();
}

class _OsdTactileButtonState extends State<OsdTactileButton> {
  bool _hovered = false;
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final platform = Theme.of(context).platform;
    final isMobile =
        platform == TargetPlatform.android || platform == TargetPlatform.iOS;
    final targetScale = disableAnimations
        ? 1.0
        : (_pressed
              ? widget.pressedScale
              : ((!isMobile && _hovered) ? widget.hoverScale : 1.0));

    final interactive = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: targetScale,
        duration: disableAnimations ? Duration.zero : FiraDurations.fast,
        curve: FiraSprings.fastSpatialCurve,
        child: widget.child,
      ),
    );

    if (isMobile) return interactive;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: interactive,
    );
  }
}

/// 播放器中央/顶部手势 HUD 胶囊（进度/音量/亮度/2× 倍速）的有限缩放淡入淡出包装器。
class OsdAnimatedGestureHud extends StatelessWidget {
  const OsdAnimatedGestureHud({
    super.key,
    required this.child,
  });

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnimations ? Duration.zero : FiraDurations.fast;
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: FiraSprings.fastSpatialCurve,
      switchOutCurve: FiraSprings.fastEffectsCurve,
      transitionBuilder: (inner, animation) {
        if (disableAnimations) return inner;
        final scaleAnim = Tween<double>(begin: 0.92, end: 1.0).animate(
          CurvedAnimation(
            parent: animation,
            curve: FiraSprings.fastSpatialCurve,
          ),
        );
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: scaleAnim, child: inner),
        );
      },
      child: child ?? const SizedBox.shrink(key: ValueKey('hud_empty')),
    );
  }
}

/// 计算片头跳过 / Up Next 浮层距底部的安全留白高度，确保永不遮挡底部悬浮控制胶囊或进度条缩略图气泡。
double computeOverlayBottomClearance({
  required bool osdVisible,
  required bool compact,
  double bottomSafePadding = 0.0,
  bool isScrubbing = false,
}) {
  if (!osdVisible) {
    return bottomSafePadding + (compact ? 24.0 : 32.0);
  }
  final baseCapsuleHeight = compact ? 156.0 : 172.0;
  final scrubExtra = isScrubbing ? 28.0 : 0.0;
  return bottomSafePadding + baseCapsuleHeight + scrubExtra;
}

/// 播放器叠加层集合（缓冲、OP/ED 跳过、A-B 徽标、连播倒计时、Stats HUD、倍速/手势/锁屏提示）。
class VideoPlayerAuxOverlays extends StatelessWidget {
  const VideoPlayerAuxOverlays({
    super.key,
    required this.topPad,
    required this.target,
    required this.bufferingVN,
    required this.positionVN,
    required this.durationVN,
    required this.bufferVN,
    required this.timelineListenable,
    required this.telemetryVN,
    this.afrStatusListenable,
    this.proxyDiagnosticsListenable,
    required this.locked,
    required this.showLockHint,
    required this.showStatsHud,
    required this.speedBoostActive,
    required this.boostSpeed,
    required this.speed,
    required this.volume,
    required this.brightness,
    required this.videoWidth,
    required this.videoHeight,
    required this.videoParams,
    required this.activeTrack,
    required this.skipSegments,
    required this.queue,
    required this.autoNextSecondsLeft,
    required this.dragMode,
    required this.seekOrigin,
    this.scrubPreviewPos,
    this.scrubPreviewPosListenable,
    this.volumeListenable,
    this.brightnessListenable,
    this.zoomScale = 1.0,
    this.zoomScaleListenable,
    this.osdVisibleListenable,
    this.transientFeedback,
    this.transientFeedbackListenable,
    required this.onSkipTo,
    required this.onPlayNextEpisode,
    this.onPrefetchNextEpisode,
    required this.onCancelAutoNext,
    required this.onToggleStatsHud,
    required this.onUnlockScreen,
    this.showOsd = false,
    this.autoSkipIntro = false,
    this.onMarkIntroHere,
    this.abRepeat = const PlayerAbRepeatState(),
    this.onClearAbRepeat,
    this.playingListenable,
    this.playing = true,
    this.chapters = const [],
    this.isInPipMode = false,
    this.isInPipModeListenable,
    this.isDiscMenuActive = false,
    this.autoNextDismissed = false,
    this.autoAdvanceOnOutro = false,
    this.streamInfo,
    this.qualityPreset,
  });

  final double topPad;
  final FiraPlaybackTarget target;
  final ValueNotifier<bool> bufferingVN;
  final ValueNotifier<Duration> positionVN;
  final ValueNotifier<Duration> durationVN;
  final ValueNotifier<Duration> bufferVN;
  final Listenable timelineListenable;
  final ValueNotifier<FiraLivePlaybackTelemetry> telemetryVN;
  final ValueListenable<FiraAfrStatus>? afrStatusListenable;
  final ValueListenable<FiraProxyDiagnostics?>? proxyDiagnosticsListenable;
  final bool locked;
  final bool showLockHint;
  final bool showStatsHud;
  final bool speedBoostActive;
  final double boostSpeed;
  final double speed;
  final double volume;
  final double brightness;
  final int? videoWidth;
  final int? videoHeight;
  final VideoParams videoParams;
  final Track activeTrack;
  final List<FiraSkipSegment> skipSegments;
  final FiraPlaybackQueue? queue;
  final int? autoNextSecondsLeft;
  final FiraDragGestureMode dragMode;
  final Duration seekOrigin;
  final Duration? scrubPreviewPos;
  final ValueListenable<Duration?>? scrubPreviewPosListenable;
  final ValueListenable<double>? volumeListenable;
  final ValueListenable<double>? brightnessListenable;
  final double zoomScale;
  final ValueListenable<double>? zoomScaleListenable;
  final ValueListenable<bool>? osdVisibleListenable;
  final FiraTransientFeedback? transientFeedback;
  final ValueListenable<FiraTransientFeedback?>? transientFeedbackListenable;
  final ValueChanged<Duration> onSkipTo;
  final VoidCallback? onPlayNextEpisode;
  final ValueChanged<FiraMediaItem>? onPrefetchNextEpisode;
  final VoidCallback onCancelAutoNext;
  final VoidCallback onToggleStatsHud;
  final VoidCallback onUnlockScreen;
  final bool showOsd;
  final bool autoSkipIntro;
  final VoidCallback? onMarkIntroHere;
  final PlayerAbRepeatState abRepeat;
  final VoidCallback? onClearAbRepeat;
  final ValueListenable<bool>? playingListenable;
  final bool playing;
  final List<FiraPlayerChapter> chapters;
  final bool isInPipMode;
  final ValueListenable<bool>? isInPipModeListenable;
  final bool isDiscMenuActive;
  final bool autoNextDismissed;
  final bool autoAdvanceOnOutro;
  final FiraPlaybackStreamInfo? streamInfo;
  final PlayerQualityPreset? qualityPreset;

  @override
  Widget build(BuildContext context) {
    Widget buildFeedback() {
      final pill = buildPlayerCenterFeedbackPill(
        dragMode: dragMode,
        brightness: brightnessListenable?.value ?? brightness,
        volume: volumeListenable?.value ?? volume,
        seekOrigin: seekOrigin,
        scrubPreviewPos: scrubPreviewPosListenable?.value ?? scrubPreviewPos,
        zoomScale: zoomScaleListenable?.value ?? zoomScale,
        transientFeedback:
            transientFeedbackListenable?.value ?? transientFeedback,
      );
      return IgnorePointer(
        child: Center(child: OsdAnimatedGestureHud(child: pill)),
      );
    }

    final feedbackListenable = Listenable.merge([
      ?transientFeedbackListenable,
      ?scrubPreviewPosListenable,
      ?volumeListenable,
      ?brightnessListenable,
      ?zoomScaleListenable,
    ]);

    final suppressListenable = Listenable.merge([
      durationVN,
      ?isInPipModeListenable,
    ]);

    Widget buildIntroSkip(bool osdVisible) {
      if (locked ||
          isDiscMenuActive ||
          autoNextSecondsLeft != null ||
          (skipSegments.isEmpty && !(osdVisible && onMarkIntroHere != null))) {
        return const SizedBox.shrink();
      }
      return IntroSkipOverlay(
        positionListenable: positionVN,
        skipSegments: skipSegments,
        hasNextEpisode: queue?.hasNext ?? false,
        autoSkipEnabled: autoSkipIntro,
        showMarkIntroAction: osdVisible,
        onSkipTo: onSkipTo,
        onNextEpisode: onPlayNextEpisode,
        onMarkIntroHere: onMarkIntroHere,
        suppressListenable: suppressListenable,
        suppressWhen: (pos) => evaluateUpNextTrigger(
          nextItem: queue?.nextItem,
          position: pos,
          duration: durationVN.value,
          skipSegments: skipSegments,
          chapters: chapters,
          externalSecondsLeft: autoNextSecondsLeft,
          dismissed: autoNextDismissed,
          isInPipMode: isInPipMode || (isInPipModeListenable?.value ?? false),
          isDiscMenuActive: isDiscMenuActive,
          isLocked: locked,
        ).shouldShow,
      );
    }

    final compact = MediaQuery.sizeOf(context).width < 780;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final overlayRight = compact ? FiraSpacing.md : FiraSpacing.xl;

    Widget buildClearedOverlay({required bool osdVisible, required Widget child}) {
      final isScrubbing =
          dragMode == FiraDragGestureMode.seek ||
          (scrubPreviewPosListenable?.value ?? scrubPreviewPos) != null;
      final targetBottom = computeOverlayBottomClearance(
        osdVisible: osdVisible && !locked,
        compact: compact,
        bottomSafePadding: bottomPad,
        isScrubbing: isScrubbing,
      );
      return AnimatedPositioned(
        duration: disableAnimations ? Duration.zero : FiraDurations.normal,
        curve: FiraSprings.fastSpatialCurve,
        right: overlayRight,
        bottom: targetBottom,
        child: child,
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: bufferingVN,
          builder: (_, buffering, _) => buffering
              ? const IgnorePointer(
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: FiraPalette.darkAccent,
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        if (abRepeat.hasA && onClearAbRepeat != null && !locked)
          Positioned(
            top: topPad + 68,
            right: FiraSpacing.lg,
            child: AbRepeatBadgePill(
              state: abRepeat,
              onClear: onClearAbRepeat!,
            ),
          ),
        if (osdVisibleListenable != null)
          ValueListenableBuilder<bool>(
            valueListenable: osdVisibleListenable!,
            builder: (_, osdVis, _) => buildClearedOverlay(
              osdVisible: osdVis,
              child: buildIntroSkip(osdVis),
            ),
          )
        else
          buildClearedOverlay(
            osdVisible: showOsd,
            child: buildIntroSkip(showOsd),
          ),
        if (queue?.nextItem != null)
          if (osdVisibleListenable != null)
            ValueListenableBuilder<bool>(
              valueListenable: osdVisibleListenable!,
              builder: (_, osdVis, _) => buildClearedOverlay(
                osdVisible: osdVis,
                child: UpNextOverlay(
                  positionListenable: positionVN,
                  durationListenable: durationVN,
                  playingListenable: playingListenable,
                  playing: playing,
                  nextItem: queue!.nextItem,
                  skipSegments: skipSegments,
                  chapters: chapters,
                  externalSecondsLeft: autoNextSecondsLeft,
                  dismissed: autoNextDismissed,
                  isInPipMode: isInPipMode,
                  isInPipModeListenable: isInPipModeListenable,
                  isDiscMenuActive: isDiscMenuActive,
                  isLocked: locked,
                  autoAdvanceOnCountdown: autoAdvanceOnOutro,
                  onPrefetchNextEpisode: onPrefetchNextEpisode,
                  onPlayNow: onPlayNextEpisode ?? () {},
                  onDismiss: onCancelAutoNext,
                ),
              ),
            )
          else
            buildClearedOverlay(
              osdVisible: showOsd,
              child: UpNextOverlay(
                positionListenable: positionVN,
                durationListenable: durationVN,
                playingListenable: playingListenable,
                playing: playing,
                nextItem: queue!.nextItem,
                skipSegments: skipSegments,
                chapters: chapters,
                externalSecondsLeft: autoNextSecondsLeft,
                dismissed: autoNextDismissed,
                isInPipMode: isInPipMode,
                isInPipModeListenable: isInPipModeListenable,
                isDiscMenuActive: isDiscMenuActive,
                isLocked: locked,
                autoAdvanceOnCountdown: autoAdvanceOnOutro,
                onPrefetchNextEpisode: onPrefetchNextEpisode,
                onPlayNow: onPlayNextEpisode ?? () {},
                onDismiss: onCancelAutoNext,
              ),
            ),
        if (showStatsHud)
          Positioned(
            top: topPad + 68,
            left: FiraSpacing.lg,
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  telemetryVN,
                  ?afrStatusListenable,
                  ?proxyDiagnosticsListenable,
                ]),
                builder: (_, _) => VideoPlayerStatsHud(
                  viaProxy: target.viaProxy,
                  container: target.container,
                  fileSizeBytes: target.sizeBytes,
                  videoWidth: videoWidth,
                  videoHeight: videoHeight,
                  videoParams: videoParams,
                  activeTrack: activeTrack,
                  telemetry: telemetryVN.value,
                  afrStatus: afrStatusListenable?.value,
                  proxyDiagnostics: proxyDiagnosticsListenable?.value,
                  streamInfo: streamInfo,
                  versionLabel: target.title,
                  qualityPreset: qualityPreset,
                  speed: speedBoostActive ? boostSpeed : speed,
                  volume: volumeListenable?.value ?? volume,
                  position: positionVN.value,
                  duration: durationVN.value,
                  buffer: bufferVN.value,
                  onClose: onToggleStatsHud,
                ),
              ),
            ),
          ),
        Positioned(
          top: topPad + FiraSpacing.xl,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Center(
              child: OsdAnimatedGestureHud(
                child: speedBoostActive
                    ? Builder(
                        key: const ValueKey('hud_speed_boost'),
                        builder: (ctx) {
                          final zh = Localizations.localeOf(ctx)
                              .languageCode
                              .startsWith('zh');
                          return GestureOverlayPill(
                            icon: Icons.bolt_rounded,
                            label: zh
                                ? '${boostSpeed.toStringAsFixed(1)}× 倍速播放中'
                                : '${boostSpeed.toStringAsFixed(1)}× Speed',
                            accentColor: FiraPalette.darkFlameGold,
                            compact: true,
                          );
                        },
                      )
                    : null,
              ),
            ),
          ),
        ),
        AnimatedBuilder(
          animation: feedbackListenable,
          builder: (_, _) => buildFeedback(),
        ),
        if (locked && showLockHint)
          Positioned(
            left: FiraSpacing.lg,
            top: 0,
            bottom: 0,
            child: Center(child: ScreenUnlockPill(onUnlock: onUnlockScreen)),
          ),
      ],
    );
  }
}

/// Compact badge rendered inside the Top Bar Liquid Glass pill (AFR / HDR / Proxy).
class OsdTopPillBadge extends StatelessWidget {
  const OsdTopPillBadge({
    super.key,
    required this.label,
    required this.color,
    this.subtle = false,
  });

  final String label;
  final Color color;
  final bool subtle;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: FiraSpacing.xs + 2),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: subtle
            ? Colors.white.withValues(alpha: 0.10)
            : color.withValues(alpha: 0.20),
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        border: subtle
            ? null
            : Border.all(color: color.withValues(alpha: 0.36), width: 0.7),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

/// Overflow menu row with optional active accent highlight for the Top Bar `•••` menu.
class OsdOverflowMenuItem extends StatelessWidget {
  const OsdOverflowMenuItem({
    super.key,
    required this.icon,
    required this.label,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final accent = active ? FiraPalette.darkFlameGold : null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: accent),
        const SizedBox(width: FiraSpacing.sm),
        Flexible(
          child: Text(
            label,
            style: active
                ? TextStyle(color: accent, fontWeight: FontWeight.w600)
                : null,
          ),
        ),
      ],
    );
  }
}

/// Active session status pill (shown ONLY while SyncPlay or Sleep Timer is actively running).
class OsdActiveSessionStatusPill extends StatelessWidget {
  const OsdActiveSessionStatusPill({
    super.key,
    required this.syncPlayParticipants,
    required this.sleepTimerLabel,
    required this.syncPlayTooltip,
    required this.sleepTimerTooltip,
    this.onOpenSyncPlay,
    this.onOpenSleepTimer,
  });

  final int syncPlayParticipants;
  final String? sleepTimerLabel;
  final String syncPlayTooltip;
  final String sleepTimerTooltip;
  final VoidCallback? onOpenSyncPlay;
  final VoidCallback? onOpenSleepTimer;

  @override
  Widget build(BuildContext context) {
    return FiraGlassSurface(
      tier: FiraGlassTier.pill,
      enableDesktopBlur: true,
      showSpecularRim: true,
      showShadow: false,
      tintColor: FiraPalette.darkSurfaceElevated,
      opacity: FiraGlassTokens.osdOpacity,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (syncPlayParticipants > 0 && onOpenSyncPlay != null)
            IconButton(
              key: const Key('osd_syncplay_btn'),
              visualDensity: VisualDensity.compact,
              tooltip: syncPlayTooltip,
              onPressed: onOpenSyncPlay,
              icon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.groups_outlined,
                    color: FiraPalette.darkCinemaCyan,
                    size: 18,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    '$syncPlayParticipants',
                    style: const TextStyle(
                      color: FiraPalette.darkCinemaCyan,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          if (sleepTimerLabel != null && onOpenSleepTimer != null)
            IconButton(
              key: const Key('osd_sleep_timer_btn'),
              visualDensity: VisualDensity.compact,
              tooltip: sleepTimerTooltip,
              onPressed: onOpenSleepTimer,
              icon: const Icon(
                Icons.bedtime_outlined,
                color: FiraPalette.darkFlameGold,
                size: 18,
              ),
            ),
        ],
      ),
    );
  }
}

/// 进度条右侧总时长 / 倍速缩放剩余时间 / 预计结束时刻三态切换标签（mpvKt #323 / IINA 经典交互）。
class OsdDurationToggleLabel extends StatefulWidget {
  const OsdDurationToggleLabel({
    super.key,
    required this.position,
    required this.duration,
    this.speed = 1.0,
    this.clock,
  });

  final Duration position;
  final Duration duration;
  final double speed;
  final DateTime Function()? clock;

  @override
  State<OsdDurationToggleLabel> createState() => _OsdDurationToggleLabelState();
}

class _OsdDurationToggleLabelState extends State<OsdDurationToggleLabel> {
  OsdDurationDisplayMode _mode = OsdDurationDisplayMode.total;

  void _cycleMode() => setState(() => _mode = _mode.next());

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final text = switch (_mode) {
      OsdDurationDisplayMode.total => formatPlayerDuration(widget.duration),
      OsdDurationDisplayMode.remaining => formatSpeedScaledRemaining(
        widget.position,
        widget.duration,
        speed: widget.speed,
      ),
      OsdDurationDisplayMode.endsAt => formatPlayerFinishClock(
        widget.position,
        widget.duration,
        speed: widget.speed,
        now: widget.clock?.call(),
        locale: locale,
      ),
    };
    final tip = osdDurationModeTooltip(_mode, locale);
    final isHighlighted = _mode != OsdDurationDisplayMode.total;
    final textColor = switch (_mode) {
      OsdDurationDisplayMode.total => Colors.white70,
      OsdDurationDisplayMode.remaining => Colors.white,
      OsdDurationDisplayMode.endsAt => FiraPalette.darkFlameGold,
    };

    return Tooltip(
      message: tip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: const Key('osd_duration_toggle_btn'),
          behavior: HitTestBehavior.opaque,
          onTap: _cycleMode,
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : FiraDurations.micro,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: isHighlighted
                  ? Colors.white.withValues(alpha: 0.12)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(FiraRadius.tag),
            ),
            child: Text(
              text,
              style: TextStyle(
                color: textColor,
                fontSize: 12,
                fontWeight: isHighlighted ? FontWeight.w600 : FontWeight.w500,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 进度条上方当前章节微胶囊（点击直达章节导航抽屉）。
class OsdActiveChapterPill extends StatelessWidget {
  const OsdActiveChapterPill({
    super.key,
    required this.title,
    this.chapterNumber,
    this.totalChapters,
    this.onTap,
  });

  final String title;
  final int? chapterNumber;
  final int? totalChapters;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final label = (chapterNumber != null && totalChapters != null)
        ? '$chapterNumber/$totalChapters · $title'
        : title;
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
      decoration: BoxDecoration(
        color: FiraPalette.oledBackground.withValues(alpha: 0.38),
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.18),
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.bookmarks_outlined,
            size: 11.5,
            color: FiraPalette.darkCinemaCyan,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.92),
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.15,
              ),
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 2),
            Icon(
              Icons.chevron_right_rounded,
              size: 13,
              color: Colors.white.withValues(alpha: 0.68),
            ),
          ],
        ],
      ),
    );

    if (onTap == null) {
      return KeyedSubtree(
        key: const Key('osd_active_chapter_pill'),
        child: pill,
      );
    }
    return Tooltip(
      message: zh ? '打开章节导航 (C)' : 'Open Chapters (C)',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: const Key('osd_active_chapter_pill'),
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: pill,
        ),
      ),
    );
  }
}

/// 底部控制栏进度条上方的实时规格条 + 当前章节微胶囊组合行（按章节索引跳变门控重建）。
class OsdBottomMetaRow extends StatefulWidget {
  const OsdBottomMetaRow({
    super.key,
    required this.seekAnimation,
    required this.positionVN,
    this.sliderDragMsListenable,
    this.scrubPreviewPosListenable,
    this.sliderDragMs,
    this.scrubPreviewPos,
    required this.chapters,
    this.liveSpecStrip,
    this.onOpenChapters,
  });

  final Listenable seekAnimation;
  final ValueNotifier<Duration> positionVN;
  final ValueListenable<double?>? sliderDragMsListenable;
  final ValueListenable<Duration?>? scrubPreviewPosListenable;
  final double? sliderDragMs;
  final Duration? scrubPreviewPos;
  final List<FiraPlayerChapter> chapters;
  final Widget? liveSpecStrip;
  final VoidCallback? onOpenChapters;

  @override
  State<OsdBottomMetaRow> createState() => _OsdBottomMetaRowState();
}

class _OsdBottomMetaRowState extends State<OsdBottomMetaRow> {
  int _activeChapterIdx = -1;

  int _computeChapterIdx() {
    if (widget.chapters.isEmpty) return -1;
    final activeScrub =
        widget.scrubPreviewPosListenable?.value ?? widget.scrubPreviewPos;
    final activeDrag =
        widget.sliderDragMsListenable?.value ?? widget.sliderDragMs;
    final livePos = activeScrub ??
        (activeDrag != null
            ? Duration(milliseconds: activeDrag.round())
            : widget.positionVN.value);
    return resolveActiveChapterIndex(widget.chapters, livePos);
  }

  void _onSeekSignal() {
    if (!mounted || widget.chapters.isEmpty) return;
    final nextIdx = _computeChapterIdx();
    if (nextIdx != _activeChapterIdx) {
      setState(() => _activeChapterIdx = nextIdx);
    }
  }

  @override
  void initState() {
    super.initState();
    _activeChapterIdx = _computeChapterIdx();
    if (widget.chapters.isNotEmpty) {
      widget.seekAnimation.addListener(_onSeekSignal);
    }
  }

  @override
  void didUpdateWidget(covariant OsdBottomMetaRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chapters.isNotEmpty &&
        (oldWidget.seekAnimation != widget.seekAnimation ||
            widget.chapters.isEmpty)) {
      oldWidget.seekAnimation.removeListener(_onSeekSignal);
    }
    if (widget.chapters.isNotEmpty &&
        (oldWidget.seekAnimation != widget.seekAnimation ||
            oldWidget.chapters.isEmpty)) {
      widget.seekAnimation.addListener(_onSeekSignal);
    }
    _activeChapterIdx = _computeChapterIdx();
  }

  @override
  void dispose() {
    if (widget.chapters.isNotEmpty) {
      widget.seekAnimation.removeListener(_onSeekSignal);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.liveSpecStrip == null && widget.chapters.isEmpty) {
      return const SizedBox.shrink();
    }
    if (widget.chapters.isEmpty) return widget.liveSpecStrip!;
    final chIdx = _activeChapterIdx;
    final ch = (chIdx >= 0 && chIdx < widget.chapters.length)
        ? widget.chapters[chIdx]
        : widget.chapters.first;
    final chNum = (chIdx >= 0 && chIdx < widget.chapters.length) ? chIdx + 1 : 1;
    final chapterPill = OsdActiveChapterPill(
      title: ch.title,
      chapterNumber: chNum,
      totalChapters: widget.chapters.length,
      onTap: widget.onOpenChapters,
    );
    if (widget.liveSpecStrip == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.only(bottom: FiraSpacing.xxs),
          child: chapterPill,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.xxs),
      child: Row(
        children: [
          Flexible(flex: 3, child: widget.liveSpecStrip!),
          const SizedBox(width: FiraSpacing.xs + 2),
          Flexible(
            flex: 2,
            child: Align(alignment: Alignment.centerRight, child: chapterPill),
          ),
        ],
      ),
    );
  }
}
