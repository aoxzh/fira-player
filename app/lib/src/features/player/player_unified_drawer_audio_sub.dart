// Audio (GAP-08) & Subtitles tab bodies for the Unified Cinema Player Drawer.

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'player_cinema_drawers.dart';
import 'player_engine.dart';
import 'player_pro_controls.dart';
import 'player_settings_sheet.dart';
import 'player_track_selection.dart';
import 'player_unified_drawer_copy.dart';
import 'subtitle_style_sheet.dart';

/// Tab 3: Audio (GAP-08: Track picker, Live Audio Sync Offset ±50ms, Passthrough,
/// 5.1->Stereo Downmix, Center Dialogue Boost, Night Mode DRC, Loudnorm).
class AudioDrawerTab extends StatelessWidget {
  const AudioDrawerTab({
    super.key,
    required this.copy,
    required this.tracks,
    required this.activeTrack,
    required this.settings,
    required this.audioDelaySec,
    required this.audioEnhance,
    required this.onSelectAudioTrack,
    required this.onAudioDelayChanged,
    required this.onSettingsChanged,
    required this.onAudioEnhanceChanged,
  });

  final PlayerDrawerCopy copy;
  final Tracks tracks;
  final Track activeTrack;
  final PlayerEngineSettings settings;
  final double audioDelaySec;
  final PlayerAudioEnhanceState audioEnhance;
  final ValueChanged<AudioTrack> onSelectAudioTrack;
  final ValueChanged<double> onAudioDelayChanged;
  final ValueChanged<PlayerEngineSettings> onSettingsChanged;
  final ValueChanged<PlayerAudioEnhanceState> onAudioEnhanceChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final selectableAudio = tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final clampedDelaySec = audioDelaySec.clamp(-2.0, 2.0);
    final delayMs = (clampedDelaySec * 1000).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DrawerSectionTitle(
          copy.audioTracksSection,
          trailing: PlayerTrackBadgePill(
            label: copy.trackMemoryActive,
            tone: PlayerTrackBadgeTone.cyan,
          ),
        ),
        if (selectableAudio.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: FiraSpacing.md),
            child: Text(
              copy.noTracksAvailable,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
            ),
          )
        else
          Column(
            key: const Key('drawer_audio_track_list'),
            children: [
              for (final track in selectableAudio)
                DrawerTrackOptionTile(
                  selected: activeTrack.audio.id == track.id,
                  title: describeAudioTrackForPicker(track, l10n: l10n).title,
                  tags: describeAudioTrackForPicker(track, l10n: l10n).tags,
                  onTap: () => onSelectAudioTrack(track),
                ),
            ],
          ),
        const SizedBox(height: FiraSpacing.md),

        DrawerSectionTitle(
          copy.audioSyncSection,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlayerTrackBadgePill(
                label: delayMs == 0
                    ? '0 ms'
                    : '${delayMs > 0 ? '+' : ''}$delayMs ms',
                tone: delayMs == 0
                    ? PlayerTrackBadgeTone.neutral
                    : PlayerTrackBadgeTone.accent,
              ),
              if (delayMs != 0) ...[
                const SizedBox(width: FiraSpacing.xs),
                TextButton(
                  key: const Key('drawer_audio_delay_reset'),
                  onPressed: () => onAudioDelayChanged(0.0),
                  child: const Text('0'),
                ),
              ],
            ],
          ),
        ),
        Row(
          children: [
            IconButton(
              key: const Key('drawer_audio_delay_minus'),
              tooltip: '-50 ms',
              visualDensity: VisualDensity.compact,
              onPressed: () => onAudioDelayChanged(
                (clampedDelaySec - 0.05).clamp(-2.0, 2.0),
              ),
              icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
            ),
            Expanded(
              child: Slider(
                key: const Key('drawer_audio_delay_slider'),
                value: clampedDelaySec,
                min: -2.0,
                max: 2.0,
                divisions: 80,
                onChanged: (v) =>
                    onAudioDelayChanged((v * 20).round() / 20.0),
              ),
            ),
            IconButton(
              key: const Key('drawer_audio_delay_plus'),
              tooltip: '+50 ms',
              visualDensity: VisualDensity.compact,
              onPressed: () => onAudioDelayChanged(
                (clampedDelaySec + 0.05).clamp(-2.0, 2.0),
              ),
              icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
            ),
          ],
        ),
        const SizedBox(height: FiraSpacing.sm),

        DrawerSectionTitle(l10n.enginePassthroughLabel),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final mode in FiraAudioPassthroughMode.values)
              ChoiceChip(
                key: Key('drawer_passthrough_${mode.name}'),
                label: Text(audioPassthroughLabel(mode, l10n)),
                selected: settings.effectiveAudioPassthroughMode == mode,
                onSelected: (_) => onSettingsChanged(
                  settings.copyWith(audioPassthroughMode: mode),
                ),
              ),
          ],
        ),
        const SizedBox(height: FiraSpacing.md),

        DrawerSectionTitle(copy.channelOutputSection),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final mode in FiraAudioChannelMode.values)
              ChoiceChip(
                key: Key('drawer_channel_${mode.name}'),
                label: Text(switch (mode) {
                  FiraAudioChannelMode.auto => copy.channelAuto,
                  FiraAudioChannelMode.stereoDownmix =>
                    copy.channelStereoDownmix,
                  FiraAudioChannelMode.surround51 => copy.channelSurround51,
                }),
                selected: settings.audioChannelMode == mode,
                onSelected: (_) => onSettingsChanged(
                  settings.copyWith(audioChannelMode: mode),
                ),
              ),
          ],
        ),
        const SizedBox(height: FiraSpacing.md),

        DrawerSectionTitle(copy.audioEnhancementSection),
        SwitchListTile(
          key: const Key('drawer_voice_boost_switch'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(copy.voiceBoostTitle),
          value: audioEnhance.voiceBoost,
          onChanged: (v) =>
              onAudioEnhanceChanged(audioEnhance.copyWith(voiceBoost: v)),
        ),
        SwitchListTile(
          key: const Key('drawer_night_drc_switch'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(copy.nightModeDrcTitle),
          value: audioEnhance.nightModeDrc,
          onChanged: (v) =>
              onAudioEnhanceChanged(audioEnhance.copyWith(nightModeDrc: v)),
        ),
        SwitchListTile(
          key: const Key('drawer_loudnorm_switch'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(copy.loudnormTitle),
          value: settings.audioLoudnorm,
          onChanged: (v) =>
              onSettingsChanged(settings.copyWith(audioLoudnorm: v)),
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                copy.gainBoostLabel,
                style: const TextStyle(fontSize: 13),
              ),
            ),
            PlayerTrackBadgePill(
              label: '${audioEnhance.clampedGain.round()}%',
              tone: audioEnhance.clampedGain > 100.5
                  ? PlayerTrackBadgeTone.gold
                  : PlayerTrackBadgeTone.neutral,
            ),
          ],
        ),
        Slider(
          key: const Key('drawer_audio_gain_slider'),
          value: audioEnhance.clampedGain,
          min: 100.0,
          max: 200.0,
          divisions: 20,
          onChanged: (v) =>
              onAudioEnhanceChanged(audioEnhance.copyWith(gainPercent: v)),
        ),
      ],
    );
  }
}

