// Audio (GAP-08) & Subtitles tab bodies for the Unified Cinema Player Drawer.

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'player_audio_devices.dart';
import 'player_cinema_drawers.dart';
import 'player_dual_subtitle_helper.dart';
import 'player_engine.dart';
import 'player_pro_controls.dart';
import 'player_settings_sheet.dart';
import 'player_subtitle_nav.dart';
import 'player_track_selection.dart';
import 'player_unified_drawer_copy.dart';
import 'subtitle_style_sheet.dart';
import 'windows_hdr_chrome_sync.dart';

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
    this.onAudioEqChanged,
    this.audioOutputDevices = const [],
    this.activeAudioOutputDevice = FiraAudioDevice.autoDeviceName,
    this.onSelectAudioOutputDevice,
    this.onRefreshAudioOutputDevices,
    this.audioOutputDevicesLoading = false,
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
  final ValueChanged<FiraAudioEqState>? onAudioEqChanged;
  final List<FiraAudioDevice> audioOutputDevices;
  final String activeAudioOutputDevice;
  final ValueChanged<String>? onSelectAudioOutputDevice;
  final VoidCallback? onRefreshAudioOutputDevices;
  final bool audioOutputDevicesLoading;

  static ({
    String channelMono,
    String channelLeftOnly,
    String channelRightOnly,
    String channelReverseStereo,
    String pitchCorrectionTitle,
    String pitchCorrectionSubtitle,
  }) _v042CopyFor(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => (
        channelMono: '單聲道',
        channelLeftOnly: '僅左聲道',
        channelRightOnly: '僅右聲道',
        channelReverseStereo: '反轉左右',
        pitchCorrectionTitle: '倍速播放保持原聲調',
        pitchCorrectionSubtitle: '1.25×–2.0× 倍速觀看時避免人聲變尖',
      ),
      'zh' => (
        channelMono: '单声道',
        channelLeftOnly: '仅左声道',
        channelRightOnly: '仅右声道',
        channelReverseStereo: '反转左右',
        pitchCorrectionTitle: '倍速播放保持原声调',
        pitchCorrectionSubtitle: '1.25×–2.0× 倍速观看时避免人声变尖',
      ),
      'ja' => (
        channelMono: 'モノラル',
        channelLeftOnly: '左のみ',
        channelRightOnly: '右のみ',
        channelReverseStereo: '左右反転',
        pitchCorrectionTitle: '倍速再生時に音程を維持',
        pitchCorrectionSubtitle: '1.25×–2.0× 再生時の声の高さ変化を抑制',
      ),
      _ => (
        channelMono: 'Mono',
        channelLeftOnly: 'Left',
        channelRightOnly: 'Right',
        channelReverseStereo: 'Swap L/R',
        pitchCorrectionTitle: 'Preserve Pitch at Speed',
        pitchCorrectionSubtitle:
            'Keep natural voices at 1.25×–2.0× playback speed',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final v042Copy = _v042CopyFor(context);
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

        if (onSelectAudioOutputDevice != null)
          AudioOutputDeviceSection(
            devices: audioOutputDevices,
            activeDeviceName: activeAudioOutputDevice,
            onSelectDevice: onSelectAudioOutputDevice!,
            onRefreshDevices: onRefreshAudioOutputDevices,
            isLoading: audioOutputDevicesLoading,
          ),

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
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: () => onAudioDelayChanged(
                (clampedDelaySec - 0.05).clamp(-2.0, 2.0),
              ),
              icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
            ),
            Expanded(
              child: FiraSlider(
                sliderKey: const Key('drawer_audio_delay_slider'),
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
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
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

        if (settings.effectiveAudioPassthroughMode !=
            FiraAudioPassthroughMode.off)
          const AudioPassthroughDspNoticePill(),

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
                  FiraAudioChannelMode.mono => v042Copy.channelMono,
                  FiraAudioChannelMode.leftOnly => v042Copy.channelLeftOnly,
                  FiraAudioChannelMode.rightOnly => v042Copy.channelRightOnly,
                  FiraAudioChannelMode.reverseStereo =>
                    v042Copy.channelReverseStereo,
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
          key: const Key('drawer_audio_pitch_correction_switch'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(v042Copy.pitchCorrectionTitle),
          subtitle: Text(
            v042Copy.pitchCorrectionSubtitle,
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
          ),
          value: settings.audioPitchCorrection,
          onChanged: (v) =>
              onSettingsChanged(settings.copyWith(audioPitchCorrection: v)),
        ),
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
        FiraSlider(
          sliderKey: const Key('drawer_audio_gain_slider'),
          value: audioEnhance.clampedGain,
          min: 100.0,
          max: 200.0,
          divisions: 20,
          onChanged: (v) =>
              onAudioEnhanceChanged(audioEnhance.copyWith(gainPercent: v)),
        ),
        const SizedBox(height: FiraSpacing.md),
        AudioEqualizerSection(
          audioEq: settings.audioEq,
          passthroughActive:
              settings.effectiveAudioPassthroughMode !=
              FiraAudioPassthroughMode.off,
          onChanged: (eq) {
            if (onAudioEqChanged != null) {
              onAudioEqChanged!(eq);
            } else {
              onSettingsChanged(settings.copyWith(audioEq: eq));
            }
          },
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
    this.secondarySubPos = DualSubtitleMpvControls.defaultSecondaryPos,
    this.secondarySubDelaySec = 0.0,
    this.onSecondarySubPosChanged,
    this.onSecondarySubDelayChanged,
    this.secondarySubAssOverride = FiraSecondarySubAssOverride.no,
    this.onSecondarySubAssOverrideChanged,
    this.onSwitchToLibmpv,
    this.onPreviousSubtitleLine,
    this.onRepeatSubtitleLine,
    this.onNextSubtitleLine,
    this.subtitleEncoding = FiraSubtitleEncoding.auto,
    this.onSubtitleEncodingChanged,
    this.isMedia3Active = false,
    this.deletableSubtitleUris = const {},
    this.onDeleteDownloadedSubtitle,
    this.onBrowseRemoteSubtitles,
    this.onResetSubtitleStyle,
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
  final int secondarySubPos;
  final double secondarySubDelaySec;
  final ValueChanged<int>? onSecondarySubPosChanged;
  final ValueChanged<double>? onSecondarySubDelayChanged;
  final FiraSecondarySubAssOverride secondarySubAssOverride;
  final ValueChanged<FiraSecondarySubAssOverride>? onSecondarySubAssOverrideChanged;
  final VoidCallback? onSwitchToLibmpv;
  final VoidCallback? onPreviousSubtitleLine;
  final VoidCallback? onRepeatSubtitleLine;
  final VoidCallback? onNextSubtitleLine;
  final FiraSubtitleEncoding subtitleEncoding;
  final ValueChanged<FiraSubtitleEncoding>? onSubtitleEncodingChanged;
  final bool isMedia3Active;
  final Set<String> deletableSubtitleUris;
  final Future<void> Function(FiraExternalSubtitle sub)?
  onDeleteDownloadedSubtitle;
  final VoidCallback? onBrowseRemoteSubtitles;
  final VoidCallback? onResetSubtitleStyle;
  final VoidCallback? onSearchOnlineSubtitles;
  final VoidCallback? onAiTranslateBilingual;
  final VoidCallback? onOpenSubtitleStyleSheet;

  Future<void> _confirmDeleteSubtitle(
    BuildContext context,
    FiraExternalSubtitle sub,
  ) async {
    if (onDeleteDownloadedSubtitle == null) return;
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    final (String title, String body, String cancelLabel, String deleteLabel) =
        switch (locale.languageCode) {
          'zh' when isHant => (
            '刪除已下載字幕？',
            '將移除快取檔案與紀錄：${sub.title}',
            '取消',
            '刪除',
          ),
          'zh' => (
            '删除已下载字幕？',
            '将移除缓存文件与记录：${sub.title}',
            '取消',
            '删除',
          ),
          'ja' => (
            'ダウンロード済み字幕を削除しますか？',
            'キャッシュファイルと履歴を削除します：${sub.title}',
            'キャンセル',
            '削除',
          ),
          _ => (
            'Delete Downloaded Subtitle?',
            'This removes the cached file and entry for "${sub.title}".',
            'Cancel',
            'Delete',
          ),
        };
    final confirmed = await WindowsHdrOverlayScope.maybeTrack<bool?>(
      context,
      showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('drawer_sub_delete_confirm_dialog'),
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(cancelLabel),
            ),
            FilledButton(
              key: const Key('drawer_sub_delete_confirm_btn'),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(deleteLabel),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      await onDeleteDownloadedSubtitle!(sub);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final selectableSubs = tracks.subtitle
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final clampedDelaySec = subDelaySec.clamp(-5.0, 5.0);
    final delayMs = (clampedDelaySec * 1000).round();
    final normalizedDeletable = {
      for (final uri in deletableSubtitleUris) uri.trim().toLowerCase(),
    };
    final activeIsBitmap = isBitmapSubtitleTrack(activeTrack.subtitle);
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    final remoteSubLabel = switch (locale.languageCode) {
      'zh' when isHant => '瀏覽 NAS 字幕',
      'zh' => '浏览 NAS 字幕',
      'ja' => 'NAS 字幕参照',
      _ => 'Browse NAS',
    };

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
            for (var i = 0; i < externalSubtitles.length; i++)
              Builder(
                builder: (tileCtx) {
                  final ext = externalSubtitles[i];
                  final canDelete =
                      onDeleteDownloadedSubtitle != null &&
                      normalizedDeletable.contains(ext.uri.trim().toLowerCase());
                  return DrawerTrackOptionTile(
                    selected:
                        activeTrack.subtitle.uri &&
                        activeTrack.subtitle.id == ext.uri,
                    title: ext.title,
                    tags: [
                      if (ext.language != null && ext.language!.isNotEmpty)
                        ext.language!.toUpperCase(),
                      if (ext.format.isNotEmpty) ext.format.toUpperCase(),
                      'EXT',
                    ],
                    trailing: canDelete
                        ? IconButton(
                            key: Key('drawer_sub_delete_$i'),
                            tooltip: locale.languageCode.startsWith('zh')
                                ? '删除已下载字幕'
                                : 'Delete downloaded subtitle',
                            constraints: const BoxConstraints(
                              minWidth: 44,
                              minHeight: 44,
                            ),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                            ),
                            onPressed: () =>
                                _confirmDeleteSubtitle(tileCtx, ext),
                          )
                        : null,
                    onTap: () => onSelectSubtitleTrack(
                      SubtitleTrack.uri(
                        ext.uri,
                        title: ext.title,
                        language: ext.language,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
        SecondarySubtitleControlsSection(
          selectableTracks: selectableSubs,
          externalSubtitles: externalSubtitles,
          secondarySubId: secondarySubId,
          onSecondarySubChanged: onSecondarySubChanged,
          secondarySubPos: secondarySubPos,
          secondarySubDelaySec: secondarySubDelaySec,
          onSecondarySubPosChanged: onSecondarySubPosChanged,
          onSecondarySubDelayChanged: onSecondarySubDelayChanged,
          secondarySubAssOverride: secondarySubAssOverride,
          onSecondarySubAssOverrideChanged: onSecondarySubAssOverrideChanged,
          onSwitchToLibmpv: onSwitchToLibmpv,
          isMedia3Active: isMedia3Active,
        ),
        if (onPreviousSubtitleLine != null ||
            onRepeatSubtitleLine != null ||
            onNextSubtitleLine != null) ...[
          const SizedBox(height: FiraSpacing.md),
          SubtitleLineNavBar(
            onPreviousLine: onPreviousSubtitleLine,
            onRepeatLine: onRepeatSubtitleLine,
            onNextLine: onNextSubtitleLine,
          ),
        ],
        if (onSubtitleEncodingChanged != null) ...[
          const SizedBox(height: FiraSpacing.md),
          SubtitleEncodingSelectorRow(
            selected: subtitleEncoding,
            isMedia3Active: isMedia3Active,
            onChanged: onSubtitleEncodingChanged,
          ),
        ],
        if (activeIsBitmap) ...[
          const SizedBox(height: FiraSpacing.sm),
          SubtitleBitmapFormatNotice(
            track: activeTrack.subtitle,
            compact: true,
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
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: () =>
                  onSubDelayChanged((clampedDelaySec - 0.1).clamp(-5.0, 5.0)),
              icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
            ),
            Expanded(
              child: FiraSlider(
                sliderKey: const Key('drawer_sub_delay_slider'),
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
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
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
        FiraSlider(
          sliderKey: const Key('drawer_sub_pos_slider'),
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
        FiraSlider(
          sliderKey: const Key('drawer_sub_scale_slider'),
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
        FiraSlider(
          sliderKey: const Key('drawer_sub_luminance_slider'),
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
            if (onBrowseRemoteSubtitles != null)
              OutlinedButton.icon(
                key: const Key('drawer_sub_remote_btn'),
                onPressed: onBrowseRemoteSubtitles,
                icon: const Icon(Icons.dns_outlined, size: 17),
                label: Text(remoteSubLabel),
              ),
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
            OutlinedButton.icon(
              key: const Key('drawer_sub_style_reset_btn'),
              onPressed: () {
                if (onResetSubtitleStyle != null) {
                  onResetSubtitleStyle!();
                } else {
                  onSubtitleStyleChanged(const SubtitleStyleConfig());
                }
              },
              icon: const Icon(Icons.restart_alt_rounded, size: 17),
              label: Text(l10n.subtitleResetDefaults),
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
