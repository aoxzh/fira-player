// Series-grouped collapsible offline downloads logic & UI (Infuse 8 style).
//
// Exports pure, unit-testable grouping helpers (`parseEpisodeMarker`,
// `groupOfflineDownloadsBySeries`), cached parent-series metadata lookup
// (`offlineSeriesMetaProvider`), and `SeriesDownloadGroupCard` (defaulting to
// expanded so existing `Key('library_download_card_<id>')` selectors remain
// immediately visible without toggling).

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_yt_download_rpc_ext.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../downloads/offline_web_download_manager.dart';
import 'downloads_queue_widgets.dart';

/// Filter pills shown in `DownloadsPage`.
enum DownloadFilter { all, active, failed, completed }

/// Sort options supported across offline downloads.
enum DownloadSortMode { default_, title, newest, largest }

/// Parsed season/episode marker extracted from an offline item's subtitle/title.
@immutable
class EpisodeMarker {
  const EpisodeMarker({
    required this.season,
    required this.episode,
    required this.code,
    this.seriesTitle,
  });

  final int season;
  final int episode;
  final String code;
  final String? seriesTitle;
}

/// Optional cached parent series metadata resolved via `core.getMediaDetail`.
@immutable
class OfflineSeriesMeta {
  const OfflineSeriesMeta({
    this.parentId,
    this.seriesTitle,
    this.posterPath,
    this.seasonNo,
    this.episodeNo,
  });

  final int? parentId;
  final String? seriesTitle;
  final String? posterPath;
  final int? seasonNo;
  final int? episodeNo;
}

final RegExp _sxEyRegex = RegExp(
  r'(?<![A-Za-z0-9])S(\d{1,3})\s*E(\d{1,4})(?![A-Za-z0-9])',
  caseSensitive: false,
);
final RegExp _seasonEpWordRegex = RegExp(
  r'\bSeason\s*(\d{1,3})\s*[·\-–:\s]\s*(?:Ep(?:isode)?\.?\s*)?(\d{1,4})\b',
  caseSensitive: false,
);
final RegExp _cjkSeasonEpRegex = RegExp(r'第\s*(\d{1,3})\s*季.*?第\s*(\d{1,4})\s*[集话話]');
final RegExp _trailingSepRegex = RegExp(r'[\s\-–—·:|•/]+$');
final RegExp _leadingSepRegex = RegExp(r'^[\s\-–—·:|•/]+');
final RegExp _nonWordCollapseRegex = RegExp(r'[\s\-–—·:|•/_.,]+');

String _formatEpisodeCode(int season, int episode) =>
    'S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}';

String _cleanExtractedSeriesTitle(String raw) =>
    raw.trim().replaceAll(_leadingSepRegex, '').replaceAll(_trailingSepRegex, '').trim();

/// Normalizes a series title into a case-insensitive fallback grouping key.
String normalizeSeriesGroupTitle(String raw) =>
    raw.trim().toLowerCase().replaceAll(_nonWordCollapseRegex, ' ').trim();

/// Parses an episodic marker (`S01E02`, `S1E2`, `Season 1 Ep 2`, `第1季第2集`)
/// from [subtitle] first, then [title], returning an optional series title.
EpisodeMarker? parseEpisodeMarker({
  required String title,
  String? subtitle,
}) {
  final sub = subtitle?.trim() ?? '';
  final ttl = title.trim();

  EpisodeMarker? matchIn(String source, {required bool isTitle}) {
    if (source.isEmpty) return null;
    for (final rx in [_sxEyRegex, _seasonEpWordRegex, _cjkSeasonEpRegex]) {
      final m = rx.firstMatch(source);
      if (m == null) continue;
      final s = int.tryParse(m.group(1) ?? '');
      final e = int.tryParse(m.group(2) ?? '');
      if (s == null || e == null || s <= 0 || e <= 0) continue;

      final before = _cleanExtractedSeriesTitle(source.substring(0, m.start));
      final after = _cleanExtractedSeriesTitle(source.substring(m.end));
      String? extracted;
      if (isTitle) {
        if (before.isNotEmpty) extracted = before;
      } else {
        // Subtitle forms: "Andor · S01E02" or "S01E02 · Andor".
        // Avoid misclassifying episode subtitles like "S01E02 · Pilot" only if
        // we prefer the prefix before the marker.
        if (before.isNotEmpty) {
          extracted = before;
        } else if (after.isNotEmpty && !_looksLikePureEpisodeDescriptor(after)) {
          extracted = after;
        }
      }
      return EpisodeMarker(
        season: s,
        episode: e,
        code: _formatEpisodeCode(s, e),
        seriesTitle: (extracted != null && extracted.isNotEmpty) ? extracted : null,
      );
    }
    return null;
  }

  final subMatch = matchIn(sub, isTitle: false);
  if (subMatch != null) {
    if (subMatch.seriesTitle != null) return subMatch;
    // Check if the title carries a "Series - Ep" prefix when subtitle is only "S01E02".
    final titleMatch = matchIn(ttl, isTitle: true);
    if (titleMatch?.seriesTitle != null) {
      return EpisodeMarker(
        season: subMatch.season,
        episode: subMatch.episode,
        code: subMatch.code,
        seriesTitle: titleMatch!.seriesTitle,
      );
    }
    return subMatch;
  }
  return matchIn(ttl, isTitle: true);
}

