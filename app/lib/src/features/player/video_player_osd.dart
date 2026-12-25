// 播放器顶部/底部 OSD 控制栏（含进度条章节刻度 PLY-09）、音轨/字幕/章节抽屉与辅助浮层。
// 全部颜色严格来自 tokens.dart（零硬编码十六进制色值）。

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'intro_skip_overlay.dart';
import 'player_cinema_drawers.dart';
import 'player_engine.dart';
import 'player_features.dart';
import 'player_pro_controls.dart';
import 'video_player_hud.dart';

export 'intro_skip_overlay.dart';
export 'player_cinema_drawers.dart';
export 'player_track_modals.dart';

class VideoPlayerTopBar extends StatelessWidget {
  const VideoPlayerTopBar({
    super.key,
    required this.target,
    required this.hasChapters,
    required this.showStatsHud,
    this.danmakuEnabled = false,
    this.proControlsActive = false,
    this.showMiniWindowToggle = false,
    this.isMiniWindow = false,
    this.showAndroidPipButton = false,
    this.hasBlurayMenu = false,
    this.sleepTimerLabel,
    this.syncPlayParticipants = 0,
    required this.onBack,
    required this.onOpenChapters,
    required this.onOpenDanmaku,
    required this.onCaptureScreenshot,
    this.onOpenProControls,
    this.onToggleMiniWindow,
    this.onEnterAndroidPip,
    this.onOpenBlurayMenu,
    this.onOpenSleepTimer,
    this.onOpenSyncPlay,
    required this.onOpenEngineSettings,
    required this.onOpenCast,
    required this.onToggleStatsHud,
    required this.onToggleLock,
  });

