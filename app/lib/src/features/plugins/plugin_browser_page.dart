// Universal Source / Declarative Rule Plugin Browser & Player Page.
//
// Makes ANY installed Plugin API 1.0 `source`/`rule` plugin (such as Internet
// Archive Public Domain Films or Wikimedia Commons Open Films) directly
// browsable, searchable, and playable in VideoPlayerPage with per-stream headers.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../player/video_player_page.dart';
import 'plugin_l10n.dart';

/// Parsed browse/search entry returned by a `source`/`rule` plugin.
@immutable
class PluginBrowseEntry {
  const PluginBrowseEntry({
    required this.id,
    required this.title,
    this.kind = 'track',
    this.subtitle,
    this.artworkUrl,
  });

  final String id;
  final String title;
  final String kind; // folder | track | video | playlist | chart
  final String? subtitle;
  final String? artworkUrl;

  bool get isFolder =>
      kind == 'folder' || kind == 'playlist' || kind == 'chart';

  factory PluginBrowseEntry.fromJson(Map<String, dynamic> json) {
    final artists = json['artists'];
    String? subtitle = json['subtitle']?.toString();
    if ((subtitle == null || subtitle.isEmpty) && artists is List) {
      subtitle = artists.map((e) => e.toString()).join(', ');
    }
    return PluginBrowseEntry(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      kind: json['kind']?.toString() ?? 'track',
      subtitle: subtitle?.trim().isEmpty == true ? null : subtitle?.trim(),
      artworkUrl: json['artworkUrl']?.toString(),
    );
  }
}

class PluginBrowserPage extends ConsumerStatefulWidget {
  const PluginBrowserPage({
    super.key,
    required this.plugin,
    this.onPlayResolved,
  });

  final FiraPluginInfo plugin;

  /// Optional test hook when a stream URL is resolved for playback.
  final void Function(
    FiraPlaybackTarget target,
    Map<String, String>? headers,
  )?
  onPlayResolved;

  @override
  ConsumerState<PluginBrowserPage> createState() => _PluginBrowserPageState();
}

