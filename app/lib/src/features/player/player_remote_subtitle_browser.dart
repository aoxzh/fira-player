// In-player NAS / remote source subtitle browser reusing `remote_folder_picker.dart`
// path/size helpers and `FiraCoreService` saved-source browsing (`listSources`,
// `browseSavedSource`, `resolveRemoteFilePlayback`) without editing `features/sources/`.

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../sources/remote_folder_picker.dart'
    show formatRemoteSize, normalizeRemotePath;
import 'player_cinema_drawers.dart';

/// Subtitle file extensions selectable in the in-player NAS / remote browser.
const Set<String> kRemoteSubtitleExtensions = {
  'srt',
  'ass',
  'ssa',
  'vtt',
  'sub',
};

/// Returns `true` when [fileName] ends with a supported external subtitle extension
/// (`.srt`, `.ass`, `.ssa`, `.vtt`, `.sub`).
bool isSupportedRemoteSubtitleFileName(String fileName) {
  final clean = fileName.trim().split('?').first;
  final dot = clean.lastIndexOf('.');
  if (dot < 0 || dot + 1 >= clean.length) return false;
  return kRemoteSubtitleExtensions.contains(
    clean.substring(dot + 1).toLowerCase(),
  );
}

/// Returns `true` when a saved [FiraSource] is a browsable filesystem/NAS source.
bool isBrowsableSubtitleSource(FiraSource source) {
  const nonFilesystemKinds = {'jellyfin', 'emby', 'plex', 'iptv', 'strm'};
  return source.enabled && !nonFilesystemKinds.contains(source.kind.toLowerCase());
}

typedef RemoteSourcesLoader = Future<List<FiraSource>> Function();
typedef RemoteSubtitleListingLoader =
    Future<FiraSourceListing> Function(int sourceId, String path);
typedef RemoteSubtitleUriResolver =
    Future<String?> Function(int sourceId, String relPath);

/// Opens an adaptive, DPAD-friendly in-player remote/NAS subtitle browser sheet.
/// Returns the selected [SubtitleTrack] (or `null` if cancelled).
Future<SubtitleTrack?> showPlayerRemoteSubtitleBrowser(
  BuildContext context, {
  required FiraCoreService core,
  RemoteSourcesLoader? sourcesLoader,
  RemoteSubtitleListingLoader? listingLoader,
  RemoteSubtitleUriResolver? resolveSubtitleUri,
}) {
  return showFiraAdaptiveSheet<SubtitleTrack>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: PlayerRemoteSubtitleBrowserBody(
        core: core,
        sourcesLoader: sourcesLoader,
        listingLoader: listingLoader,
        resolveSubtitleUri: resolveSubtitleUri,
        onSubtitleSelected: (track) => Navigator.of(ctx).pop(track),
        onClose: () => Navigator.of(ctx).pop(),
      ),
    ),
  );
}

/// Browsable source & folder body for picking `.srt/.ass/.ssa/.vtt/.sub`
/// subtitles from saved NAS/local sources directly inside the player.
class PlayerRemoteSubtitleBrowserBody extends StatefulWidget {
  const PlayerRemoteSubtitleBrowserBody({
    super.key,
    required this.core,
    required this.onSubtitleSelected,
    this.onClose,
    this.sourcesLoader,
    this.listingLoader,
    this.resolveSubtitleUri,
  });

  final FiraCoreService core;
  final ValueChanged<SubtitleTrack> onSubtitleSelected;
  final VoidCallback? onClose;
  final RemoteSourcesLoader? sourcesLoader;
  final RemoteSubtitleListingLoader? listingLoader;
  final RemoteSubtitleUriResolver? resolveSubtitleUri;

  @override
  State<PlayerRemoteSubtitleBrowserBody> createState() =>
      _PlayerRemoteSubtitleBrowserBodyState();
}

