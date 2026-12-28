// Timestamped Video Bookmarks model, zero-FRB repository (`__fira_query__:bookmarks:*`),
// prev/next bookmark navigation helpers, and adaptive sheet UI (v0.4.2).

import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'video_player_hud.dart';

/// Zero-FRB `getSetting` query prefixes routed to Rust `fira-core/src/bookmarks.rs`.
const String kBookmarksListQueryPrefix = '__fira_query__:bookmarks:list:';
const String kBookmarksUpsertQueryPrefix = '__fira_query__:bookmarks:upsert:';
const String kBookmarksDeleteQueryPrefix = '__fira_query__:bookmarks:delete:';

/// Timestamped video bookmark persisted in SQLite (`video_bookmark`, Migration 16).
@immutable
class FiraVideoBookmark {
  const FiraVideoBookmark({
    required this.id,
    required this.itemUid,
    this.profileId = 0,
    required this.positionMs,
    this.label = '',
    this.note = '',
    this.createdAtMs = 0,
  });

  final int id;
  final String itemUid;
  final int profileId;
  final int positionMs;
  final String label;
  final String note;
  final int createdAtMs;

  Duration get position => Duration(milliseconds: positionMs < 0 ? 0 : positionMs);

  String get displayLabel {
    final trimmed = label.trim();
    return trimmed.isNotEmpty ? trimmed : formatPlayerDuration(position);
  }

  String get tooltipText {
    final time = formatPlayerDuration(position);
    final trimmed = label.trim();
    return trimmed.isNotEmpty ? '$time · $trimmed' : time;
  }

  FiraVideoBookmark copyWith({
    int? id,
    String? itemUid,
    int? profileId,
    int? positionMs,
    String? label,
    String? note,
    int? createdAtMs,
  }) => FiraVideoBookmark(
    id: id ?? this.id,
    itemUid: itemUid ?? this.itemUid,
    profileId: profileId ?? this.profileId,
    positionMs: positionMs ?? this.positionMs,
    label: label ?? this.label,
    note: note ?? this.note,
    createdAtMs: createdAtMs ?? this.createdAtMs,
  );

