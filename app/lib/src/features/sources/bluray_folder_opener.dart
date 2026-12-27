// Local Optical Disc (Blu-ray `BDMV`, DVD-Video `VIDEO_TS`, and `.iso` image)
// detector & Full Blu-ray Disc Menu (HDMV & BD-J) launcher (mpv 0.42+ parity).
//
// - Detects `BDMV` folders (disc root, `BDMV/`, or any descriptor/clip inside `BDMV/`),
//   `VIDEO_TS` DVD folders, and `.iso` disc images.
// - Synchronizes `BlurayRuntimeManager` (`JAVA_HOME`, `LIBBLURAY_CP`, BD-J cache/persist)
//   and offers 1-click Temurin JRE 21 + `libbluray-j2se` setup when opening BD-J discs.
// - Boots straight into native Full Blu-ray Disc Menus (`bd://menu`, `disc-menu=yes`,
//   `bluray-region`, `bluray-uo-restriction`) with full mouse/keyboard/color-key support.
// - Also inspects `BDMV` via Rust `inspectBlurayLocal` so the player always has
//   Title/Chapter/Extras/Audio/PGS metadata and an explicit fallback when needed.

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../rust/api.dart' as rust_api;
import '../player/bluray_menu_overlay.dart';
import '../player/bluray_runtime.dart';
import '../player/disc_menu_interactive_layer.dart';
import '../player/player_subtitle_lifecycle.dart';
import '../player/video_player_page.dart';
import '../settings/bluray_menu_settings_card.dart';

