// 自定义片单与智能片单页（含预设智能规则与片单详情海报网格）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import 'media_detail_page.dart';
import 'poster_card.dart';

class CollectionsPage extends ConsumerStatefulWidget {
  const CollectionsPage({super.key});

  @override
  ConsumerState<CollectionsPage> createState() => _CollectionsPageState();
}

class _CollectionsPageState extends ConsumerState<CollectionsPage> {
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
    await ref.read(firaCoreProvider).deleteCollection(col.id);
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final colsAsync = ref.watch(collectionsProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.collectionsTitle),
        actions: [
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
        data: (collections) {
          if (collections.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(FiraSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l10n.collectionsEmpty,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.lg),
                    Wrap(
                      spacing: FiraSpacing.sm,
                      runSpacing: FiraSpacing.sm,
                      children: [
                        FilledButton.icon(
                          onPressed: _createManual,
                          icon: const Icon(Icons.playlist_add_rounded),
                          label: Text(l10n.collectionsNewManual),
                        ),
                        OutlinedButton.icon(
                          onPressed: _createSmart,
                          icon: const Icon(Icons.auto_awesome_rounded),
                          label: Text(l10n.collectionsNewSmart),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            itemCount: collections.length,
            separatorBuilder: (_, _) => const SizedBox(height: FiraSpacing.sm),
            itemBuilder: (context, index) {
              final col = collections[index];
              return Card(
                child: ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(FiraRadius.sm),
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
                                  color: colors.surfaceElevated,
                                ),
                                child: Icon(
                                  col.isSmart
                                      ? Icons.auto_awesome_rounded
                                      : Icons.video_collection_rounded,
                                  color: col.isSmart
                                      ? colors.flameGold
                                      : colors.cinemaCyan,
                                ),
                              ),
                            )
                          : DecoratedBox(
                              decoration: BoxDecoration(
                                color: colors.surfaceElevated,
                              ),
                              child: Icon(
                                col.isSmart
                                    ? Icons.auto_awesome_rounded
                                    : Icons.video_collection_rounded,
                                color: col.isSmart
                                    ? colors.flameGold
                                    : colors.cinemaCyan,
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
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      if (col.isSmart)
                        TechBadge(
                          label: l10n.collectionsSmartBadge,
                          tone: TechBadgeTone.gold,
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
                  trailing: IconButton(
                    tooltip: l10n.connectForget,
                    onPressed: () => _delete(col),
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => CollectionDetailPage(collection: col),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class CollectionDetailPage extends ConsumerWidget {
  const CollectionDetailPage({super.key, required this.collection});

  final FiraCollectionSummary collection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final itemsAsync = ref.watch(collectionItemsProvider(collection.id));
    final cols = switch (context.widthClass) {
      WindowWidthClass.compact => 2,
      WindowWidthClass.medium => 4,
      WindowWidthClass.expanded => 5,
      WindowWidthClass.large => 6,
      WindowWidthClass.extraLarge => 7,
    };

    return Scaffold(
      appBar: AppBar(title: Text(collection.name)),
      body: itemsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (items) {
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
          return GridView.builder(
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
                          builder: (_) => MediaDetailPage(initialItem: item),
                        ),
                      ),
                    ),
                  ),
                  if (!collection.isSmart)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Material(
                        color: Colors.black54,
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
                                .read(libraryRefreshTickProvider.notifier)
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