  factory FiraVideoBookmark.fromJson(Map<String, dynamic> json) {
    int readInt(dynamic v) {
      if (v is int) return v;
      if (v is num) return v.round();
      return int.tryParse(v?.toString() ?? '') ?? 0;
    }

    return FiraVideoBookmark(
      id: readInt(json['id']),
      itemUid: json['item_uid']?.toString() ?? '',
      profileId: readInt(json['profile_id']),
      positionMs: readInt(json['position_ms']),
      label: json['label']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
      createdAtMs: readInt(json['created_at_ms']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'item_uid': itemUid,
    'profile_id': profileId,
    'position_ms': positionMs,
    'label': label,
    'note': note,
    'created_at_ms': createdAtMs,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraVideoBookmark &&
          id == other.id &&
          itemUid == other.itemUid &&
          profileId == other.profileId &&
          positionMs == other.positionMs &&
          label == other.label &&
          note == other.note &&
          createdAtMs == other.createdAtMs;

  @override
  int get hashCode =>
      Object.hash(id, itemUid, profileId, positionMs, label, note, createdAtMs);
}

/// Finds the nearest bookmark strictly before `currentPosition - tolerance`.
FiraVideoBookmark? findPreviousBookmark(
  List<FiraVideoBookmark> bookmarks,
  Duration currentPosition, {
  Duration tolerance = const Duration(seconds: 2),
}) {
  if (bookmarks.isEmpty) return null;
  final cutoffMs = currentPosition.inMilliseconds - tolerance.inMilliseconds;
  FiraVideoBookmark? best;
  for (final bm in bookmarks) {
    if (bm.positionMs < cutoffMs) {
      if (best == null ||
          bm.positionMs > best.positionMs ||
          (bm.positionMs == best.positionMs && bm.id > best.id)) {
        best = bm;
      }
    }
  }
  return best;
}

/// Finds the nearest bookmark strictly after `currentPosition + tolerance`.
FiraVideoBookmark? findNextBookmark(
  List<FiraVideoBookmark> bookmarks,
  Duration currentPosition, {
  Duration tolerance = const Duration(milliseconds: 500),
}) {
  if (bookmarks.isEmpty) return null;
  final cutoffMs = currentPosition.inMilliseconds + tolerance.inMilliseconds;
  FiraVideoBookmark? best;
  for (final bm in bookmarks) {
    if (bm.positionMs > cutoffMs) {
      if (best == null ||
          bm.positionMs < best.positionMs ||
          (bm.positionMs == best.positionMs && bm.id < best.id)) {
        best = bm;
      }
    }
  }
  return best;
}

typedef BookmarkSettingQuery = Future<String?> Function(String key);

/// Video bookmark repository backed by `FiraCoreService.getSetting` using the
/// zero-FRB `__fira_query__:bookmarks:*` protocol, with graceful in-memory
/// fallback when the native Rust bridge is unavailable (e.g. widget tests).
class FiraBookmarkRepository {
  FiraBookmarkRepository({
    FiraCoreService? core,
    BookmarkSettingQuery? querySetting,
  }) : _querySetting = querySetting ?? core?.getSetting;

  final BookmarkSettingQuery? _querySetting;
  final Map<String, List<FiraVideoBookmark>> _memoryStore =
      <String, List<FiraVideoBookmark>>{};
  int _nextMemoryId = 1;

  String _bucketKey(String itemUid, int profileId) =>
      '$profileId::${itemUid.trim()}';

  List<FiraVideoBookmark> _sorted(Iterable<FiraVideoBookmark> items) {
    final list = items.toList()
      ..sort((a, b) {
        final cmp = a.positionMs.compareTo(b.positionMs);
        return cmp != 0 ? cmp : a.id.compareTo(b.id);
      });
    return list;
  }

  Future<String?> _tryQuery(String key) async {
    final query = _querySetting;
    if (query == null) return null;
    try {
      return await query(key);
    } catch (_) {
      return null;
    }
  }

  Future<List<FiraVideoBookmark>> listBookmarks({
    required String itemUid,
    int profileId = 0,
  }) async {
    final uid = itemUid.trim();
    if (uid.isEmpty) return const [];
    final payload = jsonEncode(<String, dynamic>{
      'item_uid': uid,
      'profile_id': profileId,
    });
    final raw = await _tryQuery('$kBookmarksListQueryPrefix$payload');
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final parsed = <FiraVideoBookmark>[];
          for (final entry in decoded) {
            if (entry is Map<String, dynamic>) {
              parsed.add(FiraVideoBookmark.fromJson(entry));
            } else if (entry is Map) {
              parsed.add(
                FiraVideoBookmark.fromJson(
                  entry.map((k, v) => MapEntry(k.toString(), v)),
                ),
              );
            }
          }
          final sorted = _sorted(parsed);
          _memoryStore[_bucketKey(uid, profileId)] = sorted;
          return List<FiraVideoBookmark>.unmodifiable(sorted);
        }
      } catch (_) {}
    }
    return List<FiraVideoBookmark>.unmodifiable(
      _sorted(_memoryStore[_bucketKey(uid, profileId)] ?? const []),
    );
  }

