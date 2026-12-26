// Cross-source Continue Watching deduplication & version/copy picker (GAP-03, Plezy parity).
//
// Aggregates Continue Watching items that represent the same movie or episode across
// multiple sources (e.g. local NAS SMB + Jellyfin/Emby), keeping the most-recently-played
// copy at the front while attaching alternative copies for one-tap version/source switching.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

/// Deduplicated Continue Watching entry aggregating one or more source copies.
@immutable
class DeduplicatedContinueWatchingEntry {
  const DeduplicatedContinueWatchingEntry({
    required this.primary,
    required this.copies,
    required this.dedupKey,
  });

  /// Most-recently-played copy (first occurrence from Continue Watching feed).
  final FiraMediaItem primary;

  /// All distinct copies sharing the same identity (`copies.first == primary`).
  final List<FiraMediaItem> copies;

  /// Canonical deduplication key used to group these copies.
  final String dedupKey;

  int get copyCount => copies.length;
  bool get hasMultipleCopies => copies.length > 1;
}

final RegExp _tmdbUidPattern = RegExp(
  r'(?:^|[:/|_.-])tmdb[:=_-]?(\d+)(?:$|[^0-9])',
  caseSensitive: false,
);

final RegExp _imdbUidPattern = RegExp(
  r'(?:^|[:/|_.-])(tt\d{6,10})(?:$|[^0-9])',
  caseSensitive: false,
);

final RegExp _nonAlnumPattern = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Extracts a TMDB numeric ID encoded in a media item's `uid` (if present).
String? extractTmdbIdFromUid(String uid) {
  final m = _tmdbUidPattern.firstMatch(uid.trim());
  return m?.group(1);
}

/// Extracts an IMDb ID (`tt...`) encoded in a media item's `uid` (if present).
String? extractImdbIdFromUid(String uid) {
  final m = _imdbUidPattern.firstMatch(uid.trim());
  return m?.group(1)?.toLowerCase();
}