bool _looksLikePureEpisodeDescriptor(String text) {
  final lower = text.toLowerCase();
  return lower.startsWith('episode ') ||
      lower.startsWith('ep ') ||
      lower.startsWith('ep.') ||
      lower == 'pilot' ||
      lower == 'finale';
}

/// Returns whether it is worthwhile to look up parent series metadata for [item].
bool shouldLookupOfflineSeriesMeta(FiraOfflineDownload item) {
  if (item.itemId <= 0) return false;
  final uid = item.itemUid.toLowerCase();
  if (uid.contains(':movie:')) return false;
  return true;
}

/// Cached per-item parent series metadata lookup using `core.getMediaDetail`.
/// Safely returns `null` when unavailable or running against fake cores.
final offlineSeriesMetaProvider =
    FutureProvider.family<OfflineSeriesMeta?, int>((ref, itemId) async {
      if (itemId <= 0) return null;
      final core = ref.read(firaCoreProvider);
      try {
        final detail = await core.getMediaDetail(itemId);
        if (detail == null) return null;
        final summary = detail.summary;
        final parentId = summary.parentId;
        String? seriesTitle;
        String? posterPath = summary.posterPath;
        if (parentId != null && parentId > 0) {
          try {
            final parentDetail = await core.getMediaDetail(parentId);
            if (parentDetail != null) {
              if (parentDetail.summary.title.trim().isNotEmpty) {
                seriesTitle = parentDetail.summary.title.trim();
              }
              final parentPoster = parentDetail.summary.posterPath?.trim();
              if (parentPoster != null && parentPoster.isNotEmpty) {
                posterPath = parentPoster;
              }
            }
          } catch (_) {}
        }
        if (parentId == null &&
            summary.kind != 'episode' &&
            summary.seasonNo == null &&
            summary.episodeNo == null) {
          return null;
        }
        return OfflineSeriesMeta(
          parentId: (parentId != null && parentId > 0) ? parentId : null,
          seriesTitle: seriesTitle,
          posterPath: posterPath,
          seasonNo: summary.seasonNo,
          episodeNo: summary.episodeNo,
        );
      } catch (_) {
        return null;
      }
    });

/// One collapsible series download group containing 1+ sorted episodes.
@immutable
class SeriesDownloadGroup {
  const SeriesDownloadGroup({
    required this.groupKey,
    this.parentId,
    required this.seriesTitle,
    this.posterPath,
    required this.episodes,
    required this.totalBytes,
    required this.doneBytes,
    required this.activeCount,
    required this.pausedCount,
    required this.failedCount,
    required this.completedCount,
    required this.timestamp,
    this.hasUnknownTotal = false,
  });

  final String groupKey;
  final int? parentId;
  final String seriesTitle;
  final String? posterPath;
  final List<FiraOfflineDownload> episodes;
  final int totalBytes;
  final int doneBytes;
  final int activeCount;
  final int pausedCount;
  final int failedCount;
  final int completedCount;
  final int timestamp;
  final bool hasUnknownTotal;

  int get episodeCount => episodes.length;

  double get progress {
    if (totalBytes > 0) {
      return (doneBytes / totalBytes).clamp(0.0, 1.0);
    }
    if (episodeCount > 0 && completedCount == episodeCount) return 1.0;
    return 0.0;
  }

