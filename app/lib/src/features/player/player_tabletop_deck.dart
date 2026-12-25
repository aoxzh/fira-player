// Foldable Tabletop / Flex Mode Video Player Layout & Flame Cinema Liquid Glass Deck.
//
// When a horizontal hinge is half-opened (`FiraAdaptiveInfo.isTabletop`):
// - Top Half (above hinge): pure unobstructed cinema video viewport with tap-only floating title/back pill.
// - Hinge Dead-Zone: solid pure-black spacer matching `hingeBounds.height` (zero UI crosses the physical fold).
// - Bottom Half (below hinge): tactile seekbar, cinema transport row, quick brightness & volume sliders,
//   and an inline quick-tab strip (Audio / Subtitles / Chapters / Episodes / Picture EQ) that never covers video.

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import 'player_cinema_drawers.dart';
import 'player_engine.dart';
import 'player_features.dart';
import 'player_track_selection.dart';
import 'video_player_hud.dart';
import 'video_player_osd_controls.dart';

/// Inline deck tabs rendered inside the lower half of Foldable Tabletop Mode.
enum PlayerTabletopDeckTab { audio, subtitles, chapters, episodes, pictureEq }

/// Complete Foldable Tabletop / Flex Mode split layout:
/// Top unobstructed viewport + exact black hinge dead-zone + Bottom Liquid Glass Tabletop Deck.
class PlayerTabletopLayout extends StatelessWidget {
  const PlayerTabletopLayout({
    super.key,
    required this.videoViewport,
    required this.target,
    required this.osdVisibleListenable,
    required this.timelineListenable,
    required this.positionVN,
    required this.durationVN,
    required this.bufferVN,
    required this.playingListenable,
    required this.volumeListenable,
    required this.brightnessListenable,
    required this.speed,
    required this.speedSteps,
    required this.videoFit,
    required this.tracks,
    required this.activeTrack,
    required this.videoEq,
    this.chapters = const [],
    this.queue,
    this.afrBadgeLabel,
    this.sliderDragMsListenable,
    this.onTapTopViewport,
    required this.onBack,
    this.onExitTabletopMode,
    required this.onPlayOrPause,
    required this.onSeekRelative,
    required this.onSliderStart,
    required this.onSliderChange,
    required this.onSliderEnd,
    required this.onSelectSpeed,
    required this.onToggleFitCrop,
    required this.onBrightnessChanged,
    required this.onVolumeChanged,
    required this.onToggleMute,
    required this.onSelectAudioTrack,
    required this.onSelectSubtitleTrack,
    required this.onSeekChapter,
    this.onSelectEpisode,
    this.onPreviousEpisode,
    this.onNextEpisode,
    required this.onVideoEqChanged,
    this.onOpenEngineSettings,
    this.onToggleStatsHud,
    this.onRequestTrickplayFrame,
  });

  final Widget videoViewport;
  final FiraPlaybackTarget target;
  final ValueListenable<bool> osdVisibleListenable;
  final Listenable timelineListenable;
  final ValueNotifier<Duration> positionVN;
  final ValueNotifier<Duration> durationVN;
  final ValueNotifier<Duration> bufferVN;
  final ValueListenable<bool> playingListenable;
  final ValueListenable<double> volumeListenable;
  final ValueListenable<double> brightnessListenable;
  final double speed;
  final List<double> speedSteps;
  final FiraVideoFit videoFit;
  final Tracks tracks;
  final Track activeTrack;
  final FiraVideoEqState videoEq;
  final List<FiraPlayerChapter> chapters;
  final FiraPlaybackQueue? queue;
  final String? afrBadgeLabel;
  final ValueListenable<double?>? sliderDragMsListenable;
  final VoidCallback? onTapTopViewport;
  final VoidCallback onBack;
  final VoidCallback? onExitTabletopMode;
  final VoidCallback onPlayOrPause;
  final ValueChanged<Duration> onSeekRelative;
  final VoidCallback onSliderStart;
  final ValueChanged<double> onSliderChange;
  final ValueChanged<double> onSliderEnd;
  final ValueChanged<double> onSelectSpeed;
  final VoidCallback onToggleFitCrop;
  final ValueChanged<double> onBrightnessChanged;
  final ValueChanged<double> onVolumeChanged;
  final VoidCallback onToggleMute;
  final ValueChanged<AudioTrack> onSelectAudioTrack;
  final ValueChanged<SubtitleTrack> onSelectSubtitleTrack;
  final ValueChanged<Duration> onSeekChapter;
  final ValueChanged<int>? onSelectEpisode;
  final VoidCallback? onPreviousEpisode;
  final VoidCallback? onNextEpisode;
  final ValueChanged<FiraVideoEqState> onVideoEqChanged;
  final VoidCallback? onOpenEngineSettings;
  final VoidCallback? onToggleStatsHud;
  final TrickplayFrameLoader? onRequestTrickplayFrame;

