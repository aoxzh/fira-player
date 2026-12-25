// 自定义片单与智能片单页（含预设智能规则、LIB-09 拖拽排序与片单详情海报网格）。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import 'media_detail_page.dart';
import 'poster_card.dart';

/// SQLite setting key storing the persisted custom order of collections (LIB-09).
const String kCollectionsOrderSettingKey = 'collections.custom_order';

/// SQLite setting key prefix storing persisted item order inside a custom collection.
String collectionItemOrderSettingKey(int collectionId) =>
    'collections.item_order.$collectionId';

/// Applies a saved ID order to [items], preserving relative order of unseen items.
List<T> applySavedIdOrder<T>(
  List<T> items,
  List<int> savedOrder,
  int Function(T) idOf,
) {
  if (savedOrder.isEmpty || items.length < 2) return List<T>.of(items);
  final rank = <int, int>{};
  for (var i = 0; i < savedOrder.length; i++) {
    rank.putIfAbsent(savedOrder[i], () => i);
  }
  final indexed = items.indexed.toList();
  indexed.sort((a, b) {
    final ra = rank[idOf(a.$2)];
    final rb = rank[idOf(b.$2)];
    if (ra != null && rb != null) return ra.compareTo(rb);
    if (ra != null) return -1;
    if (rb != null) return 1;
    return a.$1.compareTo(b.$1);
  });
  return [for (final entry in indexed) entry.$2];
}

List<int> _decodeOrderIds(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return [
        for (final entry in decoded)
          if (entry is num) entry.toInt(),
      ];
    }
  } catch (_) {}
  return const [];
}

class CollectionsPage extends ConsumerStatefulWidget {
  const CollectionsPage({super.key});

  @override
  ConsumerState<CollectionsPage> createState() => _CollectionsPageState();
}

