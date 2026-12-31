// Structured Pre-Play Audio & Subtitle Track Picker Sheets for MediaDetailPage
// (FNTV 1.5.2 AudioSelectDialog / SubtitleSelectDialog & Apple Infuse 8 parity).

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'media_detail_hero.dart';

/// Builds a human-readable primary label for a pre-play audio or subtitle track.
String formatPreplayTrackTitle(
  FiraMediaStream track, {
  required int index,
  required Locale locale,
  required bool isAudio,
}) {
  final title = track.title?.trim();
  final lang = track.language?.trim();
  final langUpper =
      (lang != null && lang.isNotEmpty) ? lang.toUpperCase() : null;
  if (title != null && title.isNotEmpty) {
    if (langUpper != null && !title.toUpperCase().contains(langUpper)) {
      return '$langUpper · $title';
    }
    return title;
  }
  if (langUpper != null) return langUpper;
  return FiraLocaleText.resolve(
    locale,
    en: isAudio ? 'Audio Track ${index + 1}' : 'Subtitle Track ${index + 1}',
    zhHans: isAudio ? '音轨 ${index + 1}' : '字幕 ${index + 1}',
    zhHant: isAudio ? '音軌 ${index + 1}' : '字幕 ${index + 1}',
    ja: isAudio ? '音声トラック ${index + 1}' : '字幕トラック ${index + 1}',
  );
}

/// Builds a structured spec subtitle line (`TRUEHD · 7.1 · DEFAULT`) for a track.
String formatPreplayTrackSpecs(FiraMediaStream track) {
  final parts = <String>[
    if (track.codec.trim().isNotEmpty) track.codec.trim().toUpperCase(),
    if (track.channels != null && track.channels! > 0)
      formatMediaChannels(track.channels!),
    if (track.isDefault) 'DEFAULT',
    if (track.isForced) 'FORCED',
    if (track.isExternal) 'EXT',
  ];
  return parts.join(' · ');
}

