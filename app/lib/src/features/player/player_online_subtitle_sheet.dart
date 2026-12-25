// 在线字幕检索与一键下载挂载面板（SubtitleCat/HanSub、迅雷、射手、OpenSubtitles 多源聚合，ENR-05）。
// 全部配色严格使用 tokens.dart，零硬编码十六进制色值。

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_player_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'player_subtitle_lifecycle.dart';

/// 弹出在线字幕检索与下载面板，下载成功后立即挂载到当前播放器。
Future<void> showPlayerOnlineSubtitleSheet(
  BuildContext context, {
  required FiraCoreService core,
  required int itemId,
  required String initialTitle,
  required ValueChanged<SubtitleTrack> onSubtitleReady,
  Future<void> Function(
    SubtitleTrack track,
    String? savedPath,
    FiraOnlineSubtitleResult source,
    FiraOnlineSubtitleDownload download,
  )?
  onSubtitleMount,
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
        onSubtitleMount: onSubtitleMount == null
            ? null
            : (track, savedPath, source, download) async {
                await onSubtitleMount(track, savedPath, source, download);
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
        onSubtitleReady: (track, savedPath) {
          onSubtitleReady(track);
          if (ctx.mounted) Navigator.of(ctx).pop();
        },
      ),
    ),
  );
}

/// 将已下载的在线字幕解析并持久化为可直接交给 `media_kit` / `libmpv` 挂载的 [SubtitleTrack]。
///
/// 校验本地文件存在且非空、清理 Windows 路径与缺失 `PlayResY` 的畸形 ASS 头，
/// 并在 `savedPath` 不可本地读取（如远端 VFS 或 `itemId <= 0`）时落盘到持久化字幕目录。
Future<SubtitleTrack> materializeOnlineSubtitleTrack(
  FiraOnlineSubtitleDownload download, {
  String? language,
  int? itemId,
  Directory? cacheDirOverride,
}) async {
  final ext = download.format.trim().isEmpty
      ? 'srt'
      : download.format
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]'), '');
  final safeExt = ext.isEmpty ? 'srt' : ext;
  final displayTitle = download.fileName.trim().isNotEmpty
      ? download.fileName.trim()
      : 'online.$safeExt';

  final saved = download.savedPath?.trim();
  if (saved != null && saved.isNotEmpty && !isRemoteSubtitleUri(saved)) {
    final normalizedSaved = normalizeSubtitleLocalPath(saved);
    final file = File(normalizedSaved);
    if (file.existsSync() && file.lengthSync() > 0) {
      sanitizeLocalAssFileIfNeeded(file);
      return SubtitleTrack.uri(
        file.absolute.path,
        title: displayTitle,
        language: language,
      );
    }
  }

  final rawContent = download.contentUtf8;
  if (rawContent.trim().isEmpty) {
    throw StateError('Downloaded subtitle content is empty');
  }
  final finalContent = (safeExt == 'ass' || safeExt == 'ssa')
      ? sanitizeAssSubtitleContent(rawContent)
      : rawContent;

  final dir = await DownloadedSubtitleStore.resolvePersistentSubtitlesDir(
    baseDirOverride: cacheDirOverride,
  );
  final safeId = download.fileId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  final cappedId = safeId.length > 40 ? safeId.substring(0, 40) : safeId;
  final hashHex = displayTitle.hashCode.abs().toRadixString(16);
  final langTag = (language ?? '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]'), '');
  final itemPrefix = (itemId != null && itemId > 0) ? 'item_${itemId}_' : 'sub_';
  final langSuffix = langTag.isEmpty ? '' : '.$langTag';
  final outFile = File(
    '${dir.path}${Platform.pathSeparator}$itemPrefix${cappedId}_$hashHex$langSuffix.$safeExt',
  );
  outFile.writeAsStringSync(finalContent, flush: true);
  if (!outFile.existsSync() || outFile.lengthSync() <= 0) {
    throw FileSystemException(
      'Failed to persist downloaded subtitle file',
      outFile.path,
    );
  }
  return SubtitleTrack.uri(
    outFile.absolute.path,
    title: displayTitle,
    language: language,
  );
}

class PlayerOnlineSubtitleSheet extends StatefulWidget {
  const PlayerOnlineSubtitleSheet({
    super.key,
    required this.core,
    required this.itemId,
    required this.initialTitle,
    required this.onSubtitleReady,
    this.onSubtitleMount,
    this.autoSearch = true,
  });

