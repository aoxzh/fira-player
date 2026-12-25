// UPnP / DLNA MediaServer inspect & ContentDirectory:1 browser dialog (SRC-07).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../player/video_player_page.dart';
import '../settings/settings_card_primitives.dart';

/// Opens the DLNA MediaServer inspect & browse dialog.
Future<void> showDlnaBrowserDialog(
  BuildContext context, {
  String? initialDescriptionUrl,
  void Function(FiraDlnaBrowseItem item)? onPlayItem,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => DlnaBrowserDialog(
      initialDescriptionUrl: initialDescriptionUrl,
      onPlayItem: onPlayItem,
    ),
  );
}

class DlnaBrowserDialog extends ConsumerStatefulWidget {
  const DlnaBrowserDialog({
    super.key,
    this.initialDescriptionUrl,
    this.onPlayItem,
  });

  final String? initialDescriptionUrl;
  final void Function(FiraDlnaBrowseItem item)? onPlayItem;

  @override
  ConsumerState<DlnaBrowserDialog> createState() => _DlnaBrowserDialogState();
}

class _DlnaBrowserDialogState extends ConsumerState<DlnaBrowserDialog> {
  late final TextEditingController _urlCtrl;
  FiraDlnaMediaServer? _server;
  FiraDlnaBrowsePage? _page;
  final List<({String objectId, String title})> _stack = [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(
      text: widget.initialDescriptionUrl ?? '',
    );
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  bool get _isZh =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  Future<void> _inspectAndLoadRoot() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) {
      setState(() {
        _error = _isZh
            ? '请输入 DLNA 设备描述 XML 地址（如 http://192.168.1.2:8200/rootDesc.xml）'
            : 'Enter a DLNA device description XML URL (e.g. http://192.168.1.2:8200/rootDesc.xml)';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      final server = await core.inspectDlnaMediaServer(url);
      final rootPage = await core.browseDlnaMediaServer(
        controlUrl: server.contentDirectoryControlUrl,
        objectId: '0',
        start: 0,
        count: 50,
      );
      if (!mounted) return;
      setState(() {
        _server = server;
        _page = rootPage;
        _stack
          ..clear()
          ..add((objectId: '0', title: server.friendlyName));
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _browseContainer(String objectId, String title) async {
    final server = _server;
    if (server == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref
          .read(firaCoreProvider)
          .browseDlnaMediaServer(
            controlUrl: server.contentDirectoryControlUrl,
            objectId: objectId,
            start: 0,
            count: 50,
          );
      if (!mounted) return;
      setState(() {
        _page = page;
        _stack.add((objectId: objectId, title: title));
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _navigateUp() async {
    final server = _server;
    if (server == null || _stack.length <= 1) return;
    final target = _stack[_stack.length - 2];
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ref
          .read(firaCoreProvider)
          .browseDlnaMediaServer(
            controlUrl: server.contentDirectoryControlUrl,
            objectId: target.objectId,
            start: 0,
            count: 50,
          );
      if (!mounted) return;
      setState(() {
        _stack.removeLast();
        _page = page;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openMediaItem(FiraDlnaBrowseItem item) async {
    if (widget.onPlayItem != null) {
      widget.onPlayItem!(item);
      return;
    }
    final streamUrl = item.streamUrl;
    if (streamUrl == null || streamUrl.trim().isEmpty) return;
    final target = FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'dlna:${item.objectId}',
      title: item.title,
      subtitle: _server?.friendlyName,
      uri: streamUrl,
      viaProxy: false,
      container: item.mimeType ?? 'dlna',
      sizeBytes: item.sizeBytes ?? 0,
      resumePositionMs: 0,
      durationMs: item.durationMs ?? 0,
    );
    final nav = Navigator.of(context);
    nav.pop();
    await nav.push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(target: target),
      ),
    );
  }

  String _fmtSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    const gb = 1024 * 1024 * 1024;
    const mb = 1024 * 1024;
    if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
    return '${(bytes / mb).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final zh = _isZh;
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final items = _page?.items ?? const <FiraDlnaBrowseItem>[];
    final viewport = MediaQuery.sizeOf(context);
    final dialogWidth = (viewport.width - 48).clamp(260.0, 560.0);
    final dialogHeight = (viewport.height * 0.68).clamp(220.0, 460.0);
    final compactInput = dialogWidth < 360;

    return AlertDialog(
      title: Row(
        children: [
          SettingsIconBadge(
            icon: Icons.connected_tv_rounded,
            tint: colors.cinemaCyan,
            size: 32,
            iconSize: 17,
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(
              zh ? '浏览 DLNA / UPnP 媒体服务器' : 'Browse DLNA / UPnP Media Server',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (compactInput)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const Key('dlna_description_url_field'),
                    controller: _urlCtrl,
                    decoration: InputDecoration(
                      labelText: zh
                          ? '设备描述 XML 地址'
                          : 'Device Description XML URL',
                      hintText: 'http://192.168.1.2:8200/rootDesc.xml',
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _inspectAndLoadRoot(),
                  ),
                  const SizedBox(height: FiraSpacing.xs + 2),
                  FilledButton.icon(
                    key: const Key('dlna_inspect_btn'),
                    onPressed: _loading ? null : _inspectAndLoadRoot,
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: Text(zh ? '连接浏览' : 'Inspect'),
                  ),
                ],
              )
            else
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('dlna_description_url_field'),
                      controller: _urlCtrl,
                      decoration: InputDecoration(
                        labelText: zh
                            ? '设备描述 XML 地址'
                            : 'Device Description XML URL',
                        hintText: 'http://192.168.1.2:8200/rootDesc.xml',
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => _inspectAndLoadRoot(),
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  FilledButton.icon(
                    key: const Key('dlna_inspect_btn'),
                    onPressed: _loading ? null : _inspectAndLoadRoot,
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: Text(zh ? '连接浏览' : 'Inspect'),
                  ),
                ],
              ),
            if (_error != null) ...[
              const SizedBox(height: FiraSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.sm + 2,
                  vertical: FiraSpacing.xs + 2,
                ),
                decoration: BoxDecoration(
                  color: colors.danger.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(FiraRadius.sm),
                  border: Border.all(
                    color: colors.danger.withValues(alpha: 0.35),
                    width: 0.75,
                  ),
                ),
                child: Text(
                  _error!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(color: colors.danger),
                ),
              ),
            ],
            if (_server != null) ...[
              const SizedBox(height: FiraSpacing.sm),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.sm,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant,
                  borderRadius: BorderRadius.circular(FiraRadius.sm),
                  border: Border.all(color: colors.hairlineBorder),
                ),
                child: Row(
                  children: [
                    if (_stack.length > 1)
                      IconButton(
                        key: const Key('dlna_nav_up_btn'),
                        tooltip: zh ? '返回上级目录' : 'Up one level',
                        onPressed: _loading ? null : _navigateUp,
                        icon: const Icon(Icons.arrow_upward_rounded, size: 18),
                      ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _stack.map((e) => e.title).join(' / '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            [
                              if (_server!.manufacturer != null &&
                                  _server!.manufacturer!.isNotEmpty)
                                _server!.manufacturer!,
                              if (_server!.modelName != null &&
                                  _server!.modelName!.isNotEmpty)
                                _server!.modelName!,
                              if (_page != null)
                                '${_page!.items.length}/${_page!.totalMatches}',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const TechBadge(label: 'DLNA', tone: TechBadgeTone.cyan),
                  ],
                ),
              ),
            ],
            const SizedBox(height: FiraSpacing.sm),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _server == null
                  ? Center(
                      child: Text(
                        zh
                            ? '输入局域网 DLNA / UPnP MediaServer 描述地址后即可浏览并直接串流播放。'
                            : 'Enter a LAN DLNA / UPnP MediaServer description URL to inspect and stream media.',
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : items.isEmpty
                  ? Center(
                      child: Text(
                        zh ? '当前目录为空' : 'This folder is empty',
                        style: textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) =>
                          Divider(height: 1, color: colors.hairlineBorder),
                      itemBuilder: (context, index) {
                        final entry = items[index];
                        final meta = [
                          if (entry.isContainer && entry.childCount != null)
                            zh
                                ? '${entry.childCount} 项'
                                : '${entry.childCount} items',
                          if (entry.width != null && entry.height != null)
                            '${entry.width}×${entry.height}',
                          if (_fmtSize(entry.sizeBytes).isNotEmpty)
                            _fmtSize(entry.sizeBytes),
                          if (entry.mimeType != null &&
                              entry.mimeType!.isNotEmpty)
                            entry.mimeType!,
                        ].join(' · ');
                        return ListTile(
                          key: Key('dlna_entry_${entry.objectId}'),
                          dense: true,
                          leading: Icon(
                            entry.isContainer
                                ? Icons.folder_rounded
                                : Icons.play_circle_outline_rounded,
                            color: entry.isContainer
                                ? colors.flameGold
                                : colors.cinemaCyan,
                          ),
                          title: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: meta.isNotEmpty
                              ? Text(
                                  meta,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                )
                              : null,
                          trailing: entry.isContainer
                              ? const Icon(Icons.chevron_right_rounded)
                              : null,
                          onTap: entry.isContainer
                              ? () => _browseContainer(
                                  entry.objectId,
                                  entry.title,
                                )
                              : (entry.streamUrl != null &&
                                    entry.streamUrl!.isNotEmpty)
                              ? () => _openMediaItem(entry)
                              : null,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(zh ? '关闭' : 'Close'),
        ),
      ],
    );
  }
}
