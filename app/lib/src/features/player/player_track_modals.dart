// 播放器章节、音轨、字幕轨道选择抽屉（从 video_player_osd.dart 拆分以保持单文件精简）。

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'player_cinema_drawers.dart';
import 'player_dual_subtitle_helper.dart';
import 'player_engine.dart';
import 'player_remote_subtitle_browser.dart';
import 'player_track_selection.dart';
import 'subtitle_style_sheet.dart';
import 'video_player_hud.dart';

Future<void> showPlayerChaptersModal(
  BuildContext context, {
  required List<FiraPlayerChapter> chapters,
  required ValueChanged<Duration> onSeek,
  Duration? currentPosition,
}) {
  final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final activeIndex = resolveActiveChapterIndex(chapters, currentPosition);
  final colors = context.firaColors;
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlayerDrawerHeader(
              icon: Icons.bookmarks_outlined,
              title: zh ? '章节导航' : 'Chapters',
              accentColor: colors.cinemaCyan,
              badgeLabel: '${chapters.length}',
              onClose: () => Navigator.of(ctx).pop(),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.sm,
                  vertical: FiraSpacing.xs,
                ),
                children: [
                  for (int i = 0; i < chapters.length; i++)
                    Builder(
                      builder: (_) {
                        final ch = chapters[i];
                        final isActive = i == activeIndex;
                        return ListTile(
                          key: Key(
                            isActive
                                ? 'chapter_tile_active_$i'
                                : 'chapter_tile_$i',
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              FiraRadius.control,
                            ),
                          ),
                          selected: isActive,
                          selectedTileColor: colors.cinemaCyan.withValues(
                            alpha: 0.14,
                          ),
                          leading: Icon(
                            isActive
                                ? Icons.play_arrow_rounded
                                : Icons.bookmark_rounded,
                            size: 18,
                            color: isActive ? colors.cinemaCyan : null,
                          ),
                          title: Text(
                            ch.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: isActive
                                ? TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: colors.cinemaCyan,
                                  )
                                : null,
                          ),
                          trailing: PlayerTrackBadgePill(
                            label: formatPlayerDuration(ch.start),
                            tone: isActive
                                ? PlayerTrackBadgeTone.cyan
                                : PlayerTrackBadgeTone.neutral,
                          ),
                          onTap: () {
                            onSeek(ch.start);
                            Navigator.of(ctx).pop();
                          },
                        );
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> showPlayerAudioTracksModal(
  BuildContext context, {
  required Tracks tracks,
  required Track activeTrack,
  required ValueChanged<AudioTrack> onSelect,
}) {
  final l10n = AppLocalizations.of(context);
  final colors = context.firaColors;
  final selectable = tracks.audio
      .where((t) => t.id != 'auto' && t.id != 'no')
      .toList();
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlayerDrawerHeader(
              icon: Icons.audiotrack_rounded,
              title: l10n.playerAudio,
              accentColor: colors.cinemaCyan,
              badgeLabel: selectable.isNotEmpty ? '${selectable.length}' : null,
              onClose: () => Navigator.of(ctx).pop(),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.sm,
                  vertical: FiraSpacing.xs,
                ),
                children: [
                  for (final t in selectable)
                    Builder(
                      builder: (_) {
                        final info = describeAudioTrackForPicker(t, l10n: l10n);
                        final isSelected = activeTrack.audio.id == t.id;
                        return ListTile(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              FiraRadius.control,
                            ),
                          ),
                          selected: isSelected,
                          selectedTileColor: colors.accent.withValues(
                            alpha: 0.12,
                          ),
                          title: Text(
                            info.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          subtitle: info.tags.isNotEmpty
                              ? Padding(
                                  padding: const EdgeInsets.only(top: 5),
                                  child: Wrap(
                                    spacing: 5,
                                    runSpacing: 4,
                                    children: [
                                      for (final tag in info.tags)
                                        PlayerTrackBadgePill(
                                          label: tag,
                                          tone: PlayerTrackBadgePill
                                              .inferToneForTag(tag),
                                        ),
                                    ],
                                  ),
                                )
                              : null,
                          trailing: isSelected
                              ? Icon(Icons.check_rounded, color: colors.accent)
                              : null,
                          onTap: () {
                            onSelect(t);
                            Navigator.of(ctx).pop();
                          },
                        );
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> showPlayerSubtitleTracksModal(
  BuildContext context, {
  required Tracks tracks,
  required Track activeTrack,
  required List<FiraExternalSubtitle> externalSubtitles,
  required ValueChanged<SubtitleTrack> onSelect,
  SubtitleStyleConfig? subtitleStyle,
  ValueChanged<SubtitleStyleConfig>? onStyleChanged,
  String? secondarySubId,
  ValueChanged<String?>? onSecondarySubChanged,
  int secondarySubPos = DualSubtitleMpvControls.defaultSecondaryPos,
  double secondarySubDelaySec = 0.0,
  ValueChanged<int>? onSecondarySubPosChanged,
  ValueChanged<double>? onSecondarySubDelayChanged,
  bool isMedia3Active = false,
  FiraCoreService? core,
  VoidCallback? onBrowseRemoteSubtitles,
  VoidCallback? onOpenSubtitleStyleSheet,
  VoidCallback? onSearchOnlineSubtitles,
  VoidCallback? onAiTranslateBilingual,
}) {
  final l10n = AppLocalizations.of(context);
  final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final colors = context.firaColors;
  final selectableSubs = tracks.subtitle
      .where((t) => t.id != 'auto' && t.id != 'no')
      .toList();
  final totalSubsCount = selectableSubs.length + externalSubtitles.length;
  var style = subtitleStyle ?? const SubtitleStyleConfig();
  var activeSecondaryId = secondarySubId;
  var activeSecondaryPos = secondarySubPos;
  var activeSecondaryDelay = secondarySubDelaySec;
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: StatefulBuilder(
        builder: (ctx, setModalState) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PlayerDrawerHeader(
                  icon: Icons.subtitles_rounded,
                  title: l10n.playerSubtitles,
                  accentColor: colors.cinemaCyan,
                  badgeLabel: totalSubsCount > 0 ? '$totalSubsCount' : null,
                  onClose: () => Navigator.of(ctx).pop(),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    FiraSpacing.lg,
                    0,
                    FiraSpacing.lg,
                    FiraSpacing.sm,
                  ),
                  child: Wrap(
                    spacing: FiraSpacing.xs + 2,
                    runSpacing: FiraSpacing.xs + 2,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final picked = await FilePicker.pickFiles(
                            type: FileType.custom,
                            allowedExtensions: const [
                              'ass', 'ssa', 'srt', 'vtt', 'sup',
                            ],
                          );
                          final path =
                              picked.isEmpty ? null : picked.first.path;
                          if (path != null) {
                            onSelect(
                              SubtitleTrack.uri(
                                path,
                                title: path.split(RegExp(r'[/\\]')).last,
                              ),
                            );
                            if (ctx.mounted) Navigator.of(ctx).pop();
                          }
                        },
                        icon: const Icon(Icons.folder_open_rounded, size: 15),
                        label: Text(zh ? '加载外挂' : 'Load File'),
                      ),
                      if (onBrowseRemoteSubtitles != null || core != null)
                        OutlinedButton.icon(
                          key: const Key('subtitle_remote_browse_btn'),
                          onPressed: () async {
                            if (onBrowseRemoteSubtitles != null) {
                              Navigator.of(ctx).pop();
                              onBrowseRemoteSubtitles();
                              return;
                            }
                            final picked = await showPlayerRemoteSubtitleBrowser(
                              ctx,
                              core: core!,
                            );
                            if (picked != null) {
                              onSelect(picked);
                              if (ctx.mounted) Navigator.of(ctx).pop();
                            }
                          },
                          icon: const Icon(Icons.dns_outlined, size: 15),
                          label: Text(zh ? 'NAS 字幕' : 'Browse NAS'),
                        ),
                      if (onSearchOnlineSubtitles != null)
                        OutlinedButton.icon(
                          key: const Key('subtitle_online_search_btn'),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            onSearchOnlineSubtitles();
                          },
                          icon: const Icon(
                            Icons.cloud_download_outlined,
                            size: 15,
                          ),
                          label: Text(zh ? '在线字幕' : 'Online'),
                        ),
                      if (onOpenSubtitleStyleSheet != null)
                        OutlinedButton.icon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            onOpenSubtitleStyleSheet();
                          },
                          icon: const Icon(Icons.text_fields_rounded, size: 15),
                          label: Text(l10n.subtitleStyleTitle),
                        ),
                      if (onAiTranslateBilingual != null)
                        FilledButton.tonalIcon(
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            onAiTranslateBilingual();
                          },
                          icon: const Icon(Icons.translate_rounded, size: 15),
                          label: Text(l10n.aiSubtitleTitle),
                        ),
                    ],
                  ),
                ),
              if (onStyleChanged != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.lg,
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Text(zh ? '字幕字号' : 'Size'),
                          Expanded(
                            child: FiraSlider(
                              value: style.fontSize.clamp(
                                SubtitleStyleConfig.minFontSize,
                                SubtitleStyleConfig.maxFontSize,
                              ),
                              min: SubtitleStyleConfig.minFontSize,
                              max: SubtitleStyleConfig.maxFontSize,
                              onChanged: (v) {
                                style = style.copyWith(fontSize: v);
                                setModalState(() {});
                                onStyleChanged(style);
                              },
                            ),
                          ),
                          Text('${style.fontSize.round()}'),
                        ],
                      ),
                      Row(
                        children: [
                          Text(zh ? '垂直位置' : 'Pos'),
                          Expanded(
                            child: FiraSlider(
                              value: style.verticalPos.toDouble().clamp(75, 100),
                              min: 75,
                              max: 100,
                              onChanged: (v) {
                                style = style.copyWith(verticalPos: v.round());
                                setModalState(() {});
                                onStyleChanged(style);
                              },
                            ),
                          ),
                          Text('${style.verticalPos}%'),
                        ],
                      ),
                    ],
                  ),
                ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.sm,
                  vertical: FiraSpacing.xs,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(FiraRadius.control),
                      ),
                      selected: activeTrack.subtitle.id == 'no',
                      selectedTileColor: colors.accent.withValues(alpha: 0.12),
                      title: Text(
                        l10n.playerNoSubtitles,
                        style: TextStyle(
                          fontWeight: activeTrack.subtitle.id == 'no'
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      trailing: activeTrack.subtitle.id == 'no'
                          ? Icon(Icons.check_rounded, color: colors.accent)
                          : null,
                      onTap: () {
                        onSelect(SubtitleTrack.no());
                        Navigator.of(ctx).pop();
                      },
                    ),
                    for (final ext in externalSubtitles)
                      Builder(
                        builder: (_) {
                          final extTags = <String>[
                            ext.format.toUpperCase(),
                            if (ext.language != null &&
                                ext.language!.isNotEmpty)
                              ext.language!.toUpperCase(),
                            if (isForcedTrackHint(ext.title))
                              zh ? '强制' : 'Forced',
                            if (isSdhTrackHint(ext.title)) 'SDH',
                          ];
                          return ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                FiraRadius.control,
                              ),
                            ),
                            leading: const Icon(Icons.description_outlined),
                            title: Text(
                              ext.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Wrap(
                                spacing: 5,
                                runSpacing: 4,
                                children: [
                                  for (final tag in extTags)
                                    PlayerTrackBadgePill(
                                      label: tag,
                                      tone: PlayerTrackBadgePill
                                          .inferToneForTag(tag),
                                    ),
                                ],
                              ),
                            ),
                            trailing: (onSecondarySubChanged != null &&
                                    !isMedia3Active)
                                ? TextButton(
                                    key: Key(
                                      'subtitle_modal_ext_2nd_${ext.title}',
                                    ),
                                    onPressed: () {
                                      final isSec =
                                          activeSecondaryId == ext.uri;
                                      activeSecondaryId =
                                          isSec ? null : ext.uri;
                                      setModalState(() {});
                                      onSecondarySubChanged(activeSecondaryId);
                                    },
                                    child: Text(
                                      activeSecondaryId == ext.uri
                                          ? (zh ? '副字幕✓' : '2nd ✓')
                                          : (zh ? '设为副字幕' : 'Set 2nd'),
                                    ),
                                  )
                                : null,
                            onTap: () {
                              onSelect(
                                SubtitleTrack.uri(
                                  ext.uri,
                                  title: ext.title,
                                  language: ext.language,
                                ),
                              );
                              Navigator.of(ctx).pop();
                            },
                          );
                        },
                      ),
                    for (final t in selectableSubs)
                      Builder(
                        builder: (_) {
                          final info = describeSubtitleTrackForPicker(
                            t,
                            l10n: l10n,
                          );
                          final isSelected = activeTrack.subtitle.id == t.id;
                          return ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                FiraRadius.control,
                              ),
                            ),
                            selected: isSelected,
                            selectedTileColor: colors.accent.withValues(
                              alpha: 0.12,
                            ),
                            title: Text(
                              info.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                            subtitle: info.tags.isNotEmpty
                                ? Padding(
                                    padding: const EdgeInsets.only(top: 5),
                                    child: Wrap(
                                      spacing: 5,
                                      runSpacing: 4,
                                      children: [
                                        for (final tag in info.tags)
                                          PlayerTrackBadgePill(
                                            label: tag,
                                            tone: PlayerTrackBadgePill
                                                .inferToneForTag(tag),
                                          ),
                                      ],
                                    ),
                                  )
                                : null,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (onSecondarySubChanged != null &&
                                    !isSelected &&
                                    !isMedia3Active)
                                  TextButton(
                                    onPressed: () {
                                      final isSec = activeSecondaryId == t.id;
                                      activeSecondaryId = isSec ? null : t.id;
                                      setModalState(() {});
                                      onSecondarySubChanged(activeSecondaryId);
                                    },
                                    child: Text(
                                      activeSecondaryId == t.id
                                          ? (zh ? '副字幕✓' : '2nd ✓')
                                          : (zh ? '设为副字幕' : 'Set 2nd'),
                                    ),
                                  ),
                                if (isSelected)
                                  Icon(
                                    Icons.check_rounded,
                                    color: colors.accent,
                                  ),
                              ],
                            ),
                            onTap: () {
                              onSelect(t);
                              Navigator.of(ctx).pop();
                            },
                          );
                        },
                      ),
                    if (onSecondarySubChanged != null || isMedia3Active)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: FiraSpacing.sm,
                        ),
                        child: SecondarySubtitleControlsSection(
                          selectableTracks: selectableSubs,
                          externalSubtitles: externalSubtitles,
                          secondarySubId: activeSecondaryId,
                          onSecondarySubChanged: onSecondarySubChanged == null
                              ? null
                              : (id) {
                                  activeSecondaryId = id;
                                  setModalState(() {});
                                  onSecondarySubChanged(id);
                                },
                          secondarySubPos: activeSecondaryPos,
                          secondarySubDelaySec: activeSecondaryDelay,
                          onSecondarySubPosChanged:
                              onSecondarySubPosChanged == null
                                  ? null
                                  : (pos) {
                                      activeSecondaryPos = pos;
                                      setModalState(() {});
                                      onSecondarySubPosChanged(pos);
                                    },
                          onSecondarySubDelayChanged:
                              onSecondarySubDelayChanged == null
                                  ? null
                                  : (sec) {
                                      activeSecondaryDelay = sec;
                                      setModalState(() {});
                                      onSecondarySubDelayChanged(sec);
                                    },
                          isMedia3Active: isMedia3Active,
                        ),
                      ),
                  ],
                ),
              ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
