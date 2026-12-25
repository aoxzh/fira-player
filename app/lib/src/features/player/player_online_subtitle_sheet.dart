// 在线字幕检索与一键下载挂载面板（SubtitleCat/HanSub、迅雷、射手、OpenSubtitles 多源聚合，ENR-05）。
// 全部配色严格使用 tokens.dart，零硬编码十六进制色值。

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_player_bridge_ext.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

/// 弹出在线字幕检索与下载面板，下载成功后立即回传 [SubtitleTrack] 挂载到当前播放器。
Future<void> showPlayerOnlineSubtitleSheet(
  BuildContext context, {
  required FiraCoreService core,
  required int itemId,
  required String initialTitle,
  required ValueChanged<SubtitleTrack> onSubtitleReady,
  bool autoSearch = true,
}) {
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (ctx) => Material(
      type: MaterialType.transparency,
      child: PlayerOnlineSubtitleSheet(
        core: core,
        itemId: itemId,
        initialTitle: initialTitle,
        autoSearch: autoSearch,
        onSubtitleReady: (track, savedPath) {
          onSubtitleReady(track);
          if (ctx.mounted) Navigator.of(ctx).pop();
        },
      ),
    ),
  );
}

/// 将已下载的在线字幕解析为可直接交给 `media_kit` 挂载的 [SubtitleTrack]。
Future<SubtitleTrack> materializeOnlineSubtitleTrack(
  FiraOnlineSubtitleDownload download, {
  String? language,
  Directory? cacheDirOverride,
}) async {
  final saved = download.savedPath?.trim();
  if (saved != null && saved.isNotEmpty) {
    final file = File(saved);
    if (file.existsSync()) {
      return SubtitleTrack.uri(
        file.path,
        title: download.fileName,
        language: language,
      );
    }
  }

  final ext = download.format.trim().isEmpty
      ? 'srt'
      : download.format.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  final safeExt = ext.isEmpty ? 'srt' : ext;
  try {
    Directory baseDir;
    if (cacheDirOverride != null) {
      baseDir = cacheDirOverride;
    } else {
      try {
        baseDir = await getTemporaryDirectory().timeout(
          const Duration(milliseconds: 500),
        );
      } catch (_) {
        baseDir = Directory.systemTemp;
      }
    }
    final dir = Directory(
      '${baseDir.path}${Platform.pathSeparator}fira_online_subs',
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    final safeId = download.fileId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final outFile = File(
      '${dir.path}${Platform.pathSeparator}sub_${safeId}_${download.fileName.hashCode.abs().toRadixString(16)}.$safeExt',
    );
    outFile.writeAsStringSync(download.contentUtf8, flush: true);
    return SubtitleTrack.uri(
      outFile.path,
      title: download.fileName,
      language: language,
    );
  } catch (_) {
    return SubtitleTrack.data(
      download.contentUtf8,
      title: download.fileName,
      language: language,
    );
  }
}

class PlayerOnlineSubtitleSheet extends StatefulWidget {
  const PlayerOnlineSubtitleSheet({
    super.key,
    required this.core,
    required this.itemId,
    required this.initialTitle,
    required this.onSubtitleReady,
    this.autoSearch = true,
  });

  final FiraCoreService core;
  final int itemId;
  final String initialTitle;
  final void Function(SubtitleTrack track, String? savedPath) onSubtitleReady;
  final bool autoSearch;

  @override
  State<PlayerOnlineSubtitleSheet> createState() =>
      _PlayerOnlineSubtitleSheetState();
}

class _PlayerOnlineSubtitleSheetState extends State<PlayerOnlineSubtitleSheet> {
  static const List<(String code, String labelZh, String labelEn)>
  _languageOptions = [
    ('zh-cn', '简体中文', 'ZH-CN'),
    ('zh-tw', '繁体中文', 'ZH-TW'),
    ('en', '英文', 'EN'),
    ('ja', '日文', 'JA'),
  ];

  late final TextEditingController _queryCtrl;
  final Set<String> _selectedLangs = {'zh-cn', 'zh-tw', 'en'};
  List<FiraOnlineSubtitleResult> _results = const [];
  bool _searching = false;
  String? _downloadingFileId;
  String? _statusMessage;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _queryCtrl = TextEditingController(text: widget.initialTitle);
    if (widget.autoSearch &&
        (widget.itemId > 0 || widget.initialTitle.trim().isNotEmpty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_runSearch());
      });
    }
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    if (_searching) return;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final query = _queryCtrl.text.trim();
    if (widget.itemId <= 0 && query.isEmpty) {
      setState(() {
        _isError = true;
        _statusMessage = zh ? '请输入片名关键词进行检索' : 'Enter a title to search';
      });
      return;
    }

    setState(() {
      _searching = true;
      _isError = false;
      _statusMessage = null;
    });

    try {
      final list = await widget.core.searchOnlineSubtitles(
        itemId: widget.itemId > 0 ? widget.itemId : null,
        title: query.isEmpty ? null : query,
        languages: _selectedLangs.isEmpty
            ? const ['zh-cn', 'en']
            : _selectedLangs.toList(),
      );
      if (!mounted) return;
      setState(() {
        _searching = false;
        _results = list;
        _isError = false;
        if (list.isEmpty) {
          _statusMessage = !widget.core.hasPlayerBridgeSupport
              ? (zh
                    ? '原生核心未加载，暂无法联网检索字幕'
                    : 'Native core unavailable for online subtitle search')
              : (zh
                    ? '未找到匹配字幕，请尝试精简片名或使用英文原名搜索'
                    : 'No matching subtitles found. Try simplifying the title or using the original title.');
        }
      });
    } catch (e) {
      if (!mounted) return;
      final raw = '$e'.replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
      setState(() {
        _searching = false;
        _isError = true;
        _statusMessage = zh
            ? '所有字幕源均检索失败，请检查网络连接后重试（$raw）'
            : 'All subtitle providers failed. Check your network and retry ($raw)';
      });
    }
  }

  Future<void> _downloadAndMount(FiraOnlineSubtitleResult item) async {
    if (_downloadingFileId != null) return;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() {
      _downloadingFileId = item.fileId;
      _isError = false;
      _statusMessage = zh ? '正在下载并挂载字幕…' : 'Downloading & mounting subtitle…';
    });

    try {
      final dl = await widget.core.downloadOnlineSubtitle(
        subtitle: item,
        saveNextToItemId: widget.itemId > 0 ? widget.itemId : null,
      );
      if (!mounted) return;
      if (dl == null) {
        setState(() {
          _downloadingFileId = null;
          _isError = true;
          _statusMessage = zh ? '下载失败：核心服务未就绪' : 'Download failed: core unavailable';
        });
        return;
      }
      final track = await materializeOnlineSubtitleTrack(
        dl,
        language: item.language,
      );
      if (!mounted) return;
      setState(() => _downloadingFileId = null);
      widget.onSubtitleReady(track, dl.savedPath);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloadingFileId = null;
        _isError = true;
        _statusMessage = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.sm,
          FiraSpacing.lg,
          FiraSpacing.lg + bottomInset,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 540),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: FiraSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.outline.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                  ),
                ),
              ),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(FiraSpacing.sm),
                    decoration: BoxDecoration(
                      color: colors.cinemaCyan.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(FiraRadius.sm),
                    ),
                    child: Icon(
                      Icons.cloud_download_outlined,
                      size: 18,
                      color: colors.cinemaCyan,
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          zh ? '在线字幕检索' : 'Online Subtitles',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          zh
                              ? 'SubtitleCat · 迅雷 · 射手 · OpenSubtitles'
                              : 'SubtitleCat · Thunder · Shooter · OpenSubtitles',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontSize: 11,
                              ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (widget.itemId > 0)
                    Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        zh ? '支持文件哈希匹配' : 'Hash Match',
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: FiraSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('online_subtitle_query_field'),
                      controller: _queryCtrl,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: zh
                            ? '输入影片标题搜索字幕…'
                            : 'Search subtitles by title…',
                        border: const OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => unawaited(_runSearch()),
                    ),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  FilledButton.icon(
                    key: const Key('online_subtitle_search_btn'),
                    onPressed: _searching ? null : () => unawaited(_runSearch()),
                    icon: _searching
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search_rounded, size: 18),
                    label: Text(zh ? '搜索' : 'Search'),
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              Wrap(
                key: const Key('online_subtitle_lang_wrap'),
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  for (final opt in _languageOptions)
                    FilterChip(
                      label: Text(zh ? opt.$2 : opt.$3),
                      selected: _selectedLangs.contains(opt.$1),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _selectedLangs.add(opt.$1);
                          } else if (_selectedLangs.length > 1) {
                            _selectedLangs.remove(opt.$1);
                          }
                        });
                      },
                    ),
                ],
              ),
              AnimatedSwitcher(
                duration: disableAnimations
                    ? Duration.zero
                    : FiraDurations.fast,
                child: _statusMessage == null
                    ? const SizedBox.shrink(key: ValueKey('sub_status_empty'))
                    : Padding(
                        key: ValueKey('sub_status_${_statusMessage!}_$_isError'),
                        padding: const EdgeInsets.only(top: FiraSpacing.xs + 2),
                        child: Text(
                          _statusMessage!,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: _isError ? colors.danger : colors.cinemaCyan,
                          ),
                        ),
                      ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              if (_results.isNotEmpty)
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _results.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: FiraSpacing.xs),
                    itemBuilder: (_, idx) {
                      final item = _results[idx];
                      final busy = _downloadingFileId == item.fileId;
                      final providerLabel = _providerDisplayLabel(
                        item.provider,
                        zh: zh,
                      );
                      final providerColor = _providerBadgeColor(
                        item.provider,
                        colors,
                      );
                      final formatUpper = item.format.trim().isEmpty
                          ? 'SRT'
                          : item.format.trim().toUpperCase();
                      final metaParts = <String>[
                        item.language.toUpperCase(),
                        if (item.downloadCount > 0) '↓${item.downloadCount}',
                        if (item.rating != null && item.rating! > 0)
                          '★${item.rating!.toStringAsFixed(1)}',
                        if (item.hearingImpaired) 'HI',
                      ];
                      return Material(
                        color: colors.surfaceVariant.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(FiraRadius.md),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: FiraSpacing.md,
                            vertical: FiraSpacing.xxs,
                          ),
                          title: Text(
                            item.fileName.isNotEmpty
                                ? item.fileName
                                : (item.release ?? item.id),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Wrap(
                              spacing: FiraSpacing.xs,
                              runSpacing: FiraSpacing.xxs,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _SubtitleTagBadge(
                                  label: providerLabel,
                                  color: providerColor,
                                ),
                                _SubtitleTagBadge(
                                  label: formatUpper,
                                  color: colors.onSurfaceVariant,
                                ),
                                Text(
                                  metaParts.join(' · '),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                if (item.moviehashMatch)
                                  _SubtitleTagBadge(
                                    label: zh ? '哈希精确匹配' : 'HASH MATCH',
                                    color: colors.cinemaCyan,
                                  ),
                                if (item.fromTrusted)
                                  _SubtitleTagBadge(
                                    label: zh ? '可信来源' : 'TRUSTED',
                                    color: colors.flameGold,
                                  ),
                              ],
                            ),
                          ),
                          trailing: IconButton(
                            key: Key('online_subtitle_dl_${item.fileId}'),
                            tooltip: zh ? '下载并挂载' : 'Download & Mount',
                            onPressed: _downloadingFileId != null
                                ? null
                                : () => unawaited(_downloadAndMount(item)),
                            icon: busy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.download_rounded),
                          ),
                          onTap: _downloadingFileId != null
                              ? null
                              : () => unawaited(_downloadAndMount(item)),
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

class _SubtitleTagBadge extends StatelessWidget {
  const _SubtitleTagBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(FiraRadius.xs),
        border: Border.all(color: color.withValues(alpha: 0.5), width: 0.8),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

String _providerDisplayLabel(String provider, {required bool zh}) {
  switch (provider.trim().toLowerCase()) {
    case 'subtitlecat':
      return 'SubtitleCat';
    case 'thunder':
      return zh ? '迅雷' : 'Thunder';
    case 'shooter':
      return zh ? '射手' : 'Shooter';
    case 'opensubtitles':
      return 'OpenSubtitles';
    case 'assrt':
      return 'Assrt';
    case 'zimuku':
      return zh ? '字幕库' : 'Zimuku';
    default:
      final cleaned = provider.trim();
      return cleaned.isEmpty ? 'Online' : cleaned;
  }
}

Color _providerBadgeColor(String provider, FiraColors colors) {
  switch (provider.trim().toLowerCase()) {
    case 'subtitlecat':
      return colors.cinemaCyan;
    case 'thunder':
      return colors.flameGold;
    case 'shooter':
      return colors.accent;
    case 'opensubtitles':
      return colors.onSurface;
    default:
      return colors.onSurfaceVariant;
  }
}
