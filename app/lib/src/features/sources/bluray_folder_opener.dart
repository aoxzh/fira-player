// Local Optical Disc (Blu-ray `BDMV`, DVD-Video `VIDEO_TS`, and `.iso` image)
// detector & interactive menu player launcher (HC-Player / mpv 0.42+ parity).
//
// - Detects `BDMV` folders, `VIDEO_TS` DVD folders, and `.iso` disc images.
// - Launches DVD & Blu-ray interactive disc menus (`dvd://menu`, `bd://menu`)
//   via libmpv `dvd-device` / `bluray-device` with mouse & keyboard navigation.
// - Also inspects Blu-ray `BDMV` via Rust `inspectBlurayLocal` so the player
//   always has Title/Chapter/Extras/Audio/PGS metadata AND an instant automatic
//   `.m2ts`/Concat fallback if a build lacks `libbluray`.

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../rust/api.dart' as rust_api;
import '../player/bluray_menu_overlay.dart';
import '../player/disc_menu_interactive_layer.dart';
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

/// Resolves the canonical DVD-Video disc root containing `VIDEO_TS` (accepting
/// either the disc root or the `VIDEO_TS` subdirectory itself).
String? detectLocalDvdRoot(String dirPath) {
  final clean = dirPath.trim();
  if (clean.isEmpty) return null;
  final dir = Directory(clean);
  if (!dir.existsSync()) return null;

  final sep = Platform.pathSeparator;
  if (Directory('$clean${sep}VIDEO_TS').existsSync()) return clean;

  final baseName = clean
      .split(RegExp(r'[/\\]'))
      .where((s) => s.isNotEmpty)
      .lastOrNull
      ?.toUpperCase();
  if (baseName == 'VIDEO_TS') {
    return dir.parent.path;
  }
  return null;
}

/// Detects a local Blu-ray folder, DVD-Video folder, or `.iso` optical disc image.
/// Returns `(discRootOrIsoPath, OpticalDiscKind)` or `null` when unrecognized.
(String, OpticalDiscKind)? detectLocalOpticalDisc(String path) {
  final clean = path.trim();
  if (clean.isEmpty) return null;

  final bdRoot = detectLocalBlurayRoot(clean);
  if (bdRoot != null) return (bdRoot, OpticalDiscKind.bluray);

  final dvdRoot = detectLocalDvdRoot(clean);
  if (dvdRoot != null) return (dvdRoot, OpticalDiscKind.dvd);

  final file = File(clean);
  if (file.existsSync() && clean.toLowerCase().endsWith('.iso')) {
    return (clean, _sniffIsoDiscKind(file));
  }
  return null;
}