  @override
  Widget build(BuildContext context) {
    final adaptive = FiraAdaptiveInfo.of(context);
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : adaptive.size.height;
        final rawHingeHeight = adaptive.hingeBounds?.height ?? 0.0;
        final minGap = rawHingeHeight > 0 ? rawHingeHeight : 8.0;
        final (topHeight, gapHeight, bottomHeight) = adaptive
            .hingeSafeVerticalSplit(totalHeight, defaultRatio: 0.46, minGap: minGap);

        return ColoredBox(
          color: Colors.black,
          child: Column(
            children: [
              // 1. Top Half (above hinge): pure unobstructed cinema video viewport
              SizedBox(
                key: const Key('player_tabletop_top_viewport'),
                height: math.max(0.0, topHeight),
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: onTapTopViewport,
                      child: videoViewport,
                    ),
                    Positioned(
                      top: topInset + FiraSpacing.sm,
                      left: FiraSpacing.md,
                      right: FiraSpacing.md,
                      child: ValueListenableBuilder<bool>(
                        valueListenable: osdVisibleListenable,
                        builder: (_, visible, _) => OsdAnimatedChrome(
                          key: const Key('tabletop_top_pill_chrome'),
                          visible: visible,
                          hiddenOffset: const Offset(0, -0.3),
                          child: _TabletopTopFloatingBar(
                            target: target,
                            afrBadgeLabel: afrBadgeLabel,
                            zh: zh,
                            onBack: onBack,
                            onExitTabletopMode: onExitTabletopMode,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // 2. Hinge Dead-Zone: solid pure-black spacer matching physical fold
              SizedBox(
                key: const Key('player_tabletop_hinge_spacer'),
                height: math.max(0.0, gapHeight),
                width: double.infinity,
                child: const ColoredBox(color: Colors.black),
              ),

              // 3. Bottom Half (below hinge): Flame Cinema Liquid Glass Tabletop Deck
              SizedBox(
                key: const Key('player_tabletop_bottom_deck'),
                height: math.max(0.0, bottomHeight),
                width: double.infinity,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    FiraSpacing.md,
                    FiraSpacing.sm,
                    FiraSpacing.md,
                    bottomInset + FiraSpacing.sm,
                  ),
                  child: PlayerTabletopDeck(
                    target: target,
                    timelineListenable: timelineListenable,
                    positionVN: positionVN,
                    durationVN: durationVN,
                    bufferVN: bufferVN,
                    playingListenable: playingListenable,
                    volumeListenable: volumeListenable,
                    brightnessListenable: brightnessListenable,
                    speed: speed,
                    speedSteps: speedSteps,
                    videoFit: videoFit,
                    tracks: tracks,
                    activeTrack: activeTrack,
                    videoEq: videoEq,
                    chapters: chapters,
                    queue: queue,
                    sliderDragMsListenable: sliderDragMsListenable,
                    onPlayOrPause: onPlayOrPause,
                    onSeekRelative: onSeekRelative,
                    onSliderStart: onSliderStart,
                    onSliderChange: onSliderChange,
                    onSliderEnd: onSliderEnd,
                    onSelectSpeed: onSelectSpeed,
                    onToggleFitCrop: onToggleFitCrop,
                    onBrightnessChanged: onBrightnessChanged,
                    onVolumeChanged: onVolumeChanged,
                    onToggleMute: onToggleMute,
                    onSelectAudioTrack: onSelectAudioTrack,
                    onSelectSubtitleTrack: onSelectSubtitleTrack,
                    onSeekChapter: onSeekChapter,
                    onSelectEpisode: onSelectEpisode,
                    onPreviousEpisode: onPreviousEpisode,
                    onNextEpisode: onNextEpisode,
                    onVideoEqChanged: onVideoEqChanged,
                    onOpenEngineSettings: onOpenEngineSettings,
                    onToggleStatsHud: onToggleStatsHud,
                    onRequestTrickplayFrame: onRequestTrickplayFrame,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TabletopTopFloatingBar extends StatelessWidget {
  const _TabletopTopFloatingBar({
    required this.target,
    required this.zh,
    required this.onBack,
    this.afrBadgeLabel,
    this.onExitTabletopMode,
  });

  final FiraPlaybackTarget target;
  final String? afrBadgeLabel;
  final bool zh;
  final VoidCallback onBack;
  final VoidCallback? onExitTabletopMode;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Flexible(
          child: FiraGlassSurface(
            key: const Key('tabletop_top_title_pill'),
            tier: FiraGlassTier.pill,
            enableDesktopBlur: true,
            showShadow: true,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: const Key('tabletop_back_btn'),
                  visualDensity: VisualDensity.compact,
                  onPressed: onBack,
                  icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 20),
                ),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(right: FiraSpacing.md),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          target.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                        if (target.subtitle != null && target.subtitle!.isNotEmpty)
                          Text(
                            target.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.70), fontSize: 11),
                          ),
                      ],
                    ),
                  ),
                ),
                if (afrBadgeLabel != null)
                  Container(
                    margin: const EdgeInsets.only(right: FiraSpacing.sm),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: FiraPalette.darkCinemaCyan.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(FiraRadius.pill),
                    ),
                    child: Text(
                      afrBadgeLabel!,
                      style: const TextStyle(color: FiraPalette.darkCinemaCyan, fontSize: 10, fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (onExitTabletopMode != null) ...[
          const SizedBox(width: FiraSpacing.sm),
          FiraGlassSurface(
            tier: FiraGlassTier.pill,
            enableDesktopBlur: true,
            showShadow: true,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: IconButton(
              key: const Key('tabletop_exit_flex_btn'),
              visualDensity: VisualDensity.compact,
              tooltip: zh ? '退出桌面悬停模式' : 'Exit Tabletop Mode',
              onPressed: onExitTabletopMode,
              icon: const Icon(Icons.fullscreen_rounded, color: Colors.white, size: 20),
            ),
          ),
        ],
      ],
    );
  }
}

/// Lower-screen Flame Cinema Liquid Glass Control & Inline Quick-Tab Deck.
class PlayerTabletopDeck extends StatefulWidget {
  const PlayerTabletopDeck({
    super.key,
    required this.target,
    required this.timelineListenable,
    required this.positionVN,
    required this.durationVN,
    required this.bufferVN,
    required this.playingListenable,
    required this.volumeListenable,
    required this.brightnessListenable,
    required this.speed,
    required this.speedSteps,
    required this.videoFit,
    required this.tracks,
    required this.activeTrack,
    required this.videoEq,
    this.chapters = const [],
    this.queue,
    this.sliderDragMsListenable,
    required this.onPlayOrPause,
    required this.onSeekRelative,
    required this.onSliderStart,
    required this.onSliderChange,
    required this.onSliderEnd,
    required this.onSelectSpeed,
    required this.onToggleFitCrop,
    required this.onBrightnessChanged,
    required this.onVolumeChanged,
    required this.onToggleMute,
    required this.onSelectAudioTrack,
    required this.onSelectSubtitleTrack,
    required this.onSeekChapter,
    this.onSelectEpisode,
    this.onPreviousEpisode,
    this.onNextEpisode,
    required this.onVideoEqChanged,
    this.onOpenEngineSettings,
    this.onToggleStatsHud,
    this.onRequestTrickplayFrame,
  });

  final FiraPlaybackTarget target;
  final Listenable timelineListenable;
  final ValueNotifier<Duration> positionVN;
  final ValueNotifier<Duration> durationVN;
  final ValueNotifier<Duration> bufferVN;
  final ValueListenable<bool> playingListenable;
  final ValueListenable<double> volumeListenable;
  final ValueListenable<double> brightnessListenable;
  final double speed;
  final List<double> speedSteps;
  final FiraVideoFit videoFit;
  final Tracks tracks;
  final Track activeTrack;
  final FiraVideoEqState videoEq;
  final List<FiraPlayerChapter> chapters;
  final FiraPlaybackQueue? queue;
  final ValueListenable<double?>? sliderDragMsListenable;
  final VoidCallback onPlayOrPause;
  final ValueChanged<Duration> onSeekRelative;
  final VoidCallback onSliderStart;
  final ValueChanged<double> onSliderChange;
  final ValueChanged<double> onSliderEnd;
  final ValueChanged<double> onSelectSpeed;
  final VoidCallback onToggleFitCrop;
  final ValueChanged<double> onBrightnessChanged;
  final ValueChanged<double> onVolumeChanged;
  final VoidCallback onToggleMute;
  final ValueChanged<AudioTrack> onSelectAudioTrack;
  final ValueChanged<SubtitleTrack> onSelectSubtitleTrack;
  final ValueChanged<Duration> onSeekChapter;
  final ValueChanged<int>? onSelectEpisode;
  final VoidCallback? onPreviousEpisode;
  final VoidCallback? onNextEpisode;
  final ValueChanged<FiraVideoEqState> onVideoEqChanged;
  final VoidCallback? onOpenEngineSettings;
  final VoidCallback? onToggleStatsHud;
  final TrickplayFrameLoader? onRequestTrickplayFrame;

  @override
  State<PlayerTabletopDeck> createState() => _PlayerTabletopDeckState();
}

class _PlayerTabletopDeckState extends State<PlayerTabletopDeck> {
  PlayerTabletopDeckTab _activeTab = PlayerTabletopDeckTab.audio;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final seekAnimation = Listenable.merge([
      widget.timelineListenable,
      ?widget.sliderDragMsListenable,
    ]);
    final compactSliderTheme = SliderTheme.of(context).copyWith(
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
    );

    return FiraGlassSurface(
      key: const Key('tabletop_glass_deck_surface'),
      tier: FiraGlassTier.bar,
      enableDesktopBlur: true,
      showSpecularRim: true,
      showShadow: true,
      tintColor: FiraPalette.darkSurfaceElevated,
      opacity: 0.90,
      borderRadius: BorderRadius.circular(FiraRadius.xl),
      padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md, vertical: FiraSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Full-width tactile seekbar with chapter ticks & tabular timecode
          AnimatedBuilder(
            animation: seekAnimation,
            builder: (_, _) {
              final dur = widget.durationVN.value;
              final totalMs = dur.inMilliseconds.clamp(1, 1 << 40);
              final activeDrag = widget.sliderDragMsListenable?.value;
              final livePos = activeDrag != null
                  ? Duration(milliseconds: activeDrag.round())
                  : widget.positionVN.value;
              final posMs = livePos.inMilliseconds.clamp(0, totalMs);
              final bufMs = widget.bufferVN.value.inMilliseconds.clamp(0, totalMs);
              return Row(
                children: [
                  Text(
                    formatPlayerDuration(livePos),
                    style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                  Expanded(
                    child: ChapterSeekbarTrack(
                      valueMs: posMs.toDouble(),
                      bufferMs: bufMs.toDouble(),
                      maxMs: totalMs.toDouble(),
                      chapters: widget.chapters,
                      activeColor: colors.accent,
                      isScrubbing: activeDrag != null,
                      onRequestTrickplayFrame: widget.onRequestTrickplayFrame,
                      onChangeStart: widget.onSliderStart,
                      onChanged: widget.onSliderChange,
                      onChangeEnd: widget.onSliderEnd,
                    ),
                  ),
                  Text(
                    formatPlayerDuration(dur),
                    style: const TextStyle(color: Colors.white70, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]),
                  ),
                ],
              );
            },
          ),

          // 2. Ergonomic cinema transport row (-10s, Play/Pause, +30s, Prev/Next, Speed, Fit/Crop)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.onPreviousEpisode != null)
                  OsdTactileButton(
                    child: IconButton(
                      key: const Key('tabletop_prev_ep_btn'),
                      tooltip: zh ? '上一集' : 'Previous Episode',
                      onPressed: widget.onPreviousEpisode,
                      icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
                    ),
                  ),
                OsdTactileButton(
                  child: IconButton(
                    key: const Key('tabletop_rewind_10_btn'),
                    tooltip: '-10s',
                    onPressed: () => widget.onSeekRelative(const Duration(seconds: -10)),
                    icon: const Icon(Icons.replay_10_rounded, color: Colors.white, size: 26),
                  ),
                ),
                const SizedBox(width: FiraSpacing.xs),
                ValueListenableBuilder<bool>(
                  valueListenable: widget.playingListenable,
                  builder: (_, isPlaying, _) => OsdTactileButton(
                    key: const Key('osd_play_pause_tactile'),
                    child: IconButton(
                      key: const Key('tabletop_play_pause_btn'),
                      iconSize: 42,
                      onPressed: widget.onPlayOrPause,
                      icon: Icon(
                        isPlaying ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded,
                        color: colors.accent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.xs),
                OsdTactileButton(
                  child: IconButton(
                    key: const Key('tabletop_forward_30_btn'),
                    tooltip: '+30s',
                    onPressed: () => widget.onSeekRelative(const Duration(seconds: 30)),
                    icon: const Icon(Icons.forward_30_rounded, color: Colors.white, size: 26),
                  ),
                ),
                if (widget.onNextEpisode != null)
                  OsdTactileButton(
                    child: IconButton(
                      key: const Key('tabletop_next_ep_btn'),
                      tooltip: zh ? '下一集' : 'Next Episode',
                      onPressed: widget.onNextEpisode,
                      icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
                    ),
                  ),
                const SizedBox(width: FiraSpacing.sm),
                PopupMenuButton<double>(
                  key: const Key('tabletop_speed_btn'),
                  tooltip: l10n.playerSpeed,
                  onSelected: widget.onSelectSpeed,
                  itemBuilder: (_) => widget.speedSteps
                      .map((s) => PopupMenuItem<double>(value: s, child: Text('${s}x')))
                      .toList(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.sm + 2, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(FiraRadius.pill),
                    ),
                    child: Text(
                      '${widget.speed}x',
                      style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.xs),
                TextButton.icon(
                  key: const Key('osd_fit_crop_btn'),
                  onPressed: widget.onToggleFitCrop,
                  style: TextButton.styleFrom(
                    foregroundColor: widget.videoFit == FiraVideoFit.cover ? FiraPalette.darkCinemaCyan : Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.10),
                    padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.sm + 2, vertical: 4),
                    minimumSize: const Size(0, 30),
                  ),
                  icon: Icon(widget.videoFit == FiraVideoFit.cover ? Icons.fit_screen_rounded : Icons.crop_free_rounded, size: 16),
                  label: Text(
                    widget.videoFit == FiraVideoFit.cover ? (zh ? '裁切' : 'Crop') : (zh ? '适应' : 'Fit'),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
                if (widget.onToggleStatsHud != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: l10n.playerOsdStatsHud,
                    onPressed: widget.onToggleStatsHud,
                    icon: const Icon(Icons.query_stats_rounded, color: Colors.white70, size: 19),
                  ),
                if (widget.onOpenEngineSettings != null)
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: l10n.playerOsdVideoDecoder,
                    onPressed: widget.onOpenEngineSettings,
                    icon: const Icon(Icons.tune_rounded, color: Colors.white70, size: 19),
                  ),
              ],
            ),
          ),

          // 3. Quick brightness & volume sliders
          Row(
            children: [
              Expanded(
                child: ValueListenableBuilder<double>(
                  valueListenable: widget.brightnessListenable,
                  builder: (_, b, _) => Row(
                    children: [
                      const Icon(Icons.wb_sunny_rounded, size: 16, color: FiraPalette.darkFlameGold),
                      Expanded(
                        child: SliderTheme(
                          data: compactSliderTheme,
                          child: Slider(
                            key: const Key('tabletop_brightness_slider'),
                            value: b.clamp(0.05, 1.0),
                            min: 0.05,
                            max: 1.0,
                            activeColor: FiraPalette.darkFlameGold,
                            inactiveColor: Colors.white24,
                            onChanged: widget.onBrightnessChanged,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(
                child: ValueListenableBuilder<double>(
                  valueListenable: widget.volumeListenable,
                  builder: (_, vol, _) => Row(
                    children: [
                      InkWell(
                        onTap: widget.onToggleMute,
                        borderRadius: BorderRadius.circular(FiraRadius.pill),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            vol <= 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                            size: 17,
                            color: FiraPalette.darkCinemaCyan,
                          ),
                        ),
                      ),
                      Expanded(
                        child: SliderTheme(
                          data: compactSliderTheme,
                          child: Slider(
                            key: const Key('tabletop_volume_slider'),
                            value: vol.clamp(0.0, 100.0),
                            min: 0,
                            max: 100,
                            activeColor: FiraPalette.darkCinemaCyan,
                            inactiveColor: Colors.white24,
                            onChanged: widget.onVolumeChanged,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // 4. Inline quick-tab strip (Audio / Subtitles / Chapters / Episodes / Picture EQ)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildTabChip(PlayerTabletopDeckTab.audio, const Key('tabletop_tab_audio'), Icons.audiotrack_rounded, l10n.playerAudio, colors),
                const SizedBox(width: FiraSpacing.xs),
                _buildTabChip(PlayerTabletopDeckTab.subtitles, const Key('tabletop_tab_subtitles'), Icons.subtitles_rounded, l10n.playerSubtitles, colors),
                const SizedBox(width: FiraSpacing.xs),
                _buildTabChip(PlayerTabletopDeckTab.chapters, const Key('tabletop_tab_chapters'), Icons.bookmarks_outlined, l10n.playerOsdChapters, colors),
                const SizedBox(width: FiraSpacing.xs),
                _buildTabChip(PlayerTabletopDeckTab.episodes, const Key('tabletop_tab_episodes'), Icons.playlist_play_rounded, zh ? '剧集' : 'Episodes', colors),
                const SizedBox(width: FiraSpacing.xs),
                _buildTabChip(PlayerTabletopDeckTab.pictureEq, const Key('tabletop_tab_eq'), Icons.color_lens_outlined, zh ? '画面均衡' : 'Picture EQ', colors),
              ],
            ),
          ),
          const SizedBox(height: FiraSpacing.xs),

          // 5. Scrollable inline tab content (never covers the video viewport above)
          Expanded(
            child: Material(
              color: Colors.black.withValues(alpha: 0.28),
              borderRadius: FiraGlassSurface.concentricInnerRadius(FiraRadius.xl, FiraSpacing.md),
              clipBehavior: Clip.antiAlias,
              child: _buildActiveTabBody(context, l10n, zh, colors),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabChip(
    PlayerTabletopDeckTab tab,
    Key key,
    IconData icon,
    String label,
    FiraColors colors,
  ) {
    final selected = _activeTab == tab;
    return ChoiceChip(
      key: key,
      avatar: Icon(icon, size: 15, color: selected ? colors.onAccent : Colors.white70),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? colors.onAccent : Colors.white,
        ),
      ),
      selected: selected,
      selectedColor: colors.accent,
      backgroundColor: Colors.white.withValues(alpha: 0.08),
      side: BorderSide(color: selected ? colors.accent : Colors.white.withValues(alpha: 0.14)),
      visualDensity: VisualDensity.compact,
      onSelected: (_) => setState(() => _activeTab = tab),
    );
  }

  Widget _buildActiveTabBody(BuildContext context, AppLocalizations l10n, bool zh, FiraColors colors) {
    switch (_activeTab) {
      case PlayerTabletopDeckTab.audio:
        final audioTracks = widget.tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList(growable: false);
        if (audioTracks.isEmpty) {
          return _EmptyDeckHint(label: zh ? '当前无可选音轨' : 'No audio tracks available');
        }
        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: audioTracks.length,
          itemBuilder: (_, idx) {
            final t = audioTracks[idx];
            final info = describeAudioTrackForPicker(t, l10n: l10n);
            final selected = widget.activeTrack.audio.id == t.id;
            return ListTile(
              dense: true,
              title: Text(info.title, style: TextStyle(color: selected ? colors.cinemaCyan : Colors.white, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, fontSize: 13)),
              subtitle: info.tags.isNotEmpty ? Text(info.tags.join(' · '), style: const TextStyle(color: Colors.white60, fontSize: 11)) : null,
              trailing: selected ? Icon(Icons.check_rounded, color: colors.cinemaCyan, size: 18) : null,
              onTap: () => widget.onSelectAudioTrack(t),
            );
          },
        );

      case PlayerTabletopDeckTab.subtitles:
        final embedded = widget.tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList(growable: false);
        return ListView(
          padding: const EdgeInsets.symmetric(vertical: 4),
          children: [
            ListTile(
              dense: true,
              title: Text(
                l10n.playerNoSubtitles,
                style: TextStyle(
                  color: widget.activeTrack.subtitle.id == 'no' ? colors.cinemaCyan : Colors.white,
                  fontWeight: widget.activeTrack.subtitle.id == 'no' ? FontWeight.w700 : FontWeight.w500,
                  fontSize: 13,
                ),
              ),
              trailing: widget.activeTrack.subtitle.id == 'no' ? Icon(Icons.check_rounded, color: colors.cinemaCyan, size: 18) : null,
              onTap: () => widget.onSelectSubtitleTrack(SubtitleTrack.no()),
            ),
            for (final ext in widget.target.externalSubtitles)
              ListTile(
                dense: true,
                leading: const Icon(Icons.description_outlined, color: Colors.white70, size: 16),
                title: Text(ext.title, style: const TextStyle(color: Colors.white, fontSize: 13)),
                subtitle: Text(ext.format.toUpperCase(), style: const TextStyle(color: Colors.white60, fontSize: 11)),
                onTap: () => widget.onSelectSubtitleTrack(SubtitleTrack.uri(ext.uri, title: ext.title, language: ext.language)),
              ),
            for (final t in embedded)
              Builder(
                builder: (_) {
                  final info = describeSubtitleTrackForPicker(t, l10n: l10n);
                  final selected = widget.activeTrack.subtitle.id == t.id;
                  return ListTile(
                    dense: true,
                    title: Text(info.title, style: TextStyle(color: selected ? colors.cinemaCyan : Colors.white, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, fontSize: 13)),
                    subtitle: info.tags.isNotEmpty ? Text(info.tags.join(' · '), style: const TextStyle(color: Colors.white60, fontSize: 11)) : null,
                    trailing: selected ? Icon(Icons.check_rounded, color: colors.cinemaCyan, size: 18) : null,
                    onTap: () => widget.onSelectSubtitleTrack(t),
                  );
                },
              ),
          ],
        );

      case PlayerTabletopDeckTab.chapters:
        if (widget.chapters.isEmpty) {
          return _EmptyDeckHint(label: zh ? '当前影片未包含章节信息' : 'No chapters in this video');
        }
        final activeIdx = resolveActiveChapterIndex(widget.chapters, widget.positionVN.value);
        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: widget.chapters.length,
          itemBuilder: (_, idx) {
            final ch = widget.chapters[idx];
            final isActive = idx == activeIdx;
            return ListTile(
              dense: true,
              leading: Icon(isActive ? Icons.play_arrow_rounded : Icons.bookmark_rounded, size: 16, color: isActive ? colors.cinemaCyan : Colors.white60),
              title: Text(ch.title, style: TextStyle(color: isActive ? colors.cinemaCyan : Colors.white, fontWeight: isActive ? FontWeight.w700 : FontWeight.w500, fontSize: 13)),
              trailing: Text(formatPlayerDuration(ch.start), style: TextStyle(color: isActive ? colors.cinemaCyan : Colors.white70, fontSize: 12, fontFeatures: const [FontFeature.tabularFigures()])),
              onTap: () => widget.onSeekChapter(ch.start),
            );
          },
        );

      case PlayerTabletopDeckTab.episodes:
        final items = widget.queue?.items ?? const <FiraMediaItem>[];
        if (items.isEmpty) {
          return _EmptyDeckHint(label: zh ? '当前为单集/电影播放' : 'Single video playback');
        }
        final currentIdx = widget.queue!.currentIndex;
        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: items.length,
          itemBuilder: (_, idx) {
            final ep = items[idx];
            final isCurrent = idx == currentIdx;
            final label = ep.episodeNo != null ? 'E${ep.episodeNo!.toString().padLeft(2, '0')} · ${ep.title}' : ep.title;
            return ListTile(
              dense: true,
              leading: Icon(isCurrent ? Icons.play_circle_filled_rounded : Icons.movie_outlined, size: 17, color: isCurrent ? colors.accent : Colors.white60),
              title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: isCurrent ? colors.accent : Colors.white, fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500, fontSize: 13)),
              onTap: widget.onSelectEpisode == null || isCurrent ? null : () => widget.onSelectEpisode!(idx),
            );
          },
        );

      case PlayerTabletopDeckTab.pictureEq:
        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md, vertical: FiraSpacing.xs),
          children: [
            _TabletopEqRow(label: zh ? '亮度' : 'Brightness', value: widget.videoEq.brightness, onChanged: (v) => widget.onVideoEqChanged(widget.videoEq.copyWith(brightness: v))),
            _TabletopEqRow(label: zh ? '对比度' : 'Contrast', value: widget.videoEq.contrast, onChanged: (v) => widget.onVideoEqChanged(widget.videoEq.copyWith(contrast: v))),
            _TabletopEqRow(label: zh ? '饱和度' : 'Saturation', value: widget.videoEq.saturation, onChanged: (v) => widget.onVideoEqChanged(widget.videoEq.copyWith(saturation: v))),
            _TabletopEqRow(label: zh ? '伽马' : 'Gamma', value: widget.videoEq.gamma, onChanged: (v) => widget.onVideoEqChanged(widget.videoEq.copyWith(gamma: v))),
            _TabletopEqRow(label: zh ? '色调' : 'Hue', value: widget.videoEq.hue, onChanged: (v) => widget.onVideoEqChanged(widget.videoEq.copyWith(hue: v))),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: const Key('tabletop_eq_reset_btn'),
                onPressed: widget.videoEq.isDefault ? null : () => widget.onVideoEqChanged(const FiraVideoEqState()),
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: Text(zh ? '重置均衡' : 'Reset EQ'),
              ),
            ),
          ],
        );
    }
  }
}

class _TabletopEqRow extends StatelessWidget {
  const _TabletopEqRow({required this.label, required this.value, required this.onChanged});

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 72, child: Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12))),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 2.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
            ),
            child: Slider(
              value: value.toDouble().clamp(-100.0, 100.0),
              min: -100,
              max: 100,
              activeColor: FiraPalette.darkFlameGold,
              inactiveColor: Colors.white24,
              onChanged: (v) => onChanged(v.round()),
            ),
          ),
        ),
        SizedBox(
          width: 34,
          child: Text(
            '${value > 0 ? '+' : ''}$value',
            textAlign: TextAlign.end,
            style: const TextStyle(color: Colors.white, fontSize: 11.5, fontFeatures: [FontFeature.tabularFigures()]),
          ),
        ),
      ],
    );
  }
}

class _EmptyDeckHint extends StatelessWidget {
  const _EmptyDeckHint({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(label, style: TextStyle(color: Colors.white.withValues(alpha: 0.62), fontSize: 12.5)),
    );
  }
}
