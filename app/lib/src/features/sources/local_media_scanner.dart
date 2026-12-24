// VLC-style One-Click Auto Local Media Folder Discovery & Scanner.
//
// Discovers standard OS video directories (Windows Videos/Downloads/Movies,
// macOS/Linux Movies/Videos/Downloads, Android /storage/emulated/0/{Movies,
// Download,DCIM,Video}), requests Android media permission when needed, counts
// playable video files quickly (bounded depth <= 2), and adds selected folders
// into Fira's library in one tap.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';

/// Discovered local media folder with quick top-level video count.
@immutable
class DiscoveredLocalMediaFolder {
  const DiscoveredLocalMediaFolder({
    required this.path,
    required this.label,
    required this.videoCount,
  });

  final String path;
  final String label;
  final int videoCount;
}

const Set<String> _kVideoExtensions = {
  'mp4',
  'mkv',
  'mov',
  'avi',
  'webm',
  'flv',
  'ts',
  'm2ts',
  'mts',
  'rmvb',
  'wmv',
  'm4v',
  'mpg',
  'mpeg',
  'iso',
};

const MethodChannel _storagePermissionChannel = MethodChannel(
  'dev.fira.player/storage',
);

/// Requests Android runtime media-video permission (`READ_MEDIA_VIDEO` /
/// `READ_EXTERNAL_STORAGE`). Always returns `true` on desktop/non-Android.
Future<bool> ensureLocalMediaStoragePermission() async {
  if (kIsWeb || !Platform.isAndroid) return true;
  try {
    final granted = await _storagePermissionChannel.invokeMethod<bool>(
      'requestMediaPermission',
    );
    return granted ?? true;
  } catch (_) {
    return true;
  }
}

/// Discovers existing standard OS local video folders with bounded depth <= 2.
Future<List<DiscoveredLocalMediaFolder>> discoverLocalMediaFolders({
  bool? isAndroidOverride,
  List<(String label, String path)>? candidatesOverride,
  int maxDepth = 2,
  int maxEntriesPerDir = 250,
}) async {
  if (kIsWeb && candidatesOverride == null) return const [];
  final candidates =
      candidatesOverride ?? _defaultOsCandidates(isAndroidOverride);
  final seen = <String>{};
  final out = <DiscoveredLocalMediaFolder>[];

  for (final (label, rawPath) in candidates) {
    final normalized = rawPath.trim();
    if (normalized.isEmpty) continue;
    final key = normalized.toLowerCase();
    if (!seen.add(key)) continue;
    final dir = Directory(normalized);
    if (!dir.existsSync()) continue;
    final count = _countVideosBounded(
      dir,
      depth: 0,
      maxDepth: maxDepth,
      budget: maxEntriesPerDir,
    );
    out.add(
      DiscoveredLocalMediaFolder(
        path: dir.path,
        label: label,
        videoCount: count,
      ),
    );
  }
  out.sort((a, b) => b.videoCount.compareTo(a.videoCount));
  return out;
}

List<(String, String)> _defaultOsCandidates(bool? isAndroidOverride) {
  final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
  if (isAndroid) {
    return const [
      ('Movies', '/storage/emulated/0/Movies'),
      ('Download', '/storage/emulated/0/Download'),
      ('DCIM', '/storage/emulated/0/DCIM'),
      ('Video', '/storage/emulated/0/Video'),
    ];
  }
  final env = Platform.environment;
  if (!kIsWeb && Platform.isWindows) {
    final home = env['USERPROFILE'] ?? '';
    if (home.isEmpty) return const [];
    return [
      ('Videos', '$home\\Videos'),
      ('Downloads', '$home\\Downloads'),
      ('Movies', '$home\\Movies'),
    ];
  }
  final home = env['HOME'] ?? '';
  if (home.isEmpty) return const [];
  return [
    ('Movies', '$home/Movies'),
    ('Videos', '$home/Videos'),
    ('Downloads', '$home/Downloads'),
  ];
}

int _countVideosBounded(
  Directory dir, {
  required int depth,
  required int maxDepth,
  required int budget,
}) {
  if (depth > maxDepth || budget <= 0) return 0;
  var found = 0;
  var visited = 0;
  try {
    for (final entity in dir.listSync(followLinks: false)) {
      if (++visited > budget) break;
      if (entity is File) {
        final name = entity.path.split(RegExp(r'[/\\]')).last.toLowerCase();
        final dot = name.lastIndexOf('.');
        if (dot > 0 && _kVideoExtensions.contains(name.substring(dot + 1))) {
          found++;
        } else if (name == 'index.bdmv') {
          found++;
        }
      } else if (entity is Directory && depth < maxDepth) {
        final name = entity.path.split(RegExp(r'[/\\]')).last;
        if (name.startsWith('.')) continue;
        found += _countVideosBounded(
          entity,
          depth: depth + 1,
          maxDepth: maxDepth,
          budget: (budget - visited).clamp(0, 60),
        );
      }
    }
  } catch (_) {
    // Ignore permission-denied subdirectories.
  }
  return found;
}