OpticalDiscKind _sniffIsoDiscKind(File isoFile) {
  try {
    final raf = isoFile.openSync(mode: FileMode.read);
    try {
      // Inspect the first 2 MiB of UDF/ISO9660 descriptors for BDMV vs VIDEO_TS.
      final len = isoFile.lengthSync().clamp(0, 2 * 1024 * 1024);
      final bytes = raf.readSync(len);
      final ascii = String.fromCharCodes(bytes);
      final hasBdmv = ascii.contains('BDMV') || ascii.contains('B\x00D\x00M\x00V');
      final hasVideoTs =
          ascii.contains('VIDEO_TS') || ascii.contains('V\x00I\x00D\x00E\x00O\x00_\x00T\x00S');
      if (hasVideoTs && !hasBdmv) return OpticalDiscKind.dvd;
    } finally {
      raf.closeSync();
    }
  } catch (_) {}
  return OpticalDiscKind.bluray;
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
/// URL) and `plan.segmentUrls` over `bd://` (`nativeBdUri`) for reliable
/// direct-title fallback.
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

/// Inspects a local Blu-ray folder (`BDMV`), DVD folder (`VIDEO_TS`), or `.iso`
/// image and launches [VideoPlayerPage] with interactive disc menu support.
Future<bool> openLocalOpticalDisc(
  BuildContext context,
  String selectedPath, {
  bool preferInteractiveMenu = true,
}) async {
  final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final detected = detectLocalOpticalDisc(selectedPath);
  if (detected == null) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            isZh
                ? '所选路径不是有效的蓝光原盘 (BDMV)、DVD (VIDEO_TS) 或 .iso 镜像'
                : 'Selected path is not a valid Blu-ray (BDMV), DVD (VIDEO_TS), or .iso disc',
          ),
        ),
      );
    }
    return false;
  }

  final (discPath, kind) = detected;
  final fallbackTitle =
      discPath.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).lastOrNull ??
      (kind == OpticalDiscKind.dvd ? 'DVD-Video' : 'Blu-ray Disc');

  // DVD folder / DVD ISO / Blu-ray ISO: launch straight into native interactive menu.
  final isFolderBdmv =
      kind == OpticalDiscKind.bluray && detectLocalBlurayRoot(discPath) != null;
  if (!isFolderBdmv) {
    final launchCfg = OpticalDiscLaunchConfig(
      discPath: discPath,
      kind: kind,
      interactiveMenu: true,
    );
    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'disc:${kind.name}:${discPath.hashCode}',
      title: fallbackTitle,
      subtitle: kind == OpticalDiscKind.dvd ? 'DVD-Video Interactive Menu' : 'Blu-ray ISO Menu',
      uri: launchCfg.mpvUri,
      viaProxy: false,
      container: kind == OpticalDiscKind.dvd ? 'dvd' : 'bdmv',
      sizeBytes: 0,
      resumePositionMs: 0,
      durationMs: 0,
    );
    final menuData = BlurayDiscMenuData(
      discTitle: fallbackTitle,
      hasHdmvMenu: true,
      isNativeBdUri: true,
    );
    if (!context.mounted) return false;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: target,
          blurayMenu: menuData,
          opticalDisc: launchCfg,
        ),
      ),
    );
    return true;
  }

  // Local Blu-ray BDMV folder: parse titles/chapters/extras via Rust AND try
  // interactive `bd://menu` with automatic seamless fallback to `.m2ts`/Concat!
  try {
    final dto = await rust_api.inspectBlurayLocal(dirPath: discPath);
    final mainId = dto.mainFeature?.playlistId ?? 0;
    final plan = await rust_api.resolveBlurayPlaylistLocal(
      dirPath: discPath,
      playlistId: mainId,
    );
    final fallbackUri = selectBlurayPlaybackUri(plan, discPath);
    final hasNativeMenus = dto.hasHdmvMenu || dto.hasBdjMenu;
    final launchInteractive = preferInteractiveMenu && hasNativeMenus;
    final launchCfg = OpticalDiscLaunchConfig(
      discPath: discPath,
      kind: OpticalDiscKind.bluray,
      interactiveMenu: launchInteractive,
      fallbackPlayableUri: fallbackUri,
      fallbackViaProxy: plan.viaProxy || fallbackUri.startsWith('http://127.0.0.1'),
    );
    final menuData = buildBlurayDiscMenuFromDto(
      dto,
      fallbackTitle: fallbackTitle,
      isNativeBdUri: launchInteractive || fallbackUri.toLowerCase().startsWith('bd://'),
    );
    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'bdmv:${discPath.hashCode}:$mainId',
      title: menuData.discTitle,
      subtitle: launchInteractive
          ? (isZh ? '蓝光交互式菜单 (bd://menu)' : 'Blu-ray Interactive Menu')
          : plan.playlistName,
      uri: launchInteractive ? launchCfg.mpvUri : fallbackUri,
      viaProxy: !launchInteractive &&
          (plan.viaProxy || fallbackUri.startsWith('http://127.0.0.1')),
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
          opticalDisc: launchCfg,
          onResolveBlurayPlaylist: (playlist) async {
            final nextPlan = await rust_api.resolveBlurayPlaylistLocal(
              dirPath: discPath,
              playlistId: playlist.playlistId,
            );
            final nextUri = selectBlurayPlaybackUri(nextPlan, discPath);
            return FiraPlaybackTarget(
              itemId: 0,
              itemUid: 'bdmv:${discPath.hashCode}:${playlist.playlistId}',
              title: menuData.discTitle,
              subtitle: nextPlan.playlistName,
              uri: nextUri,
              viaProxy:
                  nextPlan.viaProxy || nextUri.startsWith('http://127.0.0.1'),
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

/// Backward-compatible alias for opening a local Blu-ray/DVD folder.
Future<bool> openLocalBlurayFolder(
  BuildContext context,
  String selectedDir,
) => openLocalOpticalDisc(context, selectedDir);
