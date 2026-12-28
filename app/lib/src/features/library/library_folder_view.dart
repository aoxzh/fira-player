// GAP-04: Library Folder View Mode (FNTV / Plezy parity).
//
// Lets users browse their NAS/local folder hierarchy directly inside Library:
// 1. Live Media Source directories via `FiraCoreService.browseSavedSource`
//    (or DirectServerBrowserPage for direct media servers), with breadcrumb
//    navigation and direct file playback.
// 2. Indexed Library Folders grouping current library items by parent directory
//    path (or clean category fallback when items lack path-shaped UIDs).

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../player/video_player_page.dart';
import '../sources/direct_server_browser_page.dart';
import '../sources/remote_folder_picker.dart';
import 'library_state.dart';
import 'media_detail_hero.dart';
import 'poster_card.dart';

/// Grouped folder bucket of indexed library items sharing a parent directory.
@immutable
class LibraryFolderBucket {
  const LibraryFolderBucket({
    required this.key,
    required this.name,
    required this.path,
    required this.items,
  });

  final String key;
  final String name;
  final String path;
  final List<FiraMediaItem> items;
}

/// Extracts a clean normalized parent folder path from [item]'s `uid` or
/// `posterPath`, falling back to a media-kind folder (`Movies`, `Series`,
/// `Anime`, `Library`) when the item carries an opaque ID (e.g. `movie:101`).
String extractParentFolderPath(FiraMediaItem item) {
  final candidate = _extractPathCandidate(item.uid);
  if (candidate != null && candidate.isNotEmpty) {
    return candidate;
  }
  return switch (item.kind.trim().toLowerCase()) {
    'movie' => '/Movies',
    'series' => '/Series',
    'anime' => '/Anime',
    _ => '/Library',
  };
}

String? _extractPathCandidate(String rawUid) {
  var value = rawUid.trim();
  if (value.isEmpty) return null;
  // Normalize Windows backslashes to forward slashes.
  value = value.replaceAll('\\', '/');
  // Must contain a path separator to be treated as a directory path.
  if (!value.contains('/')) return null;

  // Strip URI scheme and optional host (e.g. smb://192.168.1.10/Media/Movies/x.mkv).
  final schemeIdx = value.indexOf('://');
  if (schemeIdx >= 0) {
    final afterScheme = value.substring(schemeIdx + 3);
    final firstSlash = afterScheme.indexOf('/');
    if (firstSlash < 0) return null;
    value = afterScheme.substring(firstSlash);
  } else if (value.startsWith('file:')) {
    value = value.substring(5);
  } else if (value.contains(':') && !RegExp(r'^[A-Za-z]:/').hasMatch(value)) {
    final colonIdx = value.indexOf(':');
    final after = value.substring(colonIdx + 1);
    if (after.contains('/')) {
      value = after;
    }
  }

  // Collapse repeated slashes and trim trailing slash.
  value = value.replaceAll(RegExp(r'/+'), '/');
  while (value.length > 1 && value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }

  final segments = value.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return null;

  // If the last segment looks like a media file or season folder, use its parent.
  final last = segments.last;
  final looksLikeFile =
      RegExp(r'\.[A-Za-z0-9]{2,5}$').hasMatch(last) ||
      RegExp(r'^[Ss]\d{1,2}$').hasMatch(last);
  final dirSegments = looksLikeFile && segments.length > 1
      ? segments.sublist(0, segments.length - 1)
      : segments;
  if (dirSegments.isEmpty) return '/';
  return '/${dirSegments.join('/')}';
}

/// Groups [items] by normalized parent directory path, sorted alphabetically.
List<LibraryFolderBucket> groupLibraryItemsByFolder(List<FiraMediaItem> items) {
  final map = <String, List<FiraMediaItem>>{};
  for (final item in items) {
    final path = extractParentFolderPath(item);
    map.putIfAbsent(path, () => <FiraMediaItem>[]).add(item);
  }
  final sortedPaths = map.keys.toList()..sort();
  return [
    for (final path in sortedPaths)
      LibraryFolderBucket(
        key: path,
        name: path.split('/').where((s) => s.isNotEmpty).lastOrNull ?? 'Root',
        path: path,
        items: List<FiraMediaItem>.unmodifiable(map[path]!),
      ),
  ];
}