/// Opens a structured [FiraAdaptiveSheet] to pick the initial pre-play audio track.
Future<int?> showPreplayAudioPickerSheet(
  BuildContext context, {
  required List<FiraMediaStream> audioTracks,
  required int selectedIndex,
}) {
  final locale = Localizations.localeOf(context);
  final colors = context.firaColors;
  final title = FiraLocaleText.resolve(
    locale,
    en: 'Select Audio Track',
    zhHans: '选择音轨',
    zhHant: '選擇音軌',
    ja: '音声トラックを選択',
  );
  return showFiraAdaptiveSheet<int>(
    context: context,
    title: title,
    maxDialogWidth: 460,
    builder: (ctx) => Material(
      key: const Key('preplay_audio_picker_sheet'),
      type: MaterialType.transparency,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xs),
        children: [
          for (var i = 0; i < audioTracks.length; i++)
            ListTile(
              key: Key('preplay_audio_option_$i'),
              leading: Icon(
                i == selectedIndex
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: i == selectedIndex
                    ? colors.accent
                    : colors.onSurfaceVariant,
              ),
              title: Text(
                formatPreplayTrackTitle(
                  audioTracks[i],
                  index: i,
                  locale: locale,
                  isAudio: true,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: formatPreplayTrackSpecs(audioTracks[i]).isEmpty
                  ? null
                  : Text(
                      formatPreplayTrackSpecs(audioTracks[i]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
              onTap: () => Navigator.of(ctx).pop(i),
            ),
        ],
      ),
    ),
  );
}

/// Opens a structured [FiraAdaptiveSheet] to pick the initial pre-play subtitle track
/// (returns `-1` for Subtitles Off, or `0..N-1` for a subtitle track).
Future<int?> showPreplaySubtitlePickerSheet(
  BuildContext context, {
  required List<FiraMediaStream> subtitleTracks,
  required int selectedIndex,
}) {
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context);
  final colors = context.firaColors;
  final title = FiraLocaleText.resolve(
    locale,
    en: 'Select Subtitles',
    zhHans: '选择字幕',
    zhHant: '選擇字幕',
    ja: '字幕を選択',
  );
  return showFiraAdaptiveSheet<int>(
    context: context,
    title: title,
    maxDialogWidth: 460,
    builder: (ctx) => Material(
      key: const Key('preplay_subtitle_picker_sheet'),
      type: MaterialType.transparency,
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xs),
        children: [
          ListTile(
            key: const Key('preplay_sub_option_off'),
            leading: Icon(
              selectedIndex < 0
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: selectedIndex < 0
                  ? colors.accent
                  : colors.onSurfaceVariant,
            ),
            title: Text(l10n.playerNoSubtitles),
            onTap: () => Navigator.of(ctx).pop(-1),
          ),
          for (var i = 0; i < subtitleTracks.length; i++)
            ListTile(
              key: Key('preplay_sub_option_$i'),
              leading: Icon(
                i == selectedIndex
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: i == selectedIndex
                    ? colors.accent
                    : colors.onSurfaceVariant,
              ),
              title: Text(
                formatPreplayTrackTitle(
                  subtitleTracks[i],
                  index: i,
                  locale: locale,
                  isAudio: false,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: formatPreplayTrackSpecs(subtitleTracks[i]).isEmpty
                  ? null
                  : Text(
                      formatPreplayTrackSpecs(subtitleTracks[i]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
              onTap: () => Navigator.of(ctx).pop(i),
            ),
        ],
      ),
    ),
  );
}

/// Combined Audio + Subtitles pre-play selector sheet so users can inspect
/// full codec/channel/language details and pick both tracks in one popover.
Future<void> showPreplayTracksUnifiedSheet(
  BuildContext context, {
  required List<FiraMediaStream> audioTracks,
  required List<FiraMediaStream> subtitleTracks,
  required int selectedAudioIndex,
  required int selectedSubtitleIndex,
  ValueChanged<int>? onSelectAudioIndex,
  ValueChanged<int>? onSelectSubtitleIndex,
}) async {
  final l10n = AppLocalizations.of(context);
  final locale = Localizations.localeOf(context);
  final colors = context.firaColors;
  var curAudio = audioTracks.isEmpty
      ? 0
      : selectedAudioIndex.clamp(0, audioTracks.length - 1);
  var curSub = selectedSubtitleIndex < 0
      ? -1
      : (subtitleTracks.isEmpty
            ? -1
            : selectedSubtitleIndex.clamp(0, subtitleTracks.length - 1));

  await showFiraAdaptiveSheet<void>(
    context: context,
    title: FiraLocaleText.resolve(
      locale,
      en: 'Audio & Subtitles',
      zhHans: '音轨与字幕',
      zhHant: '音軌與字幕',
      ja: '音声と字幕',
    ),
    maxDialogWidth: 480,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) => Material(
        key: const Key('preplay_tracks_unified_sheet'),
        type: MaterialType.transparency,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: FiraSpacing.md),
          children: [
            if (audioTracks.isNotEmpty && onSelectAudioIndex != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.lg,
                  FiraSpacing.sm,
                  FiraSpacing.lg,
                  FiraSpacing.xs,
                ),
                child: FiraSectionHeader(
                  title: l10n.mediaDetailAudioStreams,
                  count: audioTracks.length,
                ),
              ),
              for (var i = 0; i < audioTracks.length; i++)
                ListTile(
                  key: Key('preplay_unified_audio_$i'),
                  leading: Icon(
                    i == curAudio
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    color: i == curAudio
                        ? colors.accent
                        : colors.onSurfaceVariant,
                  ),
                  title: Text(
                    formatPreplayTrackTitle(
                      audioTracks[i],
                      index: i,
                      locale: locale,
                      isAudio: true,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: formatPreplayTrackSpecs(audioTracks[i]).isEmpty
                      ? null
                      : Text(formatPreplayTrackSpecs(audioTracks[i])),
                  onTap: () {
                    setSheetState(() => curAudio = i);
                    onSelectAudioIndex(i);
                  },
                ),
            ],
            if (subtitleTracks.isNotEmpty && onSelectSubtitleIndex != null) ...[
              if (audioTracks.isNotEmpty && onSelectAudioIndex != null)
                Divider(height: FiraSpacing.md, color: colors.hairlineBorder),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.lg,
                  FiraSpacing.sm,
                  FiraSpacing.lg,
                  FiraSpacing.xs,
                ),
                child: FiraSectionHeader(
                  title: l10n.playerSubtitles,
                  count: subtitleTracks.length,
                ),
              ),
              ListTile(
                key: const Key('preplay_unified_sub_off'),
                leading: Icon(
                  curSub < 0
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded,
                  color: curSub < 0 ? colors.accent : colors.onSurfaceVariant,
                ),
                title: Text(l10n.playerNoSubtitles),
                onTap: () {
                  setSheetState(() => curSub = -1);
                  onSelectSubtitleIndex(-1);
                },
              ),
              for (var i = 0; i < subtitleTracks.length; i++)
                ListTile(
                  key: Key('preplay_unified_sub_$i'),
                  leading: Icon(
                    i == curSub
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    color: i == curSub
                        ? colors.accent
                        : colors.onSurfaceVariant,
                  ),
                  title: Text(
                    formatPreplayTrackTitle(
                      subtitleTracks[i],
                      index: i,
                      locale: locale,
                      isAudio: false,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: formatPreplayTrackSpecs(subtitleTracks[i]).isEmpty
                      ? null
                      : Text(formatPreplayTrackSpecs(subtitleTracks[i])),
                  onTap: () {
                    setSheetState(() => curSub = i);
                    onSelectSubtitleIndex(i);
                  },
                ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Compact pre-play Version / Audio / Subtitle / Tracks selector strip for
/// [MediaDetailActionBar]: quick-cycles on <=2 tracks (zero regression), opens
/// structured picker sheets on 3+ tracks, and offers a dedicated `Tracks` chip.
class MediaDetailPreplayStrip extends StatelessWidget {
  const MediaDetailPreplayStrip({
    super.key,
    required this.versions,
    required this.selectedVersionIndex,
    this.onPickVersion,
    required this.audioTracks,
    required this.selectedAudioIndex,
    this.onSelectAudioIndex,
    required this.subTracks,
    required this.selectedSubtitleIndex,
    this.onSelectSubtitleIndex,
  });

  final List<FiraMediaVersion> versions;
  final int selectedVersionIndex;
  final VoidCallback? onPickVersion;
  final List<FiraMediaStream> audioTracks;
  final int selectedAudioIndex;
  final ValueChanged<int>? onSelectAudioIndex;
  final List<FiraMediaStream> subTracks;
  final int selectedSubtitleIndex;
  final ValueChanged<int>? onSelectSubtitleIndex;

  @override
  Widget build(BuildContext context) {
    final hasVersion = versions.length > 1 && onPickVersion != null;
    final hasAudio = audioTracks.isNotEmpty && onSelectAudioIndex != null;
    final hasSub = subTracks.isNotEmpty && onSelectSubtitleIndex != null;
    if (!hasVersion && !hasAudio && !hasSub) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: FiraSpacing.md),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            if (hasVersion) ...[
              ActionChip(
                key: const Key('preplay_version_chip'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                avatar: const Icon(Icons.layers_rounded, size: 15),
                label: Text(
                  l10n.mediaDetailVersionChip(
                    versions[selectedVersionIndex.clamp(0, versions.length - 1)]
                        .versionLabel,
                  ),
                ),
                onPressed: onPickVersion,
              ),
              const SizedBox(width: FiraSpacing.xs + 2),
            ],
            if (hasAudio) ...[
              ActionChip(
                key: const Key('preplay_audio_chip'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                avatar: const Icon(Icons.audiotrack_rounded, size: 15),
                label: Text(
                  l10n.mediaDetailAudioChip(
                    audioTracks[selectedAudioIndex.clamp(
                          0,
                          audioTracks.length - 1,
                        )]
                            .language
                            ?.toUpperCase() ??
                        audioTracks[selectedAudioIndex.clamp(
                              0,
                              audioTracks.length - 1,
                            )]
                            .codec
                            .toUpperCase(),
                  ),
                ),
                onPressed: () async {
                  if (audioTracks.length > 2) {
                    final picked = await showPreplayAudioPickerSheet(
                      context,
                      audioTracks: audioTracks,
                      selectedIndex: selectedAudioIndex.clamp(
                        0,
                        audioTracks.length - 1,
                      ),
                    );
                    if (picked != null && context.mounted) {
                      onSelectAudioIndex!(picked);
                    }
                  } else {
                    onSelectAudioIndex!(
                      (selectedAudioIndex + 1) % audioTracks.length,
                    );
                  }
                },
              ),
              const SizedBox(width: FiraSpacing.xs + 2),
            ],
            if (hasSub) ...[
              ActionChip(
                key: const Key('preplay_sub_chip'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                avatar: Icon(
                  selectedSubtitleIndex < 0
                      ? Icons.subtitles_off_rounded
                      : Icons.subtitles_rounded,
                  size: 15,
                ),
                label: Text(
                  l10n.mediaDetailSubChip(
                    selectedSubtitleIndex < 0
                        ? l10n.playerNoSubtitles
                        : (subTracks[selectedSubtitleIndex.clamp(
                                  0,
                                  subTracks.length - 1,
                                )]
                                .language
                                ?.toUpperCase() ??
                            subTracks[selectedSubtitleIndex.clamp(
                                  0,
                                  subTracks.length - 1,
                                )]
                                .codec
                                .toUpperCase()),
                  ),
                ),
                onPressed: () async {
                  if (subTracks.length > 2) {
                    final picked = await showPreplaySubtitlePickerSheet(
                      context,
                      subtitleTracks: subTracks,
                      selectedIndex: selectedSubtitleIndex,
                    );
                    if (picked != null && context.mounted) {
                      onSelectSubtitleIndex!(picked);
                    }
                  } else {
                    final next = selectedSubtitleIndex < 0
                        ? 0
                        : (selectedSubtitleIndex + 1 < subTracks.length
                              ? selectedSubtitleIndex + 1
                              : -1);
                    onSelectSubtitleIndex!(next);
                  }
                },
              ),
              const SizedBox(width: FiraSpacing.xs + 2),
            ],
            if (hasAudio || hasSub)
              ActionChip(
                key: const Key('preplay_track_picker_chip'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                avatar: const Icon(Icons.tune_rounded, size: 15),
                label: Text(
                  FiraLocaleText.resolve(
                    locale,
                    en: 'Tracks',
                    zhHans: '选轨',
                    zhHant: '選軌',
                    ja: 'トラック',
                  ),
                ),
                onPressed: () => showPreplayTracksUnifiedSheet(
                  context,
                  audioTracks: audioTracks,
                  subtitleTracks: subTracks,
                  selectedAudioIndex: selectedAudioIndex,
                  selectedSubtitleIndex: selectedSubtitleIndex,
                  onSelectAudioIndex: onSelectAudioIndex,
                  onSelectSubtitleIndex: onSelectSubtitleIndex,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