  bool get isFullyCompleted =>
      episodeCount > 0 && completedCount == episodeCount;
  bool get hasActive => activeCount > 0;
  bool get hasPaused => pausedCount > 0;
  bool get hasFailed => failedCount > 0;
}

/// Unified render item for the downloads queue list.
@immutable
class UnifiedDownloadEntry {
  const UnifiedDownloadEntry({
    required this.title,
    required this.timestamp,
    required this.sizeBytes,
    required this.isActive,
    required this.isPaused,
    required this.isFailed,
    required this.isCompleted,
    this.seriesGroup,
    this.libraryItem,
    this.webTask,
    this.ytTask,
  });

  final String title;
  final int timestamp;
  final int sizeBytes;
  final bool isActive;
  final bool isPaused;
  final bool isFailed;
  final bool isCompleted;
  final SeriesDownloadGroup? seriesGroup;
  final FiraOfflineDownload? libraryItem;
  final WebDownloadTask? webTask;
  final FiraYtDownloadTask? ytTask;
}

/// Output of [groupOfflineDownloadsBySeries].
@immutable
class GroupedOfflineDownloads {
  const GroupedOfflineDownloads({
    required this.seriesGroups,
    required this.standaloneItems,
    required this.orderedEntries,
  });

  final List<SeriesDownloadGroup> seriesGroups;
  final List<FiraOfflineDownload> standaloneItems;
  final List<UnifiedDownloadEntry> orderedEntries;
}

class _MutableEpisodeCandidate {
  _MutableEpisodeCandidate({
    required this.item,
    required this.season,
    required this.episode,
    required this.groupKey,
    required this.seriesTitle,
    required this.firstIndex,
    this.parentId,
    this.posterPath,
  });

  final FiraOfflineDownload item;
  final int? season;
  final int? episode;
  final String groupKey;
  final String seriesTitle;
  final int firstIndex;
  final int? parentId;
  final String? posterPath;
}