/// Deterministic `itemUid` for a local optical disc or Blu-ray playlist using
/// 64-bit FNV-1a (stable across app restarts, unlike Dart's `String.hashCode`).
String buildOpticalDiscItemUid({
  required String discPath,
  required OpticalDiscKind kind,
  int? playlistId,
}) {
  final normalized = discPath.trim().replaceAll(r'\', '/');
  final digest = stableFnv1a64Hex(normalized);
  if (playlistId != null) {
    return 'bdmv:$digest:$playlistId';
  }
  return 'disc:${kind.name}:$digest';
}

/// Resolves the canonical Blu-ray disc root directory containing `BDMV/index.bdmv`
/// (or `BDMV/MovieObject.bdmv`), accepting the disc root, `BDMV/` itself, or a
/// file inside `BDMV/` (e.g. `BDMV/index.bdmv`, `BDMV/PLAYLIST/00800.mpls`).
String? detectLocalBlurayRoot(String path) {
  final clean = path.trim();
  if (clean.isEmpty) return null;

  Directory? dir;
  if (Directory(clean).existsSync()) {
    dir = Directory(clean);
  } else if (File(clean).existsSync()) {
    dir = File(clean).parent;
  } else {
    return null;
  }

  final sep = Platform.pathSeparator;
  bool hasBdmvMarker(String rootPath) =>
      File('$rootPath${sep}BDMV${sep}index.bdmv').existsSync() ||
      File('$rootPath${sep}BDMV${sep}MovieObject.bdmv').existsSync();

  if (hasBdmvMarker(dir.path)) return dir.path;

  // Walk upward up to 3 levels in case `path` points to `BDMV/`, `BDMV/index.bdmv`,
  // `BDMV/PLAYLIST/00800.mpls`, or `BDMV/STREAM/00001.m2ts`.
  var cur = dir;
  for (var depth = 0; depth < 3; depth++) {
    final baseName = cur.path
        .split(RegExp(r'[/\\]'))
        .where((s) => s.isNotEmpty)
        .lastOrNull
        ?.toUpperCase();
    if (baseName == 'BDMV') {
      final parent = cur.parent;
      if (hasBdmvMarker(parent.path)) return parent.path;
      break;
    }
    final next = cur.parent;
    if (next.path == cur.path) break;
    cur = next;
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

bool _sniffIsoHasBdjMarkers(File isoFile) {
  try {
    final raf = isoFile.openSync(mode: FileMode.read);
    try {
      final len = isoFile.lengthSync().clamp(0, 4 * 1024 * 1024);
      final bytes = raf.readSync(len);
      final ascii = String.fromCharCodes(bytes);
      return ascii.contains('BDJO') ||
          ascii.contains('B\x00D\x00J\x00O') ||
          ascii.contains('.bdjo') ||
          ascii.contains('.BDJO');
    } finally {
      raf.closeSync();
    }
  } catch (_) {
    return false;
  }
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

/// Picks the most reliable direct-title fallback URI from a [rust_api.BlurayPlaybackPlanDto].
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

BlurayMenuSettings _readBluraySettingsOrDefault(
  BuildContext context,
  BlurayMenuSettings? override,
) {
  if (override != null) return override;
  try {
    return ProviderScope.containerOf(context, listen: false)
        .read(blurayMenuSettingsProvider);
  } catch (_) {
    return const BlurayMenuSettings();
  }
}

/// Inspects a local Blu-ray folder (`BDMV`), DVD folder (`VIDEO_TS`), or `.iso`
/// image and launches [VideoPlayerPage] directly into the Full Interactive Disc
/// Menu (`bd://menu` / `dvd://menu`) like a hardware Blu-ray player.
Future<bool> openLocalOpticalDisc(
  BuildContext context,
  String selectedPath, {
  bool? preferInteractiveMenu,
  BlurayMenuSettings? bluraySettings,
}) async {
  final l10n = AppLocalizations.of(context);
  final detected = detectLocalOpticalDisc(selectedPath);
  if (detected == null) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(l10n.discInvalidPathError),
        ),
      );
    }
    return false;
  }

  final bdSettings = _readBluraySettingsOrDefault(context, bluraySettings);
  final wantMenu = preferInteractiveMenu ?? bdSettings.enableFullDiscMenu;
  final (discPath, kind) = detected;
  final fallbackTitle =
      discPath.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).lastOrNull ??
      (kind == OpticalDiscKind.dvd ? 'DVD-Video' : 'Blu-ray Disc');

  // Synchronize JAVA_HOME, LIBBLURAY_CP, cache & persistent dirs BEFORE player start.
  var runtimeStatus = await BlurayRuntimeManager.instance.syncWithSettings(
    bdSettings,
  );
  if (!context.mounted) return false;

  // DVD folder / DVD ISO / Blu-ray ISO: launch straight into native interactive menu.
  final isFolderBdmv =
      kind == OpticalDiscKind.bluray && detectLocalBlurayRoot(discPath) != null;
  if (!isFolderBdmv) {
    final isIso = discPath.toLowerCase().endsWith('.iso');
    final isoHasBdj =
        kind == OpticalDiscKind.bluray && isIso && _sniffIsoHasBdjMarkers(File(discPath));
    var interactive = wantMenu;

    if (kind == OpticalDiscKind.bluray &&
        interactive &&
        isoHasBdj &&
        runtimeStatus.hasLibbluray &&
        !runtimeStatus.canPlayBdjMenu &&
        runtimeStatus.supportsDesktopBdjInstall) {
      final outcome = await showBlurayBdjSetupPrompt(
        context,
        status: runtimeStatus,
        settings: bdSettings,
        hasDirectFallback: false,
      );
      if (!context.mounted || outcome == BlurayBdjPromptOutcome.cancelled) {
        return false;
      }
      if (outcome == BlurayBdjPromptOutcome.readyForMenu) {
        runtimeStatus = await BlurayRuntimeManager.instance.syncWithSettings(
          bdSettings,
        );
      }
    }

    final launchCfg = OpticalDiscLaunchConfig(
      discPath: discPath,
      kind: kind,
      interactiveMenu: interactive,
      regionCode: bdSettings.regionCode,
      bypassUoRestrictions: bdSettings.bypassUoRestrictions,
      keyFilePath: bdSettings.keyFilePath,
      hasHdmvMenu: true,
      hasBdjMenu: isoHasBdj,
    );
    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: buildOpticalDiscItemUid(discPath: discPath, kind: kind),
      title: fallbackTitle,
      subtitle: kind == OpticalDiscKind.dvd
          ? l10n.discSubtitleDvdMenu
          : (interactive
                ? l10n.discSubtitleBlurayIsoMenu
                : l10n.discSubtitleBlurayIsoMain),
      uri: launchCfg.mpvUri,
      viaProxy: false,
      container: kind == OpticalDiscKind.dvd ? 'dvd' : 'iso',
      sizeBytes: 0,
      resumePositionMs: 0,
      durationMs: 0,
    );
    final menuData = BlurayDiscMenuData(
      discTitle: fallbackTitle,
      hasHdmvMenu: true,
      hasBdjMenu: isoHasBdj,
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

  // Local Blu-ray BDMV folder: inspect metadata via Rust AND boot straight into
  // native Full Blu-ray Disc Menu (`bd://menu`) with HDMV & BD-J support.
  try {
    final dto = await rust_api.inspectBlurayLocal(dirPath: discPath);
    final mainId = dto.mainFeature?.playlistId ?? 0;
    final plan = await rust_api.resolveBlurayPlaylistLocal(
      dirPath: discPath,
      playlistId: mainId,
    );
    final fallbackUri = selectBlurayPlaybackUri(plan, discPath);
    var launchInteractive = wantMenu;

    // On Android when Android ARM64 JRE / libbluray is not yet installed for a BD-J
    // disc, gracefully fall back to Fira's native BDMV Title/Chapter/Extras menu.
    if (launchInteractive &&
        runtimeStatus.isAndroid &&
        (!runtimeStatus.hasLibbluray ||
            (dto.hasBdjMenu && !runtimeStatus.canPlayBdjMenu)) &&
        fallbackUri.isNotEmpty) {
      launchInteractive = false;
    }

    // If this BDMV uses BD-J menus and Java 8-21 / libbluray-j2se isn't ready yet,
    // prompt the user with 1-click setup instead of silently skipping the menu!
    if (launchInteractive &&
        dto.hasBdjMenu &&
        runtimeStatus.hasLibbluray &&
        !runtimeStatus.canPlayBdjMenu &&
        runtimeStatus.supportsDesktopBdjInstall &&
        context.mounted) {
      final outcome = await showBlurayBdjSetupPrompt(
        context,
        status: runtimeStatus,
        settings: bdSettings,
        hasDirectFallback: fallbackUri.isNotEmpty,
      );
      if (!context.mounted || outcome == BlurayBdjPromptOutcome.cancelled) {
        return false;
      }
      if (outcome == BlurayBdjPromptOutcome.fallbackDirectPlay) {
        launchInteractive = false;
      } else if (outcome == BlurayBdjPromptOutcome.readyForMenu) {
        runtimeStatus = await BlurayRuntimeManager.instance.syncWithSettings(
          bdSettings,
        );
      }
    }

    final launchCfg = OpticalDiscLaunchConfig(
      discPath: discPath,
      kind: OpticalDiscKind.bluray,
      interactiveMenu: launchInteractive,
      fallbackPlayableUri: fallbackUri,
      fallbackViaProxy:
          plan.viaProxy || fallbackUri.startsWith('http://127.0.0.1'),
      regionCode: bdSettings.regionCode,
      bypassUoRestrictions: bdSettings.bypassUoRestrictions,
      keyFilePath: bdSettings.keyFilePath,
      hasHdmvMenu: dto.hasHdmvMenu || !dto.hasBdjMenu,
      hasBdjMenu: dto.hasBdjMenu,
    );
    final menuData = buildBlurayDiscMenuFromDto(
      dto,
      fallbackTitle: fallbackTitle,
      isNativeBdUri:
          launchInteractive || fallbackUri.toLowerCase().startsWith('bd://'),
    );
    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: buildOpticalDiscItemUid(
        discPath: discPath,
        kind: OpticalDiscKind.bluray,
        playlistId: mainId,
      ),
      title: menuData.discTitle,
      subtitle: launchInteractive
          ? (dto.hasBdjMenu
                ? l10n.discSubtitleBlurayBdjMenu
                : l10n.discSubtitleBlurayHdmvMenu)
          : plan.playlistName,
      uri: launchInteractive ? launchCfg.mpvUri : fallbackUri,
      viaProxy:
          !launchInteractive &&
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
              itemUid: buildOpticalDiscItemUid(
                discPath: discPath,
                kind: OpticalDiscKind.bluray,
                playlistId: playlist.playlistId,
              ),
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
          content: Text(l10n.discBlurayOpenFailed('$e')),
        ),
      );
    }
    return false;
  }
}