class _CollectionsPageState extends ConsumerState<CollectionsPage> {
  List<int> _savedOrder = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadSavedOrder());
  }

  Future<void> _loadSavedOrder() async {
    try {
      final raw = await ref
          .read(firaCoreProvider)
          .getSetting(kCollectionsOrderSettingKey);
      if (!mounted) return;
      final parsed = _decodeOrderIds(raw);
      if (parsed.isNotEmpty) {
        setState(() => _savedOrder = parsed);
      }
    } catch (_) {}
  }

  Future<void> _persistOrder(List<int> orderedIds) async {
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(kCollectionsOrderSettingKey, jsonEncode(orderedIds));
    } catch (_) {}
  }

  Future<void> _onReorderItem(
    List<FiraCollectionSummary> current,
    int oldIndex,
    int newIndex,
  ) async {
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= current.length ||
        newIndex < 0 ||
        newIndex >= current.length) {
      return;
    }
    final next = List<FiraCollectionSummary>.of(current);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    final orderedIds = [for (final c in next) c.id];
    setState(() => _savedOrder = orderedIds);
    unawaited(HapticFeedback.lightImpact());
    await _persistOrder(orderedIds);
    if (!mounted) return;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1400),
          content: Text(
            zh ? '已保存片单排序' : 'Collection order saved',
          ),
        ),
      );
  }

  Future<void> _createManual() async {
    final l10n = AppLocalizations.of(context);
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _ManualCollectionDialog(l10n: l10n),
    );
    if (result == null || !mounted) return;
    await ref
        .read(firaCoreProvider)
        .createCollection(
          name: result.$1,
          description: result.$2,
          isSmart: false,
        );
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  Future<void> _createSmart() async {
    final l10n = AppLocalizations.of(context);
    final result = await showDialog<(String, Map<String, Object?>)>(
      context: context,
      builder: (_) => _SmartCollectionDialog(l10n: l10n),
    );
    if (result == null || !mounted) return;
    await ref
        .read(firaCoreProvider)
        .createCollection(
          name: result.$1,
          description: '',
          isSmart: true,
          smartRulesJson: jsonEncode(result.$2),
        );
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  Future<void> _delete(FiraCollectionSummary col) async {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('collection_delete_confirm_dialog'),
        title: Text(zh ? '删除片单' : 'Delete Collection'),
        content: Text(
          zh
              ? '确定删除「${col.name}」吗？影片文件不会被删除。'
              : 'Delete "${col.name}"? Media files will not be deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.connectCancel),
          ),
          FilledButton(
            key: const Key('collection_delete_confirm_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: colors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.connectForget),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(firaCoreProvider).deleteCollection(col.id);
    if (_savedOrder.contains(col.id)) {
      final nextOrder = _savedOrder.where((id) => id != col.id).toList();
      if (mounted) setState(() => _savedOrder = nextOrder);
      await _persistOrder(nextOrder);
    }
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final compactActions = MediaQuery.sizeOf(context).width < 600;
    final colsAsync = ref.watch(collectionsProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.collectionsTitle),
        actions: compactActions
            ? [
                IconButton(
                  key: const Key('collections_compact_new_manual_btn'),
                  tooltip: l10n.collectionsNewManual,
                  onPressed: _createManual,
                  icon: const Icon(Icons.playlist_add_rounded),
                ),
                IconButton(
                  key: const Key('collections_compact_new_smart_btn'),
                  tooltip: l10n.collectionsNewSmart,
                  onPressed: _createSmart,
                  icon: const Icon(Icons.auto_awesome_rounded),
                ),
              ]
            : [
                TextButton.icon(
                  onPressed: _createManual,
                  icon: const Icon(Icons.playlist_add_rounded, size: 18),
                  label: Text(l10n.collectionsNewManual),
                ),
                TextButton.icon(
                  onPressed: _createSmart,
                  icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                  label: Text(l10n.collectionsNewSmart),
                ),
              ],
      ),
      body: colsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (rawCollections) {
          final collections = applySavedIdOrder(
            rawCollections,
            _savedOrder,
            (c) => c.id,
          );
          if (collections.isEmpty) {
            return FiraEmptyState(
              pose: FiraMascotPose.happy,
              title: l10n.collectionsEmpty,
              primaryAction: FilledButton.icon(
                onPressed: _createManual,
                icon: const Icon(Icons.playlist_add_rounded),
                label: Text(l10n.collectionsNewManual),
              ),
              secondaryAction: OutlinedButton.icon(
                onPressed: _createSmart,
                icon: const Icon(Icons.auto_awesome_rounded),
                label: Text(l10n.collectionsNewSmart),
              ),
            );
          }
          return Column(
            children: [
              if (collections.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    FiraSpacing.lg,
                    FiraSpacing.sm,
                    FiraSpacing.lg,
                    0,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.drag_indicator_rounded,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      Expanded(
                        child: Text(
                          zh ? '拖动右侧手柄可调整片单顺序' : 'Drag handles to reorder lists',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: ReorderableListView.builder(
                  key: const Key('collections_reorderable_list'),
                  padding: const EdgeInsets.all(FiraSpacing.lg),
                  buildDefaultDragHandles: false,
                  itemCount: collections.length,
                  onReorderItem: (oldIdx, newIdx) =>
                      unawaited(_onReorderItem(collections, oldIdx, newIdx)),
                  proxyDecorator: (child, index, animation) {
                    if (disableAnimations) return child;
                    return AnimatedBuilder(
                      animation: animation,
                      builder: (_, inner) {
                        final t = Curves.easeOutCubic.transform(
                          animation.value,
                        );
                        return Transform.scale(
                          scale: 1.0 + 0.02 * t,
                          child: Material(
                            color: Colors.transparent,
                            elevation: 8 * t,
                            shadowColor: FiraPalette.oledBackground.withValues(
                              alpha: 0.45,
                            ),
                            borderRadius: BorderRadius.circular(
                              FiraRadius.card,
                            ),
                            child: inner,
                          ),
                        );
                      },
                      child: child,
                    );
                  },
                  itemBuilder: (context, index) {
                    final col = collections[index];
                    return Padding(
                      key: ValueKey('collection_row_${col.id}'),
                      padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                      child: FiraSurfaceCard(
                        padding: EdgeInsets.zero,
                        child: Material(
                          type: MaterialType.transparency,
                          borderRadius: BorderRadius.circular(FiraRadius.card),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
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
                                height: 60,
                                child:
                                    (col.coverPosterPath != null &&
                                        col.coverPosterPath!.isNotEmpty)
                                    ? Image.file(
                                        File(col.coverPosterPath!),
                                        fit: BoxFit.cover,
                                        cacheWidth: 160,
                                        gaplessPlayback: true,
                                        filterQuality: FilterQuality.medium,
                                        errorBuilder: (_, _, _) => DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: colors.surfaceVariant,
                                          ),
                                          child: Icon(
                                            col.isSmart
                                                ? Icons.auto_awesome_rounded
                                                : Icons
                                                      .video_collection_rounded,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                      )
                                    : DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: colors.surfaceVariant,
                                        ),
                                        child: Icon(
                                          col.isSmart
                                              ? Icons.auto_awesome_rounded
                                              : Icons.video_collection_rounded,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                              ),
                            ),
                            title: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    col.name,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: FiraSpacing.sm),
                                if (col.isSmart)
                                  FiraMetaTag(
                                    label: l10n.collectionsSmartBadge,
                                  ),
                              ],
                            ),
                            subtitle: Text(
                              col.description.isEmpty
                                  ? '${col.itemCount}'
                                  : '${col.description} · ${col.itemCount}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: l10n.connectForget,
                                  onPressed: () => _delete(col),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                  ),
                                ),
                                ReorderableDragStartListener(
                                  key: Key('collection_drag_handle_${col.id}'),
                                  index: index,
                                  child: Padding(
                                    padding: const EdgeInsets.all(
                                      FiraSpacing.xs,
                                    ),
                                    child: Icon(
                                      Icons.drag_handle_rounded,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    CollectionDetailPage(collection: col),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class CollectionDetailPage extends ConsumerStatefulWidget {
  const CollectionDetailPage({super.key, required this.collection});

  final FiraCollectionSummary collection;

  @override
  ConsumerState<CollectionDetailPage> createState() =>
      _CollectionDetailPageState();
}

class _CollectionDetailPageState extends ConsumerState<CollectionDetailPage> {
  bool _reorderMode = false;
  List<int> _savedItemOrder = const [];

  @override
  void initState() {
    super.initState();
    if (!widget.collection.isSmart) {
      unawaited(_loadItemOrder());
    }
  }

  Future<void> _loadItemOrder() async {
    try {
      final raw = await ref
          .read(firaCoreProvider)
          .getSetting(collectionItemOrderSettingKey(widget.collection.id));
      if (!mounted) return;
      final parsed = _decodeOrderIds(raw);
      if (parsed.isNotEmpty) setState(() => _savedItemOrder = parsed);
    } catch (_) {}
  }

  Future<void> _reorderItems(
    List<FiraMediaItem> current,
    int oldIndex,
    int newIndex,
  ) async {
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= current.length ||
        newIndex < 0 ||
        newIndex >= current.length) {
      return;
    }
    final next = List<FiraMediaItem>.of(current);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    final orderedIds = [for (final item in next) item.id];
    setState(() => _savedItemOrder = orderedIds);
    unawaited(HapticFeedback.lightImpact());
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(
            collectionItemOrderSettingKey(widget.collection.id),
            jsonEncode(orderedIds),
          );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final collection = widget.collection;
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final itemsAsync = ref.watch(collectionItemsProvider(collection.id));
    final cols = switch (context.widthClass) {
      WindowWidthClass.compact => 2,
      WindowWidthClass.medium => 4,
      WindowWidthClass.expanded => 5,
      WindowWidthClass.large => 6,
      WindowWidthClass.extraLarge => 7,
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(collection.name),
        actions: [
          if (!collection.isSmart)
            TextButton.icon(
              key: const Key('collection_detail_reorder_toggle'),
              onPressed: () => setState(() => _reorderMode = !_reorderMode),
              icon: Icon(
                _reorderMode
                    ? Icons.grid_view_rounded
                    : Icons.reorder_rounded,
                size: 18,
              ),
              label: Text(
                _reorderMode
                    ? (zh ? '完成排序' : 'Done')
                    : (zh ? '排序' : 'Reorder'),
              ),
            ),
        ],
      ),
      body: itemsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (rawItems) {
          final items = collection.isSmart
              ? rawItems
              : applySavedIdOrder(rawItems, _savedItemOrder, (m) => m.id);
          if (items.isEmpty) {
            return Center(
              child: Text(
                l10n.collectionsEmpty,
                style: Theme.of(
                  context,
                ).textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
              ),
            );
          }
          return AnimatedSwitcher(
            duration: disableAnimations ? Duration.zero : FiraDurations.fast,
            switchInCurve: Curves.easeOutCubic,
            child: _reorderMode && !collection.isSmart
                ? ReorderableListView.builder(
                    key: const Key('collection_items_reorderable_list'),
                    padding: const EdgeInsets.all(FiraSpacing.lg),
                    buildDefaultDragHandles: false,
                    itemCount: items.length,
                    onReorderItem: (oldIdx, newIdx) =>
                        unawaited(_reorderItems(items, oldIdx, newIdx)),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return Padding(
                        key: ValueKey('collection_item_row_${item.id}'),
                        padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                        child: FiraSurfaceCard(
                          padding: EdgeInsets.zero,
                          child: Material(
                            type: MaterialType.transparency,
                            borderRadius: BorderRadius.circular(
                              FiraRadius.card,
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              title: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                [
                                  if (item.year != null) '${item.year}',
                                  if (item.resolutionBadge != null)
                                    item.resolutionBadge!,
                                  if (item.hdrBadge != null) item.hdrBadge!,
                                ].join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: ReorderableDragStartListener(
                                key: Key(
                                  'collection_item_drag_handle_${item.id}',
                                ),
                                index: index,
                                child: Padding(
                                  padding: const EdgeInsets.all(FiraSpacing.xs),
                                  child: Icon(
                                    Icons.drag_handle_rounded,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      MediaDetailPage(initialItem: item),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  )
                : GridView.builder(
                    key: const Key('collection_items_grid'),
                    padding: const EdgeInsets.all(FiraSpacing.lg),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisSpacing: FiraSpacing.md,
                      crossAxisSpacing: FiraSpacing.md,
                      childAspectRatio: 0.60,
                    ),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return Stack(
                        children: [
                          Positioned.fill(
                            child: PosterCard(
                              item: item,
                              onTap: () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      MediaDetailPage(initialItem: item),
                                ),
                              ),
                            ),
                          ),
                          if (!collection.isSmart)
                            Positioned(
                              top: 6,
                              right: 6,
                              child: Material(
                                color: FiraPalette.oledBackground.withValues(
                                  alpha: 0.58,
                                ),
                                shape: const CircleBorder(),
                                child: IconButton(
                                  tooltip: l10n.collectionsRemoveFromList,
                                  iconSize: 18,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 30,
                                    height: 30,
                                  ),
                                  onPressed: () async {
                                    await ref
                                        .read(firaCoreProvider)
                                        .removeFromCollection(
                                          collectionId: collection.id,
                                          itemId: item.id,
                                        );
                                    ref
                                        .read(
                                          libraryRefreshTickProvider.notifier,
                                        )
                                        .bump();
                                  },
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
          );
        },
      ),
    );
  }
}

class _ManualCollectionDialog extends StatefulWidget {
  const _ManualCollectionDialog({required this.l10n});

  final AppLocalizations l10n;

  @override
  State<_ManualCollectionDialog> createState() =>
      _ManualCollectionDialogState();
}

class _ManualCollectionDialogState extends State<_ManualCollectionDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _descCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return AlertDialog(
      title: Text(l10n.collectionsNewManual),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameCtrl,
              autofocus: true,
              decoration: InputDecoration(
                labelText: l10n.collectionsNameLabel,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              controller: _descCtrl,
              decoration: InputDecoration(
                labelText: l10n.collectionsDescLabel,
                border: const OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectCancel),
        ),
        FilledButton(
          onPressed: () {
            final name = _nameCtrl.text.trim();
            if (name.isEmpty) return;
            Navigator.of(context).pop((name, _descCtrl.text.trim()));
          },
          child: Text(l10n.connectSave),
        ),
      ],
    );
  }
}

class _SmartCollectionDialog extends StatefulWidget {
  const _SmartCollectionDialog({required this.l10n});

  final AppLocalizations l10n;

  @override
  State<_SmartCollectionDialog> createState() => _SmartCollectionDialogState();
}

class _SmartCollectionDialogState extends State<_SmartCollectionDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  bool _unwatchedOnly = false;
  bool _favoritesOnly = false;
  bool _hdrOnly = false;
  bool _only4k = false;
  double? _minRating;
  int? _recentDays;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _applyPreset({
    required String name,
    bool unwatched = false,
    bool hdr = false,
    bool only4k = false,
    double? rating,
    int? days,
  }) {
    setState(() {
      _nameCtrl.text = name;
      _unwatchedOnly = unwatched;
      _favoritesOnly = false;
      _hdrOnly = hdr;
      _only4k = only4k;
      _minRating = rating;
      _recentDays = days;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = widget.l10n;
    return AlertDialog(
      title: Text(l10n.collectionsNewSmart),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                children: [
                  ActionChip(
                    label: Text(l10n.collectionsPreset4kUnwatched),
                    onPressed: () => _applyPreset(
                      name: l10n.collectionsPreset4kUnwatched,
                      unwatched: true,
                      hdr: true,
                      only4k: true,
                    ),
                  ),
                  ActionChip(
                    label: Text(l10n.collectionsPresetTopRated),
                    onPressed: () => _applyPreset(
                      name: l10n.collectionsPresetTopRated,
                      rating: 8.0,
                    ),
                  ),
                  ActionChip(
                    label: Text(l10n.collectionsPresetRecent),
                    onPressed: () => _applyPreset(
                      name: l10n.collectionsPresetRecent,
                      days: 7,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.md),
              TextField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: l10n.collectionsNameLabel,
                  border: const OutlineInputBorder(),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.collectionsRuleUnwatched),
                value: _unwatchedOnly,
                onChanged: (v) => setState(() => _unwatchedOnly = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.collectionsRuleFavorites),
                value: _favoritesOnly,
                onChanged: (v) => setState(() => _favoritesOnly = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.collectionsRule4k),
                value: _only4k,
                onChanged: (v) => setState(() => _only4k = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.collectionsRuleHdr),
                value: _hdrOnly,
                onChanged: (v) => setState(() => _hdrOnly = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.collectionsRuleMinRating),
                value: _minRating != null,
                onChanged: (v) => setState(() => _minRating = v ? 8.0 : null),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(l10n.collectionsRuleRecentDays),
                value: _recentDays != null,
                onChanged: (v) => setState(() => _recentDays = v ? 7 : null),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectCancel),
        ),
        FilledButton(
          onPressed: () {
            final name = _nameCtrl.text.trim();
            if (name.isEmpty) return;
            Navigator.of(context).pop((name, <String, Object?>{
              'unwatched_only': _unwatchedOnly,
              'favorites_only': _favoritesOnly,
              'hdr_only': _hdrOnly,
              if (_only4k) 'resolution': '4K',
              if (_minRating != null) 'min_rating': _minRating,
              if (_recentDays != null) 'added_within_days': _recentDays,
              'sort_by': _minRating != null ? 'rating_desc' : 'added_desc',
              'limit': 120,
            }));
          },
          child: Text(l10n.connectSave),
        ),
      ],
    );
  }
}