/// Pure function that groups episodic offline downloads by resolved `parentId`
/// or normalized series title while leaving standalone movies ungrouped.
GroupedOfflineDownloads groupOfflineDownloadsBySeries(
  List<FiraOfflineDownload> items, {
  Map<int, OfflineSeriesMeta> seriesMeta = const {},
  bool groupSingleEpisodeSeries = false,
}) {
  final buckets = <String, List<_MutableEpisodeCandidate>>{};
  final orderedTokens = <({bool isGroup, String key, int index})>[];
  final seenGroups = <String>{};
  final standaloneMap = <int, FiraOfflineDownload>{};

  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final meta = seriesMeta[item.itemId];
    final marker = parseEpisodeMarker(title: item.title, subtitle: item.subtitle);

    final parentId = meta?.parentId;
    final hasParent = parentId != null && parentId > 0;
    final candidateSeriesTitle = (meta?.seriesTitle?.trim().isNotEmpty ?? false)
        ? meta!.seriesTitle!.trim()
        : (marker?.seriesTitle?.trim().isNotEmpty ?? false)
        ? marker!.seriesTitle!.trim()
        : null;

    String? groupKey;
    if (hasParent) {
      groupKey = 'series:$parentId';
    } else if (candidateSeriesTitle != null) {
      final norm = normalizeSeriesGroupTitle(candidateSeriesTitle);
      if (norm.isNotEmpty) {
        groupKey = 'title:$norm';
      }
    }

    if (groupKey == null || (!hasParent && marker == null)) {
      standaloneMap[i] = item;
      orderedTokens.add((isGroup: false, key: '$i', index: i));
      continue;
    }

    final candidate = _MutableEpisodeCandidate(
      item: item,
      season: meta?.seasonNo ?? marker?.season,
      episode: meta?.episodeNo ?? marker?.episode,
      groupKey: groupKey,
      seriesTitle: candidateSeriesTitle ?? item.title,
      firstIndex: i,
      parentId: hasParent ? parentId : null,
      posterPath: meta?.posterPath ?? item.posterPath,
    );
    buckets.putIfAbsent(groupKey, () => <_MutableEpisodeCandidate>[]).add(candidate);
    if (seenGroups.add(groupKey)) {
      orderedTokens.add((isGroup: true, key: groupKey, index: i));
    }
  }

  final seriesGroups = <SeriesDownloadGroup>[];
  final standaloneItems = <FiraOfflineDownload>[];
  final orderedEntries = <UnifiedDownloadEntry>[];

  for (final token in orderedTokens) {
    if (!token.isGroup) {
      final item = standaloneMap[token.index]!;
      standaloneItems.add(item);
      orderedEntries.add(_entryForLibraryItem(item));
      continue;
    }

    final bucket = buckets[token.key]!;
    final shouldCollapse =
        bucket.length >= 2 ||
        (groupSingleEpisodeSeries && bucket.first.parentId != null);

    if (!shouldCollapse) {
      for (final c in bucket) {
        standaloneItems.add(c.item);
        orderedEntries.add(_entryForLibraryItem(c.item));
      }
      continue;
    }

    bucket.sort((a, b) {
      final sa = a.season ?? 9999;
      final sb = b.season ?? 9999;
      if (sa != sb) return sa.compareTo(sb);
      final ea = a.episode ?? 9999;
      final eb = b.episode ?? 9999;
      if (ea != eb) return ea.compareTo(eb);
      final titleCmp = a.item.title.toLowerCase().compareTo(
        b.item.title.toLowerCase(),
      );
      if (titleCmp != 0) return titleCmp;
      return a.item.itemId.compareTo(b.item.itemId);
    });

    var totalBytes = 0;
    var doneBytes = 0;
    var hasUnknownTotal = false;
    var activeCount = 0;
    var pausedCount = 0;
    var failedCount = 0;
    var completedCount = 0;
    var maxUpdatedAt = 0;
    String? poster;
    int? parentId;
    var displayTitle = bucket.first.seriesTitle;

    final sortedItems = <FiraOfflineDownload>[];
    for (final c in bucket) {
      final d = c.item;
      sortedItems.add(d);
    if (d.status == 'completed') {
      final effectiveTotal = d.bytesTotal > 0 ? d.bytesTotal : d.bytesDone;
      totalBytes += effectiveTotal;
      doneBytes += effectiveTotal;
      completedCount++;
    } else {
      if (d.bytesTotal > 0) {
        totalBytes += d.bytesTotal;
        doneBytes += d.bytesDone.clamp(0, d.bytesTotal);
      } else {
        hasUnknownTotal = true;
        if (d.bytesDone > 0) doneBytes += d.bytesDone;
      }
      if (d.isActive) { activeCount++; }
      else if (d.isPaused) { pausedCount++; }
      else if (d.status == 'failed' || d.status == 'cancelled') { failedCount++; }
    }
      if (d.updatedAt > maxUpdatedAt) maxUpdatedAt = d.updatedAt;
      poster ??= (c.posterPath?.trim().isNotEmpty ?? false)
          ? c.posterPath!.trim()
          : ((d.posterPath?.trim().isNotEmpty ?? false)
                ? d.posterPath!.trim()
                : null);
      parentId ??= c.parentId;
      if (c.seriesTitle.length > displayTitle.length && c.parentId != null) { displayTitle = c.seriesTitle; }
      else if (c.parentId != null && displayTitle == bucket.first.item.title) { displayTitle = c.seriesTitle; }
    }

    final group = SeriesDownloadGroup(
      groupKey: token.key,
      parentId: parentId,
      seriesTitle: displayTitle,
      posterPath: poster,
      episodes: List.unmodifiable(sortedItems),
      totalBytes: totalBytes,
      doneBytes: doneBytes,
      activeCount: activeCount,
      pausedCount: pausedCount,
      failedCount: failedCount,
      completedCount: completedCount,
      timestamp: maxUpdatedAt,
      hasUnknownTotal: hasUnknownTotal,
    );
    seriesGroups.add(group);
    orderedEntries.add(
      UnifiedDownloadEntry(
        title: group.seriesTitle,
        timestamp: group.timestamp,
        sizeBytes: group.totalBytes > 0 ? group.totalBytes : group.doneBytes,
        isActive: group.hasActive,
        isPaused: group.hasPaused,
        isFailed: group.hasFailed,
        isCompleted: group.isFullyCompleted,
        seriesGroup: group,
      ),
    );
  }

  return GroupedOfflineDownloads(
    seriesGroups: List.unmodifiable(seriesGroups),
    standaloneItems: List.unmodifiable(standaloneItems),
    orderedEntries: List.unmodifiable(orderedEntries),
  );
}

