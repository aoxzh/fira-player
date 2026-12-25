// 远端文件夹选择器与已保存媒体源直连文件浏览器（复用 Lekis 逐级浏览体验）。

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import '../player/video_player_page.dart';
import 'bluray_folder_opener.dart';

typedef RemoteFolderLoader = Future<FiraSourceListing> Function(String path);

/// 规范化远端相对子路径（去掉首尾斜杠、`.`、`..` 与空段，防止路径穿越触发 VFS 拒绝）。
String normalizeRemotePath(String raw) => raw
    .split(RegExp(r'[\\/]'))
    .map((s) => s.trim())
    .where((s) => s.isNotEmpty && s != '.' && s != '..')
    .join('/');

/// 把文件字节数格式化为紧凑文本（如 `4.2 GB`）。
String formatRemoteSize(int bytes) {
  if (bytes <= 0) return '';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(unit <= 1 ? 0 : 1)} ${units[unit]}';
}

/// 弹出远端目录选择器：逐级点选 NAS 子文件夹，无需手打路径。
///
/// 选中返回相对路径（根目录为空串 `""`），取消返回 `null`。
Future<String?> showRemoteFolderPicker(
  BuildContext context, {
  required RemoteFolderLoader load,
  String initialPath = '',
  String? title,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _RemoteFolderPickerBody(
      load: load,
      initialPath: initialPath,
      title: title,
    ),
  );
}

/// 弹出已保存媒体源的远端文件浏览器：可逐级查看文件夹并直接点击视频通过回环代理播放。
Future<void> showSavedSourceBrowser(
  BuildContext context, {
  required FiraSource source,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => _SavedSourceBrowserBody(source: source),
  );
}

class _RemoteFolderPickerBody extends StatefulWidget {
  const _RemoteFolderPickerBody({
    required this.load,
    required this.initialPath,
    this.title,
  });

  final RemoteFolderLoader load;
  final String initialPath;
  final String? title;

  @override
  State<_RemoteFolderPickerBody> createState() =>
      _RemoteFolderPickerBodyState();
}