class _PluginBrowserPageState extends ConsumerState<PluginBrowserPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  final List<({String path, String label})> _breadcrumbs = [];
  bool _loading = false;
  bool _resolvingStream = false;
  String? _error;
  List<PluginBrowseEntry> _items = const [];
  String _activeQuery = '';

  bool get _canBrowse => widget.plugin.capabilities.contains('browse');
  bool get _canSearch => widget.plugin.capabilities.contains('search');
  bool get _canStream => widget.plugin.capabilities.contains('stream');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _canBrowse) unawaited(_loadBrowse(''));
    });
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadBrowse(String path) async {
    setState(() {
      _loading = true;
      _error = null;
      _activeQuery = '';
    });
    try {
      final raw = await ref
          .read(firaCoreProvider)
          .pluginInvoke(
            pluginId: widget.plugin.id,
            capability: 'browse',
            paramsJson: jsonEncode({'path': path, 'limit': 50}),
          );
      final parsed = _parseItems(raw);
      if (mounted) {
        setState(() {
          _items = parsed;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _runSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) {
      if (_canBrowse) {
        await _loadBrowse(
          _breadcrumbs.isEmpty ? '' : _breadcrumbs.last.path,
        );
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _activeQuery = q;
    });
    try {
      final raw = await ref
          .read(firaCoreProvider)
          .pluginInvoke(
            pluginId: widget.plugin.id,
            capability: 'search',
            paramsJson: jsonEncode({'query': q, 'limit': 25}),
          );
      final parsed = _parseItems(raw);
      if (mounted) {
        setState(() {
          _items = parsed;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  List<PluginBrowseEntry> _parseItems(String rawJson) {
    final decoded = jsonDecode(rawJson);
    final rawList = decoded is Map<String, dynamic>
        ? (decoded['items'] as List? ?? const [])
        : (decoded is List ? decoded : const []);
    return [
      for (final item in rawList)
        if (item is Map<String, dynamic>) PluginBrowseEntry.fromJson(item),
    ].where((e) => e.id.isNotEmpty && e.title.isNotEmpty).toList(growable: false);
  }

  Future<void> _onTapEntry(PluginBrowseEntry entry) async {
    if (entry.isFolder && _canBrowse) {
      setState(() => _breadcrumbs.add((path: entry.id, label: entry.title)));
      await _loadBrowse(entry.id);
      return;
    }
    if (!_canStream) return;
    setState(() {
      _resolvingStream = true;
      _error = null;
    });
    try {
      final raw = await ref
          .read(firaCoreProvider)
          .pluginInvoke(
            pluginId: widget.plugin.id,
            capability: 'stream',
            paramsJson: jsonEncode({'id': entry.id, 'quality': 'high'}),
          );
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid stream response from plugin.');
      }
      final streamUrl = decoded['url']?.toString().trim() ?? '';
      if (streamUrl.isEmpty) {
        throw const FormatException('Plugin returned empty stream URL.');
      }
      final rawHeaders = decoded['headers'];
      final headers = <String, String>{};
      if (rawHeaders is Map) {
        for (final h in rawHeaders.entries) {
          headers[h.key.toString()] = h.value.toString();
        }
      }
      final target = FiraPlaybackTarget(
        itemId: 0,
        itemUid: 'plugin:${widget.plugin.id}:${entry.id}',
        title: entry.title,
        subtitle: widget.plugin.name,
        uri: streamUrl,
        viaProxy: false,
        container: streamUrl.toLowerCase().contains('.m3u8') ? 'hls' : 'mp4',
        sizeBytes: 0,
        resumePositionMs: 0,
        durationMs: 0,
      );
      if (!mounted) return;
      setState(() => _resolvingStream = false);
      if (widget.onPlayResolved != null) {
        widget.onPlayResolved!(target, headers.isEmpty ? null : headers);
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(
            target: target,
            httpHeaders: headers.isEmpty ? null : headers,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _resolvingStream = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final gutter = FiraAdaptiveInfo.of(context).horizontalGutter;

    return Scaffold(
      key: Key('plugin_browser_page_${widget.plugin.id}'),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.md,
                gutter,
                FiraSpacing.xs,
              ),
              child: FiraPageHeader(
                leading: IconButton(
                  onPressed: () {
                    if (_breadcrumbs.isNotEmpty) {
                      setState(() => _breadcrumbs.removeLast());
                      unawaited(
                        _loadBrowse(
                          _breadcrumbs.isEmpty ? '' : _breadcrumbs.last.path,
                        ),
                      );
                    } else {
                      Navigator.of(context).maybePop();
                    }
                  },
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                title: widget.plugin.name,
                subtitle: _activeQuery.isNotEmpty
                    ? '${pluginText(context, en: "Search", zhHans: "搜索", zhHant: "搜尋", ja: "検索")}: $_activeQuery'
                    : (_breadcrumbs.isEmpty
                          ? widget.plugin.id
                          : _breadcrumbs.map((b) => b.label).join(' / ')),
              ),
            ),
            if (_canSearch)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  FiraSpacing.xs,
                  gutter,
                  FiraSpacing.sm,
                ),
                child: TextField(
                  key: const Key('plugin_browser_search_input'),
                  controller: _searchCtrl,
                  onSubmitted: (q) => unawaited(_runSearch(q)),
                  decoration: InputDecoration(
                    hintText: pluginText(
                      context,
                      en: 'Search inside ${widget.plugin.name}...',
                      zhHans: '在 ${widget.plugin.name} 中搜索...',
                      zhHant: '在 ${widget.plugin.name} 中搜尋...',
                      ja: '${widget.plugin.name} 内を検索...',
                    ),
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: IconButton(
                      key: const Key('plugin_browser_search_btn'),
                      onPressed: () => unawaited(_runSearch(_searchCtrl.text)),
                      icon: const Icon(Icons.arrow_forward_rounded),
                    ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
            if (_loading || _resolvingStream)
              const LinearProgressIndicator(minHeight: 2),
            if (_error != null)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: gutter,
                  vertical: FiraSpacing.xs,
                ),
                child: FiraSurfaceCard(
                  isError: true,
                  padding: const EdgeInsets.all(FiraSpacing.sm),
                  child: Text(
                    _error!,
                    style: TextStyle(color: colors.danger, fontSize: 12.5),
                  ),
                ),
              ),
            Expanded(
              child: _items.isEmpty && !_loading
                  ? Center(
                      child: FiraEmptyState(
                        pose: FiraMascotPose.thinking,
                        title: pluginText(
                          context,
                          en: 'No Items Found',
                          zhHans: '暂无条目',
                          zhHant: '暫無項目',
                          ja: '項目がありません',
                        ),
                        body: _canSearch
                            ? pluginText(
                                context,
                                en: 'Try searching by keyword above.',
                                zhHans: '可在上方输入关键词搜索该插件内容。',
                                zhHant: '可在上方輸入關鍵字搜尋該外掛內容。',
                                ja: '上の検索欄にキーワードを入力してください。',
                              )
                            : widget.plugin.id,
                        mascotSize: 100,
                      ),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.fromLTRB(
                        gutter,
                        FiraSpacing.xs,
                        gutter,
                        MediaQuery.paddingOf(context).bottom + FiraSpacing.xxl,
                      ),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: FiraSpacing.xs + 2),
                      itemBuilder: (ctx, idx) {
                        final entry = _items[idx];
                        return FiraSurfaceCard(
                          key: Key('plugin_browser_item_${entry.id}'),
                          padding: const EdgeInsets.all(FiraSpacing.sm + 2),
                          onTap: _resolvingStream
                              ? null
                              : () => unawaited(_onTapEntry(entry)),
                          child: Row(
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: colors.surfaceElevated,
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.sm,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: entry.artworkUrl != null &&
                                        entry.artworkUrl!.isNotEmpty
                                    ? Image.network(
                                        entry.artworkUrl!,
                                        fit: BoxFit.cover,
                                        cacheWidth: 192,
                                        gaplessPlayback: true,
                                        filterQuality: FilterQuality.low,
                                        errorBuilder: (_, _, _) => Icon(
                                          entry.isFolder
                                              ? Icons.folder_rounded
                                              : Icons.movie_outlined,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      )
                                    : Icon(
                                        entry.isFolder
                                            ? Icons.folder_rounded
                                            : Icons.play_circle_outline_rounded,
                                        color: entry.isFolder
                                            ? colors.onSurfaceVariant
                                            : colors.accent,
                                      ),
                              ),
                              const SizedBox(width: FiraSpacing.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      entry.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    if (entry.subtitle != null)
                                      Text(
                                        entry.subtitle!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                      ),
                                  ],
                                ),
                              ),
                              Icon(
                                entry.isFolder
                                    ? Icons.chevron_right_rounded
                                    : Icons.play_arrow_rounded,
                                color: colors.onSurfaceVariant,
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