/// Normalizes a media title for cross-source deduplication (case/punctuation insensitive).
String normalizeContinueWatchingTitle(String raw) {
  return raw
      .trim()
      .toLowerCase()
      .replaceAll(_nonAlnumPattern, ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Computes the canonical deduplication key for a [FiraMediaItem].
///
/// Priority:
/// 1. Explicit `tmdbId` (from [tmdbIdOverride] or encoded in `item.uid`) + episode coordinates.
/// 2. Explicit IMDb ID encoded in `item.uid` + episode coordinates.
/// 3. Normalized `(kind, title, year, seasonNo, episodeNo)`.
String buildContinueWatchingDedupKey(
  FiraMediaItem item, {
  String? tmdbIdOverride,
}) {
  final isEpisode =
      item.kind == 'episode' || item.seasonNo != null || item.episodeNo != null;
  final epCoord = isEpisode
      ? ':s${item.seasonNo ?? 0}e${item.episodeNo ?? 0}'
      : '';
  final tmdb = (tmdbIdOverride?.trim().isNotEmpty ?? false)
      ? tmdbIdOverride!.trim()
      : extractTmdbIdFromUid(item.uid);
  if (tmdb != null && tmdb.isNotEmpty) {
    final kindBucket = isEpisode ? 'ep' : item.kind.toLowerCase();
    return 'tmdb:$kindBucket:$tmdb$epCoord';
  }
  final imdb = extractImdbIdFromUid(item.uid);
  if (imdb != null && imdb.isNotEmpty) {
    final kindBucket = isEpisode ? 'ep' : item.kind.toLowerCase();
    return 'imdb:$kindBucket:$imdb$epCoord';
  }
  final normTitle = normalizeContinueWatchingTitle(item.title);
  final kindBucket = isEpisode ? 'episode' : item.kind.toLowerCase();
  return 'meta:$kindBucket|$normTitle|${item.year ?? ''}$epCoord';
}

/// Deduplicates a Continue Watching list (assumed ordered most-recently-played first)
/// across multiple sources/versions, preserving the front-most order of each logical title.
List<DeduplicatedContinueWatchingEntry> deduplicateContinueWatching(
  List<FiraMediaItem> items, {
  String? Function(FiraMediaItem item)? tmdbIdResolver,
}) {
  if (items.isEmpty) return const [];
  final order = <String>[];
  final grouped = <String, List<FiraMediaItem>>{};
  final seenItemIds = <int>{};
  final altTitleKeyToPrimaryKey = <String, String>{};

  for (final item in items) {
    if (item.id > 0 && !seenItemIds.add(item.id)) continue;

    final primaryKey = buildContinueWatchingDedupKey(
      item,
      tmdbIdOverride: tmdbIdResolver?.call(item),
    );
    final isEpisode =
        item.kind == 'episode' ||
        item.seasonNo != null ||
        item.episodeNo != null;
    final epCoord = isEpisode
        ? ':s${item.seasonNo ?? 0}e${item.episodeNo ?? 0}'
        : '';
    final kindBucket = isEpisode ? 'episode' : item.kind.toLowerCase();

    // Also link by originalTitle / title fallback so a TMDB-tagged copy and a
    // local untagged copy of the exact same title+year+episode merge cleanly.
    final titleKey =
        'meta:$kindBucket|${normalizeContinueWatchingTitle(item.title)}|${item.year ?? ''}$epCoord';
    final origKey =
        (item.originalTitle != null && item.originalTitle!.trim().isNotEmpty)
        ? 'meta:$kindBucket|${normalizeContinueWatchingTitle(item.originalTitle!)}|${item.year ?? ''}$epCoord'
        : null;

    String resolvedKey = primaryKey;
    if (grouped.containsKey(primaryKey)) {
      resolvedKey = primaryKey;
    } else if (altTitleKeyToPrimaryKey.containsKey(titleKey)) {
      resolvedKey = altTitleKeyToPrimaryKey[titleKey]!;
    } else if (origKey != null && altTitleKeyToPrimaryKey.containsKey(origKey)) {
      resolvedKey = altTitleKeyToPrimaryKey[origKey]!;
    } else {
      order.add(primaryKey);
      grouped[primaryKey] = <FiraMediaItem>[];
    }

    grouped[resolvedKey]!.add(item);
    altTitleKeyToPrimaryKey.putIfAbsent(titleKey, () => resolvedKey);
    if (origKey != null) {
      altTitleKeyToPrimaryKey.putIfAbsent(origKey, () => resolvedKey);
    }
  }

  return [
    for (final key in order)
      DeduplicatedContinueWatchingEntry(
        primary: grouped[key]!.first,
        copies: List<FiraMediaItem>.unmodifiable(grouped[key]!),
        dedupKey: key,
      ),
  ];
}

/// Infers a concise human-readable source badge from a media item's `uid`.
String inferMediaSourceLabel(FiraMediaItem item, Locale locale) {
  final lower = item.uid.toLowerCase();
  if (lower.startsWith('jellyfin') || lower.contains(':jellyfin:')) {
    return 'Jellyfin';
  }
  if (lower.startsWith('emby') || lower.contains(':emby:')) return 'Emby';
  if (lower.startsWith('plex') || lower.contains(':plex:')) return 'Plex';
  if (lower.startsWith('smb') || lower.contains(':smb:')) return 'SMB';
  if (lower.startsWith('webdav') || lower.contains(':webdav:')) return 'WebDAV';
  if (lower.startsWith('nfs') || lower.contains(':nfs:')) return 'NFS';
  if (lower.startsWith('sftp') || lower.contains(':sftp:')) return 'SFTP';
  if (lower.startsWith('openlist') || lower.startsWith('alist')) {
    return 'OpenList';
  }
  if (lower.startsWith('direct:') || lower.startsWith('local')) {
    return _localizedText(
      locale,
      en: 'Local',
      zhHans: '本地',
      zhHant: '本機',
      ja: 'ローカル',
    );
  }
  return _localizedText(
    locale,
    en: 'Library',
    zhHans: '片库',
    zhHant: '片庫',
    ja: 'ライブラリ',
  );
}

/// Localized compact label for the Continue Watching multi-copy pill (`2 copies`).
String formatContinueWatchingCopiesLabel(Locale locale, int count) {
  return _localizedText(
    locale,
    en: '$count copies',
    zhHans: '$count 个副本',
    zhHant: '$count 個副本',
    ja: '$count 件',
  );
}

String _localizedText(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) {
  return switch (locale.languageCode) {
    'ja' => ja,
    'zh' =>
      (locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK')
          ? zhHant
          : zhHans,
    _ => en,
  };
}

String _formatCopyProgress(FiraMediaItem item, Locale locale) {
  if (item.positionMs <= 0) {
    return _localizedText(
      locale,
      en: 'Not started',
      zhHans: '尚未开始',
      zhHant: '尚未開始',
      ja: '未視聴',
    );
  }
  final posMin = (item.positionMs / 60000).floor();
  if (item.durationMs > 0) {
    final pct = (item.progressFraction * 100).round();
    final durMin = (item.durationMs / 60000).floor();
    return '${posMin}m / ${durMin}m ($pct%)';
  }
  return '${posMin}m';
}

/// Adaptive sheet allowing users to pick which cross-source copy/version to resume,
/// play from the start, or remove from Continue Watching.
Future<void> showContinueWatchingCopiesSheet({
  required BuildContext context,
  required DeduplicatedContinueWatchingEntry entry,
  required ValueChanged<FiraMediaItem> onPlayCopy,
  required ValueChanged<FiraMediaItem> onOpenDetail,
  ValueChanged<FiraMediaItem>? onPlayCopyFromStart,
  Future<void> Function(FiraMediaItem copy)? onRemoveCopyFromContinueWatching,
  Future<void> Function(DeduplicatedContinueWatchingEntry entry)?
  onRemoveAllCopiesFromContinueWatching,
}) {
  final locale = Localizations.localeOf(context);
  final sheetTitle = _localizedText(
    locale,
    en: 'Choose Copy to Resume',
    zhHans: '选择要继续观看的副本',
    zhHant: '選擇要繼續觀看的副本',
    ja: '再生するコピーを選択',
  );
  final primaryTag = _localizedText(
    locale,
    en: 'Recent',
    zhHans: '最近播放',
    zhHant: '最近播放',
    ja: '最近',
  );
  final detailTooltip = _localizedText(
    locale,
    en: 'Details',
    zhHans: '查看详情',
    zhHant: '查看詳情',
    ja: '詳細',
  );
  final playFromStartTooltip = _localizedText(
    locale,
    en: 'Play from Start',
    zhHans: '从头播放',
    zhHant: '從頭播放',
    ja: '最初から再生',
  );
  final removeTooltip = _localizedText(
    locale,
    en: 'Remove from Continue Watching',
    zhHans: '从继续观看移除',
    zhHant: '從繼續觀看移除',
    ja: '視聴中から削除',
  );
  final removeAllLabel = _localizedText(
    locale,
    en: 'Remove All Copies from Continue Watching',
    zhHans: '将全部副本从继续观看移除',
    zhHant: '將全部副本從繼續觀看移除',
    ja: 'すべてのコピーを視聴中から削除',
  );

  return showFiraAdaptiveSheet<void>(
    context: context,
    title: '$sheetTitle · ${entry.primary.title}',
    builder: (ctx) {
      final colors = ctx.firaColors;
      final textTheme = Theme.of(ctx).textTheme;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.sm,
          FiraSpacing.lg,
          FiraSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < entry.copies.length; i++) ...[
              if (i > 0) const SizedBox(height: FiraSpacing.sm),
              Builder(
                builder: (_) {
                  final copy = entry.copies[i];
                  final sourceLabel = inferMediaSourceLabel(copy, locale);
                  final specs = <String>[
                    if (copy.resolutionBadge != null) copy.resolutionBadge!,
                    if (copy.hdrBadge != null) copy.hdrBadge!,
                    if (copy.videoCodec != null && copy.videoCodec!.isNotEmpty)
                      copy.videoCodec!.toUpperCase(),
                  ];
                  return FiraSurfaceCard(
                    key: Key('cw_copy_option_${copy.id}'),
                    selected: i == 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.md,
                      vertical: FiraSpacing.sm + 2,
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      onPlayCopy(copy);
                    },
                    child: Row(
                      children: [
                        Icon(
                          Icons.play_circle_outline_rounded,
                          size: 22,
                          color: i == 0
                              ? colors.accent
                              : colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: FiraSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      sourceLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  if (i == 0) ...[
                                    const SizedBox(width: FiraSpacing.xs),
                                    FiraMetaTag(
                                      label: primaryTag,
                                      tone: FiraMetaTagTone.accent,
                                    ),
                                  ],
                                  if (specs.isNotEmpty) ...[
                                    const SizedBox(width: FiraSpacing.xs),
                                    FiraMetaTag(label: specs.first),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                [
                                  if (specs.length > 1)
                                    specs.skip(1).join(' · '),
                                  _formatCopyProgress(copy, locale),
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (onPlayCopyFromStart != null)
                          IconButton(
                            key: Key('cw_copy_play_start_${copy.id}'),
                            tooltip: playFromStartTooltip,
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              onPlayCopyFromStart(copy);
                            },
                            icon: Icon(
                              Icons.replay_rounded,
                              size: 18,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        if (onRemoveCopyFromContinueWatching != null)
                          IconButton(
                            key: Key('cw_copy_remove_${copy.id}'),
                            tooltip: removeTooltip,
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              onRemoveCopyFromContinueWatching(copy);
                            },
                            icon: Icon(
                              Icons.playlist_remove_rounded,
                              size: 18,
                              color: colors.danger,
                            ),
                          ),
                        IconButton(
                          key: Key('cw_copy_detail_${copy.id}'),
                          tooltip: detailTooltip,
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            onOpenDetail(copy);
                          },
                          icon: Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
            if (onRemoveAllCopiesFromContinueWatching != null) ...[
              const SizedBox(height: FiraSpacing.md),
              OutlinedButton.icon(
                key: const Key('cw_remove_all_copies_btn'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.danger,
                  side: BorderSide(
                    color: colors.danger.withValues(alpha: 0.45),
                  ),
                ),
                onPressed: () {
                  Navigator.of(ctx).pop();
                  onRemoveAllCopiesFromContinueWatching(entry);
                },
                icon: const Icon(Icons.playlist_remove_rounded, size: 18),
                label: Text(removeAllLabel),
              ),
            ],
          ],
        ),
      );
    },
  );
}
