// 播放器章节、音轨、字幕轨道选择抽屉（从 video_player_osd.dart 拆分以保持单文件精简）。

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'player_engine.dart';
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
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                zh ? '章节导航 (${chapters.length})' : 'Chapters (${chapters.length})',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          for (int i = 0; i < chapters.length; i++)
            Builder(
              builder: (_) {
                final ch = chapters[i];
                final isActive = i == activeIndex;
                return ListTile(
                  key: Key(isActive ? 'chapter_tile_active_$i' : 'chapter_tile_$i'),
                  selected: isActive,
                  selectedTileColor: colors.cinemaCyan.withValues(alpha: 0.14),
                  leading: Icon(
                    isActive
                        ? Icons.play_arrow_rounded
                        : Icons.bookmark_rounded,
                    size: 18,
                    color: isActive ? colors.cinemaCyan : null,
                  ),
                  title: Text(
                    ch.title,
                    style: isActive
                        ? TextStyle(
                            fontWeight: FontWeight.w700,
                            color: colors.cinemaCyan,
                          )
                        : null,
                  ),
                  trailing: Text(
                    formatPlayerDuration(ch.start),
                    style: TextStyle(
                      fontFeatures: const [FontFeature.tabularFigures()],
                      fontWeight: isActive ? FontWeight.w700 : null,
                      color: isActive ? colors.cinemaCyan : null,
                    ),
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
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text(
                l10n.playerAudio,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          for (final t in tracks.audio)
            if (t.id != 'auto' && t.id != 'no')
              Builder(
                builder: (_) {
                  final info = describeAudioTrackForPicker(t, l10n: l10n);
                  return ListTile(
                    title: Text(info.title),
                    subtitle: info.tags.isNotEmpty
                        ? Text(info.tags.join(' · '))
                        : null,
                    trailing: activeTrack.audio.id == t.id
                        ? const Icon(Icons.check_rounded)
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
  VoidCallback? onOpenSubtitleStyleSheet,
  VoidCallback? onSearchOnlineSubtitles,
  VoidCallback? onAiTranslateBilingual,
}) {
  final l10n = AppLocalizations.of(context);
  final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
  var style = subtitleStyle ?? const SubtitleStyleConfig();
  var activeSecondaryId = secondarySubId;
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
            children: [
              ListTile(
                title: Text(
                  l10n.playerSubtitles,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                trailing: Wrap(
                  spacing: FiraSpacing.xs,
                  children: [
                    TextButton.icon(
                      onPressed: () async {
                        final picked = await FilePicker.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: const [
                            'ass', 'ssa', 'srt', 'vtt', 'sup',
                          ],
                        );
                        final path = picked.isEmpty ? null : picked.first.path;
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
                      icon: const Icon(Icons.folder_open_rounded, size: 16),
                      label: Text(zh ? '加载外挂' : 'Load File'),
                    ),
                    if (onSearchOnlineSubtitles != null)
                      OutlinedButton.icon(
                        key: const Key('subtitle_online_search_btn'),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onSearchOnlineSubtitles();
                        },
                        icon: const Icon(Icons.cloud_download_outlined, size: 16),
                        label: Text(zh ? '在线字幕' : 'Online'),
                      ),
                    if (onOpenSubtitleStyleSheet != null)
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onOpenSubtitleStyleSheet();
                        },
                        icon: const Icon(Icons.text_fields_rounded, size: 16),
                        label: Text(l10n.subtitleStyleTitle),
                      ),
                    if (onAiTranslateBilingual != null)
                      FilledButton.tonalIcon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          onAiTranslateBilingual();
                        },
                        icon: const Icon(Icons.translate_rounded, size: 16),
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
                            child: Slider(
                              value: style.fontSize.clamp(24.0, 72.0),
                              min: 24,
                              max: 72,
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
                            child: Slider(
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
              ListTile(
                title: Text(l10n.playerNoSubtitles),
                trailing: activeTrack.subtitle.id == 'no'
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () {
                  onSelect(SubtitleTrack.no());
                  Navigator.of(ctx).pop();
                },
              ),
              for (final ext in externalSubtitles)
                ListTile(
                  leading: const Icon(Icons.description_outlined),
                  title: Text(ext.title),
                  subtitle: Text(
                    [
                      ext.format.toUpperCase(),
                      if (ext.language != null && ext.language!.isNotEmpty)
                        ext.language!.toUpperCase(),
                      if (isForcedTrackHint(ext.title)) zh ? '强制' : 'Forced',
                      if (isSdhTrackHint(ext.title)) 'SDH',
                    ].join(' · '),
                  ),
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
                ),
              for (final t in tracks.subtitle)
                if (t.id != 'auto' && t.id != 'no')
                  Builder(
                    builder: (_) {
                      final info = describeSubtitleTrackForPicker(
                        t,
                        l10n: l10n,
                      );
                      return ListTile(
                        title: Text(info.title),
                        subtitle: info.tags.isNotEmpty
                            ? Text(info.tags.join(' · '))
                            : null,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (onSecondarySubChanged != null &&
                                activeTrack.subtitle.id != t.id)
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
                            if (activeTrack.subtitle.id == t.id)
                              const Icon(Icons.check_rounded),
                          ],
                        ),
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
      ),
      ),
    ),
  );
}