/// Interactive Folder View mode for `LibraryPage` (`GAP-04`).
class LibraryFolderView extends ConsumerStatefulWidget {
  const LibraryFolderView({
    super.key,
    required this.items,
    required this.gutter,
    required this.bottomClearance,
    required this.density,
    required this.adaptiveMaxExtent,
    required this.onOpenItem,
    this.onSecondaryTapItem,
    this.onLongPressItem,
  });

  final List<FiraMediaItem> items;
  final double gutter;
  final double bottomClearance;
  final LibraryGridDensity density;
  final double adaptiveMaxExtent;
  final ValueChanged<FiraMediaItem> onOpenItem;
  final void Function(FiraMediaItem item, Offset pos)? onSecondaryTapItem;
  final ValueChanged<FiraMediaItem>? onLongPressItem;

  @override
  ConsumerState<LibraryFolderView> createState() => _LibraryFolderViewState();
}

class _LibraryFolderViewState extends ConsumerState<LibraryFolderView> {
  // Either browsing a live saved source or an indexed folder bucket.
  FiraSource? _activeSource;
  String _remotePath = '';
  bool _loadingRemote = false;
  String? _remoteError;
  FiraSourceListing? _remoteListing;

  String? _activeBucketKey;

  static String _t(
    Locale locale, {
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) => switch (locale.languageCode.toLowerCase()) {
    'ja' => ja,
    'zh' =>
      (locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK')
          ? zhHant
          : zhHans,
    _ => en,
  };

  Future<void> _openSourceFolder(FiraSource src, String path) async {
    final activeProfile = ref.read(activeFamilyProfileProvider).asData?.value;
    if (activeProfile != null &&
        (activeProfile.isKids || activeProfile.maxRating != null)) {
      return;
    }
    if (isMediaServerKind(src.kind) && src.scanMode == 'direct') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DirectServerBrowserPage(source: src),
        ),
      );
      return;
    }
    setState(() {
      _activeBucketKey = null;
      _activeSource = src;
      _remotePath = path;
      _loadingRemote = true;
      _remoteError = null;
    });
    try {
      final listing = await ref
          .read(firaCoreProvider)
          .browseSavedSource(src.id, path: path);
      if (!mounted) return;
      setState(() {
        _remoteListing = listing;
        _loadingRemote = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _remoteError = '$e';
        _loadingRemote = false;
      });
    }
  }

  Future<void> _playRemoteFile(FiraSource src, FiraRemoteVideoEntry file) async {
    final activeProfile = ref.read(activeFamilyProfileProvider).asData?.value;
    if (activeProfile != null &&
        (activeProfile.isKids || activeProfile.maxRating != null)) {
      return;
    }
    try {
      final target = await ref
          .read(firaCoreProvider)
          .resolveRemoteFilePlayback(src.id, file.path);
      if (!mounted) return;
      if (target == null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(file.name)),
        );
        return;
      }
      final scopedTarget = target.profileId != null
          ? target
          : target.copyWith(profileId: activeProfile?.id);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(target: scopedTarget),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  void _navigateUp() {
    if (_activeBucketKey != null) {
      setState(() => _activeBucketKey = null);
      return;
    }
    final src = _activeSource;
    if (src == null) return;
    final root = normalizeRemotePath(src.rootPath);
    if (_remotePath.isEmpty || _remotePath == root) {
      setState(() {
        _activeSource = null;
        _remotePath = '';
        _remoteListing = null;
        _remoteError = null;
      });
      return;
    }
    final idx = _remotePath.lastIndexOf('/');
    final parent = idx < 0 ? '' : _remotePath.substring(0, idx);
    unawaited(_openSourceFolder(src, parent));
  }

  Widget _buildBreadcrumbBar(
    BuildContext context,
    Locale locale,
    String currentLabel,
  ) {
    final colors = context.firaColors;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.gutter,
        FiraSpacing.xs,
        widget.gutter,
        FiraSpacing.sm,
      ),
      child: Row(
        children: [
          OutlinedButton.icon(
            key: const Key('library_folder_up_btn'),
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            onPressed: _navigateUp,
            icon: const Icon(Icons.arrow_upward_rounded, size: 16),
            label: Text(
              _t(
                locale,
                en: 'Up',
                zhHans: '上一级',
                zhHant: '上一層',
                ja: '上へ',
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.sm),
          Icon(
            Icons.folder_open_rounded,
            size: 16,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: FiraSpacing.xs),
          Expanded(
            child: Text(
              currentLabel,
              key: const Key('library_folder_breadcrumb'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final activeProfile = ref.watch(activeFamilyProfileProvider).asData?.value;
    final isRestrictedProfile =
        activeProfile != null &&
        (activeProfile.isKids || activeProfile.maxRating != null);
    final sources = isRestrictedProfile
        ? const <FiraSource>[]
        : (ref.watch(sourcesProvider).asData?.value ?? const <FiraSource>[]);
    final buckets = groupLibraryItemsByFolder(widget.items);

    // 1. Active live media source directory drill-down (blocked for Kids/rating-limited profiles)
    if (!isRestrictedProfile && _activeSource != null) {
      final src = _activeSource!;
      final crumb = _remotePath.isEmpty
          ? src.name
          : '${src.name} / $_remotePath';
      final folders = _remoteListing?.folders ?? const <String>[];
      final files = _remoteListing?.files ?? const <FiraRemoteVideoEntry>[];
      return Column(
        key: const Key('library_folder_view'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildBreadcrumbBar(context, locale, crumb),
          Expanded(
            child: _loadingRemote
                ? const Center(child: CircularProgressIndicator())
                : _remoteError != null
                ? Center(
                    child: Padding(
                      padding: EdgeInsets.all(widget.gutter),
                      child: FiraSurfaceCard(
                        isError: true,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _remoteError!,
                              style: TextStyle(color: colors.danger),
                            ),
                            const SizedBox(height: FiraSpacing.sm),
                            OutlinedButton(
                              onPressed: () =>
                                  _openSourceFolder(src, _remotePath),
                              child: Text(
                                _t(
                                  locale,
                                  en: 'Retry',
                                  zhHans: '重试',
                                  zhHant: '重試',
                                  ja: '再試行',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                : ListView(
                    padding: EdgeInsets.fromLTRB(
                      widget.gutter,
                      0,
                      widget.gutter,
                      widget.bottomClearance,
                    ),
                    children: [
                      if (folders.isEmpty && files.isEmpty)
                        FiraSurfaceCard(
                          child: Text(
                            _t(
                              locale,
                              en: 'No subfolders or video files in this directory.',
                              zhHans: '该目录下暂无子文件夹或视频文件。',
                              zhHant: '此目錄下尚無子資料夾或影片檔案。',
                              ja: 'このフォルダーにサブフォルダーや動画はありません。',
                            ),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ),
                      if (folders.isNotEmpty)
                        FiraGroupedList(
                          children: [
                            for (final folder in folders)
                              FiraListRow(
                                icon: Icons.folder_rounded,
                                title: folder,
                                onTap: () {
                                  final child = _remotePath.isEmpty
                                      ? folder
                                      : '$_remotePath/$folder';
                                  unawaited(_openSourceFolder(src, child));
                                },
                              ),
                          ],
                        ),
                      if (folders.isNotEmpty && files.isNotEmpty)
                        const SizedBox(height: FiraSpacing.md),
                      if (files.isNotEmpty)
                        FiraGroupedList(
                          children: [
                            for (final file in files)
                              FiraListRow(
                                icon: Icons.movie_outlined,
                                title: file.name,
                                subtitle: file.size > 0
                                    ? formatMediaFileSize(file.size)
                                    : null,
                                trailing: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 20,
                                ),
                                onTap: () => unawaited(_playRemoteFile(src, file)),
                              ),
                          ],
                        ),
                    ],
                  ),
          ),
        ],
      );
    }

    // 2. Active indexed folder bucket drill-down
    final activeBucket = _activeBucketKey == null
        ? null
        : buckets.where((b) => b.key == _activeBucketKey).firstOrNull;
    if (activeBucket != null) {
      return Column(
        key: const Key('library_folder_view'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildBreadcrumbBar(context, locale, activeBucket.path),
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    widget.gutter,
                    FiraSpacing.xs,
                    widget.gutter,
                    widget.bottomClearance,
                  ),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: widget.adaptiveMaxExtent,
                      childAspectRatio: widget.density.childAspectRatio,
                      mainAxisSpacing: widget.density.mainAxisSpacing,
                      crossAxisSpacing: widget.density.crossAxisSpacing,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, idx) {
                        final item = activeBucket.items[idx];
                        return PosterCard(
                          item: item,
                          onTap: () => widget.onOpenItem(item),
                          onSecondaryTapUp: widget.onSecondaryTapItem != null
                              ? (pos) => widget.onSecondaryTapItem!(item, pos)
                              : null,
                          onLongPress: widget.onLongPressItem != null
                              ? () => widget.onLongPressItem!(item)
                              : null,
                        );
                      },
                      childCount: activeBucket.items.length,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    // 3. Root folder overview: live Media Sources + Indexed Library Folders
    return ListView(
      key: const Key('library_folder_view'),
      padding: EdgeInsets.fromLTRB(
        widget.gutter,
        FiraSpacing.sm,
        widget.gutter,
        widget.bottomClearance,
      ),
      children: [
        if (isRestrictedProfile) ...[
          FiraSurfaceCard(
            key: const Key('library_folder_restricted_notice'),
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.shield_outlined,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    _t(
                      locale,
                      en: 'Direct folder browsing is restricted under Kids / parental control profiles.',
                      zhHans: '儿童模式或分级限制档案下已隐藏原始媒体源目录浏览。',
                      zhHant: '兒童模式或分級限制檔案下已隱藏原始媒體來源目錄瀏覽。',
                      ja: 'キッズモードまたは年齢制限プロフィールでは元のソースフォルダ閲覧が制限されています。',
                    ),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
        ],
        if (sources.isNotEmpty) ...[
          FiraSectionHeader(
            title: _t(
              locale,
              en: 'Media Source Folders',
              zhHans: '媒体源目录',
              zhHant: '媒體來源資料夾',
              ja: 'メディアソースフォルダー',
            ),
            count: sources.length,
          ),
          const SizedBox(height: FiraSpacing.sm),
          FiraGroupedList(
            children: [
              for (final src in sources)
                Builder(
                  builder: (context) {
                    final (protoLabel, protoIcon, protoColor) =
                        resolveFiraProtocolVisual(src.kind, colors, isDark);
                    return FiraListRow(
                      key: Key('library_folder_source_${src.id}'),
                      icon: protoIcon,
                      title: src.name,
                      subtitle: src.rootPath.isNotEmpty
                          ? '${src.addresses.firstOrNull ?? ''} · /${src.rootPath}'
                          : (src.addresses.firstOrNull ?? ''),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FiraProtocolBadge(
                            label: protoLabel,
                            color: protoColor,
                          ),
                          const SizedBox(width: FiraSpacing.xs),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                      onTap: () => unawaited(
                        _openSourceFolder(
                          src,
                          normalizeRemotePath(src.rootPath),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.lg),
        ],
        FiraSectionHeader(
          title: _t(
            locale,
            en: 'Library Folders',
            zhHans: '片库文件夹',
            zhHant: '片庫資料夾',
            ja: 'ライブラリフォルダー',
          ),
          count: buckets.length,
        ),
        const SizedBox(height: FiraSpacing.sm),
        if (buckets.isEmpty)
          FiraSurfaceCard(
            child: Text(
              _t(
                locale,
                en: 'No folders match the current filters.',
                zhHans: '当前筛选条件下暂无文件夹。',
                zhHant: '目前篩選條件下尚無資料夾。',
                ja: '現在のフィルターに一致するフォルダーがありません。',
              ),
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          )
        else
          FiraGroupedList(
            children: [
              for (final bucket in buckets)
                FiraListRow(
                  key: Key('library_folder_bucket_${bucket.name}'),
                  icon: Icons.folder_rounded,
                  title: bucket.name,
                  subtitle: bucket.path,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _t(
                          locale,
                          en: '${bucket.items.length}',
                          zhHans: '${bucket.items.length} 项',
                          zhHant: '${bucket.items.length} 項',
                          ja: '${bucket.items.length} 件',
                        ),
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: colors.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                  onTap: () => setState(() => _activeBucketKey = bucket.key),
                ),
            ],
          ),
      ],
    );
  }
}