  Future<FiraVideoBookmark> upsertBookmark({
    int? id,
    required String itemUid,
    int profileId = 0,
    required Duration position,
    String label = '',
    String note = '',
  }) async {
    final uid = itemUid.trim();
    final posMs = position.inMilliseconds < 0 ? 0 : position.inMilliseconds;
    final cleanLabel = label.trim();
    final cleanNote = note.trim();
    final payload = jsonEncode(<String, dynamic>{
      'id': id,
      'item_uid': uid,
      'profile_id': profileId,
      'position_ms': posMs,
      'label': cleanLabel,
      'note': cleanNote,
    });
    final raw = await _tryQuery('$kBookmarksUpsertQueryPrefix$payload');
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final bm = FiraVideoBookmark.fromJson(
            decoded.map((k, v) => MapEntry(k.toString(), v)),
          );
          _upsertInMemory(bm);
          return bm;
        }
      } catch (_) {}
    }

    final key = _bucketKey(uid, profileId);
    final existing = List<FiraVideoBookmark>.from(_memoryStore[key] ?? const []);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    FiraVideoBookmark saved;
    if (id != null) {
      final idx = existing.indexWhere((b) => b.id == id);
      if (idx >= 0) {
        saved = existing[idx].copyWith(
          positionMs: posMs,
          label: cleanLabel,
          note: cleanNote,
        );
        existing[idx] = saved;
      } else {
        saved = FiraVideoBookmark(
          id: id,
          itemUid: uid,
          profileId: profileId,
          positionMs: posMs,
          label: cleanLabel,
          note: cleanNote,
          createdAtMs: nowMs,
        );
        existing.add(saved);
      }
    } else {
      saved = FiraVideoBookmark(
        id: _nextMemoryId++,
        itemUid: uid,
        profileId: profileId,
        positionMs: posMs,
        label: cleanLabel,
        note: cleanNote,
        createdAtMs: nowMs,
      );
      existing.add(saved);
    }
    _memoryStore[key] = _sorted(existing);
    return saved;
  }

  Future<bool> deleteBookmark({
    required int id,
    required String itemUid,
    int profileId = 0,
  }) async {
    final payload = jsonEncode(<String, dynamic>{'id': id});
    final raw = await _tryQuery('$kBookmarksDeleteQueryPrefix$payload');
    final key = _bucketKey(itemUid, profileId);
    final list = _memoryStore[key];
    var removedLocally = false;
    if (list != null) {
      final before = list.length;
      list.removeWhere((b) => b.id == id);
      removedLocally = list.length < before;
    }
    if (raw != null && raw.trim() == 'ok') {
      return true;
    }
    return removedLocally;
  }

  void _upsertInMemory(FiraVideoBookmark bm) {
    final key = _bucketKey(bm.itemUid, bm.profileId);
    final list = List<FiraVideoBookmark>.from(_memoryStore[key] ?? const []);
    final idx = list.indexWhere((b) => b.id == bm.id);
    if (idx >= 0) {
      list[idx] = bm;
    } else {
      list.add(bm);
    }
    _memoryStore[key] = _sorted(list);
  }
}

/// Interactive sheet displaying timestamped video bookmarks with add/edit/delete
/// and previous/next jump controls.
class PlayerBookmarksSheet extends StatefulWidget {
  const PlayerBookmarksSheet({
    super.key,
    required this.itemUid,
    this.profileId = 0,
    required this.currentPosition,
    required this.repository,
    this.initialBookmarks,
    required this.onJumpTo,
    this.onBookmarksChanged,
    this.closeOnJump = false,
  });

  final String itemUid;
  final int profileId;
  final Duration currentPosition;
  final FiraBookmarkRepository repository;
  final List<FiraVideoBookmark>? initialBookmarks;
  final ValueChanged<Duration> onJumpTo;
  final ValueChanged<List<FiraVideoBookmark>>? onBookmarksChanged;
  final bool closeOnJump;

  @override
  State<PlayerBookmarksSheet> createState() => _PlayerBookmarksSheetState();
}