class _PlayerRemoteSubtitleBrowserBodyState
    extends State<PlayerRemoteSubtitleBrowserBody> {
  List<FiraSource> _sources = const [];
  FiraSource? _activeSource;
  String _path = '';
  FiraSourceListing? _listing;
  List<FiraRemoteVideoEntry> _subtitleFiles = const [];
  bool _loadingSources = true;
  bool _loadingDir = false;
  bool _resolvingFile = false;
  Object? _error;
  int _runId = 0;

  @override
  void initState() {
    super.initState();
    _loadSources();
  }

  Future<void> _loadSources() async {
    setState(() {
      _loadingSources = true;
      _error = null;
    });
    try {
      final raw = widget.sourcesLoader != null
          ? await widget.sourcesLoader!()
          : await widget.core.listSources();
      if (!mounted) return;
      final browsable = raw.where(isBrowsableSubtitleSource).toList();
      setState(() {
        _sources = browsable;
        _loadingSources = false;
      });
      if (browsable.length == 1) {
        await _selectSource(browsable.first);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _loadingSources = false;
      });
    }
  }

  Future<void> _selectSource(FiraSource source) async {
    setState(() {
      _activeSource = source;
      _path = '';
    });
    await _openDir('');
  }

  Future<void> _openDir(String rawPath) async {
    final source = _activeSource;
    if (source == null) return;
    final cleanPath = normalizeRemotePath(rawPath);
    final run = ++_runId;
    setState(() {
      _path = cleanPath;
      _loadingDir = true;
      _error = null;
      _listing = null;
      _subtitleFiles = const [];
    });
    try {
      final listing = widget.listingLoader != null
          ? await widget.listingLoader!(source.id, cleanPath)
          : await widget.core.browseSavedSource(source.id, path: cleanPath);
      if (!mounted || run != _runId) return;

      final subs = <FiraRemoteVideoEntry>[
        for (final f in listing.files)
          if (isSupportedRemoteSubtitleFileName(f.name)) f,
      ];

      // For local filesystem sources, also scan the concrete directory for
      // subtitle files because `browseSavedSource` filters to video extensions.
      if (source.kind.toLowerCase() == 'local' &&
          source.addresses.isNotEmpty &&
          widget.listingLoader == null) {
        final localSubs = _scanLocalDirSubtitles(
          baseRoot: source.addresses.first,
          relPath: cleanPath,
          existingPaths: {for (final s in subs) s.path.toLowerCase()},
        );
        subs.addAll(localSubs);
      }

      setState(() {
        _listing = listing;
        _subtitleFiles = subs;
        _loadingDir = false;
      });
    } catch (e) {
      if (!mounted || run != _runId) return;
      setState(() {
        _error = e;
        _loadingDir = false;
      });
    }
  }

  List<FiraRemoteVideoEntry> _scanLocalDirSubtitles({
    required String baseRoot,
    required String relPath,
    required Set<String> existingPaths,
  }) {
    try {
      final fullDirPath = relPath.isEmpty
          ? baseRoot
          : '$baseRoot${Platform.pathSeparator}${relPath.replaceAll('/', Platform.pathSeparator)}';
      final dir = Directory(fullDirPath);
      if (!dir.existsSync()) return const [];
      final out = <FiraRemoteVideoEntry>[];
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[/\\]')).last;
        if (!isSupportedRemoteSubtitleFileName(name)) continue;
        final rel = relPath.isEmpty ? name : '$relPath/$name';
        if (existingPaths.contains(rel.toLowerCase())) continue;
        final stat = entity.statSync();
        out.add(
          FiraRemoteVideoEntry(
            name: name,
            path: rel,
            size: stat.size,
            mtimeMs: stat.modified.millisecondsSinceEpoch,
            imported: false,
          ),
        );
      }
      out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      return out;
    } catch (_) {
      return const [];
    }
  }

  String get _parentPath {
    final idx = _path.lastIndexOf('/');
    return idx < 0 ? '' : _path.substring(0, idx);
  }

  String _childPath(String name) => _path.isEmpty ? name : '$_path/$name';

  Future<void> _pickRemoteSubtitle(String name, String relPath) async {
    final source = _activeSource;
    if (source == null || _resolvingFile) return;
    if (!isSupportedRemoteSubtitleFileName(name)) {
      _showInlineError(
        Localizations.localeOf(context).languageCode.startsWith('zh')
            ? '仅支持 .srt / .ass / .ssa / .vtt / .sub 字幕文件'
            : 'Only .srt, .ass, .ssa, .vtt, and .sub files are supported',
      );
      return;
    }
    setState(() => _resolvingFile = true);
    try {
      final String? resolvedUri;
      if (widget.resolveSubtitleUri != null) {
        resolvedUri = await widget.resolveSubtitleUri!(source.id, relPath);
      } else {
        final target = await widget.core.resolveRemoteFilePlayback(
          source.id,
          relPath,
        );
        resolvedUri = target?.uri;
      }
      if (!mounted) return;
      setState(() => _resolvingFile = false);
      if (resolvedUri == null || resolvedUri.trim().isEmpty) {
        _showInlineError(
          Localizations.localeOf(context).languageCode.startsWith('zh')
              ? '无法读取远端字幕文件：$name'
              : 'Could not load remote subtitle: $name',
        );
        return;
      }
      widget.onSubtitleSelected(
        SubtitleTrack.uri(
          resolvedUri.trim(),
          title: name,
          language: _inferLang(name),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _resolvingFile = false);
      _showInlineError('$e');
    }
  }

  void _showInlineError(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _promptManualSubtitleFileName() async {
    final locale = Localizations.localeOf(context);
    final zh = locale.languageCode.startsWith('zh');
    final controller = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(zh ? '按文件名加载当前目录字幕' : 'Load Subtitle by Filename'),
        content: TextField(
          key: const Key('remote_sub_manual_name_field'),
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: 'Movie.zh.srt',
            helperText: zh
                ? '支持 .srt / .ass / .ssa / .vtt / .sub'
                : 'Supports .srt, .ass, .ssa, .vtt, .sub',
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            key: const Key('remote_sub_manual_confirm_btn'),
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(zh ? '加载' : 'Load'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (entered == null || entered.isEmpty || !mounted) return;
    final cleanName = normalizeRemotePath(entered);
    if (cleanName.isEmpty) return;
    final relPath = _childPath(cleanName);
    final fileName = cleanName.split('/').last;
    await _pickRemoteSubtitle(fileName, relPath);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';

    final (
      String title,
      String chooseSourceLabel,
      String emptySourcesLabel,
      String emptyFolderLabel,
      String loadByNameLabel,
    ) = switch (locale.languageCode) {
      'zh' when isHant => (
        '瀏覽 NAS / 遠端字幕',
        '選擇媒體來源',
        '尚未設定可用的 NAS 或本機檔案來源',
        '此資料夾下未找到 .srt / .ass / .ssa / .vtt / .sub 字幕檔',
        '依檔名載入',
      ),
      'zh' => (
        '浏览 NAS / 远端字幕',
        '选择媒体源',
        '尚未配置可用的 NAS 或本地文件源',
        '当前目录下未发现 .srt / .ass / .ssa / .vtt / .sub 字幕文件',
        '按文件名加载',
      ),
      'ja' => (
        'NAS / リモート字幕を参照',
        'ソースを選択',
        '参照可能な NAS / ローカルソースがありません',
        'このフォルダに字幕ファイル（.srt/.ass/.ssa/.vtt/.sub）がありません',
        'ファイル名で読込',
      ),
      _ => (
        'Browse NAS / Remote Subtitles',
        'Select Source',
        'No browsable NAS or local filesystem sources configured.',
        'No .srt / .ass / .ssa / .vtt / .sub files in this folder.',
        'Load by Filename',
      ),
    };

    final activeSource = _activeSource;
    final folders = _listing?.folders ?? const <String>[];

    return FocusTraversalGroup(
      child: SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.72,
          child: Column(
            key: const Key('player_remote_subtitle_browser'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PlayerDrawerHeader(
                icon: Icons.dns_outlined,
                title: activeSource == null ? title : activeSource.name,
                accentColor: colors.cinemaCyan,
                badgeLabel: activeSource?.kind.toUpperCase(),
                onClose: widget.onClose,
              ),
              if (activeSource != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    FiraSpacing.md,
                    0,
                    FiraSpacing.md,
                    FiraSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      if (_sources.length > 1)
                        IconButton(
                          key: const Key('remote_sub_back_sources_btn'),
                          tooltip: chooseSourceLabel,
                          onPressed: () => setState(() {
                            _activeSource = null;
                            _listing = null;
                            _subtitleFiles = const [];
                            _error = null;
                          }),
                          icon: const Icon(Icons.storage_rounded, size: 19),
                        ),
                      IconButton(
                        key: const Key('remote_sub_up_btn'),
                        onPressed: _path.isEmpty
                            ? null
                            : () => _openDir(_parentPath),
                        icon: const Icon(Icons.arrow_upward_rounded, size: 19),
                      ),
                      Expanded(
                        child: Text(
                          _path.isEmpty ? '/' : '/$_path',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        key: const Key('remote_sub_manual_btn'),
                        onPressed: _resolvingFile
                            ? null
                            : _promptManualSubtitleFileName,
                        icon: const Icon(Icons.edit_document, size: 15),
                        label: Text(loadByNameLabel),
                      ),
                      IconButton(
                        onPressed: _loadingDir ? null : () => _openDir(_path),
                        icon: const Icon(Icons.refresh_rounded, size: 19),
                      ),
                    ],
                  ),
                ),
              const Divider(height: 1),
              if (_resolvingFile) const LinearProgressIndicator(minHeight: 2),
              Expanded(
                child: _loadingSources || _loadingDir
                    ? const Center(child: CircularProgressIndicator())
                    : _error != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(FiraSpacing.lg),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '$_error',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: colors.onSurfaceVariant,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: FiraSpacing.md),
                                  FilledButton.tonal(
                                    onPressed: activeSource == null
                                        ? _loadSources
                                        : () => _openDir(_path),
                                    child: Text(
                                      locale.languageCode.startsWith('zh')
                                          ? '重试'
                                          : 'Retry',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : activeSource == null
                            ? (_sources.isEmpty
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(
                                        FiraSpacing.lg,
                                      ),
                                      child: Text(
                                        emptySourcesLabel,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  )
                                : ListView.builder(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: FiraSpacing.sm,
                                      vertical: FiraSpacing.xs,
                                    ),
                                    itemCount: _sources.length,
                                    itemBuilder: (_, idx) {
                                      final src = _sources[idx];
                                      return ListTile(
                                        key: Key(
                                          'remote_sub_source_${src.id}',
                                        ),
                                        autofocus: idx == 0,
                                        leading: Icon(
                                          src.kind.toLowerCase() == 'local'
                                              ? Icons.folder_rounded
                                              : Icons.dns_rounded,
                                          color: colors.cinemaCyan,
                                        ),
                                        title: Text(src.name),
                                        subtitle: Text(
                                          src.kind.toUpperCase(),
                                          style: TextStyle(
                                            color: colors.onSurfaceVariant,
                                            fontSize: 12,
                                          ),
                                        ),
                                        trailing: const Icon(
                                          Icons.chevron_right_rounded,
                                        ),
                                        onTap: () => _selectSource(src),
                                      );
                                    },
                                  ))
                            : (folders.isEmpty && _subtitleFiles.isEmpty)
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(
                                        FiraSpacing.lg,
                                      ),
                                      child: Text(
                                        emptyFolderLabel,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  )
                                : ListView.builder(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: FiraSpacing.sm,
                                      vertical: FiraSpacing.xs,
                                    ),
                                    itemCount:
                                        folders.length + _subtitleFiles.length,
                                    itemBuilder: (_, idx) {
                                      if (idx < folders.length) {
                                        final folder = folders[idx];
                                        return ListTile(
                                          key: Key('remote_sub_folder_$folder'),
                                          autofocus: idx == 0,
                                          leading: Icon(
                                            Icons.folder_rounded,
                                            color: colors.flameGold,
                                          ),
                                          title: Text(folder),
                                          trailing: const Icon(
                                            Icons.chevron_right_rounded,
                                          ),
                                          onTap: () =>
                                              _openDir(_childPath(folder)),
                                        );
                                      }
                                      final file =
                                          _subtitleFiles[idx - folders.length];
                                      final sizeText = formatRemoteSize(
                                        file.size,
                                      );
                                      final ext = file.name
                                          .split('.')
                                          .last
                                          .toUpperCase();
                                      return ListTile(
                                        key: Key(
                                          'remote_sub_file_${file.name}',
                                        ),
                                        autofocus: idx == 0,
                                        leading: Icon(
                                          Icons.subtitles_outlined,
                                          color: colors.cinemaCyan,
                                        ),
                                        title: Text(
                                          file.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        subtitle: sizeText.isEmpty
                                            ? null
                                            : Text(sizeText),
                                        trailing: PlayerTrackBadgePill(
                                          label: ext,
                                          tone: PlayerTrackBadgeTone.cyan,
                                        ),
                                        onTap: () => _pickRemoteSubtitle(
                                          file.name,
                                          file.path,
                                        ),
                                      );
                                    },
                                  ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String? _inferLang(String fileName) {
  final lower = fileName.toLowerCase();
  if (RegExp(r'[\.\-_ ](zh-tw|zh-hk|zh-hant|cht|tc)[\.\-_ ]').hasMatch(lower) ||
      lower.contains('繁')) {
    return 'zh-tw';
  }
  if (RegExp(r'[\.\-_ ](zh-cn|zh-hans|zh|chs|sc|chi)[\.\-_ ]').hasMatch(lower) ||
      lower.contains('简') ||
      lower.contains('中')) {
    return 'zh-cn';
  }
  if (RegExp(r'[\.\-_ ](en|eng)[\.\-_ ]').hasMatch(lower)) return 'en';
  if (RegExp(r'[\.\-_ ](ja|jpn|jp)[\.\-_ ]').hasMatch(lower)) return 'ja';
  return null;
}