  final FiraCoreService core;
  final int itemId;
  final String initialTitle;
  final void Function(SubtitleTrack track, String? savedPath) onSubtitleReady;
  final Future<void> Function(
    SubtitleTrack track,
    String? savedPath,
    FiraOnlineSubtitleResult source,
    FiraOnlineSubtitleDownload download,
  )?
  onSubtitleMount;
  final bool autoSearch;

  @override
  State<PlayerOnlineSubtitleSheet> createState() =>
      _PlayerOnlineSubtitleSheetState();
}

class _PlayerOnlineSubtitleSheetState extends State<PlayerOnlineSubtitleSheet> {
  static const List<String> _languageCodes = ['zh-cn', 'zh-tw', 'en', 'ja'];

  String _langLabel(String code, AppLocalizations l10n) => switch (code) {
    'zh-cn' => l10n.onlineSubLangZhCn,
    'zh-tw' => l10n.onlineSubLangZhTw,
    'en' => l10n.onlineSubLangEn,
    'ja' => l10n.onlineSubLangJa,
    _ => code.toUpperCase(),
  };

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
    final l10n = AppLocalizations.of(context);
    final query = _queryCtrl.text.trim();
    if (widget.itemId <= 0 && query.isEmpty) {
      setState(() {
        _isError = true;
        _statusMessage = l10n.onlineSubEnterTitleError;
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
              ? l10n.onlineSubCoreUnavailable
              : l10n.onlineSubNoMatches;
        }
      });
    } catch (e) {
      if (!mounted) return;
      final raw = '$e'.replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
      setState(() {
        _searching = false;
        _isError = true;
        _statusMessage = l10n.onlineSubAllProvidersFailed(raw);
      });
    }
  }

  Future<void> _downloadAndMount(FiraOnlineSubtitleResult item) async {
    if (_downloadingFileId != null) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _downloadingFileId = item.fileId;
      _isError = false;
      _statusMessage = l10n.onlineSubDownloading;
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
          _statusMessage = l10n.onlineSubDownloadCoreUnavailable;
        });
        return;
      }
      final track = await materializeOnlineSubtitleTrack(
        dl,
        language: item.language,
        itemId: widget.itemId > 0 ? widget.itemId : null,
      );
      if (!mounted) return;
      final resolvedPath = track.uri ? track.id : dl.savedPath;
      if (widget.onSubtitleMount != null) {
        await widget.onSubtitleMount!(track, resolvedPath, item, dl);
      } else {
        widget.onSubtitleReady(track, resolvedPath);
      }
      if (!mounted) return;
      setState(() => _downloadingFileId = null);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloadingFileId = null;
        _isError = true;
        _statusMessage = '$e'.replaceFirst(RegExp(r'^Exception:\s*'), '');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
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
                          l10n.onlineSubTitle,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        Text(
                          l10n.onlineSubProvidersSubtitle,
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
                        l10n.onlineSubHashMatchChip,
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
                        hintText: l10n.onlineSubQueryHint,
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
                    label: Text(l10n.onlineSubSearchBtn),
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              Wrap(
                key: const Key('online_subtitle_lang_wrap'),
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  for (final code in _languageCodes)
                    FilterChip(
                      label: Text(_langLabel(code, l10n)),
                      selected: _selectedLangs.contains(code),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _selectedLangs.add(code);
                          } else if (_selectedLangs.length > 1) {
                            _selectedLangs.remove(code);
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
                        l10n,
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
                                    label: l10n.onlineSubBadgeHashMatch,
                                    color: colors.cinemaCyan,
                                  ),
                                if (item.fromTrusted)
                                  _SubtitleTagBadge(
                                    label: l10n.onlineSubBadgeTrusted,
                                    color: colors.flameGold,
                                  ),
                              ],
                            ),
                          ),
                          trailing: IconButton(
                            key: Key('online_subtitle_dl_${item.fileId}'),
                            tooltip: l10n.onlineSubDownloadTooltip,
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

String _providerDisplayLabel(String provider, AppLocalizations l10n) {
  switch (provider.trim().toLowerCase()) {
    case 'subtitlecat':
      return 'SubtitleCat';
    case 'thunder':
      return l10n.onlineSubProviderThunder;
    case 'shooter':
      return l10n.onlineSubProviderShooter;
    case 'opensubtitles':
      return 'OpenSubtitles';
    case 'assrt':
      return 'Assrt';
    case 'zimuku':
      return l10n.onlineSubProviderZimuku;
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
