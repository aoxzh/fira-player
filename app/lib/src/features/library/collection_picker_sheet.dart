// 加入片单底部面板：勾选要加入的手动片单，或快速新建一个片单。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';

Future<void> showCollectionPickerSheet(
  BuildContext context, {
  required int itemId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => CollectionPickerSheet(itemId: itemId),
  );
}

class CollectionPickerSheet extends ConsumerStatefulWidget {
  const CollectionPickerSheet({super.key, required this.itemId});

  final int itemId;

  @override
  ConsumerState<CollectionPickerSheet> createState() =>
      _CollectionPickerSheetState();
}

class _CollectionPickerSheetState extends ConsumerState<CollectionPickerSheet> {
  final TextEditingController _quickNameCtrl = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _quickNameCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggle(int collectionId, bool currentlyIn) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final core = ref.read(firaCoreProvider);
      if (currentlyIn) {
        await core.removeFromCollection(
          collectionId: collectionId,
          itemId: widget.itemId,
        );
      } else {
        await core.addToCollection(
          collectionId: collectionId,
          itemId: widget.itemId,
        );
      }
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _quickCreateAndAdd() async {
    final name = _quickNameCtrl.text.trim();
    if (name.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final core = ref.read(firaCoreProvider);
      final id = await core.createCollection(
        name: name,
        description: '',
        isSmart: false,
      );
      if (id > 0) {
        await core.addToCollection(collectionId: id, itemId: widget.itemId);
      }
      _quickNameCtrl.clear();
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colsAsync = ref.watch(collectionsProvider);
    final memberIds =
        ref.watch(itemCollectionIdsProvider(widget.itemId)).asData?.value ??
        const <int>[];
    final manual = (colsAsync.asData?.value ?? const <FiraCollectionSummary>[])
        .where((c) => !c.isSmart)
        .toList();

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          0,
          FiraSpacing.lg,
          MediaQuery.viewInsetsOf(context).bottom + FiraSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.collectionsAddToList,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: FiraSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _quickNameCtrl,
                    enabled: !_busy,
                    decoration: InputDecoration(
                      labelText: l10n.collectionsNewManual,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FilledButton.tonal(
                  onPressed: _busy ? null : _quickCreateAndAdd,
                  child: Text(l10n.connectAdd),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),
            for (final col in manual)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: memberIds.contains(col.id),
                title: Text(col.name),
                subtitle: Text('${col.itemCount}'),
                onChanged: _busy
                    ? null
                    : (_) => _toggle(col.id, memberIds.contains(col.id)),
              ),
          ],
        ),
      ),
    );
  }
}