/// Checks whether a library media item or resolved playback target corresponds
/// to a local Blu-ray BDMV folder or `.iso` image, and if so opens it through
/// [openLocalOpticalDisc] so Full Disc Menu launches instead of skipping to `.m2ts`.
///
/// Returns `true` if handled as a local optical disc, `false` to continue normal playback.
Future<bool> tryOpenLocalOpticalDiscForTarget(
  BuildContext context, {
  required FiraPlaybackTarget target,
  WidgetRef? ref,
  int? mediaItemId,
}) async {
  final bdSettings = _readBluraySettingsOrDefault(context, null);
  if (!bdSettings.enableFullDiscMenu) return false;

  // 1. Direct local .iso or BDMV path already in target.uri
  if (!target.viaProxy) {
    final directHit = detectLocalOpticalDisc(target.uri);
    if (directHit != null) {
      return openLocalOpticalDisc(
        context,
        directHit.$1,
        bluraySettings: bdSettings,
      );
    }
  }

  // 2. Multi-segment BDMV library item (whose fallback URI is a 127.0.0.1 Concat proxy):
  // resolve the local disc path from the item's local media version.
  final id = mediaItemId ?? target.itemId;
  if (id > 0 && ref != null) {
    try {
      final core = ref.read(firaCoreProvider);
      final versions = await core.listItemVersions(id);
      for (final v in versions) {
        if (!v.isLocal || v.path.isEmpty) continue;
        final lower = v.path.toLowerCase();
        if (lower.endsWith('.iso') ||
            lower.endsWith('.bdmv') ||
            lower.endsWith('.mpls') ||
            lower.contains('/bdmv/') ||
            lower.contains(r'\bdmv\')) {
          final hit = detectLocalOpticalDisc(v.path);
          if (hit != null && context.mounted) {
            return await openLocalOpticalDisc(
              context,
              hit.$1,
              bluraySettings: bdSettings,
            );
          }
        }
      }
    } catch (_) {}
  }

  return false;
}

/// Backward-compatible alias for opening a local Blu-ray/DVD folder.
Future<bool> openLocalBlurayFolder(
  BuildContext context,
  String selectedDir,
) => openLocalOpticalDisc(context, selectedDir);

/// Shared picker sheet for launching a local Blu-ray (`BDMV`), DVD (`VIDEO_TS`),
/// or `.iso` optical disc image from Home, Library, or Sources.
Future<bool> showOpticalDiscPickerAndOpen(BuildContext context) async {
  final mode = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) {
      final l10n = AppLocalizations.of(ctx);
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('optical_disc_picker_folder'),
              leading: const Icon(Icons.folder_special_rounded),
              title: Text(l10n.discPickerFolderTitle),
              subtitle: Text(l10n.discPickerFolderSubtitle),
              onTap: () => Navigator.of(ctx).pop('folder'),
            ),
            ListTile(
              key: const Key('optical_disc_picker_iso'),
              leading: const Icon(Icons.album_rounded),
              title: Text(l10n.discPickerIsoTitle),
              subtitle: Text(l10n.discPickerIsoSubtitle),
              onTap: () => Navigator.of(ctx).pop('iso'),
            ),
          ],
        ),
      );
    },
  );
  if (mode == null || !context.mounted) return false;
  if (mode == 'folder') {
    // ignore: deprecated_member_use
    final folder = await FilePicker.getDirectoryPath();
    if (folder == null || folder.trim().isEmpty || !context.mounted) {
      return false;
    }
    return openLocalOpticalDisc(context, folder);
  }
  if (mode == 'iso') {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['iso'],
    );
    final isoPath = picked.isEmpty ? null : picked.first.path;
    if (isoPath == null || isoPath.trim().isEmpty || !context.mounted) {
      return false;
    }
    return openLocalOpticalDisc(context, isoPath);
  }
  return false;
}
