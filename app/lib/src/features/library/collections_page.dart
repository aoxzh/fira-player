// 自定义片单与智能片单页（含预设智能规则、LIB-09 拖拽排序、GAP-09 随机播放与统一 FiraPageHeader）。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../platform/fira_deep_link.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../player/video_player_page.dart';
import 'collection_editors.dart';
import 'library_facets.dart';
import 'media_detail_page.dart';
import 'poster_card.dart';

export 'collection_editors.dart'
    show
        applySavedIdOrder,
        fisherYatesShuffle,
        launchShuffledMediaPlayback,
        smartCollectionRulesFromLibraryFilter;

/// SQLite setting key storing the persisted custom order of collections (LIB-09).
const String kCollectionsOrderSettingKey = 'collections.custom_order';

/// SQLite setting key prefix storing persisted item order inside a custom collection.
String collectionItemOrderSettingKey(int collectionId) =>
    'collections.item_order.$collectionId';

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
      final parsed = decodeCollectionOrderIds(raw);
      if (parsed.isNotEmpty) setState(() => _savedOrder = parsed);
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
    final locale = Localizations.localeOf(context);
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(milliseconds: 1400),
          content: Text(
            deepLinkLocalized(
              locale,
              en: 'Collection order saved',
              zhHans: '已保存片单排序',
              zhHant: '已儲存片單排序',
              ja: 'コレクションの並び順を保存しました',
            ),
          ),
        ),
      );
  }

  Future<void> _createManual() async {
    final l10n = AppLocalizations.of(context);
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => ManualCollectionEditorDialog(l10n: l10n),
    );
    if (result == null || !mounted) return;
    await ref
        .read(firaCoreProvider)
        .createCollection(name: result.$1, description: result.$2, isSmart: false);
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  Future<void> _createSmart() async {
    final l10n = AppLocalizations.of(context);
    final result = await showDialog<(String, String, Map<String, Object?>)>(
      context: context,
      builder: (_) => SmartCollectionEditorDialog(l10n: l10n),
    );
    if (result == null || !mounted) return;
    await ref.read(firaCoreProvider).createCollection(
      name: result.$1,
      description: result.$2,
      isSmart: true,
      smartRulesJson: jsonEncode(result.$3),
    );
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  Future<void> _editCollection(FiraCollectionSummary col) async {
    final l10n = AppLocalizations.of(context);
    if (col.isSmart) {
      final result = await showDialog<(String, String, Map<String, Object?>)>(
        context: context,
        builder: (_) => SmartCollectionEditorDialog(l10n: l10n, existing: col),
      );
      if (result == null || !mounted) return;
      await ref.read(firaCoreProvider).updateCollection(
        id: col.id,
        name: result.$1,
        description: result.$2,
        smartRulesJson: jsonEncode(result.$3),
      );
    } else {
      final result = await showDialog<(String, String)>(
        context: context,
        builder: (_) => ManualCollectionEditorDialog(l10n: l10n, existing: col),
      );
      if (result == null || !mounted) return;
      await ref.read(firaCoreProvider).updateCollection(
        id: col.id,
        name: result.$1,
        description: result.$2,
      );
    }
    if (!mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  Future<void> _importLibrarySmartFilters(
    List<LibrarySmartCollectionRule> missingRules,
  ) async {
    if (missingRules.isEmpty) return;
    final core = ref.read(firaCoreProvider);
    var imported = 0;
    for (final rule in missingRules) {
      final rulesMap = smartCollectionRulesFromLibraryFilter(rule);
      await core.createCollection(
        name: rule.name,
        description: rule.genre != null ? '#${rule.genre}' : '',
        isSmart: true,
        smartRulesJson: jsonEncode(rulesMap),
      );
      imported++;
    }
    if (!mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    final locale = Localizations.localeOf(context);
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            deepLinkLocalized(
              locale,
              en: 'Imported $imported library smart filter(s) into Collections',
              zhHans: '已导入 $imported 个片库智能筛选到片单',
              zhHant: '已匯入 $imported 個片庫智慧篩選至片單',
              ja: '$imported 件のライブラリスマートフィルタをコレクションに取り込みました',
            ),
          ),
        ),
      );
  }

  Future<void> _delete(FiraCollectionSummary col) async {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('collection_delete_confirm_dialog'),
        title: Text(
          deepLinkLocalized(
            locale,
            en: 'Delete Collection',
            zhHans: '删除片单',
            zhHant: '刪除片單',
            ja: 'コレクションを削除',
          ),
        ),
        content: Text(
          deepLinkLocalized(
            locale,
            en: 'Delete "${col.name}"? Media files will not be deleted.',
            zhHans: '确定删除「${col.name}」吗？影片文件不会被删除。',
            zhHant: '確定刪除「${col.name}」嗎？影片檔案不會被刪除。',
            ja: '「${col.name}」を削除しますか？メディアファイルは削除されません。',
          ),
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

  Widget _buildCollectionTile(
    BuildContext context,
    FiraCollectionSummary col,
    int index,
    AppLocalizations l10n,
    FiraColors colors,
  ) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(color: colors.surfaceVariant),
      child: Icon(
        col.isSmart ? Icons.auto_awesome_rounded : Icons.video_collection_rounded,
        color: colors.onSurfaceVariant,
      ),
    );
    final hasCover = col.coverPosterPath != null && col.coverPosterPath!.isNotEmpty;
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
              borderRadius: BorderRadius.circular(FiraRadius.control),
              child: SizedBox(
                width: 44,
                height: 60,
                child: hasCover
                    ? Image.file(
                        File(col.coverPosterPath!),
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                        errorBuilder: (_, _, _) => fallback,
                      )
                    : fallback,
              ),
            ),
            title: Row(
              children: [
                Flexible(
                  child: Text(
                    col.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                if (col.isSmart) FiraMetaTag(label: l10n.collectionsSmartBadge),
              ],
            ),
            subtitle: Text(
              col.description.isEmpty ? '${col.itemCount}' : '${col.description} · ${col.itemCount}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: Key('collection_edit_btn_${col.id}'),
                  tooltip: deepLinkLocalized(
                    Localizations.localeOf(context),
                    en: 'Edit',
                    zhHans: '编辑',
                    zhHant: '編輯',
                    ja: '編集',
                  ),
                  onPressed: () => _editCollection(col),
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: l10n.connectForget,
                  onPressed: () => _delete(col),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
                ReorderableDragStartListener(
                  key: Key('collection_drag_handle_${col.id}'),
                  index: index,
                  child: Padding(
                    padding: const EdgeInsets.all(FiraSpacing.xs),
                    child: Icon(Icons.drag_handle_rounded, color: colors.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => CollectionDetailPage(collection: col)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSmartFilterBridgeBanner(
    BuildContext context,
    List<LibrarySmartCollectionRule> missingRules,
    Locale locale,
    FiraColors colors,
    double gutter,
  ) {
    if (missingRules.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.xs, gutter, FiraSpacing.xs),
      child: FiraSurfaceCard(
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.md,
          vertical: FiraSpacing.sm,
        ),
        child: Row(
          children: [
            Icon(Icons.auto_awesome_motion_rounded, size: 18, color: colors.accent),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Text(
                deepLinkLocalized(
                  locale,
                  en: '${missingRules.length} Library Smart Filter(s) ready to sync as Collections',
                  zhHans: '发现 ${missingRules.length} 个片库智能筛选，可一键同步为统一片单',
                  zhHant: '發現 ${missingRules.length} 個片庫智慧篩選，可一鍵同步為統一片單',
                  ja: '${missingRules.length} 件のライブラリスマートフィルタをコレクションへ同期できます',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(width: FiraSpacing.sm),
            FilledButton.tonal(
              key: const Key('collections_import_smart_filters_btn'),
              onPressed: () => unawaited(_importLibrarySmartFilters(missingRules)),
              child: Text(
                deepLinkLocalized(
                  locale,
                  en: 'Import',
                  zhHans: '导入',
                  zhHant: '匯入',
                  ja: '取り込み',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCollectionsBody(
    BuildContext context,
    List<FiraCollectionSummary> rawCollections,
    List<LibrarySmartCollectionRule> librarySmartRules,
    AppLocalizations l10n,
    Locale locale,
    FiraColors colors,
    double gutter,
    bool disableAnimations,
  ) {
    final existingNames = {
      for (final c in rawCollections) c.name.trim().toLowerCase(),
    };
    final missingRules = [
      for (final r in librarySmartRules)
        if (!existingNames.contains(r.name.trim().toLowerCase())) r,
    ];
    final collections = applySavedIdOrder(rawCollections, _savedOrder, (c) => c.id);
    if (collections.isEmpty) {
      return Column(
        children: [
          _buildSmartFilterBridgeBanner(
            context,
            missingRules,
            locale,
            colors,
            gutter,
          ),
          Expanded(
            child: FiraEmptyState(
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
            ),
          ),
        ],
      );
    }
    return Column(
      children: [
        _buildSmartFilterBridgeBanner(
          context,
          missingRules,
          locale,
          colors,
          gutter,
        ),
        if (collections.length > 1)
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.xs, gutter, 0),
            child: Row(
              children: [
                Icon(Icons.drag_indicator_rounded, size: 16, color: colors.onSurfaceVariant),
                const SizedBox(width: FiraSpacing.xs),
                Expanded(
                  child: Text(
                    deepLinkLocalized(
                      locale,
                      en: 'Drag handles to reorder lists',
                      zhHans: '拖动右侧手柄可调整片单顺序',
                      zhHant: '拖曳右側手把可調整片單順序',
                      ja: '右側のハンドルをドラッグして並び替え',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: ReorderableListView.builder(
            key: const Key('collections_reorderable_list'),
            padding: EdgeInsets.all(gutter),
            buildDefaultDragHandles: false,
            itemCount: collections.length,
            onReorderItem: (o, n) => unawaited(_onReorderItem(collections, o, n)),
            proxyDecorator: (child, _, animation) => disableAnimations
                ? child
                : AnimatedBuilder(
                    animation: animation,
                    builder: (_, inner) {
                      final t = Curves.easeOutCubic.transform(animation.value);
                      return Transform.scale(
                        scale: 1.0 + 0.02 * t,
                        child: Material(
                          color: Colors.transparent,
                          elevation: 8 * t,
                          shadowColor: FiraPalette.oledBackground.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(FiraRadius.card),
                          child: inner,
                        ),
                      );
                    },
                    child: child,
                  ),
            itemBuilder: (ctx, i) => _buildCollectionTile(ctx, collections[i], i, l10n, colors),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final colsAsync = ref.watch(collectionsProvider);
    final librarySmartRules = ref.watch(librarySmartCollectionsProvider);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            FiraPageHeader(
              key: const Key('collections_page_header'),
              title: l10n.collectionsTitle,
              padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.lg, gutter, FiraSpacing.sm),
              leading: IconButton(
                tooltip: l10n.playerBack,
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              actions: adaptive.isCompact
                  ? [
                      IconButton(
                        key: const Key('collections_compact_new_smart_btn'),
                        tooltip: l10n.collectionsNewSmart,
                        onPressed: _createSmart,
                        icon: const Icon(Icons.auto_awesome_rounded),
                      ),
                      IconButton(
                        key: const Key('collections_compact_new_manual_btn'),
                        tooltip: l10n.collectionsNewManual,
                        onPressed: _createManual,
                        icon: const Icon(Icons.playlist_add_rounded),
                      ),
                    ]
                  : [
                      OutlinedButton.icon(
                        onPressed: _createSmart,
                        icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                        label: Text(l10n.collectionsNewSmart),
                      ),
                      FilledButton.icon(
                        onPressed: _createManual,
                        icon: const Icon(Icons.playlist_add_rounded, size: 18),
                        label: Text(l10n.collectionsNewManual),
                      ),
                    ],
            ),
            Expanded(
              child: colsAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('$e')),
                data: (raw) => _buildCollectionsBody(
                  context,
                  raw,
                  librarySmartRules,
                  l10n,
                  locale,
                  colors,
                  gutter,
                  disableAnimations,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CollectionDetailPage extends ConsumerStatefulWidget {
  const CollectionDetailPage({
    super.key,
    required this.collection,
    @visibleForTesting this.onLaunchPlayerForTest,
    @visibleForTesting this.shuffleRandomForTest,
  });

  final FiraCollectionSummary collection;
  @visibleForTesting
  final void Function(VideoPlayerPage page)? onLaunchPlayerForTest;
  @visibleForTesting
  final math.Random? shuffleRandomForTest;

  @override
  ConsumerState<CollectionDetailPage> createState() =>
      _CollectionDetailPageState();
}

class _CollectionDetailPageState extends ConsumerState<CollectionDetailPage> {
  late FiraCollectionSummary _collection;
  bool _reorderMode = false;
  bool _shuffling = false;
  List<int> _savedItemOrder = const [];

  @override
  void initState() {
    super.initState();
    _collection = widget.collection;
    if (!_collection.isSmart) unawaited(_loadItemOrder());
  }

  Future<void> _editCurrentCollection() async {
    final l10n = AppLocalizations.of(context);
    if (_collection.isSmart) {
      final result = await showDialog<(String, String, Map<String, Object?>)>(
        context: context,
        builder: (_) => SmartCollectionEditorDialog(l10n: l10n, existing: _collection),
      );
      if (result == null || !mounted) return;
      final rulesJson = jsonEncode(result.$3);
      await ref.read(firaCoreProvider).updateCollection(
        id: _collection.id,
        name: result.$1,
        description: result.$2,
        smartRulesJson: rulesJson,
      );
      if (!mounted) return;
      setState(() {
        _collection = FiraCollectionSummary(
          id: _collection.id,
          uid: _collection.uid,
          name: result.$1,
          description: result.$2,
          isSmart: true,
          smartRulesJson: rulesJson,
          itemCount: _collection.itemCount,
          coverPosterPath: _collection.coverPosterPath,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        );
      });
    } else {
      final result = await showDialog<(String, String)>(
        context: context,
        builder: (_) => ManualCollectionEditorDialog(l10n: l10n, existing: _collection),
      );
      if (result == null || !mounted) return;
      await ref.read(firaCoreProvider).updateCollection(
        id: _collection.id,
        name: result.$1,
        description: result.$2,
      );
      if (!mounted) return;
      setState(() {
        _collection = FiraCollectionSummary(
          id: _collection.id,
          uid: _collection.uid,
          name: result.$1,
          description: result.$2,
          isSmart: false,
          smartRulesJson: null,
          itemCount: _collection.itemCount,
          coverPosterPath: _collection.coverPosterPath,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
        );
      });
    }
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  Future<void> _loadItemOrder() async {
    try {
      final raw = await ref
          .read(firaCoreProvider)
          .getSetting(collectionItemOrderSettingKey(widget.collection.id));
      if (!mounted) return;
      final parsed = decodeCollectionOrderIds(raw);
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
      await ref.read(firaCoreProvider).setSetting(
        collectionItemOrderSettingKey(widget.collection.id),
        jsonEncode(orderedIds),
      );
    } catch (_) {}
  }

  Future<void> _shufflePlay(List<FiraMediaItem> items) async {
    if (_shuffling || items.isEmpty) return;
    setState(() => _shuffling = true);
    try {
      await launchShuffledMediaPlayback(
        context,
        ref,
        items,
        random: widget.shuffleRandomForTest,
        onLaunchPlayerForTest: widget.onLaunchPlayerForTest,
      );
    } finally {
      if (mounted) setState(() => _shuffling = false);
    }
  }

  void _openItemDetail(FiraMediaItem item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => MediaDetailPage(initialItem: item)),
    );
  }

  Widget _buildReorderTile(FiraMediaItem item, int index, FiraColors colors) =>
      Padding(
        key: ValueKey('collection_item_row_${item.id}'),
        padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
        child: FiraSurfaceCard(
          padding: EdgeInsets.zero,
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(FiraRadius.card),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              title: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                [
                  if (item.year != null) '${item.year}',
                  if (item.resolutionBadge != null) item.resolutionBadge!,
                  if (item.hdrBadge != null) item.hdrBadge!,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: ReorderableDragStartListener(
                key: Key('collection_item_drag_handle_${item.id}'),
                index: index,
                child: Padding(
                  padding: const EdgeInsets.all(FiraSpacing.xs),
                  child: Icon(Icons.drag_handle_rounded, color: colors.onSurfaceVariant),
                ),
              ),
              onTap: () => _openItemDetail(item),
            ),
          ),
        ),
      );

  Widget _buildGridTile(
    FiraMediaItem item,
    FiraCollectionSummary collection,
    AppLocalizations l10n,
  ) => Stack(
    children: [
      Positioned.fill(
        child: PosterCard(item: item, onTap: () => _openItemDetail(item)),
      ),
      if (!collection.isSmart)
        Positioned(
          top: 6,
          right: 6,
          child: Material(
            color: FiraPalette.oledBackground.withValues(alpha: 0.58),
            shape: const CircleBorder(),
            child: IconButton(
              tooltip: l10n.collectionsRemoveFromList,
              iconSize: 18,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              onPressed: () async {
                await ref.read(firaCoreProvider).removeFromCollection(
                  collectionId: collection.id,
                  itemId: item.id,
                );
                ref.read(libraryRefreshTickProvider.notifier).bump();
              },
              icon: const Icon(Icons.close_rounded, color: Colors.white),
            ),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final collection = _collection;
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final itemsAsync = ref.watch(collectionItemsProvider(collection.id));
    final resolvedItems = itemsAsync.asData?.value ?? const <FiraMediaItem>[];
    final cols = switch (adaptive.widthClass) {
      WindowWidthClass.compact => 2,
      WindowWidthClass.medium => 4,
      WindowWidthClass.expanded => 5,
      WindowWidthClass.large => 6,
      WindowWidthClass.extraLarge => 7,
    };
    final shuffleLabel = deepLinkLocalized(locale, en: 'Shuffle Play', zhHans: '随机播放', zhHant: '隨機播放', ja: 'シャッフル再生');
    final reorderLabel = _reorderMode
        ? deepLinkLocalized(locale, en: 'Done', zhHans: '完成排序', zhHant: '完成排序', ja: '完了')
        : deepLinkLocalized(locale, en: 'Reorder', zhHans: '排序', zhHant: '排序', ja: '並び替え');

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            FiraPageHeader(
              key: const Key('collection_detail_page_header'),
              title: collection.name,
              subtitle: collection.description.isNotEmpty ? collection.description : null,
              padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.lg, gutter, FiraSpacing.sm),
              leading: IconButton(
                tooltip: l10n.playerBack,
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              actions: [
                IconButton(
                  key: const Key('collection_detail_edit_btn'),
                  tooltip: deepLinkLocalized(
                    locale,
                    en: 'Edit Collection',
                    zhHans: '编辑片单',
                    zhHant: '編輯片單',
                    ja: 'コレクションを編集',
                  ),
                  onPressed: _editCurrentCollection,
                  icon: const Icon(Icons.edit_outlined),
                ),
                if (!collection.isSmart)
                  adaptive.isCompact
                      ? IconButton(
                          key: const Key('collection_detail_reorder_toggle'),
                          tooltip: reorderLabel,
                          onPressed: () => setState(() => _reorderMode = !_reorderMode),
                          icon: Icon(_reorderMode ? Icons.grid_view_rounded : Icons.reorder_rounded),
                        )
                      : OutlinedButton.icon(
                          key: const Key('collection_detail_reorder_toggle'),
                          onPressed: () => setState(() => _reorderMode = !_reorderMode),
                          icon: Icon(_reorderMode ? Icons.grid_view_rounded : Icons.reorder_rounded, size: 17),
                          label: Text(reorderLabel),
                        ),
                if (resolvedItems.isNotEmpty)
                  FilledButton.icon(
                    key: const Key('collection_detail_shuffle_btn'),
                    onPressed: _shuffling ? null : () => unawaited(_shufflePlay(resolvedItems)),
                    icon: _shuffling
                        ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.shuffle_rounded, size: 18),
                    label: Text(shuffleLabel),
                  ),
              ],
            ),
            Expanded(
              child: itemsAsync.when(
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
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    );
                  }
                  return AnimatedSwitcher(
                    duration: disableAnimations ? Duration.zero : FiraDurations.fast,
                    switchInCurve: Curves.easeOutCubic,
                    child: _reorderMode && !collection.isSmart
                        ? ReorderableListView.builder(
                            key: const Key('collection_items_reorderable_list'),
                            padding: EdgeInsets.all(gutter),
                            buildDefaultDragHandles: false,
                            itemCount: items.length,
                            onReorderItem: (o, n) => unawaited(_reorderItems(items, o, n)),
                            itemBuilder: (_, idx) => _buildReorderTile(items[idx], idx, colors),
                          )
                        : GridView.builder(
                            key: const Key('collection_items_grid'),
                            padding: EdgeInsets.all(gutter),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: cols,
                              mainAxisSpacing: FiraSpacing.md,
                              crossAxisSpacing: FiraSpacing.md,
                              childAspectRatio: 0.60,
                            ),
                            itemCount: items.length,
                            itemBuilder: (_, idx) => _buildGridTile(items[idx], collection, l10n),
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
