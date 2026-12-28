// Playback & Video tab bodies for the Unified 4-Tab Cinema Player Drawer (GAP-02).
// Re-exports copy helpers and Audio/Subtitles tabs so every file stays well under 1000 lines.

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../plugins/plugin_l10n.dart';
import 'anime4k_shaders.dart';
import 'player_cinema_drawers.dart';
import 'player_engine.dart';
import 'player_gesture_prefs.dart';
import 'player_pro_controls.dart';
import 'player_settings_sheet.dart';
import 'player_unified_drawer_copy.dart';
import 'player_video_dsp.dart';
import 'series_skip_preferences.dart';

export 'player_unified_drawer_audio_sub.dart';
export 'player_unified_drawer_copy.dart';

/// Active-session skip-marker callbacks bound by `VideoPlayerPage` while the
/// unified cinema drawer is open, enabling "Mark Current Time as Intro" and
/// "Mark Remaining Time as Outro" buttons without modifying `player_unified_drawer.dart`.
class PlayerDrawerSkipMarkBinding {
  const PlayerDrawerSkipMarkBinding({
    this.onMarkIntroHere,
    this.onMarkOutroHere,
  });

  final VoidCallback? onMarkIntroHere;
  final VoidCallback? onMarkOutroHere;

  static PlayerDrawerSkipMarkBinding? active;
}

/// Tab 1: Playback (Speed, A-B loop, Sleep timer, Per-series Intro/Outro skip, Engine Status Strip).
class PlaybackDrawerTab extends StatelessWidget {
  const PlaybackDrawerTab({
    super.key,
    required this.copy,
    required this.settings,
    required this.speed,
    required this.speedSteps,
    required this.abRepeat,
    required this.sleepTimer,
    required this.seriesSkip,
    required this.onSettingsChanged,
    required this.onSelectSpeed,
    required this.onSetPointA,
    required this.onSetPointB,
    required this.onClearAb,
    required this.onSeriesSkipChanged,
    this.onMarkIntroHere,
    this.onMarkOutroHere,
    this.qualityLabel,
    this.onOpenQuality,
    this.hasRouteSwitcher = false,
    this.onOpenRoutes,
    this.hasChapters = false,
    this.onOpenChapters,
    this.hasQueue = false,
    this.onOpenQueue,
    this.bookmarkCount = 0,
    this.onOpenBookmarks,
    this.editions = const [],
    this.onSelectEdition,
    this.isRecording = false,
    this.onToggleRecording,
    this.gesturePrefs = const PlayerGesturePrefs(),
    this.onGesturePrefsChanged,
  });

