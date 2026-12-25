// Kodi-grade Blu-ray Disc Menu overlay (Mode A: Fira Cinema Interactive Menu
// for BDMV titles/chapters/extras/STN audio & PGS; Mode B: Native libmpv
// `bd://` `discnav` D-Pad remote pad).
//
// Strictly uses tokens.dart (zero hardcoded hex colors).

import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/tech_badge.dart';
import 'video_player_hud.dart';

/// Audio stream metadata parsed from a Blu-ray `STN_table`.
@immutable
class BlurayAudioTrack {
  const BlurayAudioTrack({
    required this.codec,
    required this.language,
    this.channelsLabel = '',
  });

  final String codec;
  final String language;
  final String channelsLabel;
}

/// Subtitle stream metadata (PGS / TextST) parsed from a Blu-ray `STN_table`.
@immutable
class BluraySubtitleTrack {
  const BluraySubtitleTrack({
    required this.codec,
    required this.language,
  });

  final String codec;
  final String language;
}

/// Entry-mark chapter timestamp parsed from Blu-ray `PlayListMark`.
@immutable
class BlurayChapterItem {
  const BlurayChapterItem({
    required this.index,
    required this.title,
    required this.start,
  });

  final int index;
  final String title;
  final Duration start;
}

/// Single Blu-ray playlist (`*.mpls`) representing a main feature, alternate
/// edition, or bonus extra.
@immutable
class BlurayPlaylistItem {
  const BlurayPlaylistItem({
    required this.playlistId,
    required this.title,
    required this.duration,
    this.isMainFeature = false,
    this.isExtra = false,
    this.videoSpec = '',
    this.audioTracks = const [],
    this.subtitleTracks = const [],
    this.chapters = const [],
  });

  final int playlistId;
  final String title;
  final Duration duration;
  final bool isMainFeature;
  final bool isExtra;
  final String videoSpec;
  final List<BlurayAudioTrack> audioTracks;
  final List<BluraySubtitleTrack> subtitleTracks;
  final List<BlurayChapterItem> chapters;
}

/// Complete Blu-ray Disc Menu model displayed by [BlurayMenuOverlay].
@immutable
class BlurayDiscMenuData {
  const BlurayDiscMenuData({
    required this.discTitle,
    this.hasHdmvMenu = false,
    this.hasBdjMenu = false,
    this.isNativeBdUri = false,
    this.playlists = const [],
    this.activePlaylistId,
  });

  final String discTitle;
  final bool hasHdmvMenu;
  final bool hasBdjMenu;
  final bool isNativeBdUri;
  final List<BlurayPlaylistItem> playlists;
  final int? activePlaylistId;

  List<BlurayPlaylistItem> get titlePlaylists =>
      playlists.where((p) => !p.isExtra).toList(growable: false);

  List<BlurayPlaylistItem> get extraPlaylists =>
      playlists.where((p) => p.isExtra).toList(growable: false);

  BlurayPlaylistItem? get activePlaylist {
    if (playlists.isEmpty) return null;
    if (activePlaylistId != null) {
      final hit = playlists.where((p) => p.playlistId == activePlaylistId);
      if (hit.isNotEmpty) return hit.first;
    }
    final main = playlists.where((p) => p.isMainFeature);
    return main.isNotEmpty ? main.first : playlists.first;
  }
}

/// Supported native `libmpv` `bd://` / `dvd://` `discnav` commands (mpv 0.42+ parity).
enum BlurayDiscNavCommand {
  up('up'),
  down('down'),
  left('left'),
  right('right'),
  select('select'),
  menu('menu'),
  titleMenu('title-menu'),
  popup('popup'),
  audioMenu('audio-menu'),
  subMenu('sub-menu'),
  angleMenu('angle-menu'),
  upMenu('up-menu'),
  prev('prev'),
  red('red'),
  green('green'),
  yellow('yellow'),
  blue('blue');

  const BlurayDiscNavCommand(this.mpvArg);
  final String mpvArg;
}

/// Active mode inside [BlurayMenuOverlay].
enum BlurayMenuMode { interactive, discNavRemote }

/// Interactive menu tab inside Mode A.
enum BlurayMenuTab { titles, chapters, extras, setup }

/// Dispatches `discnav <cmd>` to a native `libmpv` player (safe no-op in tests).
abstract final class MpvDiscNavController {
  static Future<void> sendCommand(
    Player player,
    BlurayDiscNavCommand command,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.command(['discnav', command.mpvArg]);
    } catch (_) {}
  }
}