/// Tab 4: Subtitles (Track picker, Live Sub Timing Offset ±100ms, Sub Position, Sub Scale, Tools).
class SubtitlesDrawerTab extends StatelessWidget {
  const SubtitlesDrawerTab({
    super.key,
    required this.copy,
    required this.tracks,
    required this.activeTrack,
    required this.externalSubtitles,
    required this.subDelaySec,
    required this.subtitleStyle,
    required this.onSelectSubtitleTrack,
    required this.onSubDelayChanged,
    required this.onSubtitleStyleChanged,
    this.secondarySubId,
    this.onSecondarySubChanged,
    this.onSearchOnlineSubtitles,
    this.onAiTranslateBilingual,
    this.onOpenSubtitleStyleSheet,
  });

  final PlayerDrawerCopy copy;
  final Tracks tracks;
  final Track activeTrack;
  final List<FiraExternalSubtitle> externalSubtitles;
  final double subDelaySec;
  final SubtitleStyleConfig subtitleStyle;
  final ValueChanged<SubtitleTrack> onSelectSubtitleTrack;
  final ValueChanged<double> onSubDelayChanged;
  final ValueChanged<SubtitleStyleConfig> onSubtitleStyleChanged;
  final String? secondarySubId;
  final ValueChanged<String?>? onSecondarySubChanged;
  final VoidCallback? onSearchOnlineSubtitles;
  final VoidCallback? onAiTranslateBilingual;
  final VoidCallback? onOpenSubtitleStyleSheet;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final selectableSubs = tracks.subtitle
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final clampedDelaySec = subDelaySec.clamp(-5.0, 5.0);
    final delayMs = (clampedDelaySec * 1000).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DrawerSectionTitle(
          copy.subtitleTracksSection,
          trailing: PlayerTrackBadgePill(
            label: copy.trackMemoryActive,
            tone: PlayerTrackBadgeTone.cyan,
          ),
        ),
        Column(
          key: const Key('drawer_subtitle_track_list'),
          children: [
            DrawerTrackOptionTile(
              selected: activeTrack.subtitle.id == 'no',
              title: copy.offLabel,
              tags: const [],
              onTap: () => onSelectSubtitleTrack(SubtitleTrack.no()),
            ),
            for (final track in selectableSubs)
              DrawerTrackOptionTile(
                selected: activeTrack.subtitle.id == track.id,
                title: describeSubtitleTrackForPicker(track, l10n: l10n).title,
                tags: describeSubtitleTrackForPicker(track, l10n: l10n).tags,
                onTap: () => onSelectSubtitleTrack(track),
              ),
            for (final ext in externalSubtitles)
              DrawerTrackOptionTile(
                selected: activeTrack.subtitle.uri &&
                    activeTrack.subtitle.id == ext.uri,
                title: ext.title,
                tags: [
                  if (ext.language != null && ext.language!.isNotEmpty)
                    ext.language!.toUpperCase(),
                  if (ext.format.isNotEmpty) ext.format.toUpperCase(),
                  'EXT',
                ],
                onTap: () => onSelectSubtitleTrack(
                  SubtitleTrack.uri(
                    ext.uri,
                    title: ext.title,
                    language: ext.language,
                  ),
                ),
              ),
          ],
        ),
        if (onSecondarySubChanged != null && selectableSubs.length >= 2) ...[
          const SizedBox(height: FiraSpacing.xs),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              ChoiceChip(
                label: Text('2nd: ${copy.offLabel}'),
                selected: secondarySubId == null || secondarySubId!.isEmpty,
                onSelected: (_) => onSecondarySubChanged!(null),
              ),
              for (final track in selectableSubs)
                ChoiceChip(
                  label: Text(
                    '2nd: ${describeSubtitleTrackForPicker(track, l10n: l10n).title}',
                  ),
                  selected: secondarySubId == track.id,
                  onSelected: (_) => onSecondarySubChanged!(track.id),
                ),
            ],
          ),
        ],
        const SizedBox(height: FiraSpacing.md),

        DrawerSectionTitle(
          copy.subtitleSyncSection,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlayerTrackBadgePill(
                label: delayMs == 0
                    ? '0 ms'
                    : '${delayMs > 0 ? '+' : ''}$delayMs ms',
                tone: delayMs == 0
                    ? PlayerTrackBadgeTone.neutral
                    : PlayerTrackBadgeTone.accent,
              ),
              if (delayMs != 0) ...[
                const SizedBox(width: FiraSpacing.xs),
                TextButton(
                  key: const Key('drawer_sub_delay_reset'),
                  onPressed: () => onSubDelayChanged(0.0),
                  child: const Text('0'),
                ),
              ],
            ],
          ),
        ),
        Row(
          children: [
            IconButton(
              key: const Key('drawer_sub_delay_minus'),
              tooltip: '-100 ms',
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  onSubDelayChanged((clampedDelaySec - 0.1).clamp(-5.0, 5.0)),
              icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
            ),
            Expanded(
              child: Slider(
                key: const Key('drawer_sub_delay_slider'),
                value: clampedDelaySec,
                min: -5.0,
                max: 5.0,
                divisions: 100,
                onChanged: (v) =>
                    onSubDelayChanged((v * 10).round() / 10.0),
              ),
            ),
            IconButton(
              key: const Key('drawer_sub_delay_plus'),
              tooltip: '+100 ms',
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  onSubDelayChanged((clampedDelaySec + 0.1).clamp(-5.0, 5.0)),
              icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
            ),
          ],
        ),
        const SizedBox(height: FiraSpacing.sm),

        DrawerSectionTitle(
          copy.subtitlePositionLabel,
          trailing: PlayerTrackBadgePill(
            label: '${subtitleStyle.verticalPos}%',
            tone: subtitleStyle.verticalPos == 95
                ? PlayerTrackBadgeTone.neutral
                : PlayerTrackBadgeTone.cyan,
          ),
        ),
        Slider(
          key: const Key('drawer_sub_pos_slider'),
          value: subtitleStyle.verticalPos.toDouble().clamp(75.0, 100.0),
          min: 75.0,
          max: 100.0,
          divisions: 25,
          onChanged: (v) => onSubtitleStyleChanged(
            subtitleStyle.copyWith(verticalPos: v.round()),
          ),
        ),

        DrawerSectionTitle(
          copy.subtitleScaleLabel,
          trailing: PlayerTrackBadgePill(
            label: '${subtitleStyle.subScale.toStringAsFixed(2)}×',
            tone: (subtitleStyle.subScale - 1.0).abs() < 0.01
                ? PlayerTrackBadgeTone.neutral
                : PlayerTrackBadgeTone.cyan,
          ),
        ),
        Slider(
          key: const Key('drawer_sub_scale_slider'),
          value: subtitleStyle.subScale.clamp(
            SubtitleStyleConfig.minSubScale,
            SubtitleStyleConfig.maxSubScale,
          ),
          min: SubtitleStyleConfig.minSubScale,
          max: SubtitleStyleConfig.maxSubScale,
          divisions: 26,
          onChanged: (v) => onSubtitleStyleChanged(
            subtitleStyle.copyWith(subScale: (v * 20).round() / 20.0),
          ),
        ),

        DrawerSectionTitle(
          _drawerSubLuminanceLabel(Localizations.localeOf(context)),
          trailing: PlayerTrackBadgePill(
            label: '${(subtitleStyle.luminance * 100).round()}%',
            tone: subtitleStyle.luminance < 0.99
                ? PlayerTrackBadgeTone.gold
                : PlayerTrackBadgeTone.neutral,
          ),
        ),
        Slider(
          key: const Key('drawer_sub_luminance_slider'),
          value: subtitleStyle.luminance.clamp(
            SubtitleStyleConfig.minLuminance,
            SubtitleStyleConfig.maxLuminance,
          ),
          min: SubtitleStyleConfig.minLuminance,
          max: SubtitleStyleConfig.maxLuminance,
          divisions: 10,
          onChanged: (v) => onSubtitleStyleChanged(
            subtitleStyle.copyWith(luminance: (v * 20).round() / 20.0),
          ),
        ),
        const SizedBox(height: FiraSpacing.sm),

        DrawerSectionTitle(copy.quickToolsSection),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            if (onSearchOnlineSubtitles != null)
              OutlinedButton.icon(
                key: const Key('drawer_sub_online_btn'),
                onPressed: onSearchOnlineSubtitles,
                icon: const Icon(Icons.cloud_download_outlined, size: 17),
                label: Text(copy.onlineSubSearch),
              ),
            if (onAiTranslateBilingual != null)
              OutlinedButton.icon(
                key: const Key('drawer_sub_ai_btn'),
                onPressed: onAiTranslateBilingual,
                icon: const Icon(Icons.translate_rounded, size: 17),
                label: Text(copy.aiBilingual),
              ),
            if (onOpenSubtitleStyleSheet != null)
              FilledButton.tonalIcon(
                key: const Key('drawer_sub_style_btn'),
                onPressed: onOpenSubtitleStyleSheet,
                icon: const Icon(Icons.text_fields_rounded, size: 17),
                label: Text(copy.subtitleStyleSheet),
              ),
          ],
        ),
      ],
    );
  }
}

String _drawerSubLuminanceLabel(Locale locale) {
  final isHant =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';
  return switch (locale.languageCode) {
    'zh' when isHant => 'HDR 字幕亮度',
    'zh' => 'HDR 字幕亮度',
    'ja' => 'HDR 字幕輝度',
    _ => 'HDR Subtitle Brightness',
  };
}