  final PlayerDrawerCopy copy;
  final PlayerEngineSettings settings;
  final double speed;
  final List<double> speedSteps;
  final PlayerAbRepeatState abRepeat;
  final PlayerSleepTimerController? sleepTimer;
  final SeriesSkipPreference seriesSkip;
  final ValueChanged<PlayerEngineSettings> onSettingsChanged;
  final ValueChanged<double> onSelectSpeed;
  final VoidCallback onSetPointA;
  final VoidCallback onSetPointB;
  final VoidCallback onClearAb;
  final ValueChanged<SeriesSkipPreference> onSeriesSkipChanged;
  final VoidCallback? onMarkIntroHere;
  final VoidCallback? onMarkOutroHere;
  final String? qualityLabel;
  final VoidCallback? onOpenQuality;
  final bool hasRouteSwitcher;
  final VoidCallback? onOpenRoutes;
  final bool hasChapters;
  final VoidCallback? onOpenChapters;
  final bool hasQueue;
  final VoidCallback? onOpenQueue;
  final int bookmarkCount;
  final VoidCallback? onOpenBookmarks;
  final List<FiraMediaEdition> editions;
  final ValueChanged<int>? onSelectEdition;
  final bool isRecording;
  final VoidCallback? onToggleRecording;
  final PlayerGesturePrefs gesturePrefs;
  final ValueChanged<PlayerGesturePrefs>? onGesturePrefsChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final isMax = isMaxQualityEnginePreset(settings);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          key: const Key('drawer_engine_status_strip'),
          width: double.infinity,
          padding: const EdgeInsets.all(FiraSpacing.md),
          decoration: BoxDecoration(
            color: colors.surfaceVariant.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(FiraRadius.card),
            border: Border.all(color: colors.hairlineBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    isMax ? Icons.verified_rounded : Icons.memory_rounded,
                    size: 15,
                    color: isMax ? colors.cinemaCyan : colors.flameGold,
                  ),
                  const SizedBox(width: FiraSpacing.xs + 2),
                  Expanded(
                    child: Text(
                      copy.engineStatusTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (isMax)
                    PlayerTrackBadgePill(
                      label: copy.maxQualityBadge,
                      tone: PlayerTrackBadgeTone.cyan,
                    ),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  PlayerTrackBadgePill(
                    label: switch (settings.hwdecMode) {
                      FiraHwdecMode.auto => 'HW Auto',
                      FiraHwdecMode.gpuCopy => 'HW Copy',
                      FiraHwdecMode.gpuDirect => 'HW Direct',
                      FiraHwdecMode.software => 'SW CPU',
                    },
                    tone: settings.hwdecMode == FiraHwdecMode.software
                        ? PlayerTrackBadgeTone.neutral
                        : PlayerTrackBadgeTone.cyan,
                  ),
                  PlayerTrackBadgePill(
                    label: switch (settings.renderProfile) {
                      FiraRenderProfile.cinema => 'Cinema',
                      FiraRenderProfile.balanced => 'Balanced',
                      FiraRenderProfile.smooth => 'Smooth',
                    },
                    tone: settings.renderProfile == FiraRenderProfile.cinema
                        ? PlayerTrackBadgeTone.gold
                        : PlayerTrackBadgeTone.neutral,
                  ),
                  PlayerTrackBadgePill(
                    label: switch (settings.hdrToneMapping) {
                      FiraHdrToneMapping.bt2446a => 'HDR BT.2446a',
                      FiraHdrToneMapping.spline => 'HDR Spline',
                      FiraHdrToneMapping.hable => 'HDR Hable',
                      FiraHdrToneMapping.reinhard => 'HDR Reinhard',
                      FiraHdrToneMapping.mobius => 'HDR Mobius',
                      FiraHdrToneMapping.passthrough => 'HDR Direct',
                    },
                    tone: settings.hdrToneMapping == FiraHdrToneMapping.bt2446a
                        ? PlayerTrackBadgeTone.gold
                        : PlayerTrackBadgeTone.neutral,
                  ),
                  PlayerTrackBadgePill(
                    label: '${settings.bufferSizeMb} MiB',
                    tone: settings.bufferSizeMb >= 256
                        ? PlayerTrackBadgeTone.accent
                        : PlayerTrackBadgeTone.neutral,
                  ),
                  PlayerTrackBadgePill(
                    label: settings.autoFrameRateMatching ? 'AFR' : 'AFR Off',
                    tone: settings.autoFrameRateMatching
                        ? PlayerTrackBadgeTone.cyan
                        : PlayerTrackBadgeTone.neutral,
                  ),
                ],
              ),
              if (!isMax) ...[
                const SizedBox(height: FiraSpacing.sm),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    key: const Key('drawer_restore_max_quality_btn'),
                    onPressed: () =>
                        onSettingsChanged(buildMaxQualityEnginePreset(settings)),
                    icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                    label: Text(copy.restoreMaxQuality),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: FiraSpacing.md),

        DrawerSectionTitle(
          copy.speedSection,
          trailing: PlayerTrackBadgePill(
            label: _formatFineSpeedLabel(speed),
            tone: (speed - 1.0).abs() > 0.01
                ? PlayerTrackBadgeTone.accent
                : PlayerTrackBadgeTone.neutral,
          ),
        ),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final s in speedSteps)
              ChoiceChip(
                key: Key('drawer_speed_${s}x'),
                label: Text('${s}x'),
                selected: (speed - s).abs() < 0.01,
                onSelected: (_) => onSelectSpeed(s),
              ),
          ],
        ),
        const SizedBox(height: FiraSpacing.xs),
        Row(
          children: [
            IconButton(
              key: const Key('drawer_speed_minus_btn'),
              tooltip: '-0.1×',
              visualDensity: VisualDensity.compact,
              onPressed: () => onSelectSpeed(
                (((speed - 0.1) * 10).round() / 10.0).clamp(0.2, 4.0),
              ),
              icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
            ),
            Expanded(
              child: Slider(
                key: const Key('drawer_speed_fine_slider'),
                value: speed.clamp(0.2, 4.0),
                min: 0.2,
                max: 4.0,
                divisions: 38,
                label: _formatFineSpeedLabel(speed),
                onChanged: (v) => onSelectSpeed(
                  ((v * 10).round() / 10.0).clamp(0.2, 4.0),
                ),
              ),
            ),
            IconButton(
              key: const Key('drawer_speed_plus_btn'),
              tooltip: '+0.1×',
              visualDensity: VisualDensity.compact,
              onPressed: () => onSelectSpeed(
                (((speed + 0.1) * 10).round() / 10.0).clamp(0.2, 4.0),
              ),
              icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
            ),
          ],
        ),
        if (speed > 2.01)
          Padding(
            padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
            child: Row(
              key: const Key('drawer_speed_high_warning'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 14,
                  color: colors.flameGold,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _highSpeedWarningText(Localizations.localeOf(context)),
                    style: TextStyle(
                      color: colors.flameGold,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(copy.rememberSpeed),
          value: settings.rememberSpeed,
          onChanged: (v) =>
              onSettingsChanged(settings.copyWith(rememberSpeed: v)),
        ),
        const SizedBox(height: FiraSpacing.sm),

        DrawerSectionTitle(
          copy.abLoopSection,
          trailing: abRepeat.hasA
              ? PlayerTrackBadgePill(
                  label: abRepeat.formatLabel(),
                  tone: PlayerTrackBadgeTone.gold,
                )
              : null,
        ),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            OutlinedButton.icon(
              key: const Key('drawer_ab_set_a'),
              onPressed: onSetPointA,
              icon: const Icon(Icons.looks_one_outlined, size: 16),
              label: Text(copy.setA),
            ),
            OutlinedButton.icon(
              key: const Key('drawer_ab_set_b'),
              onPressed: onSetPointB,
              icon: const Icon(Icons.looks_two_outlined, size: 16),
              label: Text(copy.setB),
            ),
            if (abRepeat.hasA)
              TextButton.icon(
                key: const Key('drawer_ab_clear'),
                onPressed: onClearAb,
                icon: const Icon(Icons.clear_rounded, size: 16),
                label: Text(copy.clearAb),
              ),
          ],
        ),
        const SizedBox(height: FiraSpacing.md),

        if (sleepTimer != null) ...[
          ListenableBuilder(
            listenable: sleepTimer!,
            builder: (_, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DrawerSectionTitle(
                  copy.sleepTimerSection,
                  trailing: sleepTimer!.isActive
                      ? PlayerTrackBadgePill(
                          label: sleepTimer!.formattedRemaining,
                          tone: PlayerTrackBadgeTone.gold,
                        )
                      : null,
                ),
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    for (final p in PlayerSleepTimerPreset.values)
                      ChoiceChip(
                        key: Key('drawer_sleep_${p.name}'),
                        label: Text(p.localizedLabel(l10n)),
                        selected: sleepTimer!.preset == p,
                        onSelected: (_) => sleepTimer!.setPreset(p),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
        ],

        DrawerSectionTitle(
          copy.seriesSkipSection,
          trailing: seriesSkip.hasCustomWindow
              ? TextButton(
                  key: const Key('drawer_series_skip_reset'),
                  onPressed: () => onSeriesSkipChanged(
                    seriesSkip.copyWith(introSec: 0, outroSec: 0),
                  ),
                  child: Text(copy.resetLabel),
                )
              : null,
        ),
        _SecondsAdjustRow(
          sliderKey: const Key('drawer_series_intro_slider'),
          label: copy.introDurationLabel,
          seconds: seriesSkip.introSec,
          maxSeconds: 180,
          onChanged: (sec) =>
              onSeriesSkipChanged(seriesSkip.copyWith(introSec: sec)),
        ),
        _SecondsAdjustRow(
          sliderKey: const Key('drawer_series_outro_slider'),
          label: copy.outroDurationLabel,
          seconds: seriesSkip.outroSec,
          maxSeconds: 240,
          onChanged: (sec) =>
              onSeriesSkipChanged(seriesSkip.copyWith(outroSec: sec)),
        ),
        if ((onMarkIntroHere ?? PlayerDrawerSkipMarkBinding.active?.onMarkIntroHere) !=
                null ||
            (onMarkOutroHere ?? PlayerDrawerSkipMarkBinding.active?.onMarkOutroHere) !=
                null) ...[
          const SizedBox(height: FiraSpacing.xs),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              if ((onMarkIntroHere ??
                      PlayerDrawerSkipMarkBinding.active?.onMarkIntroHere)
                  case final markIntro?)
                OutlinedButton.icon(
                  key: const Key('drawer_mark_intro_here_btn'),
                  onPressed: markIntro,
                  icon: const Icon(Icons.flag_rounded, size: 16),
                  label: Text(
                    _markIntroHereLabel(Localizations.localeOf(context)),
                  ),
                ),
              if ((onMarkOutroHere ??
                      PlayerDrawerSkipMarkBinding.active?.onMarkOutroHere)
                  case final markOutro?)
                OutlinedButton.icon(
                  key: const Key('drawer_mark_outro_here_btn'),
                  onPressed: markOutro,
                  icon: const Icon(Icons.outlined_flag_rounded, size: 16),
                  label: Text(
                    _markOutroHereLabel(Localizations.localeOf(context)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs),
        ],
        SwitchListTile(
          key: const Key('drawer_series_auto_skip_switch'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(copy.autoSkipLabel),
          value: seriesSkip.autoSkip,
          onChanged: (v) =>
              onSeriesSkipChanged(seriesSkip.copyWith(autoSkip: v)),
        ),
        SwitchListTile(
          key: const Key('drawer_series_auto_next_switch'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(copy.autoNextLabel),
          value: seriesSkip.autoNext,
          onChanged: (v) =>
              onSeriesSkipChanged(seriesSkip.copyWith(autoNext: v)),
        ),

        if (onGesturePrefsChanged != null) ...[
          const SizedBox(height: FiraSpacing.md),
          DrawerSectionTitle(copy.gesturesSection),
          Text(
            copy.doubleTapSeekLabel,
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: FiraSpacing.xs),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final sec in kDoubleTapSeekSteps)
                ChoiceChip(
                  key: Key('drawer_gesture_seek_${sec}s'),
                  label: Text('${sec}s'),
                  selected: gesturePrefs.doubleTapSeekSec == sec,
                  onSelected: (_) => onGesturePrefsChanged!(
                    gesturePrefs.copyWith(doubleTapSeekSec: sec),
                  ),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Text(
            copy.holdBoostSpeedLabel,
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: FiraSpacing.xs),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final rate in kHoldBoostSpeedSteps)
                ChoiceChip(
                  key: Key('drawer_gesture_boost_${rate}x'),
                  label: Text('${rate == rate.roundToDouble() ? rate.round() : rate}×'),
                  selected: (gesturePrefs.holdBoostSpeed - rate).abs() < 0.05,
                  onSelected: (_) => onGesturePrefsChanged!(
                    gesturePrefs.copyWith(holdBoostSpeed: rate),
                  ),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Text(
            copy.swipeVolumeMaxLabel,
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          const SizedBox(height: FiraSpacing.xs),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final maxVol in kSwipeVolumeMaxSteps)
                ChoiceChip(
                  key: Key('drawer_gesture_volmax_$maxVol'),
                  label: Text('$maxVol%'),
                  selected: gesturePrefs.swipeVolumeMax == maxVol,
                  onSelected: (_) => onGesturePrefsChanged!(
                    gesturePrefs.copyWith(swipeVolumeMax: maxVol),
                  ),
                ),
            ],
          ),
          SwitchListTile(
            key: const Key('drawer_gesture_precise_seek_switch'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(copy.preciseSeekTitle),
            subtitle: Text(
              copy.preciseSeekSubtitle,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 11.5),
            ),
            value: gesturePrefs.preciseSeek,
            onChanged: (v) => onGesturePrefsChanged!(
              gesturePrefs.copyWith(preciseSeek: v),
            ),
          ),
          SwitchListTile(
            key: const Key('drawer_gesture_shot_subs_switch'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(copy.screenshotSubsTitle),
            value: gesturePrefs.screenshotIncludeSubtitles,
            onChanged: (v) => onGesturePrefsChanged!(
              gesturePrefs.copyWith(screenshotIncludeSubtitles: v),
            ),
          ),
        ],

        if (editions.length > 1 && onSelectEdition != null) ...[
          const SizedBox(height: FiraSpacing.sm),
          DrawerSectionTitle(
            Localizations.localeOf(context).languageCode == 'zh'
                ? 'MKV 版本 (Editions)'
                : 'MKV Editions',
          ),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final ed in editions)
                ChoiceChip(
                  key: Key('drawer_edition_${ed.id}'),
                  label: Text(ed.displayTitle),
                  selected: ed.isSelected,
                  onSelected: (_) => onSelectEdition!(ed.id),
                ),
            ],
          ),
        ],

        if (onOpenQuality != null ||
            onOpenBookmarks != null ||
            onToggleRecording != null ||
            (hasQueue && onOpenQueue != null) ||
            (hasRouteSwitcher && onOpenRoutes != null) ||
            (hasChapters && onOpenChapters != null)) ...[
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              if (onOpenBookmarks != null)
                ActionChip(
                  key: const Key('drawer_open_bookmarks_chip'),
                  avatar: const Icon(Icons.bookmark_border_rounded, size: 16),
                  label: Text(
                    bookmarkCount > 0
                        ? '${Localizations.localeOf(context).languageCode == 'zh' ? '书签' : 'Bookmarks'} ($bookmarkCount)'
                        : (Localizations.localeOf(context).languageCode == 'zh' ? '书签' : 'Bookmarks'),
                  ),
                  onPressed: onOpenBookmarks,
                ),
              if (onToggleRecording != null)
                ActionChip(
                  key: const Key('drawer_stream_record_chip'),
                  avatar: Icon(
                    isRecording ? Icons.stop_circle_rounded : Icons.fiber_manual_record_rounded,
                    size: 16,
                    color: isRecording ? colors.danger : null,
                  ),
                  label: Text(
                    isRecording
                        ? (Localizations.localeOf(context).languageCode == 'zh' ? '停止录制' : 'Stop Rec')
                        : (Localizations.localeOf(context).languageCode == 'zh' ? '无损录屏' : 'Record'),
                  ),
                  onPressed: onToggleRecording,
                ),
              if (hasQueue && onOpenQueue != null)
                ActionChip(
                  key: const Key('drawer_open_queue_chip'),
                  avatar: const Icon(Icons.queue_music_rounded, size: 16),
                  label: Text(copy.queueQuickLabel),
                  onPressed: onOpenQueue,
                ),
              if (onOpenQuality != null)
                ActionChip(
                  avatar: const Icon(Icons.high_quality_rounded, size: 16),
                  label: Text(qualityLabel ?? l10n.playerQualityOriginal),
                  onPressed: onOpenQuality,
                ),
              if (hasRouteSwitcher && onOpenRoutes != null)
                ActionChip(
                  avatar: const Icon(Icons.playlist_play_rounded, size: 16),
                  label: Text(l10n.playerRoutesTitle),
                  onPressed: onOpenRoutes,
                ),
              if (hasChapters && onOpenChapters != null)
                ActionChip(
                  avatar: const Icon(Icons.bookmarks_outlined, size: 16),
                  label: Text(l10n.playerOsdChapters),
                  onPressed: onOpenChapters,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Tab 2: Video (Live 50%–200% Zoom, Fit/Aspect Ratio, Anime4K Shaders, HDR Tone Mapping & Video EQ).
class VideoDrawerTab extends StatelessWidget {
  const VideoDrawerTab({
    super.key,
    required this.copy,
    required this.settings,
    required this.videoZoom,
    required this.videoFit,
    required this.shaderPreset,
    required this.shaderOnlySub4k,
    required this.videoEq,
    required this.onVideoZoomChanged,
    required this.onVideoFitChanged,
    required this.onSettingsChanged,
    required this.onShaderPresetChanged,
    required this.onShaderOnlySub4kChanged,
    this.onVideoEqChanged,
    this.sharpen = 0.0,
    this.onSharpenChanged,
    this.cropPreset = FiraVideoCropPreset.none,
    this.onCropPresetChanged,
    this.videoTransform = const PlayerVideoTransform(),
    this.onVideoTransformChanged,
    this.videoPan = const FiraVideoPanState(),
    this.onResetPan,
    this.deinterlaceMode = FiraDeinterlaceMode.auto,
    this.onDeinterlaceModeChanged,
    this.media3DspNotice,
    this.onSwitchToLibmpv,
    this.onOpenAdvancedEngine,
    this.onOpenShaderStudio,
    this.customShaderCount = 0,
  });

  final PlayerDrawerCopy copy;
  final PlayerEngineSettings settings;
  final double videoZoom;
  final FiraVideoFit videoFit;
  final FiraShaderPreset shaderPreset;
  final bool shaderOnlySub4k;
  final FiraVideoEqState videoEq;
  final ValueChanged<double> onVideoZoomChanged;
  final ValueChanged<FiraVideoFit> onVideoFitChanged;
  final ValueChanged<PlayerEngineSettings> onSettingsChanged;
  final ValueChanged<FiraShaderPreset> onShaderPresetChanged;
  final ValueChanged<bool> onShaderOnlySub4kChanged;
  final ValueChanged<FiraVideoEqState>? onVideoEqChanged;
  final double sharpen;
  final ValueChanged<double>? onSharpenChanged;
  final FiraVideoCropPreset cropPreset;
  final ValueChanged<FiraVideoCropPreset>? onCropPresetChanged;
  final PlayerVideoTransform videoTransform;
  final ValueChanged<PlayerVideoTransform>? onVideoTransformChanged;
  final FiraVideoPanState videoPan;
  final VoidCallback? onResetPan;
  final FiraDeinterlaceMode deinterlaceMode;
  final ValueChanged<FiraDeinterlaceMode>? onDeinterlaceModeChanged;
  final FiraMedia3DspPolicyResult? media3DspNotice;
  final VoidCallback? onSwitchToLibmpv;
  final VoidCallback? onOpenAdvancedEngine;
  final VoidCallback? onOpenShaderStudio;
  final int customShaderCount;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final clampedZoom = videoZoom.clamp(0.5, 2.0);
    final zoomPct = (clampedZoom * 100).round();
    final isZhLocale = Localizations.localeOf(context).languageCode == 'zh';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DrawerSectionTitle(
          copy.zoomSection,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlayerTrackBadgePill(
                label: '$zoomPct%',
                tone: zoomPct == 100
                    ? PlayerTrackBadgeTone.neutral
                    : PlayerTrackBadgeTone.accent,
              ),
              if (zoomPct != 100) ...[
                const SizedBox(width: FiraSpacing.xs),
                TextButton(
                  key: const Key('drawer_video_zoom_reset_btn'),
                  onPressed: () => onVideoZoomChanged(1.0),
                  child: const Text('100%'),
                ),
              ],
            ],
          ),
        ),
        Row(
          children: [
            const Text('50%', style: TextStyle(fontSize: 11.5)),
            Expanded(
              child: Slider(
                key: const Key('drawer_video_zoom_slider'),
                value: clampedZoom,
                min: 0.5,
                max: 2.0,
                divisions: 30,
                label: '$zoomPct%',
                onChanged: onVideoZoomChanged,
              ),
            ),
            const Text('200%', style: TextStyle(fontSize: 11.5)),
          ],
        ),
        const SizedBox(height: FiraSpacing.sm),

        DrawerSectionTitle(l10n.playerSettingsAspectFit),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final fit in FiraVideoFit.values)
              ChoiceChip(
                key: Key('drawer_fit_${fit.name}'),
                label: Text(videoFitLabel(fit, l10n)),
                selected: videoFit == fit,
                onSelected: (_) => onVideoFitChanged(fit),
              ),
          ],
        ),
        const SizedBox(height: FiraSpacing.md),

        DrawerSectionTitle(l10n.playerSettingsAspectRatio),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final ratio in FiraAspectRatioPreset.values)
              ChoiceChip(
                key: Key('drawer_aspect_${ratio.name}'),
                label: Text(aspectRatioLabel(ratio, l10n)),
                selected: settings.aspectRatio == ratio,
                onSelected: (_) {
                  onSettingsChanged(settings.copyWith(aspectRatio: ratio));
                  if (ratio == FiraAspectRatioPreset.fill) {
                    onVideoFitChanged(FiraVideoFit.fill);
                  } else if (videoFit == FiraVideoFit.fill) {
                    onVideoFitChanged(FiraVideoFit.contain);
                  }
                },
              ),
          ],
        ),
        const SizedBox(height: FiraSpacing.md),

        DrawerSectionTitle(l10n.playerSettingsShadersLabel),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final preset in FiraShaderPreset.values)
              ChoiceChip(
                key: Key('drawer_shader_${preset.name}'),
                label: Text(shaderPresetLabel(preset, isZhLocale)),
                selected: shaderPreset == preset,
                onSelected: (_) => onShaderPresetChanged(preset),
              ),
          ],
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.playerSettingsShaderBypass4k),
          value: shaderOnlySub4k,
          onChanged: onShaderOnlySub4kChanged,
        ),
        if (onOpenShaderStudio != null)
          Padding(
            padding: const EdgeInsets.only(top: FiraSpacing.xs),
            child: OutlinedButton.icon(
              key: const Key('drawer_open_shader_studio_btn'),
              onPressed: onOpenShaderStudio,
              icon: const Icon(Icons.auto_fix_high_outlined, size: 17),
              label: Text(
                customShaderCount > 0
                    ? '${pluginText(context, en: 'Shader Studio', zhHans: '着色器工坊', zhHant: '著色器工坊', ja: 'シェーダースタジオ')} ($customShaderCount)'
                    : pluginText(context, en: 'Shader Studio', zhHans: '着色器工坊', zhHant: '著色器工坊', ja: 'シェーダースタジオ'),
              ),
            ),
          ),
        const SizedBox(height: FiraSpacing.sm),

        DrawerSectionTitle(l10n.engineHdrToneMappingLabel),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final tm in FiraHdrToneMapping.values)
              ChoiceChip(
                key: Key('drawer_hdr_${tm.name}'),
                label: Text(hdrToneMappingLabel(tm, l10n)),
                selected: settings.hdrToneMapping == tm,
                onSelected: (_) =>
                    onSettingsChanged(settings.copyWith(hdrToneMapping: tm)),
              ),
          ],
        ),
        if (onVideoEqChanged != null) ...[
          const SizedBox(height: FiraSpacing.md),
          VideoDspQuickControlsSection(
            videoEq: videoEq,
            onVideoEqChanged: onVideoEqChanged!,
            sharpen: sharpen,
            onSharpenChanged: onSharpenChanged,
            cropPreset: cropPreset,
            onCropPresetChanged: onCropPresetChanged,
            transform: videoTransform,
            onTransformChanged: onVideoTransformChanged,
            pan: videoPan,
            videoZoom: videoZoom,
            onResetPan: onResetPan,
            deinterlaceMode: deinterlaceMode,
            onDeinterlaceModeChanged: onDeinterlaceModeChanged,
            media3Notice: media3DspNotice,
            onSwitchToLibmpv: onSwitchToLibmpv,
          ),
        ],
        if (onOpenAdvancedEngine != null) ...[
          const SizedBox(height: FiraSpacing.md),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonalIcon(
              key: const Key('drawer_open_video_eq_btn'),
              onPressed: onOpenAdvancedEngine,
              icon: const Icon(Icons.tune_rounded, size: 18),
              label: Text(
                videoEq.isDefault
                    ? copy.videoEqQuickEntry
                    : '${copy.videoEqQuickEntry} · EQ',
              ),
            ),
          ),
        ],
      ],
    );
  }
}