/// Opens the Blu-ray / DVD Disc Menu modal sheet from the video player OSD.
Future<void> showBlurayMenuModal(
  BuildContext context, {
  required Player player,
  required String fallbackTitle,
  required String uri,
  BlurayDiscMenuData? discMenu,
  ValueChanged<BlurayPlaylistItem>? onSelectPlaylist,
  ValueChanged<Duration>? onSeekChapter,
  VoidCallback? onOpenInteractiveDiscMenu,
}) {
  final lower = uri.toLowerCase();
  final isNativeDisc = lower.startsWith('bd://') || lower.startsWith('dvd://');
  final data =
      discMenu ??
      BlurayDiscMenuData(
        discTitle: fallbackTitle,
        hasHdmvMenu: isNativeDisc,
        isNativeBdUri: isNativeDisc,
      );
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: BlurayMenuOverlay(
      data: data,
      initialMode:
          (data.playlists.isEmpty && data.isNativeBdUri)
              ? BlurayMenuMode.discNavRemote
              : BlurayMenuMode.interactive,
      onClose: () => Navigator.of(ctx).pop(),
      onSelectPlaylist: onSelectPlaylist == null
          ? null
          : (pl) {
              Navigator.of(ctx).pop();
              onSelectPlaylist(pl);
            },
      onSelectChapter: (ch) {
        onSeekChapter?.call(ch.start);
        Navigator.of(ctx).pop();
      },
      onSelectAudioIndex: (idx) {
        final realAudio = player.state.tracks.audio
            .where((t) => t.id != 'auto' && t.id != 'no')
            .toList(growable: false);
        if (idx >= 0 && idx < realAudio.length) {
          unawaited(player.setAudioTrack(realAudio[idx]));
        }
      },
      onSelectSubtitleIndex: (idx) {
        final realSubs = player.state.tracks.subtitle
            .where((t) => t.id != 'auto' && t.id != 'no')
            .toList(growable: false);
        if (idx >= 0 && idx < realSubs.length) {
          unawaited(player.setSubtitleTrack(realSubs[idx]));
        }
      },
      onDiscNav: (cmd) => unawaited(MpvDiscNavController.sendCommand(player, cmd)),
      onOpenInteractiveDiscMenu: onOpenInteractiveDiscMenu == null
          ? null
          : () {
              Navigator.of(ctx).pop();
              onOpenInteractiveDiscMenu();
            },
      ),
    ),
  );
}

/// Dual-mode Kodi-grade Blu-ray / DVD Disc Menu & Native `discnav` Remote overlay.
class BlurayMenuOverlay extends StatefulWidget {
  const BlurayMenuOverlay({
    super.key,
    required this.data,
    this.initialMode = BlurayMenuMode.interactive,
    this.onClose,
    this.onSelectPlaylist,
    this.onSelectChapter,
    this.onSelectAudioIndex,
    this.onSelectSubtitleIndex,
    this.onDiscNav,
    this.onOpenInteractiveDiscMenu,
  });

  final BlurayDiscMenuData data;
  final BlurayMenuMode initialMode;
  final VoidCallback? onClose;
  final ValueChanged<BlurayPlaylistItem>? onSelectPlaylist;
  final ValueChanged<BlurayChapterItem>? onSelectChapter;
  final ValueChanged<int>? onSelectAudioIndex;
  final ValueChanged<int>? onSelectSubtitleIndex;
  final ValueChanged<BlurayDiscNavCommand>? onDiscNav;
  final VoidCallback? onOpenInteractiveDiscMenu;

  @override
  State<BlurayMenuOverlay> createState() => _BlurayMenuOverlayState();
}

