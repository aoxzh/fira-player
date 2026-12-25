// 播放器 OSD 动效、触觉按钮与叠加层组件（从 video_player_osd.dart 拆分以严守 <=1000 行架构守卫）。
// 全部动效均有限时长并尊重 MediaQuery.disableAnimationsOf(context)，全部颜色来自 tokens.dart。

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import 'intro_skip_overlay.dart';
import 'player_engine.dart';
import 'player_features.dart';
import 'player_platform_session.dart';
import 'player_pro_controls.dart';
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
    final duration = disableAnimations ? Duration.zero : FiraDurations.normal;
    return ExcludeFocus(
      excluding: !visible,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : hiddenOffset,
          duration: duration,
          curve: FiraSprings.fastSpatialCurve,
          child: AnimatedOpacity(
            opacity: visible ? 1.0 : 0.0,
            duration: disableAnimations ? Duration.zero : FiraDurations.fast,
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
    this.osdVisibleListenable,
    this.transientFeedback,
    this.transientFeedbackListenable,
    required this.onSkipTo,
    required this.onPlayNextEpisode,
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
  final ValueListenable<bool>? osdVisibleListenable;
  final FiraTransientFeedback? transientFeedback;
  final ValueListenable<FiraTransientFeedback?>? transientFeedbackListenable;
  final ValueChanged<Duration> onSkipTo;
  final VoidCallback? onPlayNextEpisode;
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

  @override
  Widget build(BuildContext context) {
    Widget buildFeedback() {
      final pill = buildPlayerCenterFeedbackPill(
        dragMode: dragMode,
        brightness: brightnessListenable?.value ?? brightness,
        volume: volumeListenable?.value ?? volume,
        seekOrigin: seekOrigin,
        scrubPreviewPos: scrubPreviewPosListenable?.value ?? scrubPreviewPos,
        zoomScale: zoomScale,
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
    ]);

    final upNextGateListenable = Listenable.merge([
      positionVN,
      durationVN,
      ?isInPipModeListenable,
    ]);

    Widget buildIntroSkip(bool osdVisible) {
      if (locked ||
          autoNextSecondsLeft != null ||
          (skipSegments.isEmpty && !(osdVisible && onMarkIntroHere != null))) {
        return const SizedBox.shrink();
      }
      return AnimatedBuilder(
        animation: upNextGateListenable,
        builder: (_, _) {
          final upNextActive = evaluateUpNextTrigger(
            nextItem: queue?.nextItem,
            position: positionVN.value,
            duration: durationVN.value,
            skipSegments: skipSegments,
            chapters: chapters,
            externalSecondsLeft: autoNextSecondsLeft,
            dismissed: autoNextDismissed,
            isInPipMode: isInPipMode || (isInPipModeListenable?.value ?? false),
            isDiscMenuActive: isDiscMenuActive,
            isLocked: locked,
          ).shouldShow;
          if (upNextActive) return const SizedBox.shrink();
          return IntroSkipOverlay(
            positionListenable: positionVN,
            skipSegments: skipSegments,
            hasNextEpisode: queue?.hasNext ?? false,
            autoSkipEnabled: autoSkipIntro,
            showMarkIntroAction: osdVisible,
            onSkipTo: onSkipTo,
            onNextEpisode: onPlayNextEpisode,
            onMarkIntroHere: onMarkIntroHere,
          );
        },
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
        Positioned(
          right: FiraSpacing.xl,
          bottom: 112,
          child: osdVisibleListenable != null
              ? ValueListenableBuilder<bool>(
                  valueListenable: osdVisibleListenable!,
                  builder: (_, osdVis, _) => buildIntroSkip(osdVis),
                )
              : buildIntroSkip(showOsd),
        ),
        if (queue?.nextItem != null)
          Positioned(
            right: FiraSpacing.xl,
            bottom: 112,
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
      showShadow: true,
      tintColor: FiraPalette.darkSurfaceElevated,
      opacity: 0.78,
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