class _PlayerBookmarksSheetState extends State<PlayerBookmarksSheet> {
  final TextEditingController _labelCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();
  List<FiraVideoBookmark> _bookmarks = const [];
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialBookmarks != null) {
      _bookmarks = List<FiraVideoBookmark>.from(widget.initialBookmarks!)
        ..sort((a, b) => a.positionMs.compareTo(b.positionMs));
      _loading = false;
    } else {
      _reload();
    }
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final items = await widget.repository.listBookmarks(
      itemUid: widget.itemUid,
      profileId: widget.profileId,
    );
    if (!mounted) return;
    setState(() {
      _bookmarks = items;
      _loading = false;
    });
    widget.onBookmarksChanged?.call(List<FiraVideoBookmark>.unmodifiable(items));
  }

  Future<void> _addCurrentBookmark() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.repository.upsertBookmark(
        itemUid: widget.itemUid,
        profileId: widget.profileId,
        position: widget.currentPosition,
        label: _labelCtrl.text,
        note: _noteCtrl.text,
      );
      _labelCtrl.clear();
      _noteCtrl.clear();
      await _reload();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _editBookmark(FiraVideoBookmark bm) async {
    final result = await showDialog<({String label, String note})>(
      context: context,
      builder: (_) => _BookmarkEditDialog(bookmark: bm),
    );
    if (result != null && mounted) {
      await widget.repository.upsertBookmark(
        id: bm.id,
        itemUid: bm.itemUid,
        profileId: bm.profileId,
        position: bm.position,
        label: result.label,
        note: result.note,
      );
      await _reload();
    }
  }

  Future<void> _deleteBookmark(FiraVideoBookmark bm) async {
    await widget.repository.deleteBookmark(
      id: bm.id,
      itemUid: bm.itemUid,
      profileId: bm.profileId,
    );
    await _reload();
  }

  void _jumpTo(Duration pos) {
    widget.onJumpTo(pos);
    if (widget.closeOnJump && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final prevBm = findPreviousBookmark(_bookmarks, widget.currentPosition);
    final nextBm = findNextBookmark(_bookmarks, widget.currentPosition);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.md,
          FiraSpacing.lg,
          FiraSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.bookmark_rounded,
                  color: colors.cinemaCyan,
                  size: 20,
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    zh
                        ? '视频书签 (${_bookmarks.length})'
                        : 'Video Bookmarks (${_bookmarks.length})',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('bookmark_jump_prev_button'),
                  tooltip: zh ? '上一个书签' : 'Previous Bookmark',
                  icon: const Icon(Icons.skip_previous_rounded, size: 20),
                  onPressed: prevBm == null ? null : () => _jumpTo(prevBm.position),
                ),
                IconButton(
                  key: const Key('bookmark_jump_next_button'),
                  tooltip: zh ? '下一个书签' : 'Next Bookmark',
                  icon: const Icon(Icons.skip_next_rounded, size: 20),
                  onPressed: nextBm == null ? null : () => _jumpTo(nextBm.position),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceVariant.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(FiraRadius.card),
                border: Border.all(color: colors.outline),
              ),
              child: Padding(
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: FiraSpacing.sm,
                            vertical: FiraSpacing.xs,
                          ),
                          decoration: BoxDecoration(
                            color: colors.cinemaCyan.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(FiraRadius.tag),
                          ),
                          child: Text(
                            formatPlayerDuration(widget.currentPosition),
                            style: textTheme.labelMedium?.copyWith(
                              color: colors.cinemaCyan,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        Expanded(
                          child: TextField(
                            key: const Key('bookmark_label_input'),
                            controller: _labelCtrl,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: zh ? '标签（可选，如 精彩打斗）' : 'Label (optional)',
                              border: InputBorder.none,
                            ),
                            onSubmitted: (_) => _addCurrentBookmark(),
                          ),
                        ),
                        FilledButton.icon(
                          key: const Key('bookmark_add_button'),
                          onPressed: _saving ? null : _addCurrentBookmark,
                          icon: const Icon(Icons.bookmark_add_rounded, size: 18),
                          label: Text(zh ? '添加' : 'Add'),
                        ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    TextField(
                      key: const Key('bookmark_note_input'),
                      controller: _noteCtrl,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: zh ? '备注（可选）' : 'Note (optional)',
                        border: InputBorder.none,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: FiraSpacing.md),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: FiraSpacing.xl),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_bookmarks.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xl),
                child: Center(
                  child: Text(
                    zh
                        ? '暂无书签，点击上方“添加”标记当前画面时间点'
                        : 'No bookmarks yet. Tap Add to save the current timestamp.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _bookmarks.length,
                  separatorBuilder: (_, _) => const SizedBox(height: FiraSpacing.xs),
                  itemBuilder: (context, index) {
                    final bm = _bookmarks[index];
                    return ListTile(
                      key: Key('bookmark_tile_${bm.id}'),
                      dense: true,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(FiraRadius.control),
                      ),
                      leading: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: FiraSpacing.sm,
                          vertical: FiraSpacing.xs,
                        ),
                        decoration: BoxDecoration(
                          color: colors.cinemaCyan.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(FiraRadius.tag),
                        ),
                        child: Text(
                          formatPlayerDuration(bm.position),
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.cinemaCyan,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      title: Text(
                        bm.displayLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: bm.note.trim().isNotEmpty
                          ? Text(
                              bm.note.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            )
                          : null,
                      onTap: () => _jumpTo(bm.position),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: Key('bookmark_edit_${bm.id}'),
                            tooltip: zh ? '编辑' : 'Edit',
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            onPressed: () => _editBookmark(bm),
                          ),
                          IconButton(
                            key: Key('bookmark_delete_${bm.id}'),
                            tooltip: zh ? '删除' : 'Delete',
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: colors.danger,
                            ),
                            onPressed: () => _deleteBookmark(bm),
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

class _BookmarkEditDialog extends StatefulWidget {
  const _BookmarkEditDialog({required this.bookmark});

  final FiraVideoBookmark bookmark;

  @override
  State<_BookmarkEditDialog> createState() => _BookmarkEditDialogState();
}

class _BookmarkEditDialogState extends State<_BookmarkEditDialog> {
  late final TextEditingController _labelCtrl;
  late final TextEditingController _noteCtrl;

  @override
  void initState() {
    super.initState();
    _labelCtrl = TextEditingController(text: widget.bookmark.label);
    _noteCtrl = TextEditingController(text: widget.bookmark.note);
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    return AlertDialog(
      title: Text(
        zh
            ? '编辑书签 (${formatPlayerDuration(widget.bookmark.position)})'
            : 'Edit Bookmark (${formatPlayerDuration(widget.bookmark.position)})',
      ),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('bookmark_edit_label_input'),
                controller: _labelCtrl,
                decoration: InputDecoration(
                  labelText: zh ? '书签名称' : 'Label',
                ),
                autofocus: true,
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                key: const Key('bookmark_edit_note_input'),
                controller: _noteCtrl,
                decoration: InputDecoration(
                  labelText: zh ? '备注（可选）' : 'Note (optional)',
                ),
                maxLines: 2,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton(
          key: const Key('bookmark_edit_save_button'),
          onPressed: () => Navigator.of(context).pop((
            label: _labelCtrl.text,
            note: _noteCtrl.text,
          )),
          child: Text(zh ? '保存' : 'Save'),
        ),
      ],
    );
  }
}

/// Presents the adaptive Video Bookmarks sheet (side sheet on desktop/wide,
/// bottom sheet on compact mobile viewports).
Future<void> showPlayerBookmarksSheet(
  BuildContext context, {
  required String itemUid,
  int profileId = 0,
  required Duration currentPosition,
  required FiraBookmarkRepository repository,
  List<FiraVideoBookmark>? initialBookmarks,
  required ValueChanged<Duration> onJumpTo,
  ValueChanged<List<FiraVideoBookmark>>? onBookmarksChanged,
  bool closeOnJump = false,
}) {
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (_) => Material(
      type: MaterialType.transparency,
      child: PlayerBookmarksSheet(
        itemUid: itemUid,
        profileId: profileId,
        currentPosition: currentPosition,
        repository: repository,
        initialBookmarks: initialBookmarks,
        onJumpTo: onJumpTo,
        onBookmarksChanged: onBookmarksChanged,
        closeOnJump: closeOnJump,
      ),
    ),
  );
}