/// Shows the VLC-style one-click local video folder discovery dialog and adds +
/// scans all selected folders.
Future<int> showAutoLocalScanDialog(
  BuildContext context,
  WidgetRef ref, {
  Future<List<DiscoveredLocalMediaFolder>> Function()? discoverOverride,
}) async {
  final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final granted = await ensureLocalMediaStoragePermission();
  if (!context.mounted) return 0;
  if (!granted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          zh
              ? '需要本机视频读取权限才能自动发现文件夹'
              : 'Storage video permission is required to auto-scan local folders',
        ),
      ),
    );
    return 0;
  }

  List<DiscoveredLocalMediaFolder> folders;
  if (discoverOverride != null) {
    folders = await discoverOverride();
  } else {
    final native = await ref
        .read(firaCoreProvider)
        .discoverLocalMediaFoldersNative();
    if (native != null && native.isNotEmpty) {
      folders = [
        for (final f in native)
          DiscoveredLocalMediaFolder(
            path: f.path,
            label: f.label,
            videoCount: f.videoCount,
          ),
      ]..sort((a, b) => b.videoCount.compareTo(a.videoCount));
    } else {
      folders = await discoverLocalMediaFolders();
    }
  }
  if (!context.mounted) return 0;
  if (folders.isEmpty) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          zh ? '未检测到标准本机视频目录，请手动添加文件夹' : 'No standard local video folders found',
        ),
      ),
    );
    return 0;
  }

  final existingPaths = <String>{
    for (final src in ref.read(sourcesProvider).value ?? const <FiraSource>[])
      for (final a in src.addresses) a.trim().toLowerCase(),
  };

  final picked = await showDialog<List<DiscoveredLocalMediaFolder>>(
    context: context,
    builder: (ctx) => _AutoLocalScanDialog(
      folders: folders,
      existingPaths: existingPaths,
    ),
  );
  if (picked == null || picked.isEmpty || !context.mounted) return 0;

  final core = ref.read(firaCoreProvider);
  var addedTotal = 0;
  var updatedTotal = 0;
  var sourcesAdded = 0;
  for (final folder in picked) {
    try {
      final id = await core.addSource(
        kind: 'local',
        name: folder.label,
        address: folder.path,
      );
      if (id != null) {
        sourcesAdded++;
        final (added, updated) = await core.scanSource(id);
        addedTotal += added;
        updatedTotal += updated;
      }
    } catch (e) {
      unawaited(
        AppDiagnosticLog.instance.warn(
          'AutoLocalScan',
          'Failed adding/scanning ${folder.label}: $e',
        ),
      );
    }
  }
  ref.read(libraryRefreshTickProvider.notifier).bump();
  unawaited(
    AppDiagnosticLog.instance.info(
      'AutoLocalScan',
      'Added $sourcesAdded folders (+$addedTotal / ~$updatedTotal)',
    ),
  );
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          zh
              ? '本机视频扫描完成：导入 $sourcesAdded 个目录，新增 $addedTotal，更新 $updatedTotal'
              : 'Local scan done: $sourcesAdded folder(s), +$addedTotal / ~$updatedTotal',
        ),
      ),
    );
  }
  return sourcesAdded;
}

class _AutoLocalScanDialog extends StatefulWidget {
  const _AutoLocalScanDialog({
    required this.folders,
    required this.existingPaths,
  });

  final List<DiscoveredLocalMediaFolder> folders;
  final Set<String> existingPaths;

  @override
  State<_AutoLocalScanDialog> createState() => _AutoLocalScanDialogState();
}

class _AutoLocalScanDialogState extends State<_AutoLocalScanDialog> {
  late final Set<String> _selected;

  @override
  void initState() {
    super.initState();
    _selected = {
      for (final f in widget.folders)
        if (!widget.existingPaths.contains(f.path.toLowerCase()) &&
            f.videoCount > 0)
          f.path,
    };
    if (_selected.isEmpty) {
      for (final f in widget.folders) {
        if (!widget.existingPaths.contains(f.path.toLowerCase())) {
          _selected.add(f.path);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    return AlertDialog(
      key: const Key('auto_local_scan_dialog'),
      title: Row(
        children: [
          Icon(Icons.video_library_rounded, color: colors.flameGold),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(zh ? '一键扫描本机视频' : 'Auto-Scan Local Videos'),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final f in widget.folders)
                CheckboxListTile(
                  value: _selected.contains(f.path),
                  onChanged: widget.existingPaths.contains(f.path.toLowerCase())
                      ? null
                      : (v) => setState(() {
                          if (v == true) {
                            _selected.add(f.path);
                          } else {
                            _selected.remove(f.path);
                          }
                        }),
                  title: Text(
                    '${f.label} (${f.videoCount} ${zh ? '个视频' : 'videos'})',
                  ),
                  subtitle: Text(
                    widget.existingPaths.contains(f.path.toLowerCase())
                        ? (zh ? '已添加 · ${f.path}' : 'Already added · ${f.path}')
                        : f.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton.icon(
          key: const Key('auto_local_scan_confirm_btn'),
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(
                  widget.folders
                      .where((f) => _selected.contains(f.path))
                      .toList(),
                ),
          icon: const Icon(Icons.radar_rounded, size: 18),
          label: Text(
            zh
                ? '添加并扫描 (${_selected.length})'
                : 'Add & Scan (${_selected.length})',
          ),
        ),
      ],
    );
  }
}
