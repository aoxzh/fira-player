// F2: Global Video Bookmarks Hub Page & Zero-FRB Bridge.
//
// Lets users browse, search, filter, edit, delete, export (Markdown / JSON),
// and 1-tap jump into VideoPlayerPage at the exact bookmarked timestamp across
// the entire library — strictly scoped to the active family profile.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../player/player_bookmarks_sheet.dart';
import '../player/video_player_page.dart';
import '../sources/bluray_folder_opener.dart';

/// Zero-FRB query prefix for cross-library profile-scoped video bookmarks.
const String kFiraQueryBookmarksListAllPrefix =
    '__fira_query__:bookmarks:list_all:';

String _bmHubL10n(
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

/// Formats milliseconds into `HH:MM:SS` or `MM:SS`.
String formatBookmarkTimestampMs(int positionMs) {
  final totalSec = (positionMs / 1000).floor().clamp(0, 86400 * 10);
  final h = totalSec ~/ 3600;
  final m = (totalSec % 3600) ~/ 60;
  final s = totalSec % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '${two(h)}:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// Cross-library video bookmark paired with its joined media item metadata.
@immutable
class FiraGlobalVideoBookmark {
  const FiraGlobalVideoBookmark({
    required this.id,
    required this.itemUid,
    required this.profileId,
    required this.positionMs,
    this.label = '',
    this.note = '',
    this.createdAtMs = 0,
    this.itemId,
    required this.mediaTitle,
    this.mediaKind = 'other',
    this.year,
    this.posterPath,
    this.backdropPath,
    this.durationMs = 0,
    this.seasonNo,
    this.episodeNo,
    this.parentId,
  });

  final int id;
  final String itemUid;
  final int profileId;
  final int positionMs;
  final String label;
  final String note;
  final int createdAtMs;
  final int? itemId;
  final String mediaTitle;
  final String mediaKind;
  final int? year;
  final String? posterPath;
  final String? backdropPath;
  final int durationMs;
  final int? seasonNo;
  final int? episodeNo;
  final int? parentId;

  String get displayLabel =>
      label.trim().isNotEmpty ? label.trim() : formatBookmarkTimestampMs(positionMs);

  String? get episodeTag {
    if (seasonNo != null && episodeNo != null) {
      return 'S${seasonNo!.toString().padLeft(2, '0')}E${episodeNo!.toString().padLeft(2, '0')}';
    }
    if (episodeNo != null) {
      return 'EP $episodeNo';
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'item_uid': itemUid,
    'profile_id': profileId,
    'position_ms': positionMs,
    'timestamp': formatBookmarkTimestampMs(positionMs),
    'label': label,
    'note': note,
    'created_at_ms': createdAtMs,
    if (itemId != null) 'item_id': itemId,
    'media_title': mediaTitle,
    'media_kind': mediaKind,
    if (year != null) 'year': year,
    if (seasonNo != null) 'season_no': seasonNo,
    if (episodeNo != null) 'episode_no': episodeNo,
  };

  factory FiraGlobalVideoBookmark.fromJson(Map<String, dynamic> json) {
    int readInt(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    int? readOptInt(Object? v) =>
        v == null ? null : (v is num ? v.toInt() : int.tryParse('$v'));
    String? readOptStr(Object? v) {
      final s = v?.toString().trim();
      return (s == null || s.isEmpty) ? null : s;
    }

    return FiraGlobalVideoBookmark(
      id: readInt(json['id']),
      itemUid: (json['item_uid'] ?? '').toString(),
      profileId: readInt(json['profile_id']),
      positionMs: readInt(json['position_ms']),
      label: (json['label'] ?? '').toString(),
      note: (json['note'] ?? '').toString(),
      createdAtMs: readInt(json['created_at_ms']),
      itemId: readOptInt(json['item_id']),
      mediaTitle: (json['media_title'] ?? json['item_uid'] ?? '').toString(),
      mediaKind: (json['media_kind'] ?? 'other').toString(),
      year: readOptInt(json['year']),
      posterPath: readOptStr(json['poster_path']),
      backdropPath: readOptStr(json['backdrop_path']),
      durationMs: readInt(json['duration_ms']),
      seasonNo: readOptInt(json['season_no']),
      episodeNo: readOptInt(json['episode_no']),
      parentId: readOptInt(json['parent_id']),
    );
  }
}

/// Formats a list of global bookmarks into clean Markdown notes.
String formatBookmarksAsMarkdown(List<FiraGlobalVideoBookmark> bookmarks) {
  final buf = StringBuffer('# FirePlayer Video Bookmarks\n\n');
  for (final bm in bookmarks) {
    final ts = formatBookmarkTimestampMs(bm.positionMs);
    final ep = bm.episodeTag != null ? ' ${bm.episodeTag}' : '';
    final yr = bm.year != null ? ' (${bm.year})' : '';
    buf.writeln('- **${bm.mediaTitle}$ep$yr** `@ $ts` — ${bm.displayLabel}');
    if (bm.note.trim().isNotEmpty) {
      buf.writeln('  > ${bm.note.trim()}');
    }
  }
  return buf.toString().trimRight();
}

/// Formats a list of global bookmarks into pretty JSON.
String formatBookmarksAsJson(List<FiraGlobalVideoBookmark> bookmarks) =>
    const JsonEncoder.withIndent('  ').convert([
      for (final bm in bookmarks) bm.toJson(),
    ]);

/// Zero-FRB bridge extension for global profile-scoped bookmarks.
extension FiraBookmarksHubBridgeExt on FiraCoreService {
  Future<List<FiraGlobalVideoBookmark>> listAllVideoBookmarks({
    int? profileId,
    String? query,
    String? kind,
    int limit = 200,
    bool includeLegacyZero = true,
  }) async {
    final payload = <String, Object?>{
      if (profileId != null && profileId > 0) 'profile_id': profileId,
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      if (kind != null && kind.trim().isNotEmpty && kind != 'all')
        'kind': kind.trim(),
      'limit': limit,
      'include_legacy_zero': includeLegacyZero,
    };
    final raw = await getSetting(
      '$kFiraQueryBookmarksListAllPrefix${jsonEncode(payload)}',
    );
    if (raw == null || raw.trim().isEmpty) return const [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [
      for (final entry in decoded)
        if (entry is Map)
          FiraGlobalVideoBookmark.fromJson(Map<String, dynamic>.from(entry)),
    ];
  }
}

typedef GlobalBookmarksFilter = ({String query, String kind});

final globalVideoBookmarksProvider = FutureProvider.family<
  List<FiraGlobalVideoBookmark>,
  GlobalBookmarksFilter
>((ref, filter) async {
  ref.watch(libraryRefreshTickProvider);
  final active = await ref.watch(activeFamilyProfileProvider.future);
  return ref
      .read(firaCoreProvider)
      .listAllVideoBookmarks(
        profileId: active.id,
        query: filter.query,
        kind: filter.kind,
        includeLegacyZero: active.isOwner,
      );
});

/// Global Video Bookmarks Hub Page (F2).
class BookmarksHubPage extends ConsumerStatefulWidget {
  const BookmarksHubPage({
    super.key,
    @visibleForTesting this.initialBookmarks,
    @visibleForTesting this.onJumpBookmarkForTest,
    @visibleForTesting this.onWriteClipboardForTest,
  });

  @visibleForTesting
  final List<FiraGlobalVideoBookmark>? initialBookmarks;
  @visibleForTesting
  final ValueChanged<FiraGlobalVideoBookmark>? onJumpBookmarkForTest;
  @visibleForTesting
  final Future<void> Function(String text)? onWriteClipboardForTest;

  @override
  ConsumerState<BookmarksHubPage> createState() => _BookmarksHubPageState();
}

class _BookmarksHubPageState extends ConsumerState<BookmarksHubPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  String _kind = 'all';
  List<FiraGlobalVideoBookmark>? _localBookmarks;
  bool _launching = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialBookmarks != null) {
      _localBookmarks = List<FiraGlobalVideoBookmark>.of(
        widget.initialBookmarks!,
      );
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _jumpToBookmark(FiraGlobalVideoBookmark bm) async {
    if (widget.onJumpBookmarkForTest != null) {
      widget.onJumpBookmarkForTest!(bm);
      return;
    }
    if (_launching) return;
    final locale = Localizations.localeOf(context);
    if (bm.itemId == null || bm.itemId! <= 0) {
      _snack(
        _bmHubL10n(
          locale,
          en: 'This bookmark is not linked to an indexed library item.',
          zhHans: '该书签未关联已入库的媒体条目。',
          zhHant: '此書籤未關聯已入庫的媒體項目。',
          ja: 'このブックマークはライブラリ項目に紐づいていません。',
        ),
      );
      return;
    }
    setState(() => _launching = true);
    try {
      final core = ref.read(firaCoreProvider);
      final target = await core.resolvePlayback(bm.itemId!);
      if (!mounted) return;
      if (target == null) {
        _snack(AppLocalizations.of(context).mediaPlaybackUnavailable);
        return;
      }
      final activeProfileId =
          ref.read(activeFamilyProfileProvider).asData?.value.id ??
          bm.profileId;
      final jumpTarget = target.copyWith(
        resumePositionMs: bm.positionMs,
        profileId: target.profileId ?? activeProfileId,
      );
      if (await tryOpenLocalOpticalDiscForTarget(
        context,
        target: jumpTarget,
        ref: ref,
        mediaItemId: bm.itemId!,
      )) {
        return;
      }
      if (!mounted) return;
      await Navigator.of(context).push(
        FiraCinemaPageRoute<void>(
          builder: (_) => VideoPlayerPage(target: jumpTarget),
        ),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  Future<void> _editBookmark(FiraGlobalVideoBookmark bm) async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _EditBookmarkDialog(
        initialLabel: bm.label,
        initialNote: bm.note,
      ),
    );
    if (result == null || !mounted) return;

    if (_localBookmarks != null) {
      setState(() {
        _localBookmarks = [
          for (final item in _localBookmarks!)
            if (item.id == bm.id)
              FiraGlobalVideoBookmark(
                id: item.id,
                itemUid: item.itemUid,
                profileId: item.profileId,
                positionMs: item.positionMs,
                label: result.$1,
                note: result.$2,
                createdAtMs: item.createdAtMs,
                itemId: item.itemId,
                mediaTitle: item.mediaTitle,
                mediaKind: item.mediaKind,
                year: item.year,
                posterPath: item.posterPath,
                backdropPath: item.backdropPath,
                durationMs: item.durationMs,
                seasonNo: item.seasonNo,
                episodeNo: item.episodeNo,
                parentId: item.parentId,
              )
            else
              item,
        ];
      });
      return;
    }

    try {
      final repo = FiraBookmarkRepository(core: ref.read(firaCoreProvider));
      await repo.upsertBookmark(
        id: bm.id,
        itemUid: bm.itemUid,
        profileId: bm.profileId,
        position: Duration(milliseconds: bm.positionMs),
        label: result.$1,
        note: result.$2,
      );
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _deleteBookmark(FiraGlobalVideoBookmark bm) async {
    final locale = Localizations.localeOf(context);
    if (_localBookmarks != null) {
      setState(() {
        _localBookmarks = _localBookmarks!
            .where((item) => item.id != bm.id)
            .toList();
      });
      _snack(
        _bmHubL10n(
          locale,
          en: 'Bookmark deleted',
          zhHans: '已删除书签',
          zhHant: '已刪除書籤',
          ja: 'ブックマークを削除しました',
        ),
      );
      return;
    }
    try {
      final repo = FiraBookmarkRepository(core: ref.read(firaCoreProvider));
      await repo.deleteBookmark(
        id: bm.id,
        itemUid: bm.itemUid,
        profileId: bm.profileId,
      );
      ref.read(libraryRefreshTickProvider.notifier).bump();
      _snack(
        _bmHubL10n(
          locale,
          en: 'Bookmark deleted',
          zhHans: '已删除书签',
          zhHant: '已刪除書籤',
          ja: 'ブックマークを削除しました',
        ),
      );
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _export(
    List<FiraGlobalVideoBookmark> items, {
    required bool asJson,
  }) async {
    final locale = Localizations.localeOf(context);
    final text = asJson
        ? formatBookmarksAsJson(items)
        : formatBookmarksAsMarkdown(items);
    if (widget.onWriteClipboardForTest != null) {
      await widget.onWriteClipboardForTest!(text);
    } else {
      await Clipboard.setData(ClipboardData(text: text));
    }
    _snack(
      asJson
          ? _bmHubL10n(
              locale,
              en: 'Copied ${items.length} bookmarks as JSON',
              zhHans: '已复制 ${items.length} 条书签（JSON）',
              zhHant: '已複製 ${items.length} 筆書籤（JSON）',
              ja: '${items.length} 件のブックマークを JSON としてコピーしました',
            )
          : _bmHubL10n(
              locale,
              en: 'Copied ${items.length} bookmarks as Markdown',
              zhHans: '已复制 ${items.length} 条书签（Markdown）',
              zhHant: '已複製 ${items.length} 筆書籤（Markdown）',
              ja: '${items.length} 件のブックマークを Markdown としてコピーしました',
            ),
    );
  }

  List<FiraGlobalVideoBookmark> _filterLocal(
    List<FiraGlobalVideoBookmark> source,
  ) {
    final needle = _query.trim().toLowerCase();
    return source.where((bm) {
      if (_kind == 'movie' && bm.mediaKind != 'movie') return false;
      if (_kind == 'series' &&
          bm.mediaKind != 'series' &&
          bm.mediaKind != 'episode') {
        return false;
      }
      if (needle.isEmpty) return true;
      final hay =
          '${bm.label} ${bm.note} ${bm.mediaTitle}'.toLowerCase();
      return hay.contains(needle);
    }).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final canPop = Navigator.of(context).canPop();
    final bottomPad = MediaQuery.paddingOf(context).bottom + FiraSpacing.xl;

    final AsyncValue<List<FiraGlobalVideoBookmark>> bookmarksAsync =
        _localBookmarks != null
        ? AsyncValue.data(_filterLocal(_localBookmarks!))
        : ref.watch(
            globalVideoBookmarksProvider((query: _query, kind: _kind)),
          );
    final visibleList =
        bookmarksAsync.asData?.value ?? const <FiraGlobalVideoBookmark>[];

    return Scaffold(
      key: const Key('bookmarks_hub_page'),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FiraPageHeader(
              leading: canPop
                  ? IconButton(
                      key: const Key('bookmarks_hub_back_btn'),
                      tooltip: l10n.playerBack,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                    )
                  : null,
              title: _bmHubL10n(
                locale,
                en: 'Video Bookmarks',
                zhHans: '视频书签中心',
                zhHant: '影片書籤中心',
                ja: '動画ブックマーク',
              ),
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.sm,
              ),
              actions: [
                PopupMenuButton<String>(
                  key: const Key('bookmarks_hub_export_btn'),
                  enabled: visibleList.isNotEmpty,
                  tooltip: _bmHubL10n(
                    locale,
                    en: 'Export Bookmarks',
                    zhHans: '导出书签',
                    zhHant: '匯出書籤',
                    ja: 'ブックマークをエクスポート',
                  ),
                  onSelected: (v) =>
                      unawaited(_export(visibleList, asJson: v == 'json')),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'markdown',
                      child: Text(
                        _bmHubL10n(
                          locale,
                          en: 'Copy as Markdown',
                          zhHans: '复制为 Markdown',
                          zhHant: '複製為 Markdown',
                          ja: 'Markdown としてコピー',
                        ),
                      ),
                    ),
                    PopupMenuItem(
                      value: 'json',
                      child: Text(
                        _bmHubL10n(
                          locale,
                          en: 'Copy as JSON',
                          zhHans: '复制为 JSON',
                          zhHant: '複製為 JSON',
                          ja: 'JSON としてコピー',
                        ),
                      ),
                    ),
                  ],
                  icon: const Icon(Icons.ios_share_rounded),
                ),
                if (_localBookmarks == null)
                  IconButton(
                    key: const Key('bookmarks_hub_refresh_btn'),
                    tooltip: l10n.connectRefresh,
                    onPressed: () =>
                        ref.read(libraryRefreshTickProvider.notifier).bump(),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
              ],
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                0,
                gutter,
                FiraSpacing.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    key: const Key('bookmarks_hub_search_field'),
                    controller: _searchCtrl,
                    onChanged: (v) => setState(() => _query = v.trim()),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: _bmHubL10n(
                        locale,
                        en: 'Search bookmarks by title, label, or note...',
                        zhHans: '搜索影片标题、书签标签或备注…',
                        zhHant: '搜尋影片標題、書籤標籤或備註…',
                        ja: 'タイトル・ラベル・メモでブックマークを検索…',
                      ),
                      isDense: true,
                      border: const OutlineInputBorder(),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                              icon: const Icon(Icons.clear_rounded, size: 18),
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  Wrap(
                    spacing: FiraSpacing.xs,
                    children: [
                      ChoiceChip(
                        key: const Key('bookmarks_filter_all'),
                        label: Text(l10n.libraryAll),
                        selected: _kind == 'all',
                        onSelected: (_) => setState(() => _kind = 'all'),
                      ),
                      ChoiceChip(
                        key: const Key('bookmarks_filter_movie'),
                        label: Text(l10n.statsMovies),
                        selected: _kind == 'movie',
                        onSelected: (_) => setState(() => _kind = 'movie'),
                      ),
                      ChoiceChip(
                        key: const Key('bookmarks_filter_series'),
                        label: Text(l10n.statsSeries),
                        selected: _kind == 'series',
                        onSelected: (_) => setState(() => _kind = 'series'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: bookmarksAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => FiraEmptyState(
                  pose: FiraMascotPose.shocked,
                  title: _bmHubL10n(
                    locale,
                    en: 'Could not load bookmarks',
                    zhHans: '无法加载视频书签',
                    zhHant: '無法載入影片書籤',
                    ja: 'ブックマークを読み込めませんでした',
                  ),
                  body: '$e',
                ),
                data: (items) {
                  if (items.isEmpty) {
                    return FiraEmptyState(
                      key: const Key('bookmarks_hub_empty'),
                      pose: FiraMascotPose.sleeping,
                      mascotSize: 112,
                      title: _bmHubL10n(
                        locale,
                        en: 'No saved scenes yet',
                        zhHans: '暂无保存的视频书签',
                        zhHant: '尚無儲存的影片書籤',
                        ja: '保存されたブックマークはありません',
                      ),
                      body: _bmHubL10n(
                        locale,
                        en: 'Tap the Bookmark button during playback to save timestamps and notes.',
                        zhHans: '播放影片时点击书签按钮即可记录精彩瞬间与时间戳笔记。',
                        zhHant: '播放影片時點擊書籤按鈕即可記錄精彩瞬間與時間戳筆記。',
                        ja: '再生中にブックマークボタンを押すと、タイムスタンプとメモを保存できます。',
                      ),
                    );
                  }
                  return ListView.separated(
                    key: const Key('bookmarks_hub_list'),
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      FiraSpacing.xs,
                      gutter,
                      bottomPad,
                    ),
                    itemCount: items.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: FiraSpacing.sm),
                    itemBuilder: (_, idx) {
                      final bm = items[idx];
                      final hasPoster =
                          bm.posterPath != null &&
                          bm.posterPath!.trim().isNotEmpty;
                      return FiraSurfaceCard(
                        padding: EdgeInsets.zero,
                        child: Material(
                          type: MaterialType.transparency,
                          borderRadius: BorderRadius.circular(FiraRadius.card),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            key: Key('bookmark_hub_row_${bm.id}'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.md,
                              vertical: FiraSpacing.xs,
                            ),
                            leading: ClipRRect(
                              borderRadius: BorderRadius.circular(
                                FiraRadius.control,
                              ),
                              child: SizedBox(
                                width: 44,
                                height: 62,
                                child: hasPoster
                                    ? Image.file(
                                        File(bm.posterPath!),
                                        fit: BoxFit.cover,
                                        cacheWidth: 160,
                                        errorBuilder: (_, _, _) =>
                                            _posterFallback(colors),
                                      )
                                    : _posterFallback(colors),
                              ),
                            ),
                            title: Wrap(
                              spacing: FiraSpacing.xs,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                FiraMetaTag(
                                  label: formatBookmarkTimestampMs(
                                    bm.positionMs,
                                  ),
                                  tone: FiraMetaTagTone.accent,
                                ),
                                Text(
                                  bm.displayLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 2),
                                Text(
                                  [
                                    bm.mediaTitle,
                                    if (bm.episodeTag != null) bm.episodeTag!,
                                    if (bm.year != null) '${bm.year}',
                                  ].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: colors.onSurfaceVariant),
                                ),
                                if (bm.note.trim().isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    bm.note.trim(),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(color: colors.onSurface),
                                  ),
                                ],
                              ],
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  key: Key('bookmark_hub_edit_${bm.id}'),
                                  tooltip: _bmHubL10n(
                                    locale,
                                    en: 'Edit',
                                    zhHans: '编辑',
                                    zhHant: '編輯',
                                    ja: '編集',
                                  ),
                                  onPressed: () => unawaited(_editBookmark(bm)),
                                  icon: const Icon(Icons.edit_outlined, size: 19),
                                ),
                                IconButton(
                                  key: Key('bookmark_hub_delete_${bm.id}'),
                                  tooltip: l10n.connectForget,
                                  onPressed: () => unawaited(_deleteBookmark(bm)),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    size: 19,
                                  ),
                                ),
                              ],
                            ),
                            onTap: () => unawaited(_jumpToBookmark(bm)),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _posterFallback(FiraColors colors) => ColoredBox(
    color: colors.surfaceVariant,
    child: Center(
      child: Icon(
        Icons.bookmark_rounded,
        color: colors.onSurfaceVariant,
        size: 20,
      ),
    ),
  );
}

class _EditBookmarkDialog extends StatefulWidget {
  const _EditBookmarkDialog({required this.initialLabel, required this.initialNote});
  final String initialLabel, initialNote;
  @override
  State<_EditBookmarkDialog> createState() => _EditBookmarkDialogState();
}

class _EditBookmarkDialogState extends State<_EditBookmarkDialog> {
  late final TextEditingController _labelCtrl;
  late final TextEditingController _noteCtrl;
  @override
  void initState() {
    super.initState();
    _labelCtrl = TextEditingController(text: widget.initialLabel);
    _noteCtrl = TextEditingController(text: widget.initialNote);
  }
  @override
  void dispose() {
    _labelCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    return AlertDialog(
      key: const Key('bookmark_hub_edit_dialog'),
      title: Text(_bmHubL10n(locale, en: 'Edit Bookmark', zhHans: '编辑视频书签', zhHant: '編輯影片書籤', ja: 'ブックマークを編集')),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('bookmark_hub_label_field'),
              controller: _labelCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: _bmHubL10n(locale, en: 'Label', zhHans: '标签', zhHant: '標籤', ja: 'ラベル'),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              key: const Key('bookmark_hub_note_field'),
              controller: _noteCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: _bmHubL10n(locale, en: 'Note', zhHans: '备注', zhHant: '備註', ja: 'メモ'),
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(AppLocalizations.of(context).connectCancel)),
        FilledButton(
          key: const Key('bookmark_hub_save_btn'),
          onPressed: () => Navigator.of(context).pop((_labelCtrl.text.trim(), _noteCtrl.text.trim())),
          child: Text(AppLocalizations.of(context).connectSave),
        ),
      ],
    );
  }
}