class _RemoteFolderPickerBodyState extends State<_RemoteFolderPickerBody> {
  late String _path;
  FiraSourceListing? _listing;
  Object? _error;
  bool _loading = false;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _path = normalizeRemotePath(widget.initialPath);
    _open(_path);
  }

  Future<void> _open(String path) async {
    final run = ++_run;
    setState(() {
      _path = path;
      _loading = true;
      _error = null;
      _listing = null;
    });
    try {
      final result = await widget.load(path);
      if (!mounted || run != _run) return;
      setState(() {
        _listing = result;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  String get _parent {
    final idx = _path.lastIndexOf('/');
    return idx < 0 ? '' : _path.substring(0, idx);
  }

  String _child(String name) => _path.isEmpty ? name : '$_path/$name';

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final listing = _listing;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      builder: (context, scrollController) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            FiraSpacing.lg,
            0,
            FiraSpacing.lg,
            FiraSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.folder_copy_rounded, color: colors.flameGold),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      widget.title ??
                          (isZh ? '浏览并选择远端目录' : 'Choose Remote Folder'),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.xs),
              Row(
                children: [
                  IconButton(
                    tooltip: isZh ? '返回上一级' : 'Up',
                    onPressed: _path.isEmpty ? null : () => _open(_parent),
                    icon: const Icon(Icons.arrow_upward_rounded),
                  ),
                  const SizedBox(width: FiraSpacing.xs),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      reverse: true,
                      child: Text(
                        _path.isEmpty ? '/' : '/$_path',
                        maxLines: 1,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: isZh ? '刷新' : 'Refresh',
                    onPressed: _loading ? null : () => _open(_path),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: _loading
                    ? const Center(
                        child: FiraMascot(
                          pose: FiraMascotPose.flying,
                          size: 92,
                        ),
                      )
                    : _error != null
                    ? FiraEmptyState(
                        pose: FiraMascotPose.shocked,
                        title: isZh ? '读取目录失败' : 'Failed to list folder',
                        body: _error.toString(),
                        primaryAction: FilledButton.tonalIcon(
                          onPressed: () => _open(_path),
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(isZh ? '重试' : 'Retry'),
                        ),
                      )
                    : (listing == null || listing.folders.isEmpty)
                    ? Center(
                        child: Text(
                          isZh
                              ? '此目录没有更多子文件夹'
                              : 'No subfolders in this directory',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      )
                    : ListView.builder(
                        controller: scrollController,
                        itemCount: listing.folders.length,
                        itemBuilder: (context, idx) {
                          final folder = listing.folders[idx];
                          return ListTile(
                            leading: Icon(
                              Icons.folder_rounded,
                              color: colors.flameGold,
                            ),
                            title: Text(folder),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => _open(_child(folder)),
                          );
                        },
                      ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              if (listing != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                  child: Text(
                    isZh
                        ? '当前目录直属视频文件：${listing.videoFiles} 个'
                        : '${listing.videoFiles} video file(s) directly in this folder',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              FilledButton.icon(
                onPressed: listing == null
                    ? null
                    : () => Navigator.of(context).pop(_path),
                icon: const Icon(Icons.check_rounded),
                label: Text(
                  isZh
                      ? '使用当前目录（${_path.isEmpty ? "根目录" : "/$_path"}）'
                      : 'Use This Folder (${_path.isEmpty ? "/" : "/$_path"})',
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SavedSourceBrowserBody extends ConsumerStatefulWidget {
  const _SavedSourceBrowserBody({required this.source});

  final FiraSource source;

  @override
  ConsumerState<_SavedSourceBrowserBody> createState() =>
      _SavedSourceBrowserBodyState();
}

class _SavedSourceBrowserBodyState
    extends ConsumerState<_SavedSourceBrowserBody> {
  String _path = '';
  FiraSourceListing? _listing;
  Object? _error;
  bool _loading = false;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _path = normalizeRemotePath(widget.source.rootPath);
    _open(_path);
  }

  Future<void> _open(String path) async {
    final run = ++_run;
    setState(() {
      _path = path;
      _loading = true;
      _error = null;
      _listing = null;
    });
    try {
      final result = await ref
          .read(firaCoreProvider)
          .browseSavedSource(widget.source.id, path: path);
      if (!mounted || run != _run) return;
      setState(() {
        _listing = result;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || run != _run) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _playRemoteFile(FiraRemoteVideoEntry file) async {
    try {
      final target = await ref
          .read(firaCoreProvider)
          .resolveRemoteFilePlayback(widget.source.id, file.path);
      if (target == null || !mounted) return;
      if (await tryOpenLocalOpticalDiscForTarget(
        context,
        target: target,
        ref: ref,
      )) {
        return;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(target: target),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  String get _parent {
    final idx = _path.lastIndexOf('/');
    return idx < 0 ? '' : _path.substring(0, idx);
  }

  String _child(String name) => _path.isEmpty ? name : '$_path/$name';

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final listing = _listing;
    final importedFolderSet = (listing?.importedFolders ?? const <String>[])
        .toSet();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.82,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scrollController) {
        final folderCount = listing?.folders.length ?? 0;
        final fileCount = listing?.files.length ?? 0;
        final total = folderCount + fileCount;

        return Padding(
          padding: const EdgeInsets.fromLTRB(
            FiraSpacing.lg,
            0,
            FiraSpacing.lg,
            FiraSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.storage_rounded, color: colors.cinemaCyan),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.source.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          _path.isEmpty ? '/' : '/$_path',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: isZh ? '上一级' : 'Up',
                    onPressed: _path.isEmpty ? null : () => _open(_parent),
                    icon: const Icon(Icons.arrow_upward_rounded),
                  ),
                  IconButton(
                    tooltip: isZh ? '刷新' : 'Refresh',
                    onPressed: _loading ? null : () => _open(_path),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: _loading
                    ? const Center(
                        child: FiraMascot(
                          pose: FiraMascotPose.flying,
                          size: 92,
                        ),
                      )
                    : _error != null
                    ? FiraEmptyState(
                        pose: FiraMascotPose.shocked,
                        title: isZh ? '无法浏览目录' : 'Cannot browse directory',
                        body: _error.toString(),
                        primaryAction: FilledButton.tonalIcon(
                          onPressed: () => _open(_path),
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(isZh ? '重试' : 'Retry'),
                        ),
                      )
                    : total == 0
                    ? FiraEmptyState(
                        pose: FiraMascotPose.thinking,
                        title: isZh ? '目录为空' : 'Empty folder',
                        body: isZh
                            ? '没有找到子文件夹或视频文件。'
                            : 'No folders or video files found here.',
                      )
                    : ListView.builder(
                        controller: scrollController,
                        itemCount: total,
                        itemBuilder: (context, idx) {
                          if (idx < folderCount) {
                            final folder = listing!.folders[idx];
                            final hasImported = importedFolderSet.contains(
                              folder,
                            );
                            return ListTile(
                              leading: Icon(
                                Icons.folder_rounded,
                                color: colors.flameGold,
                              ),
                              title: Text(folder),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (hasImported)
                                    TechBadge(
                                      label: isZh ? '已入库' : 'IN LIB',
                                      tone: TechBadgeTone.cyan,
                                    ),
                                  const SizedBox(width: FiraSpacing.xs),
                                  const Icon(Icons.chevron_right_rounded),
                                ],
                              ),
                              onTap: () => _open(_child(folder)),
                            );
                          }
                          final file = listing!.files[idx - folderCount];
                          final sizeText = formatRemoteSize(file.size);
                          return ListTile(
                            leading: Icon(
                              Icons.play_circle_outline_rounded,
                              color: colors.accent,
                            ),
                            title: Text(
                              file.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: sizeText.isEmpty ? null : Text(sizeText),
                            trailing: file.imported
                                ? TechBadge(
                                    label: isZh ? '已入库' : 'IN LIB',
                                    tone: TechBadgeTone.gold,
                                  )
                                : Icon(
                                    Icons.play_arrow_rounded,
                                    color: colors.accent,
                                  ),
                            onTap: () => _playRemoteFile(file),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