String _formatFineSpeedLabel(double speed) {
  final rounded1 = (speed * 10).round() / 10.0;
  if ((speed - rounded1).abs() < 0.005) {
    return '${rounded1.toStringAsFixed(1)}×';
  }
  return '${speed.toStringAsFixed(2)}×';
}

String _highSpeedWarningText(Locale locale) {
  final isHant =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';
  return switch (locale.languageCode) {
    'zh' when isHant => '高於 2.0× 倍速可能影響音畫同步或觸發雲端串流限速。',
    'zh' => '高于 2.0× 倍速可能影响音画同步或触发云端串流限速。',
    'ja' => '2.0× 超の再生は音声同期やクラウド配信の安定性に影響する場合があります。',
    _ => 'Speeds above 2.0× may affect A/V sync or trigger cloud stream rate limits.',
  };
}

String _markIntroHereLabel(Locale locale) {
  final isHant =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';
  return switch (locale.languageCode) {
    'zh' when isHant => '設目前時間為片頭',
    'zh' => '设当前时间为片头',
    'ja' => '現在位置をイントロに設定',
    _ => 'Mark Intro Here',
  };
}

String _markOutroHereLabel(Locale locale) {
  final isHant =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';
  return switch (locale.languageCode) {
    'zh' when isHant => '設剩餘時間為片尾',
    'zh' => '设剩余时间为片尾',
    'ja' => '残り時間をアウトロに設定',
    _ => 'Mark Remaining Time as Outro',
  };
}

class _SecondsAdjustRow extends StatelessWidget {
  const _SecondsAdjustRow({
    required this.sliderKey,
    required this.label,
    required this.seconds,
    required this.maxSeconds,
    required this.onChanged,
  });

  final Key sliderKey;
  final String label;
  final int seconds;
  final int maxSeconds;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final clamped = seconds.clamp(0, maxSeconds);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: const TextStyle(fontSize: 13)),
            ),
            PlayerTrackBadgePill(
              label: clamped == 0 ? 'Off' : '${clamped}s',
              tone: clamped == 0
                  ? PlayerTrackBadgeTone.neutral
                  : PlayerTrackBadgeTone.accent,
            ),
          ],
        ),
        Slider(
          key: sliderKey,
          value: clamped.toDouble(),
          min: 0,
          max: maxSeconds.toDouble(),
          divisions: maxSeconds ~/ 5,
          onChanged: (v) => onChanged((v / 5).round() * 5),
        ),
      ],
    );
  }
}