UnifiedDownloadEntry _entryForLibraryItem(FiraOfflineDownload d) =>
    UnifiedDownloadEntry(
      title: d.title,
      timestamp: d.updatedAt,
      sizeBytes: d.bytesTotal > 0 ? d.bytesTotal : d.bytesDone,
      isActive: d.isActive,
      isPaused: d.isPaused,
      isFailed: d.status == 'failed' || d.status == 'cancelled',
      isCompleted: d.status == 'completed',
      libraryItem: d,
    );

/// Builds filtered, grouped, and sorted queue entries across Library, Web
/// Sniffer, and `yt-download` sources.
List<UnifiedDownloadEntry> buildUnifiedDownloadEntries({
  required List<FiraOfflineDownload> libraryItems,
  required List<WebDownloadTask> webTasks,
  required List<FiraYtDownloadTask> ytTasks,
  required DownloadFilter filter,
  required DownloadSortMode sortMode,
  required String searchQuery,
  Map<int, OfflineSeriesMeta> seriesMeta = const {},
}) {
  final q = searchQuery.trim().toLowerCase();

  bool matchesFilter({
    required bool isActive,
    required bool isPaused,
    required bool isFailed,
    required bool isCompleted,
  }) => switch (filter) {
    DownloadFilter.all => true,
    DownloadFilter.active => isActive || isPaused,
    DownloadFilter.failed => isFailed,
    DownloadFilter.completed => isCompleted,
  };

  final filteredLib = libraryItems
      .where((d) {
        final okFilter = matchesFilter(
          isActive: d.isActive,
          isPaused: d.isPaused,
          isFailed: d.status == 'failed' || d.status == 'cancelled',
          isCompleted: d.status == 'completed',
        );
        if (!okFilter) return false;
        if (q.isEmpty) return true;
        final meta = seriesMeta[d.itemId];
        return d.title.toLowerCase().contains(q) ||
            (d.subtitle?.toLowerCase().contains(q) ?? false) ||
            (meta?.seriesTitle?.toLowerCase().contains(q) ?? false);
      })
      .toList(growable: false);

  final groupedLib = groupOfflineDownloadsBySeries(
    filteredLib,
    seriesMeta: seriesMeta,
  );

  final webEntries = <UnifiedDownloadEntry>[
    for (final w in webTasks)
      if (matchesFilter(
            isActive: w.isActive,
            isPaused: w.isPaused,
            isFailed: w.isFailed,
            isCompleted: w.isCompleted,
          ) &&
          (q.isEmpty || w.title.toLowerCase().contains(q)))
        UnifiedDownloadEntry(
          title: w.title,
          timestamp: w.updatedAtMs,
          sizeBytes: w.totalBytes > 0 ? w.totalBytes : w.bytesReceived,
          isActive: w.isActive,
          isPaused: w.isPaused,
          isFailed: w.isFailed,
          isCompleted: w.isCompleted,
          webTask: w,
        ),
  ];

  final ytEntries = <UnifiedDownloadEntry>[
    for (final y in ytTasks)
      if (matchesFilter(
            isActive: y.isActive,
            isPaused: false,
            isFailed: y.isFailed,
            isCompleted: y.isCompleted,
          ) &&
          (q.isEmpty || y.title.toLowerCase().contains(q)))
        UnifiedDownloadEntry(
          title: y.title,
          timestamp: y.updatedAt,
          sizeBytes: y.bytesTotal > 0 ? y.bytesTotal : y.bytesDone,
          isActive: y.isActive,
          isPaused: false,
          isFailed: y.isFailed,
          isCompleted: y.isCompleted,
          ytTask: y,
        ),
  ];

  final entries = <UnifiedDownloadEntry>[
    ...groupedLib.orderedEntries,
    ...webEntries,
    ...ytEntries,
  ];

  switch (sortMode) {
    case DownloadSortMode.default_:
      break;
    case DownloadSortMode.title:
      entries.sort(
        (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      );
    case DownloadSortMode.newest:
      entries.sort((a, b) => b.timestamp.compareTo(a.timestamp));
    case DownloadSortMode.largest:
      entries.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
  }
  return entries;
}

/// Collapsible Infuse-style card grouping episodes belonging to one series.
/// Defaults to **expanded** (`initiallyExpanded = true`) so inner episode
/// `Key('library_download_card_<id>')` widgets remain immediately discoverable.
class SeriesDownloadGroupCard extends StatefulWidget {
  const SeriesDownloadGroupCard({
    super.key,
    required this.group,
    required this.onPlay,
    required this.onPause,
    required this.onResume,
    required this.onCancel,
    required this.onRemove,
    this.initiallyExpanded = true,
    this.expanded,
    this.onToggleExpanded,
  });

  final SeriesDownloadGroup group;
  final void Function(FiraOfflineDownload item) onPlay;
  final void Function(FiraOfflineDownload item) onPause;
  final void Function(FiraOfflineDownload item) onResume;
  final void Function(FiraOfflineDownload item) onCancel;
  final void Function(FiraOfflineDownload item) onRemove;
  final bool initiallyExpanded;
  final bool? expanded;
  final VoidCallback? onToggleExpanded;

  @override
  State<SeriesDownloadGroupCard> createState() =>
      _SeriesDownloadGroupCardState();
}

class _SeriesDownloadGroupCardState extends State<SeriesDownloadGroupCard> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  Widget _buildPoster(BuildContext context) {
    final colors = context.firaColors;
    final raw = widget.group.posterPath?.trim() ?? '';
    final placeholder = Container(
      width: 44,
      height: 62,
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.control),
      ),
      child: Icon(Icons.tv_rounded, size: 22, color: colors.onSurfaceVariant),
    );
    if (raw.isEmpty) return placeholder;

    final isRemote = raw.startsWith('http://') || raw.startsWith('https://');
    final image = isRemote
        ? Image.network(
            raw,
            width: 44,
            height: 62,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          )
        : (File(raw).existsSync()
              ? Image.file(
                  File(raw),
                  width: 44,
                  height: 62,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => placeholder,
                )
              : placeholder);

    return ClipRRect(
      borderRadius: BorderRadius.circular(FiraRadius.control),
      child: image,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isExpanded = widget.expanded ?? _expanded;
    final locale = Localizations.maybeLocaleOf(context);
    final colors = context.firaColors;
    final group = widget.group;

    final badgeText = group.isFullyCompleted
        ? FiraLocaleText.resolve(
            locale,
            en: '${group.episodeCount} eps',
            zhHans: '${group.episodeCount} 集',
            zhHant: '${group.episodeCount} 集',
            ja: '${group.episodeCount} 話',
          )
        : '${group.completedCount}/${group.episodeCount}';
    final badgeTone = group.isFullyCompleted
        ? FiraMetaTagTone.success
        : (group.hasActive
              ? FiraMetaTagTone.accent
              : (group.hasFailed
                    ? FiraMetaTagTone.danger
                    : FiraMetaTagTone.neutral));

    final detailParts = <String>[
      (group.totalBytes > 0 && !group.hasUnknownTotal)
          ? '${formatDownloadBytes(group.doneBytes)} / ${formatDownloadBytes(group.totalBytes)}'
          : formatDownloadBytes(group.doneBytes),
      if (group.activeCount > 0)
        FiraLocaleText.resolve(
          locale,
          en: '${group.activeCount} downloading',
          zhHans: '${group.activeCount} 个下载中',
          zhHant: '${group.activeCount} 個下載中',
          ja: '${group.activeCount} 件ダウンロード中',
        ),
      if (group.pausedCount > 0)
        FiraLocaleText.resolve(
          locale,
          en: '${group.pausedCount} paused',
          zhHans: '${group.pausedCount} 个已暂停',
          zhHant: '${group.pausedCount} 個已暫停',
          ja: '${group.pausedCount} 件一時停止',
        ),
      if (group.failedCount > 0)
        FiraLocaleText.resolve(
          locale,
          en: '${group.failedCount} failed',
          zhHans: '${group.failedCount} 个失败',
          zhHant: '${group.failedCount} 個失敗',
          ja: '${group.failedCount} 件失敗',
        ),
    ];

    final progressColor = group.isFullyCompleted
        ? colors.success
        : (group.hasActive ? colors.accent : colors.onSurfaceVariant);

    return DecoratedBox(
      key: Key('series_download_group_${group.groupKey}'),
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        borderRadius: BorderRadius.circular(FiraRadius.card),
        border: Border.all(color: colors.outline.withValues(alpha: 0.65)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: isExpanded,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: Key('series_download_group_toggle_${group.groupKey}'),
                borderRadius: BorderRadius.circular(FiraRadius.card),
                onTap: widget.onToggleExpanded ?? () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.all(FiraSpacing.md),
                  child: Row(
                    children: [
                      _buildPoster(context),
                      const SizedBox(width: FiraSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    group.seriesTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.titleMedium
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                  ),
                                ),
                                const SizedBox(width: FiraSpacing.xs),
                                FiraMetaTag(label: badgeText, tone: badgeTone),
                              ],
                            ),
                            const SizedBox(height: FiraSpacing.xs),
                            Text(
                              detailParts.join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                            const SizedBox(height: FiraSpacing.xs),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(FiraRadius.pill),
                              child: LinearProgressIndicator(
                                value: (group.hasActive && group.hasUnknownTotal)
                                    ? null
                                    : group.progress,
                                minHeight: 4,
                                color: progressColor,
                                backgroundColor: colors.surfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      Icon(
                        isExpanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                        color: colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (isExpanded) ...[
            Divider(
              height: 1,
              thickness: 1,
              color: colors.outline.withValues(alpha: 0.4),
            ),
            Padding(
              padding: const EdgeInsets.all(FiraSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < group.episodes.length; i++) ...[
                    if (i > 0) const SizedBox(height: FiraSpacing.xs),
                    DownloadQueueItemCard(
                      item: group.episodes[i],
                      onPlay: () => widget.onPlay(group.episodes[i]),
                      onPause: () => widget.onPause(group.episodes[i]),
                      onResume: () => widget.onResume(group.episodes[i]),
                      onCancel: () => widget.onCancel(group.episodes[i]),
                      onRemove: () => widget.onRemove(group.episodes[i]),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Small localized section divider rendered between Library, Web Sniffer, and
/// `yt-download` groups when displaying default queue order.
class DownloadsSourceSectionHeader extends StatelessWidget {
  const DownloadsSourceSectionHeader({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
  });

  final IconData icon;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Padding(
      padding: const EdgeInsets.only(top: FiraSpacing.xs),
      child: Row(
        children: [
          Icon(icon, size: 15, color: colors.onSurfaceVariant),
          const SizedBox(width: FiraSpacing.xs),
          Expanded(
            child: Text(
              '$label ($count)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Wraps queue cards with source section headers (Library / Web Sniffer /
/// `yt-download`) when viewing default order across multiple sources.
List<Widget> buildDownloadsQueueRows({
  required List<UnifiedDownloadEntry> entries,
  required DownloadSortMode sortMode,
  required String libraryLabel,
  required String webSnifferLabel,
  required String ytDownloadLabel,
  required Widget Function(UnifiedDownloadEntry entry) buildCard,
}) {
  final libCount = entries
      .where((e) => e.seriesGroup != null || e.libraryItem != null)
      .length;
  final webCount = entries.where((e) => e.webTask != null).length;
  final ytCount = entries.where((e) => e.ytTask != null).length;
  final showSections =
      sortMode == DownloadSortMode.default_ && (webCount > 0 || ytCount > 0);
  if (!showSections) {
    return [for (final e in entries) buildCard(e)];
  }
  final rows = <Widget>[];
  String? currentSection;
  for (final entry in entries) {
    final section = entry.webTask != null
        ? 'web'
        : (entry.ytTask != null ? 'yt' : 'lib');
    if (section != currentSection) {
      currentSection = section;
      rows.add(switch (section) {
        'web' => DownloadsSourceSectionHeader(
          icon: Icons.radar_rounded,
          label: webSnifferLabel,
          count: webCount,
        ),
        'yt' => DownloadsSourceSectionHeader(
          icon: Icons.download_for_offline_outlined,
          label: ytDownloadLabel,
          count: ytCount,
        ),
        _ => DownloadsSourceSectionHeader(
          icon: Icons.video_library_rounded,
          label: libraryLabel,
          count: libCount,
        ),
      });
    }
    rows.add(buildCard(entry));
  }
  return rows;
}