class _BlurayMenuOverlayState extends State<BlurayMenuOverlay> {
  late BlurayMenuMode _mode;
  BlurayMenuTab _tab = BlurayMenuTab.titles;
  int _selectedAudioIdx = 0;
  int _selectedSubIdx = 0;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
  }

  void _dispatchNav(BlurayDiscNavCommand cmd) {
    widget.onDiscNav?.call(cmd);
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final activePl = widget.data.activePlaylist;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            widget.onClose?.call(),
        if (_mode == BlurayMenuMode.discNavRemote) ...{
          const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
              _dispatchNav(BlurayDiscNavCommand.up),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
              _dispatchNav(BlurayDiscNavCommand.down),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _dispatchNav(BlurayDiscNavCommand.left),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _dispatchNav(BlurayDiscNavCommand.right),
          const SingleActivator(LogicalKeyboardKey.enter): () =>
              _dispatchNav(BlurayDiscNavCommand.select),
          const SingleActivator(LogicalKeyboardKey.select): () =>
              _dispatchNav(BlurayDiscNavCommand.select),
          const SingleActivator(LogicalKeyboardKey.backspace): () =>
              _dispatchNav(BlurayDiscNavCommand.prev),
        },
      },
      child: Focus(
        autofocus: true,
        child: SafeArea(
          child: Material(
            color: colors.surfaceElevated,
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(FiraRadius.xl),
              ),
              side: BorderSide(color: colors.outline),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 560),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.lg,
                  FiraSpacing.md,
                  FiraSpacing.lg,
                  FiraSpacing.lg,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                // Header: Disc Title + Badges + Mode Switcher
                Row(
                  children: [
                    Icon(Icons.album_rounded, color: colors.cinemaCyan, size: 22),
                    const SizedBox(width: FiraSpacing.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.data.discTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: FiraSpacing.xxs),
                          Wrap(
                            spacing: FiraSpacing.xs,
                            runSpacing: FiraSpacing.xxs,
                            children: [
                              const TechBadge(
                                label: 'BLU-RAY',
                                tone: TechBadgeTone.cyan,
                              ),
                              if (widget.data.hasHdmvMenu)
                                const TechBadge(
                                  label: 'HDMV',
                                  tone: TechBadgeTone.gold,
                                ),
                              if (widget.data.hasBdjMenu)
                                const TechBadge(
                                  label: 'BD-J',
                                  tone: TechBadgeTone.flame,
                                ),
                              if (widget.data.isNativeBdUri)
                                const TechBadge(
                                  label: 'BD:// DISCNAV',
                                  tone: TechBadgeTone.flame,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (widget.data.isNativeBdUri ||
                        widget.onDiscNav != null) ...[
                      ChoiceChip(
                        key: const Key('bluray_mode_toggle'),
                        label: Text(
                          _mode == BlurayMenuMode.interactive
                              ? (zh ? '遥控器' : 'Remote')
                              : (zh ? '光盘菜单' : 'Disc Menu'),
                        ),
                        selected: _mode == BlurayMenuMode.discNavRemote,
                        onSelected: (_) => setState(() {
                          _mode = _mode == BlurayMenuMode.interactive
                              ? BlurayMenuMode.discNavRemote
                              : BlurayMenuMode.interactive;
                        }),
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                    ],
                    if (widget.onClose != null)
                      IconButton(
                        onPressed: widget.onClose,
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
                if (widget.onOpenInteractiveDiscMenu != null) ...[
                  const SizedBox(height: FiraSpacing.sm),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      key: const Key('bluray_open_interactive_menu_btn'),
                      onPressed: widget.onOpenInteractiveDiscMenu,
                      icon: const Icon(Icons.mouse_rounded, size: 18),
                      label: Text(
                        zh
                            ? '进入原盘交互式光盘菜单（鼠标点击 / 方向键导航 · Ctrl+M）'
                            : 'Open Interactive Disc Menu (Mouse & Keyboard · Ctrl+M)',
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: FiraSpacing.md),

                if (_mode == BlurayMenuMode.discNavRemote)
                  Flexible(
                    child: SingleChildScrollView(
                      child: _buildDiscNavRemote(zh, colors, textTheme),
                    ),
                  )
                else ...[
                  // Mode A Tabs
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final entry in [
                          (
                            BlurayMenuTab.titles,
                            Icons.movie_filter_rounded,
                            zh ? '正片与版本' : 'Titles',
                          ),
                          (
                            BlurayMenuTab.chapters,
                            Icons.bookmarks_rounded,
                            zh ? '章节' : 'Chapters',
                          ),
                          (
                            BlurayMenuTab.extras,
                            Icons.auto_awesome_motion_rounded,
                            zh ? '特别收录' : 'Extras',
                          ),
                          (
                            BlurayMenuTab.setup,
                            Icons.subtitles_rounded,
                            zh ? '音轨与 PGS' : 'Audio / PGS',
                          ),
                        ]) ...[
                          Padding(
                            padding: const EdgeInsets.only(right: FiraSpacing.xs),
                            child: ChoiceChip(
                              avatar: Icon(entry.$2, size: 16),
                              label: Text(entry.$3),
                              selected: _tab == entry.$1,
                              onSelected: (_) => setState(() => _tab = entry.$1),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  Flexible(
                    child: _buildInteractiveTabBody(zh, colors, activePl),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  ),
);
  }

  Widget _buildInteractiveTabBody(
    bool zh,
    FiraColors colors,
    BlurayPlaylistItem? activePl,
  ) {
    switch (_tab) {
      case BlurayMenuTab.titles:
        final items = widget.data.titlePlaylists;
        if (items.isEmpty) {
          return _emptyHint(zh ? '未解析到正片播放列表' : 'No title playlists parsed');
        }
        return ListView.separated(
          shrinkWrap: true,
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: FiraSpacing.xs),
          itemBuilder: (ctx, i) => _playlistTile(items[i], zh, colors),
        );

      case BlurayMenuTab.chapters:
        final chapters = activePl?.chapters ?? const <BlurayChapterItem>[];
        if (chapters.isEmpty) {
          return _emptyHint(zh ? '当前播放列表无章节标记' : 'No chapter marks available');
        }
        return ListView.builder(
          shrinkWrap: true,
          itemCount: chapters.length,
          itemBuilder: (ctx, i) {
            final ch = chapters[i];
            return ListTile(
              dense: true,
              leading: Icon(Icons.bookmark_rounded, color: colors.flameGold, size: 18),
              title: Text(ch.title),
              trailing: Text(
                formatPlayerDuration(ch.start),
                style: const TextStyle(fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()]),
              ),
              onTap: () => widget.onSelectChapter?.call(ch),
            );
          },
        );

      case BlurayMenuTab.extras:
        final extras = widget.data.extraPlaylists;
        if (extras.isEmpty) {
          return _emptyHint(zh ? '光盘未包含花絮或特别收录' : 'No bonus extras on disc');
        }
        return ListView.separated(
          shrinkWrap: true,
          itemCount: extras.length,
          separatorBuilder: (_, _) => const SizedBox(height: FiraSpacing.xs),
          itemBuilder: (ctx, i) => _playlistTile(extras[i], zh, colors),
        );

      case BlurayMenuTab.setup:
        final audio = activePl?.audioTracks ?? const <BlurayAudioTrack>[];
        final subs = activePl?.subtitleTracks ?? const <BluraySubtitleTrack>[];
        if (audio.isEmpty && subs.isEmpty) {
          return _emptyHint(zh ? '未检测到 STN 音轨或 PGS 字幕信息' : 'No STN audio/PGS tracks');
        }
        return ListView(
          shrinkWrap: true,
          children: [
            if (audio.isNotEmpty) ...[
              Text(zh ? '蓝光无损音轨 (STN)' : 'Audio Tracks (STN)', style: TextStyle(color: colors.onSurfaceVariant, fontWeight: FontWeight.w700)),
              for (var i = 0; i < audio.length; i++)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.surround_sound_rounded, size: 18),
                  title: Text('${audio[i].codec} · ${audio[i].language.toUpperCase()}${audio[i].channelsLabel.isNotEmpty ? ' (${audio[i].channelsLabel})' : ''}'),
                  trailing: _selectedAudioIdx == i ? Icon(Icons.check_rounded, color: colors.accent) : null,
                  onTap: () { setState(() => _selectedAudioIdx = i); widget.onSelectAudioIndex?.call(i); },
                ),
            ],
            if (subs.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(zh ? '蓝光图形字幕 (PGS / TextST)' : 'Subtitles (PGS / TextST)', style: TextStyle(color: colors.onSurfaceVariant, fontWeight: FontWeight.w700)),
              for (var i = 0; i < subs.length; i++)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.closed_caption_rounded, size: 18),
                  title: Text('${subs[i].codec} · ${subs[i].language.toUpperCase()}'),
                  trailing: _selectedSubIdx == i ? Icon(Icons.check_rounded, color: colors.cinemaCyan) : null,
                  onTap: () { setState(() => _selectedSubIdx = i); widget.onSelectSubtitleIndex?.call(i); },
                ),
            ],
          ],
        );
    }
  }

  Widget _playlistTile(BlurayPlaylistItem item, bool zh, FiraColors colors) {
    final idStr = item.playlistId.toString().padLeft(5, '0');
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        leading: Icon(
          item.isMainFeature ? Icons.play_circle_filled_rounded : Icons.playlist_play_rounded,
          color: item.isMainFeature ? colors.accent : colors.cinemaCyan,
        ),
        title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          '$idStr.mpls · ${formatPlayerDuration(item.duration)}${item.videoSpec.isNotEmpty ? ' · ${item.videoSpec}' : ''}',
          maxLines: 1, overflow: TextOverflow.ellipsis,
        ),
        trailing: item.isMainFeature ? TechBadge(label: zh ? '主正片' : 'MAIN', tone: TechBadgeTone.flame) : null,
        onTap: () => widget.onSelectPlaylist?.call(item),
      ),
    );
  }

  Widget _emptyHint(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xl),
    child: Center(child: Text(text)),
  );

  Widget _buildDiscNavRemote(
    bool zh,
    FiraColors colors,
    TextTheme textTheme,
  ) {
    Widget navBtn({
      required Key key,
      required IconData icon,
      required String tooltip,
      required BlurayDiscNavCommand cmd,
      bool primary = false,
    }) {
      return Tooltip(
        message: tooltip,
        child: primary
            ? FilledButton(
                key: key,
                onPressed: () => _dispatchNav(cmd),
                style: FilledButton.styleFrom(
                  shape: const CircleBorder(),
                  minimumSize: const Size(60, 60),
                ),
                child: Icon(icon, size: 24),
              )
            : IconButton.filledTonal(
                key: key,
                onPressed: () => _dispatchNav(cmd),
                iconSize: 24,
                style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
                icon: Icon(icon),
              ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: FiraSpacing.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            zh
                ? '原生蓝光 discnav 导航遥控（支持方向键与回车）'
                : 'Native Blu-ray discnav Remote (D-Pad & Enter)',
            style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: FiraSpacing.md),
          navBtn(
            key: const Key('discnav_up'),
            icon: Icons.keyboard_arrow_up_rounded,
            tooltip: 'Up',
            cmd: BlurayDiscNavCommand.up,
          ),
          const SizedBox(height: FiraSpacing.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              navBtn(
                key: const Key('discnav_left'),
                icon: Icons.keyboard_arrow_left_rounded,
                tooltip: 'Left',
                cmd: BlurayDiscNavCommand.left,
              ),
              const SizedBox(width: FiraSpacing.md),
              navBtn(
                key: const Key('discnav_select'),
                icon: Icons.check_rounded,
                tooltip: 'OK / Select',
                cmd: BlurayDiscNavCommand.select,
                primary: true,
              ),
              const SizedBox(width: FiraSpacing.md),
              navBtn(
                key: const Key('discnav_right'),
                icon: Icons.keyboard_arrow_right_rounded,
                tooltip: 'Right',
                cmd: BlurayDiscNavCommand.right,
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs),
          navBtn(
            key: const Key('discnav_down'),
            icon: Icons.keyboard_arrow_down_rounded,
            tooltip: 'Down',
            cmd: BlurayDiscNavCommand.down,
          ),
          const SizedBox(height: FiraSpacing.lg),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const Key('discnav_menu'),
                onPressed: () => _dispatchNav(BlurayDiscNavCommand.menu),
                icon: const Icon(Icons.menu_book_rounded, size: 18),
                label: Text(zh ? '主菜单 (Ctrl+M)' : 'Top Menu (Ctrl+M)'),
              ),
              OutlinedButton.icon(
                key: const Key('discnav_popup'),
                onPressed: () => _dispatchNav(BlurayDiscNavCommand.popup),
                icon: const Icon(Icons.layers_rounded, size: 18),
                label: Text(zh ? '弹出菜单 (Ctrl+Shift+M)' : 'Popup (Ctrl+Shift+M)'),
              ),
              OutlinedButton.icon(
                key: const Key('discnav_prev'),
                onPressed: () => _dispatchNav(BlurayDiscNavCommand.prev),
                icon: const Icon(Icons.undo_rounded, size: 18),
                label: Text(zh ? '返回上级 (Prev)' : 'Previous'),
              ),
              OutlinedButton.icon(
                key: const Key('discnav_title_menu'),
                onPressed: () => _dispatchNav(BlurayDiscNavCommand.titleMenu),
                icon: const Icon(Icons.title_rounded, size: 18),
                label: Text(zh ? '标题菜单' : 'Title Menu'),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            alignment: WrapAlignment.center,
            children: [
              for (final entry in [
                (
                  const Key('discnav_color_red'),
                  BlurayDiscNavCommand.red,
                  zh ? '红键 (F1)' : 'Red (F1)',
                  colors.danger,
                ),
                (
                  const Key('discnav_color_green'),
                  BlurayDiscNavCommand.green,
                  zh ? '绿键 (F2)' : 'Green (F2)',
                  Colors.green,
                ),
                (
                  const Key('discnav_color_yellow'),
                  BlurayDiscNavCommand.yellow,
                  zh ? '黄键 (F3)' : 'Yellow (F3)',
                  colors.flameGold,
                ),
                (
                  const Key('discnav_color_blue'),
                  BlurayDiscNavCommand.blue,
                  zh ? '蓝键 (F4)' : 'Blue (F4)',
                  colors.cinemaCyan,
                ),
              ])
                ActionChip(
                  key: entry.$1,
                  avatar: Icon(Icons.circle, size: 12, color: entry.$4),
                  label: Text(entry.$3),
                  onPressed: () => _dispatchNav(entry.$2),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
