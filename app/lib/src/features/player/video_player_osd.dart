// 播放器顶部/底部 OSD 控制栏（含进度条章节刻度 PLY-09）、音轨/字幕/章节抽屉与辅助浮层。
// 全部颜色严格来自 tokens.dart（零硬编码十六进制色值）。

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'android_player_device_bridge.dart';
import 'player_bookmarks_sheet.dart';
import 'player_cinema_drawers.dart';
import 'player_engine.dart';
import 'player_queue_drawer.dart';
import 'video_player_hud.dart';
import 'video_player_mobile_status.dart';
import 'video_player_osd_controls.dart';

export 'intro_skip_overlay.dart';
export 'player_cinema_drawers.dart';
export 'player_queue_drawer.dart';
export 'player_seek_preview.dart';
export 'player_shortcuts_sheet.dart';
export 'player_time_hud_pill.dart';
export 'player_track_modals.dart';
export 'up_next_overlay.dart';
export 'video_player_mobile_status.dart';
export 'video_player_osd_controls.dart';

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
    this.showAlwaysOnTopButton = false,
    this.isAlwaysOnTop = false,
    this.onToggleAlwaysOnTop,
    this.onOpenBookmarks,
    this.showAndroidPipButton = false,
    this.hasBlurayMenu = false,
    this.sleepTimerLabel,
    this.syncPlayParticipants = 0,
    this.afrBadgeLabel,
    this.hdrBadgeLabel,
    this.canToggleTabletop = false,
    this.isTabletopMode = false,
    this.hasRouteSwitcher = false,
    this.hasQueue = false,
    this.qualityLabel,
    this.showMobileSystemStatus = false,
    this.orientationLock = PlayerOrientationLock.auto,
    this.onToggleOrientationLock,
    this.batteryStatus,
    this.batteryStatusListenable,
    this.clock,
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
    this.onOpenQuickTracks,
    this.onOpenRoutes,
    this.onOpenQueue,
    this.onOpenQuality,
    this.onToggleTabletop,
    this.onOpenShortcuts,
    required this.onOpenEngineSettings,
    required this.onOpenCast,
    required this.onToggleStatsHud,
    required this.onToggleLock,
    this.onMenuOpened,
    this.onMenuClosed,
  });

  final FiraPlaybackTarget target;
  final bool hasChapters;
  final bool showStatsHud;
  final bool danmakuEnabled;
  final bool proControlsActive;
  final bool showMiniWindowToggle;
  final bool isMiniWindow;
  final bool showAlwaysOnTopButton;
  final bool isAlwaysOnTop;
  final VoidCallback? onToggleAlwaysOnTop;
  final VoidCallback? onOpenBookmarks;
  final bool showAndroidPipButton;
  final bool hasBlurayMenu;
  final String? sleepTimerLabel;
  final int syncPlayParticipants;
  final String? afrBadgeLabel;
  final String? hdrBadgeLabel;
  final bool canToggleTabletop;
  final bool isTabletopMode;
  final bool hasRouteSwitcher;
  final bool hasQueue;
  final String? qualityLabel;
  final bool showMobileSystemStatus;
  final PlayerOrientationLock orientationLock;
  final VoidCallback? onToggleOrientationLock;
  final AndroidBatteryStatus? batteryStatus;
  final ValueListenable<AndroidBatteryStatus?>? batteryStatusListenable;
  final DateTime Function()? clock;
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
  final VoidCallback? onOpenQuickTracks;
  final VoidCallback? onOpenRoutes;
  final VoidCallback? onOpenQueue;
  final VoidCallback? onOpenQuality;
  final VoidCallback? onToggleTabletop;
  final VoidCallback? onOpenShortcuts;
  final VoidCallback onOpenEngineSettings;
  final VoidCallback onOpenCast;
  final VoidCallback onToggleStatsHud;
  final VoidCallback onToggleLock;
  final VoidCallback? onMenuOpened;
  final VoidCallback? onMenuClosed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 780;
    final showStatusPill = showMobileSystemStatus ||
        onToggleOrientationLock != null ||
        batteryStatus != null ||
        batteryStatusListenable != null;
    final inlineStatusPill = showStatusPill && width >= 540;
    final stackedStatusPill = showStatusPill && width < 540;
    const minHitStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(48, 48)),
      padding: WidgetStatePropertyAll(EdgeInsets.zero),
      tapTargetSize: MaterialTapTargetSize.padded,
    );

    // Max 4 primary icons in the right Liquid Glass pill at every width (no 12-icon clutter).
    final hasAnyActiveOverflowFeature = showStatsHud ||
        danmakuEnabled ||
        proControlsActive ||
        sleepTimerLabel != null ||
        syncPlayParticipants > 0 ||
        isMiniWindow;

    Widget buildMobileStatusPill() => OsdMobileSystemStatusPill(
      orientationLock: orientationLock,
      onToggleOrientationLock: onToggleOrientationLock,
      batteryStatus: batteryStatus,
      batteryStatusListenable: batteryStatusListenable,
      clock: clock,
      compact: compact,
    );

    return Container(
      padding: EdgeInsets.fromLTRB(
        compact ? FiraSpacing.sm : FiraSpacing.lg,
        MediaQuery.paddingOf(context).top + FiraSpacing.sm,
        compact ? FiraSpacing.sm : FiraSpacing.lg,
        FiraSpacing.lg,
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            FiraPalette.oledBackground.withValues(alpha: 0.14),
            FiraPalette.oledBackground.withValues(alpha: 0.03),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (stackedStatusPill) ...[
            Align(
              alignment: Alignment.centerRight,
              child: buildMobileStatusPill(),
            ),
            const SizedBox(height: FiraSpacing.xs),
          ],
          Row(
        children: [
          // Left Liquid Glass Floating Pill: Back + Title/Episode + subtle AFR/HDR badge
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FiraGlassSurface(
                key: const Key('osd_top_left_pill'),
                tier: FiraGlassTier.pill,
                enableDesktopBlur: true,
                showSpecularRim: true,
                showShadow: false,
                tintColor: FiraPalette.darkSurfaceElevated,
                opacity: FiraGlassTokens.osdOpacity,
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 2 : FiraSpacing.sm,
                  vertical: 2,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: l10n.playerBack,
                      style: minHitStyle,
                      onPressed: onBack,
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Flexible(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: compact ? FiraSpacing.sm : FiraSpacing.md,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              target.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: compact ? 14 : 15.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.2,
                              ),
                            ),
                            if (target.subtitle != null &&
                                target.subtitle!.isNotEmpty)
                              Text(
                                target.subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.70),
                                  fontSize: 11.5,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (afrBadgeLabel != null)
                      OsdTopPillBadge(
                        key: const Key('osd_top_afr_badge'),
                        label: afrBadgeLabel!,
                        color: Colors.white.withValues(alpha: 0.90),
                        subtle: true,
                      ),
                    if (hdrBadgeLabel != null && !compact)
                      OsdTopPillBadge(
                        key: const Key('osd_top_hdr_badge'),
                        label: hdrBadgeLabel!,
                        color: Colors.white.withValues(alpha: 0.90),
                        subtle: true,
                      ),
                    if (!compact && afrBadgeLabel == null)
                      OsdTopPillBadge(
                        label: target.viaProxy
                            ? l10n.playerProxyBadge
                            : l10n.playerDirectBadge,
                        color: Colors.white.withValues(alpha: 0.84),
                        subtle: true,
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.sm),

          // Active session status pills (shown ONLY while SyncPlay or Sleep Timer is actively running)
          if (!compact &&
              ((syncPlayParticipants > 0 && onOpenSyncPlay != null) ||
                  (sleepTimerLabel != null && onOpenSleepTimer != null))) ...[
            OsdActiveSessionStatusPill(
              syncPlayParticipants: syncPlayParticipants,
              sleepTimerLabel: sleepTimerLabel,
              syncPlayTooltip: l10n.syncPlayTitle,
              sleepTimerTooltip: l10n.playerSleepTimerTitle,
              onOpenSyncPlay: onOpenSyncPlay,
              onOpenSleepTimer: onOpenSleepTimer,
            ),
            const SizedBox(width: FiraSpacing.xs),
          ],

          if (inlineStatusPill) ...[
            buildMobileStatusPill(),
            const SizedBox(width: FiraSpacing.xs),
          ],

          // Right Liquid Glass Floating Pill: strictly max 3 icons + More (•••) overflow
          // (QuickTracks removed per UI_DESIGN_SPEC §5.4 — audio/subtitles live in bottom bar).
          FiraGlassSurface(
            key: const Key('osd_top_right_pill'),
            tier: FiraGlassTier.pill,
            enableDesktopBlur: true,
            showSpecularRim: true,
            showShadow: false,
            tintColor: FiraPalette.darkSurfaceElevated,
            opacity: FiraGlassTokens.osdOpacity,
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
            child: IconButtonTheme(
              data: const IconButtonThemeData(style: minHitStyle),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasBlurayMenu && onOpenBlurayMenu != null)
                    IconButton(
                      key: const Key('osd_bluray_menu_btn'),
                      tooltip: l10n.playerOsdDiscMenu,
                      onPressed: onOpenBlurayMenu,
                      icon: const Icon(
                        Icons.album_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    )
                  else if (showAndroidPipButton && onEnterAndroidPip != null)
                    IconButton(
                      key: const Key('osd_android_pip_btn'),
                      tooltip: l10n.playerOsdPip,
                      onPressed: onEnterAndroidPip,
                      icon: const Icon(
                        Icons.picture_in_picture_alt_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    )
                  else
                    IconButton(
                      key: const Key('osd_top_cast_btn'),
                      tooltip: l10n.castTitle,
                      onPressed: onOpenCast,
                      icon: const Icon(
                        Icons.cast_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                  IconButton(
                    key: const Key('osd_top_settings_btn'),
                    tooltip: l10n.playerOsdVideoShaders,
                    onPressed: onOpenEngineSettings,
                    icon: const Icon(
                      Icons.tune_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  IconButton(
                    key: const Key('osd_top_lock_btn'),
                    tooltip: l10n.playerOsdLockScreenShortcut,
                    onPressed: onToggleLock,
                    icon: const Icon(
                      Icons.lock_outline_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                  PopupMenuButton<String>(
                    key: const Key('osd_top_more_menu_btn'),
                    tooltip: l10n.playerOsdMore,
                    onOpened: onMenuOpened,
                    onCanceled: onMenuClosed,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      color: hasAnyActiveOverflowFeature
                          ? FiraPalette.darkAccent
                          : Colors.white,
                      size: 21,
                    ),
                    onSelected: (v) {
                      onMenuClosed?.call();
                      switch (v) {
                        case 'queue':
                          onOpenQueue?.call();
                        case 'routes':
                          onOpenRoutes?.call();
                        case 'quality':
                          onOpenQuality?.call();
                        case 'chapters':
                          onOpenChapters();
                        case 'danmaku':
                          onOpenDanmaku();
                        case 'shot':
                          onCaptureScreenshot();
                        case 'pro':
                          onOpenProControls?.call();
                        case 'mini':
                          onToggleMiniWindow?.call();
                        case 'pin':
                          onToggleAlwaysOnTop?.call();
                        case 'bookmarks':
                          onOpenBookmarks?.call();
                        case 'sleep':
                          onOpenSleepTimer?.call();
                        case 'sync':
                          onOpenSyncPlay?.call();
                        case 'cast':
                          onOpenCast();
                        case 'stats':
                          onToggleStatsHud();
                        case 'shortcuts':
                          onOpenShortcuts?.call();
                        case 'tabletop':
                          onToggleTabletop?.call();
                        case 'orientation':
                          onToggleOrientationLock?.call();
                      }
                    },
                    itemBuilder: (_) => [
                      if (hasQueue && onOpenQueue != null)
                        PopupMenuItem(
                          key: const Key('osd_more_queue_item'),
                          value: 'queue',
                          child: Builder(
                            builder: (ctx) => OsdOverflowMenuItem(
                              icon: Icons.queue_music_rounded,
                              label: playerQueueMenuLabel(
                                Localizations.localeOf(ctx),
                              ),
                            ),
                          ),
                        ),
                      if (hasRouteSwitcher && onOpenRoutes != null)
                        PopupMenuItem(value: 'routes', child: OsdOverflowMenuItem(icon: Icons.playlist_play_rounded, label: l10n.playerRoutesTitle)),
                      if (onOpenQuality != null)
                        PopupMenuItem(
                          value: 'quality',
                          child: OsdOverflowMenuItem(
                            icon: Icons.high_quality_rounded,
                            label: qualityLabel != null ? '${l10n.playerQualityTitle} ($qualityLabel)' : l10n.playerQualityTitle,
                            active: qualityLabel != null,
                          ),
                        ),
                      if (hasChapters)
                        PopupMenuItem(value: 'chapters', child: OsdOverflowMenuItem(icon: Icons.bookmarks_outlined, label: l10n.playerOsdChapters)),
                      PopupMenuItem(value: 'danmaku', child: OsdOverflowMenuItem(icon: Icons.comment_outlined, label: l10n.playerOsdDanmaku, active: danmakuEnabled)),
                      PopupMenuItem(value: 'shot', child: OsdOverflowMenuItem(icon: Icons.photo_camera_outlined, label: l10n.playerOsdScreenshot)),
                      if (onOpenProControls != null)
                        PopupMenuItem(value: 'pro', child: OsdOverflowMenuItem(icon: Icons.auto_fix_high_rounded, label: l10n.playerOsdProControls, active: proControlsActive)),
                      if (showMiniWindowToggle && onToggleMiniWindow != null)
                        PopupMenuItem(value: 'mini', child: OsdOverflowMenuItem(icon: Icons.picture_in_picture_alt_rounded, label: l10n.playerOsdMiniWindow, active: isMiniWindow)),
                      if (showAlwaysOnTopButton && onToggleAlwaysOnTop != null)
                        PopupMenuItem(key: const Key('osd_more_pin_item'), value: 'pin', child: OsdOverflowMenuItem(icon: isAlwaysOnTop ? Icons.push_pin_rounded : Icons.push_pin_outlined, label: isAlwaysOnTop ? l10n.playerOsdUnpinWindow : l10n.playerOsdAlwaysOnTop, active: isAlwaysOnTop)),
                      if (onOpenBookmarks != null)
                        PopupMenuItem(key: const Key('osd_more_bookmarks_item'), value: 'bookmarks', child: OsdOverflowMenuItem(icon: Icons.bookmark_border_rounded, label: l10n.playerOsdBookmarks)),
                      if (onOpenSleepTimer != null)
                        PopupMenuItem(
                          value: 'sleep',
                          child: OsdOverflowMenuItem(
                            icon: Icons.bedtime_outlined,
                            label: sleepTimerLabel != null ? '${l10n.playerSleepTimerTitle} ($sleepTimerLabel)' : l10n.playerSleepTimerTitle,
                            active: sleepTimerLabel != null,
                          ),
                        ),
                      if (onOpenSyncPlay != null)
                        PopupMenuItem(
                          value: 'sync',
                          child: OsdOverflowMenuItem(
                            icon: Icons.groups_outlined,
                            label: syncPlayParticipants > 0 ? '${l10n.syncPlayTitle} ($syncPlayParticipants)' : l10n.syncPlayTitle,
                            active: syncPlayParticipants > 0,
                          ),
                        ),
                      if ((hasBlurayMenu && onOpenBlurayMenu != null) || (showAndroidPipButton && onEnterAndroidPip != null))
                        PopupMenuItem(value: 'cast', child: OsdOverflowMenuItem(icon: Icons.cast_rounded, label: l10n.castTitle)),
                      PopupMenuItem(value: 'stats', child: OsdOverflowMenuItem(icon: Icons.query_stats_rounded, label: l10n.playerOsdStatsHud, active: showStatsHud)),
                      if (onOpenShortcuts != null)
                        PopupMenuItem(
                          key: const Key('osd_more_shortcuts_item'),
                          value: 'shortcuts',
                          child: Builder(
                            builder: (ctx) {
                              final locale = Localizations.localeOf(ctx);
                              final isHant = locale.scriptCode == 'Hant' || locale.countryCode == 'TW' || locale.countryCode == 'HK';
                              final label = switch (locale.languageCode) {
                                'zh' when isHant => '快捷鍵一覽 (?)',
                                'zh' => '快捷键一览 (?)',
                                'ja' => 'キーボードショートカット (?)',
                                _ => 'Keyboard Shortcuts (?)',
                              };
                              return OsdOverflowMenuItem(icon: Icons.keyboard_rounded, label: label);
                            },
                          ),
                        ),
                      if (onToggleOrientationLock != null)
                        PopupMenuItem(
                          value: 'orientation',
                          child: OsdOverflowMenuItem(
                            icon: orientationLock.icon,
                            label: orientationLock.localizedLabel(
                              Localizations.localeOf(context),
                            ),
                            active:
                                orientationLock != PlayerOrientationLock.auto,
                          ),
                        ),
                      if (canToggleTabletop && onToggleTabletop != null)
                        PopupMenuItem(
                          value: 'tabletop',
                          child: OsdOverflowMenuItem(
                            icon: Icons.splitscreen_rounded,
                            label: isTabletopMode ? l10n.playerExitTabletopMode : l10n.playerTabletopMode,
                            active: isTabletopMode,
                          ),
                        ),
                    ],
                  ),
                ],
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
    this.abLoopStart,
    this.abLoopEnd,
    this.bookmarks = const [],
    this.onTapBookmark,
    this.hasPreviousEpisode = false,
    this.hasNextEpisode = false,
    this.hasRouteSwitcher = false,
    this.showQuickSkipOp = true,
    this.videoFit = FiraVideoFit.contain,
    this.showFullscreenButton = false,
    this.isFullScreen = false,
    this.qualityLabel,
    this.liveSpecStrip,
    this.onRequestTrickplayFrame,
    this.onPreviousEpisode,
    this.onNextEpisode,
    this.onOpenRoutes,
    this.onOpenQuality,
    this.onOpenChapters,
    this.onVolumeChanged,
    this.onToggleFitCrop,
    this.onToggleFullscreen,
    required this.onSliderStart,
    required this.onSliderChange,
    required this.onSliderEnd,
    required this.onSeekRelative,
    required this.onPlayOrPause,
    required this.onToggleMute,
    required this.onSelectSpeed,
    required this.onOpenAudioTracks,
    required this.onOpenSubtitleTracks,
    this.onOpenUnifiedTracks,
    this.onMenuOpened,
    this.onMenuClosed,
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
  final Duration? abLoopStart;
  final Duration? abLoopEnd;
  final List<FiraVideoBookmark> bookmarks;
  final ValueChanged<FiraVideoBookmark>? onTapBookmark;
  final bool hasPreviousEpisode;
  final bool hasNextEpisode;
  final bool hasRouteSwitcher;
  final bool showQuickSkipOp;
  final FiraVideoFit videoFit;
  final bool showFullscreenButton;
  final bool isFullScreen;
  final String? qualityLabel;
  final Widget? liveSpecStrip;
  final TrickplayFrameLoader? onRequestTrickplayFrame;
  final VoidCallback? onPreviousEpisode;
  final VoidCallback? onNextEpisode;
  final VoidCallback? onOpenRoutes;
  final VoidCallback? onOpenQuality;
  final VoidCallback? onOpenChapters;
  final ValueChanged<double>? onVolumeChanged;
  final VoidCallback? onToggleFitCrop;
  final VoidCallback? onToggleFullscreen;
  final VoidCallback onSliderStart;
  final ValueChanged<double> onSliderChange;
  final ValueChanged<double> onSliderEnd;
  final ValueChanged<Duration> onSeekRelative;
  final VoidCallback onPlayOrPause;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onSelectSpeed;
  final VoidCallback onOpenAudioTracks;
  final VoidCallback onOpenSubtitleTracks;
  final VoidCallback? onOpenUnifiedTracks;
  final VoidCallback? onMenuOpened;
  final VoidCallback? onMenuClosed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;

    final seekAnimation = Listenable.merge([
      timelineListenable,
      ?sliderDragMsListenable,
      ?scrubPreviewPosListenable,
    ]);

    Widget buildSeekRow() => RepaintBoundary(
      child: AnimatedBuilder(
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
                  abLoopStart: abLoopStart,
                  abLoopEnd: abLoopEnd,
                  bookmarks: bookmarks,
                  onTapBookmark: onTapBookmark,
                  activeColor: colors.accent,
                  isScrubbing: activeDrag != null || activeScrub != null,
                  previewGap:
                      (liveSpecStrip != null || chapters.isNotEmpty) ? 44.0 : 16.0,
                  onRequestTrickplayFrame: onRequestTrickplayFrame,
                  onChangeStart: onSliderStart,
                  onChanged: onSliderChange,
                  onChangeEnd: onSliderEnd,
                ),
              ),
              OsdDurationToggleLabel(
                position: livePos,
                duration: dur,
                speed: speed,
              ),
            ],
          );
        },
      ),
    );

    final screenWidth = MediaQuery.sizeOf(context).width;
    final compact = screenWidth < 780;
    final veryNarrow = screenWidth < 420;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    const minHitStyle = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(48, 48)),
      padding: WidgetStatePropertyAll(EdgeInsets.zero),
      tapTargetSize: MaterialTapTargetSize.padded,
    );

    Widget buildPlayPauseBtn(bool isPlaying) => OsdTactileButton(
      key: const Key('osd_play_pause_tactile'),
      child: IconButton(
        style: minHitStyle,
        iconSize: compact ? 32 : 36,
        onPressed: onPlayOrPause,
        icon: AnimatedSwitcher(
          duration: disableAnimations ? Duration.zero : FiraDurations.fast,
          transitionBuilder: (child, anim) => ScaleTransition(
            scale: Tween<double>(begin: 0.85, end: 1.0).animate(anim),
            child: FadeTransition(opacity: anim, child: child),
          ),
          child: Icon(
            isPlaying
                ? Icons.pause_circle_filled_rounded
                : Icons.play_circle_filled_rounded,
            key: ValueKey('play_icon_$isPlaying'),
            color: colors.accent,
          ),
        ),
      ),
    );

    return Container(
      padding: EdgeInsets.fromLTRB(
        compact ? FiraSpacing.sm : FiraSpacing.lg,
        FiraSpacing.lg,
        compact ? FiraSpacing.sm : FiraSpacing.lg,
        MediaQuery.paddingOf(context).bottom + (compact ? FiraSpacing.sm : FiraSpacing.md),
      ),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            FiraPalette.oledBackground.withValues(alpha: 0.14),
            FiraPalette.oledBackground.withValues(alpha: 0.03),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ),
      ),
      child: FiraGlassSurface(
        key: const Key('osd_bottom_glass_capsule'),
        tier: FiraGlassTier.bar,
        enableDesktopBlur: true,
        showSpecularRim: true,
        showShadow: false,
        tintColor: FiraPalette.darkSurfaceElevated,
        opacity: FiraGlassTokens.osdOpacity,
        borderRadius: BorderRadius.circular(FiraRadius.xl),
        padding: EdgeInsets.fromLTRB(
          compact ? FiraSpacing.sm : FiraSpacing.lg,
          FiraSpacing.sm,
          compact ? FiraSpacing.sm : FiraSpacing.lg,
          FiraSpacing.xs + 2,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          if (osdVisibleListenable != null)
            ValueListenableBuilder<bool>(
              valueListenable: osdVisibleListenable!,
              builder: (_, visible, _) {
                if (!visible) return const SizedBox(height: 48);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (liveSpecStrip != null || chapters.isNotEmpty)
                      OsdBottomMetaRow(
                        seekAnimation: seekAnimation,
                        positionVN: positionVN,
                        sliderDragMsListenable: sliderDragMsListenable,
                        scrubPreviewPosListenable: scrubPreviewPosListenable,
                        sliderDragMs: sliderDragMs,
                        scrubPreviewPos: scrubPreviewPos,
                        chapters: chapters,
                        liveSpecStrip: liveSpecStrip,
                        onOpenChapters: onOpenChapters,
                      ),
                    buildSeekRow(),
                  ],
                );
              },
            )
          else ...[
            if (liveSpecStrip != null || chapters.isNotEmpty)
              OsdBottomMetaRow(
                seekAnimation: seekAnimation,
                positionVN: positionVN,
                sliderDragMsListenable: sliderDragMsListenable,
                scrubPreviewPosListenable: scrubPreviewPosListenable,
                sliderDragMs: sliderDragMs,
                scrubPreviewPos: scrubPreviewPos,
                chapters: chapters,
                liveSpecStrip: liveSpecStrip,
                onOpenChapters: onOpenChapters,
              ),
            buildSeekRow(),
          ],
          IconButtonTheme(
            data: const IconButtonThemeData(style: minHitStyle),
            child: Row(
            children: [
              if (hasPreviousEpisode && onPreviousEpisode != null && !compact)
                OsdTactileButton(
                  child: IconButton(
                    tooltip: l10n.connectRemotePrevious,
                    onPressed: onPreviousEpisode,
                    icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
                  ),
                ),
              if (!compact)
                OsdTactileButton(
                  child: IconButton(
                    onPressed: () => onSeekRelative(const Duration(seconds: -10)),
                    icon: const Icon(Icons.replay_10_rounded, color: Colors.white),
                  ),
                ),
              if (playingListenable != null)
                ValueListenableBuilder<bool>(
                  valueListenable: playingListenable!,
                  builder: (_, isPlaying, _) => buildPlayPauseBtn(isPlaying),
                )
              else
                buildPlayPauseBtn(playing),
              if (!compact)
                OsdTactileButton(
                  child: IconButton(
                    onPressed: () => onSeekRelative(const Duration(seconds: 10)),
                    icon: const Icon(Icons.forward_10_rounded, color: Colors.white),
                  ),
                ),
              if (showQuickSkipOp)
                OsdTactileButton(
                  child: TextButton(
                    key: const Key('osd_quick_skip_op_btn'),
                    onPressed: () => onSeekRelative(const Duration(seconds: 85)),
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      padding: EdgeInsets.symmetric(
                        horizontal: veryNarrow
                            ? FiraSpacing.xs
                            : (compact ? FiraSpacing.xs + 2 : FiraSpacing.sm),
                      ),
                      minimumSize: Size(veryNarrow ? 44 : 48, 48),
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    child: Text(
                      compact ? '+85s' : l10n.playerOsdSkipOp,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              if (hasNextEpisode && onNextEpisode != null)
                OsdTactileButton(
                  child: IconButton(
                    tooltip: l10n.connectRemoteNext,
                    onPressed: onNextEpisode,
                    icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
                  ),
                ),
              if (!compact)
                OsdDesktopVolumeRow(
                  volume: volume,
                  volumeListenable: volumeListenable,
                  onToggleMute: onToggleMute,
                  onVolumeChanged: onVolumeChanged,
                ),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    child: Row(
                      key: const Key('osd_bottom_right_actions'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Strictly capped at 4 high-frequency actions per UI_DESIGN_SPEC §5.4:
                        // 1. Speed
                        PopupMenuButton<double>(
                          key: const Key('osd_speed_btn'),
                          tooltip: l10n.playerSpeed,
                          onOpened: onMenuOpened,
                          onCanceled: onMenuClosed,
                          onSelected: (s) {
                            onSelectSpeed(s);
                            onMenuClosed?.call();
                          },
                          itemBuilder: (_) => [
                            for (final s in speedSteps)
                              PopupMenuItem<double>(value: s, child: Text('${s}x')),
                          ],
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                            child: Center(
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: veryNarrow ? FiraSpacing.xs + 2 : FiraSpacing.sm,
                                ),
                                child: Text(
                                  '${speed}x',
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          ),
                        ),
                        // 2 & 3. Unify Audio & Subtitles on narrow portrait (<420dp) or when
                        // both Fit/Crop & Fullscreen show so right controls stay <= 4 with >=48dp hits.
                        if (veryNarrow ||
                            (onToggleFitCrop != null &&
                                showFullscreenButton &&
                                onToggleFullscreen != null &&
                                !compact))
                          IconButton(
                            key: const Key('osd_tracks_btn'),
                            tooltip: '${l10n.playerAudio} / ${l10n.playerSubtitles}',
                            onPressed: onOpenUnifiedTracks ?? onOpenSubtitleTracks,
                            icon: const Icon(Icons.subtitles_rounded, color: Colors.white),
                          )
                        else ...[
                          IconButton(
                            key: const Key('osd_audio_btn'),
                            tooltip: l10n.playerAudio,
                            onPressed: onOpenAudioTracks,
                            icon: const Icon(Icons.audiotrack_rounded, color: Colors.white),
                          ),
                          IconButton(
                            key: const Key('osd_subtitles_btn'),
                            tooltip: l10n.playerSubtitles,
                            onPressed: onOpenSubtitleTracks,
                            icon: const Icon(Icons.subtitles_rounded, color: Colors.white),
                          ),
                        ],
                        if (onToggleFitCrop != null)
                          IconButton(
                            key: const Key('osd_fit_crop_btn'),
                            tooltip: videoFit == FiraVideoFit.cover ? l10n.playerOsdFitToScreen : l10n.playerOsdCropToFill,
                            onPressed: onToggleFitCrop,
                            icon: Icon(
                              videoFit == FiraVideoFit.cover ? Icons.fit_screen_rounded : Icons.crop_free_rounded,
                              color: videoFit == FiraVideoFit.cover ? FiraPalette.darkAccent : Colors.white,
                            ),
                          ),
                        if (showFullscreenButton && onToggleFullscreen != null && !compact)
                          IconButton(
                            key: const Key('osd_fullscreen_btn'),
                            tooltip: isFullScreen ? l10n.playerOsdExitFullscreenShortcut : l10n.playerOsdFullscreenShortcut,
                            onPressed: onToggleFullscreen,
                            icon: Icon(isFullScreen ? Icons.fullscreen_exit_rounded : Icons.fullscreen_rounded, color: Colors.white),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            ),
          ),
        ],
      ),
      ),
    );
  }
}