  final FiraPlaybackTarget target;
  final bool hasChapters;
  final bool showStatsHud;
  final bool danmakuEnabled;
  final bool proControlsActive;
  final bool showMiniWindowToggle;
  final bool isMiniWindow;
  final bool showAndroidPipButton;
  final bool hasBlurayMenu;
  final String? sleepTimerLabel;
  final int syncPlayParticipants;
  final VoidCallback onBack;
  final VoidCallback onOpenChapters;
  final VoidCallback onOpenDanmaku;
  final VoidCallback onCaptureScreenshot;
  final VoidCallback? onOpenProControls;
  final VoidCallback? onToggleMiniWindow;
  final VoidCallback? onEnterAndroidPip;
  final VoidCallback? onOpenBlurayMenu;
  final VoidCallback? onOpenSleepTimer;
  final VoidCallback? onOpenSyncPlay;
  final VoidCallback onOpenEngineSettings;
  final VoidCallback onOpenCast;
  final VoidCallback onToggleStatsHud;
  final VoidCallback onToggleLock;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final compact = MediaQuery.sizeOf(context).width < 780;
    return Container(
      padding: EdgeInsets.fromLTRB(
        compact ? FiraSpacing.sm : FiraSpacing.lg,
        MediaQuery.paddingOf(context).top + FiraSpacing.sm,
        compact ? FiraSpacing.sm : FiraSpacing.lg,
        FiraSpacing.xl,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            FiraPalette.oledBackground.withValues(alpha: 0.88),
            FiraPalette.oledBackground.withValues(alpha: 0.35),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: l10n.playerBack,
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          ),
          const SizedBox(width: FiraSpacing.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  target.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: compact ? 15 : 17,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                  ),
                ),
                if (target.subtitle != null)
                  Text(
                    target.subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.68),
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          if (!compact) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(FiraRadius.xs),
              ),
              child: Text(
                target.viaProxy
                    ? l10n.playerProxyBadge
                    : l10n.playerDirectBadge,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.82),
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                ),
              ),
            ),
            const SizedBox(width: FiraSpacing.xs),
          ],
          if (hasBlurayMenu && onOpenBlurayMenu != null)
            IconButton(
              key: const Key('osd_bluray_menu_btn'),
              tooltip: zh ? '光盘菜单 (Ctrl+M)' : 'Disc Menu (Ctrl+M)',
              onPressed: onOpenBlurayMenu,
              icon: const Icon(
                Icons.album_rounded,
                color: FiraPalette.darkCinemaCyan,
              ),
            ),
          if (!compact) ...[
            IconButtonTheme(
              data: const IconButtonThemeData(
                style: ButtonStyle(visualDensity: VisualDensity.compact),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasChapters)
                    IconButton(
                      tooltip: zh ? '章节导航' : 'Chapters',
                      onPressed: onOpenChapters,
                      icon: const Icon(Icons.bookmarks_outlined, color: Colors.white),
                    ),
                  if (onOpenSyncPlay != null)
                    IconButton(
                      key: const Key('osd_syncplay_btn'),
                      tooltip: l10n.syncPlayTitle,
                      onPressed: onOpenSyncPlay,
                      icon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.groups_outlined,
                            color: syncPlayParticipants > 0
                                ? FiraPalette.darkCinemaCyan
                                : Colors.white,
                          ),
                          if (syncPlayParticipants > 0) ...[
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
                        ],
                      ),
                    ),
                  if (onOpenSleepTimer != null)
                    IconButton(
                      key: const Key('osd_sleep_timer_btn'),
                      tooltip: l10n.playerSleepTimerTitle,
                      onPressed: onOpenSleepTimer,
                      icon: Icon(
                        Icons.bedtime_outlined,
                        color: sleepTimerLabel != null
                            ? FiraPalette.darkFlameGold
                            : Colors.white,
                      ),
                    ),
                  IconButton(
                    tooltip: zh ? '弹幕 (D)' : 'Danmaku (D)',
                    onPressed: onOpenDanmaku,
                    icon: Icon(
                      Icons.comment_outlined,
                      color: danmakuEnabled
                          ? FiraPalette.darkFlameGold
                          : Colors.white,
                    ),
                  ),
                  IconButton(
                    tooltip: zh ? '截图 (F12)' : 'Screenshot (F12)',
                    onPressed: onCaptureScreenshot,
                    icon: const Icon(
                      Icons.photo_camera_outlined,
                      color: Colors.white,
                    ),
                  ),
                  if (onOpenProControls != null)
                    IconButton(
                      tooltip: zh
                          ? 'A-B 复读 / 旋转 / 音频增益'
                          : 'Pro Controls (A-B / Rotate / DRC)',
                      onPressed: onOpenProControls,
                      icon: Icon(
                        Icons.auto_fix_high_rounded,
                        color: proControlsActive
                            ? FiraPalette.darkFlameGold
                            : Colors.white,
                      ),
                    ),
                  if (showMiniWindowToggle && onToggleMiniWindow != null)
                    IconButton(
                      tooltip: zh ? '置顶小窗' : 'Always-on-Top Mini Window',
                      onPressed: onToggleMiniWindow,
                      icon: Icon(
                        Icons.picture_in_picture_alt_rounded,
                        color: isMiniWindow
                            ? FiraPalette.darkCinemaCyan
                            : Colors.white,
                      ),
                    ),
                  if (showAndroidPipButton && onEnterAndroidPip != null)
                    IconButton(
                      key: const Key('osd_android_pip_btn'),
                      tooltip: zh ? '画中画 (PiP)' : 'Picture-in-Picture',
                      onPressed: onEnterAndroidPip,
                      icon: const Icon(
                        Icons.picture_in_picture_alt_rounded,
                        color: Colors.white,
                      ),
                    ),
                  IconButton(
                    tooltip: zh ? '4K HDR / Anime4K 与解码设置' : 'Video, HDR & Shaders',
                    onPressed: onOpenEngineSettings,
                    icon: const Icon(Icons.tune_rounded, color: Colors.white),
                  ),
                  IconButton(
                    tooltip: l10n.castTitle,
                    onPressed: onOpenCast,
                    icon: const Icon(Icons.cast_rounded, color: Colors.white),
                  ),
                  IconButton(
                    tooltip: zh ? '媒体信息 HUD (I / Tab)' : 'Media Stats HUD (I / Tab)',
                    onPressed: onToggleStatsHud,
                    icon: Icon(
                      Icons.query_stats_rounded,
                      color: showStatsHud ? FiraPalette.darkCinemaCyan : Colors.white,
                    ),
                  ),
                  IconButton(
                    tooltip: zh ? '锁定屏幕 (L)' : 'Lock Screen (L)',
                    onPressed: onToggleLock,
                    icon: const Icon(Icons.lock_outline_rounded, color: Colors.white),
                  ),
                ],
              ),
            ),
          ] else ...[
            if (showAndroidPipButton && onEnterAndroidPip != null)
              IconButton(
                key: const Key('osd_android_pip_btn'),
                tooltip: zh ? '画中画 (PiP)' : 'Picture-in-Picture',
                onPressed: onEnterAndroidPip,
                icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white),
              ),
            IconButton(
              tooltip: zh ? '画质与解码' : 'Video & Decoder',
              onPressed: onOpenEngineSettings,
              icon: const Icon(Icons.tune_rounded, color: Colors.white),
            ),
            IconButton(
              tooltip: zh ? '锁定屏幕' : 'Lock Screen',
              onPressed: onToggleLock,
              icon: const Icon(Icons.lock_outline_rounded, color: Colors.white),
            ),
            PopupMenuButton<String>(
              key: const Key('osd_top_more_menu_btn'),
              tooltip: zh ? '更多功能' : 'More',
              icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
              onSelected: (v) {
                switch (v) {
                  case 'chapters':
                    onOpenChapters();
                  case 'danmaku':
                    onOpenDanmaku();
                  case 'shot':
                    onCaptureScreenshot();
                  case 'pro':
                    onOpenProControls?.call();
                  case 'sleep':
                    onOpenSleepTimer?.call();
                  case 'sync':
                    onOpenSyncPlay?.call();
                  case 'cast':
                    onOpenCast();
                  case 'stats':
                    onToggleStatsHud();
                }
              },
              itemBuilder: (_) => [
                if (hasChapters)
                  PopupMenuItem(
                    value: 'chapters',
                    child: Text(zh ? '章节导航' : 'Chapters'),
                  ),
                PopupMenuItem(
                  value: 'danmaku',
                  child: Text(zh ? '弹幕设置' : 'Danmaku'),
                ),
                PopupMenuItem(
                  value: 'shot',
                  child: Text(zh ? '画面截图' : 'Screenshot'),
                ),
                if (onOpenProControls != null)
                  PopupMenuItem(
                    value: 'pro',
                    child: Text(zh ? 'A-B 复读 / 旋转 / 增益' : 'Pro Controls'),
                  ),
                if (onOpenSleepTimer != null)
                  PopupMenuItem(
                    value: 'sleep',
                    child: Text(l10n.playerSleepTimerTitle),
                  ),
                if (onOpenSyncPlay != null)
                  PopupMenuItem(
                    value: 'sync',
                    child: Text(l10n.syncPlayTitle),
                  ),
                PopupMenuItem(value: 'cast', child: Text(l10n.castTitle)),
                PopupMenuItem(
                  value: 'stats',
                  child: Text(zh ? '媒体信息 HUD' : 'Media Stats HUD'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class VideoPlayerBottomBar extends StatelessWidget {
  const VideoPlayerBottomBar({
    super.key,
    required this.timelineListenable,
    required this.positionVN,
    required this.durationVN,
    required this.bufferVN,
    this.osdVisibleListenable,
    this.sliderDragMsListenable,
    this.scrubPreviewPosListenable,
    this.playingListenable,
    this.volumeListenable,
    this.scrubPreviewPos,
    this.sliderDragMs,
    required this.playing,
    required this.volume,
    required this.speed,
    required this.speedSteps,
    this.chapters = const [],
    this.hasPreviousEpisode = false,
    this.hasNextEpisode = false,
    this.hasRouteSwitcher = false,
    this.qualityLabel,
    this.liveSpecStrip,
    this.onRequestTrickplayFrame,
    this.onPreviousEpisode,
    this.onNextEpisode,
    this.onOpenRoutes,
    this.onOpenQuality,
    required this.onSliderStart,
    required this.onSliderChange,
    required this.onSliderEnd,
    required this.onSeekRelative,
    required this.onPlayOrPause,
    required this.onToggleMute,
    required this.onSelectSpeed,
    required this.onOpenAudioTracks,
    required this.onOpenSubtitleTracks,
  });

  final Listenable timelineListenable;
  final ValueNotifier<Duration> positionVN;
  final ValueNotifier<Duration> durationVN;
  final ValueNotifier<Duration> bufferVN;
  final ValueListenable<bool>? osdVisibleListenable;
  final ValueListenable<double?>? sliderDragMsListenable;
  final ValueListenable<Duration?>? scrubPreviewPosListenable;
  final ValueListenable<bool>? playingListenable;
  final ValueListenable<double>? volumeListenable;
  final Duration? scrubPreviewPos;
  final double? sliderDragMs;
  final bool playing;
  final double volume;
  final double speed;
  final List<double> speedSteps;
  final List<FiraPlayerChapter> chapters;
  final bool hasPreviousEpisode;
  final bool hasNextEpisode;
  final bool hasRouteSwitcher;
  final String? qualityLabel;
  final Widget? liveSpecStrip;
  final TrickplayFrameLoader? onRequestTrickplayFrame;
  final VoidCallback? onPreviousEpisode;
  final VoidCallback? onNextEpisode;
  final VoidCallback? onOpenRoutes;
  final VoidCallback? onOpenQuality;
  final VoidCallback onSliderStart;
  final ValueChanged<double> onSliderChange;
  final ValueChanged<double> onSliderEnd;
  final ValueChanged<Duration> onSeekRelative;
  final VoidCallback onPlayOrPause;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onSelectSpeed;
  final VoidCallback onOpenAudioTracks;
  final VoidCallback onOpenSubtitleTracks;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;

    final seekAnimation = Listenable.merge([
      timelineListenable,
      ?sliderDragMsListenable,
      ?scrubPreviewPosListenable,
    ]);

    Widget buildSeekRow() => AnimatedBuilder(
      animation: seekAnimation,
      builder: (_, _) {
        final dur = durationVN.value;
        final totalMs = dur.inMilliseconds.clamp(1, 1 << 40);
        final activeScrub = scrubPreviewPosListenable?.value ?? scrubPreviewPos;
        final activeDrag = sliderDragMsListenable?.value ?? sliderDragMs;
        final livePos = activeScrub ??
            (activeDrag != null
                ? Duration(milliseconds: activeDrag.round())
                : positionVN.value);
        final posMs = livePos.inMilliseconds.clamp(0, totalMs);
        final bufMs = bufferVN.value.inMilliseconds.clamp(0, totalMs);
        return Row(
          children: [
            Text(
              formatPlayerDuration(livePos),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            Expanded(
              child: ChapterSeekbarTrack(
                valueMs: posMs.toDouble(),
                bufferMs: bufMs.toDouble(),
                maxMs: totalMs.toDouble(),
                chapters: chapters,
                activeColor: colors.accent,
                isScrubbing: activeDrag != null || activeScrub != null,
                onRequestTrickplayFrame: onRequestTrickplayFrame,
                onChangeStart: onSliderStart,
                onChanged: onSliderChange,
                onChangeEnd: onSliderEnd,
              ),
            ),
            Text(
              formatPlayerDuration(dur),
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        );
      },
    );

    final compact = MediaQuery.sizeOf(context).width < 780;

    return Container(
      padding: EdgeInsets.fromLTRB(
        compact ? FiraSpacing.sm : FiraSpacing.lg,
        FiraSpacing.xl,
        compact ? FiraSpacing.sm : FiraSpacing.lg,
        MediaQuery.paddingOf(context).bottom + FiraSpacing.md,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            FiraPalette.oledBackground.withValues(alpha: 0.85),
            Colors.transparent,
          ],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?liveSpecStrip,
          if (osdVisibleListenable != null)
            ValueListenableBuilder<bool>(
              valueListenable: osdVisibleListenable!,
              builder: (_, visible, _) => visible
                  ? buildSeekRow()
                  : const SizedBox(height: 48),
            )
          else
            buildSeekRow(),
          Row(
            children: [
              if (hasPreviousEpisode && onPreviousEpisode != null && !compact)
                IconButton(
                  tooltip: 'Previous',
                  onPressed: onPreviousEpisode,
                  icon: const Icon(
                    Icons.skip_previous_rounded,
                    color: Colors.white,
                  ),
                ),
              if (!compact)
                IconButton(
                  onPressed: () => onSeekRelative(const Duration(seconds: -10)),
                  icon: const Icon(
                    Icons.replay_10_rounded,
                    color: Colors.white,
                  ),
                ),
              if (playingListenable != null)
                ValueListenableBuilder<bool>(
                  valueListenable: playingListenable!,
                  builder: (_, isPlaying, _) => IconButton(
                    iconSize: compact ? 32 : 36,
                    onPressed: onPlayOrPause,
                    icon: Icon(
                      isPlaying
                          ? Icons.pause_circle_filled_rounded
                          : Icons.play_circle_filled_rounded,
                      color: colors.accent,
                    ),
                  ),
                )
              else
                IconButton(
                  iconSize: compact ? 32 : 36,
                  onPressed: onPlayOrPause,
                  icon: Icon(
                    playing
                        ? Icons.pause_circle_filled_rounded
                        : Icons.play_circle_filled_rounded,
                    color: colors.accent,
                  ),
                ),
              if (!compact)
                IconButton(
                  onPressed: () => onSeekRelative(const Duration(seconds: 10)),
                  icon: const Icon(
                    Icons.forward_10_rounded,
                    color: Colors.white,
                  ),
                ),
              TextButton(
                key: const Key('osd_quick_skip_op_btn'),
                onPressed: () => onSeekRelative(const Duration(seconds: 85)),
                style: TextButton.styleFrom(
                  foregroundColor: FiraPalette.darkFlameGold,
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? FiraSpacing.xs : FiraSpacing.sm,
                  ),
                  minimumSize: const Size(0, 34),
                ),
                child: Text(
                  compact ? '+85s' : (zh ? '+85s 跳过片头' : '+85s OP'),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (hasNextEpisode && onNextEpisode != null)
                IconButton(
                  tooltip: 'Next',
                  visualDensity: compact ? VisualDensity.compact : null,
                  onPressed: onNextEpisode,
                  icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
                ),
              if (!compact)
                if (volumeListenable != null)
                  ValueListenableBuilder<double>(
                    valueListenable: volumeListenable!,
                    builder: (_, vol, _) => IconButton(
                      onPressed: onToggleMute,
                      icon: Icon(
                        vol <= 0
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                        color: Colors.white,
                      ),
                    ),
                  )
                else
                  IconButton(
                    onPressed: onToggleMute,
                    icon: Icon(
                      volume <= 0
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      color: Colors.white,
                    ),
                  ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasRouteSwitcher && onOpenRoutes != null)
                          IconButton(
                            key: const Key('osd_routes_btn'),
                            tooltip: l10n.playerRoutesTitle,
                            visualDensity: compact ? VisualDensity.compact : null,
                            onPressed: onOpenRoutes,
                            icon: const Icon(
                              Icons.playlist_play_rounded,
                              color: Colors.white,
                            ),
                          ),
                        if (onOpenQuality != null && !compact)
                          TextButton(
                            key: const Key('osd_quality_btn'),
                            onPressed: onOpenQuality,
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: FiraSpacing.sm,
                              ),
                              minimumSize: const Size(0, 36),
                            ),
                            child: Text(
                              qualityLabel ?? l10n.playerQualityOriginal,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        PopupMenuButton<double>(
                          tooltip: l10n.playerSpeed,
                          onSelected: onSelectSpeed,
                          itemBuilder: (_) => speedSteps
                              .map(
                                (s) => PopupMenuItem<double>(
                                  value: s,
                                  child: Text('${s}x'),
                                ),
                              )
                              .toList(),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.sm,
                              vertical: FiraSpacing.xs,
                            ),
                            child: Text(
                              '${speed}x',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.playerAudio,
                          visualDensity: compact ? VisualDensity.compact : null,
                          onPressed: onOpenAudioTracks,
                          icon: const Icon(
                            Icons.audiotrack_rounded,
                            color: Colors.white,
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.playerSubtitles,
                          visualDensity: compact ? VisualDensity.compact : null,
                          onPressed: onOpenSubtitleTracks,
                          icon: const Icon(
                            Icons.subtitles_rounded,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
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
  });

  final double topPad;
  final FiraPlaybackTarget target;
  final ValueNotifier<bool> bufferingVN;
  final ValueNotifier<Duration> positionVN;
  final ValueNotifier<Duration> durationVN;
  final ValueNotifier<Duration> bufferVN;
  final Listenable timelineListenable;
  final ValueNotifier<FiraLivePlaybackTelemetry> telemetryVN;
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

  @override
  Widget build(BuildContext context) {
    Widget buildFeedback() {
      final pill = buildPlayerCenterFeedbackPill(
        dragMode: dragMode,
        brightness: brightnessListenable?.value ?? brightness,
        volume: volumeListenable?.value ?? volume,
        seekOrigin: seekOrigin,
        scrubPreviewPos: scrubPreviewPosListenable?.value ?? scrubPreviewPos,
        transientFeedback:
            transientFeedbackListenable?.value ?? transientFeedback,
      );
      return pill != null
          ? IgnorePointer(child: Center(child: pill))
          : const SizedBox.shrink();
    }

    final feedbackListenable = Listenable.merge([
      ?transientFeedbackListenable,
      ?scrubPreviewPosListenable,
      ?volumeListenable,
      ?brightnessListenable,
    ]);

    Widget buildIntroSkip(bool osdVisible) {
      if (locked ||
          autoNextSecondsLeft != null ||
          (skipSegments.isEmpty && !(osdVisible && onMarkIntroHere != null))) {
        return const SizedBox.shrink();
      }
      return Positioned(
        right: FiraSpacing.xl,
        bottom: 112,
        child: IntroSkipOverlay(
          positionListenable: positionVN,
          skipSegments: skipSegments,
          hasNextEpisode: queue?.hasNext ?? false,
          autoSkipEnabled: autoSkipIntro,
          showMarkIntroAction: osdVisible,
          onSkipTo: onSkipTo,
          onNextEpisode: onPlayNextEpisode,
          onMarkIntroHere: onMarkIntroHere,
        ),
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
            builder: (_, osdVis, _) => buildIntroSkip(osdVis),
          )
        else
          buildIntroSkip(showOsd),
        if (autoNextSecondsLeft != null && queue?.nextItem != null)
          Positioned(
            right: FiraSpacing.xl,
            bottom: 112,
            child: NextEpisodeCountdownCard(
              nextTitle: queue!.nextItem!.title,
              secondsLeft: autoNextSecondsLeft!,
              onPlayNow: onPlayNextEpisode ?? () {},
              onCancel: onCancelAutoNext,
            ),
          ),
        if (showStatsHud)
          Positioned(
            top: topPad + 68,
            left: FiraSpacing.lg,
            child: RepaintBoundary(
              child: ValueListenableBuilder<FiraLivePlaybackTelemetry>(
                valueListenable: telemetryVN,
                builder: (_, telemetry, _) => VideoPlayerStatsHud(
                  viaProxy: target.viaProxy,
                  container: target.container,
                  fileSizeBytes: target.sizeBytes,
                  videoWidth: videoWidth,
                  videoHeight: videoHeight,
                  videoParams: videoParams,
                  activeTrack: activeTrack,
                  telemetry: telemetry,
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
        if (speedBoostActive)
          Positioned(
            top: topPad + FiraSpacing.xl,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: Builder(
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
