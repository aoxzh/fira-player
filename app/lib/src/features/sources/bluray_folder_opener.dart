// Local Blu-ray Disc (`BDMV/index.bdmv`) folder detector & player launcher.
//
// Detects `BDMV/index.bdmv` whether the user picks the disc root or the `BDMV`
// folder directly, inspects playlists via Rust `inspectBlurayLocal`, and opens
// `VideoPlayerPage` with the interactive Blu-ray Disc Menu overlay.

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../rust/api.dart' as rust_api;
import '../player/bluray_menu_overlay.dart';
import '../player/video_player_page.dart';

/// Resolves the canonical Blu-ray disc root directory containing `BDMV/index.bdmv`,
/// accepting either the disc root or the `BDMV` subdirectory itself.
/// Returns `null` when [dirPath] is not a valid local Blu-ray BDMV folder.
String? detectLocalBlurayRoot(String dirPath) {
  final clean = dirPath.trim();
  if (clean.isEmpty) return null;
  final dir = Directory(clean);
  if (!dir.existsSync()) return null;

  final sep = Platform.pathSeparator;
  final directIndex = File('$clean${sep}BDMV${sep}index.bdmv');
  if (directIndex.existsSync()) return clean;

  final baseName = clean
      .split(RegExp(r'[/\\]'))
      .where((s) => s.isNotEmpty)
      .lastOrNull
      ?.toUpperCase();
  if (baseName == 'BDMV' && File('$clean${sep}index.bdmv').existsSync()) {
    return dir.parent.path;
  }
  return null;
}

/// Converts a Rust [rust_api.BlurayDiscMenuDto] into UI [BlurayDiscMenuData].
BlurayDiscMenuData buildBlurayDiscMenuFromDto(
  rust_api.BlurayDiscMenuDto dto, {
  required String fallbackTitle,
  bool isNativeBdUri = false,
}) {
  BlurayPlaylistItem convert(
    rust_api.BlurayPlaylistDto p, {
    required bool isMain,
    required bool isExtra,
  }) {
    final videoSpec = p.videoStreams.isNotEmpty
        ? [
            p.videoStreams.first.codec,
            if (p.videoStreams.first.detail != null &&
                p.videoStreams.first.detail!.isNotEmpty)
              p.videoStreams.first.detail!,
          ].join(' · ')
        : '';
    return BlurayPlaylistItem(
      playlistId: p.playlistId ?? 0,
      title: p.name,
      duration: Duration(milliseconds: p.durationMs.toInt()),
      isMainFeature: isMain,
      isExtra: isExtra,
      videoSpec: videoSpec,
      audioTracks: [
        for (final a in p.audioStreams)
          BlurayAudioTrack(
            codec: a.codec,
            language: a.language ?? 'und',
            channelsLabel: a.detail ?? '',
          ),
      ],
      subtitleTracks: [
        for (final s in p.subtitleStreams)
          BluraySubtitleTrack(codec: s.codec, language: s.language ?? 'und'),
      ],
      chapters: [
        for (final c in p.chapters)
          BlurayChapterItem(
            index: c.index,
            title: c.title,
            start: Duration(milliseconds: c.startMs.toInt()),
          ),
      ],
    );
  }

  final playlists = <BlurayPlaylistItem>[
    if (dto.mainFeature != null)
      convert(dto.mainFeature!, isMain: true, isExtra: false),
    for (final alt in dto.alternateEditions)
      convert(alt, isMain: false, isExtra: false),
    for (final ex in dto.extras) convert(ex, isMain: false, isExtra: true),
  ];

  final title = (dto.discTitle != null && dto.discTitle!.trim().isNotEmpty)
      ? dto.discTitle!.trim()
      : fallbackTitle;

  return BlurayDiscMenuData(
    discTitle: title,
    hasHdmvMenu: dto.hasHdmvMenu,
    hasBdjMenu: dto.hasBdjMenu,
    isNativeBdUri: isNativeBdUri,
    playlists: playlists,
    activePlaylistId: dto.mainFeature?.playlistId,
  );
}

/// Picks the most reliable playback URI from a [rust_api.BlurayPlaybackPlanDto].
///
/// Always prefers `plan.playableUri` (direct `.m2ts` or loopback `Concat` proxy
/// URL) and `plan.segmentUrls` over `bd://` (`nativeBdUri`), because prebuilt
/// `media_kit` `libmpv` binaries on Windows/Android typically lack `libbluray`.
String selectBlurayPlaybackUri(
  rust_api.BlurayPlaybackPlanDto plan,
  String discRoot,
) {
  final primary = plan.playableUri.trim();
  if (primary.isNotEmpty) return primary;
  for (final seg in plan.segmentUrls) {
    final clean = seg.trim();
    if (clean.isNotEmpty) return clean;
  }
  if (plan.nativeBdUri != null && plan.nativeBdUri!.trim().isNotEmpty) {
    return plan.nativeBdUri!.trim();
  }
  return 'bd://$discRoot';
}

/// Inspects a local Blu-ray folder and opens [VideoPlayerPage] with Disc Menu.
Future<bool> openLocalBlurayFolder(
  BuildContext context,
  String selectedDir,
) async {
  final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final discRoot = detectLocalBlurayRoot(selectedDir);
  if (discRoot == null) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            isZh
                ? '所选目录不包含 BDMV/index.bdmv 蓝光原盘结构'
                : 'Selected folder does not contain BDMV/index.bdmv',
          ),
        ),
      );
    }
    return false;
  }

  final fallbackTitle =
      discRoot.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).lastOrNull ??
      'Blu-ray Disc';

  try {
    final dto = await rust_api.inspectBlurayLocal(dirPath: discRoot);
    final mainId = dto.mainFeature?.playlistId ?? 0;
    final plan = await rust_api.resolveBlurayPlaylistLocal(
      dirPath: discRoot,
      playlistId: mainId,
    );
    final uri = selectBlurayPlaybackUri(plan, discRoot);
    final menuData = buildBlurayDiscMenuFromDto(
      dto,
      fallbackTitle: fallbackTitle,
      isNativeBdUri: uri.toLowerCase().startsWith('bd://'),
    );
    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'bdmv:${discRoot.hashCode}:$mainId',
      title: menuData.discTitle,
      subtitle: plan.playlistName,
      uri: uri,
      viaProxy: plan.viaProxy || uri.startsWith('http://127.0.0.1'),
      container: 'bdmv',
      sizeBytes: 0,
      resumePositionMs: 0,
      durationMs: plan.durationMs.toInt(),
    );
    if (!context.mounted) return false;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: target,
          blurayMenu: menuData,
          onResolveBlurayPlaylist: (playlist) async {
            final nextPlan = await rust_api.resolveBlurayPlaylistLocal(
              dirPath: discRoot,
              playlistId: playlist.playlistId,
            );
            final nextUri = selectBlurayPlaybackUri(nextPlan, discRoot);
            return FiraPlaybackTarget(
              itemId: 0,
              itemUid: 'bdmv:${discRoot.hashCode}:${playlist.playlistId}',
              title: menuData.discTitle,
              subtitle: nextPlan.playlistName,
              uri: nextUri,
              viaProxy: nextPlan.viaProxy || nextUri.startsWith('http://127.0.0.1'),
              container: 'bdmv',
              sizeBytes: 0,
              resumePositionMs: 0,
              durationMs: nextPlan.durationMs.toInt(),
            );
          },
        ),
      ),
    );
    return true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(isZh ? '蓝光原盘解析失败：$e' : 'Blu-ray open failed: $e'),
        ),
      );
    }
    return false;
  }
}
