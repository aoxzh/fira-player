// 加入片单自适应面板：勾选要加入的手动片单，或快速新建一个片单。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

Future<void> showCollectionPickerSheet(
  BuildContext context, {
  required int itemId,
}) {
  final l10n = AppLocalizations.of(context);
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: l10n.collectionsAddToList,
    sideSheetWidth: 400,
    builder: (_) => CollectionPickerSheet(
      itemId: itemId,
      embeddedInAdaptiveSheet: true,
    ),
  );
}

class CollectionPickerSheet extends ConsumerStatefulWidget {
  const CollectionPickerSheet({
    super.key,
    required this.itemId,
    this.embeddedInAdaptiveSheet = false,
  });

  final int itemId;
  final bool embeddedInAdaptiveSheet;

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
    final colors = context.firaColors;
    final colsAsync = ref.watch(collectionsProvider);
    final memberIds =
        ref.watch(itemCollectionIdsProvider(widget.itemId)).asData?.value ??
        const <int>[];
    final manual = (colsAsync.asData?.value ?? const <FiraCollectionSummary>[])
        .where((c) => !c.isSmart)
        .toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embeddedInAdaptiveSheet)
          FiraSheetHeader(
            title: l10n.collectionsAddToList,
            onClose: () => Navigator.of(context).maybePop(),
            closeTooltip: l10n.connectClose,
          ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.lg,
              FiraSpacing.md,
              FiraSpacing.lg,
              FiraSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('collection_picker_new_field'),
                        controller: _quickNameCtrl,
                        enabled: !_busy,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _quickCreateAndAdd(),
                        decoration: InputDecoration(
                          labelText: l10n.collectionsNewManual,
                        ),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    FilledButton.tonal(
                      key: const Key('collection_picker_create_btn'),
                      onPressed: _busy ? null : _quickCreateAndAdd,
                      child: Text(l10n.connectAdd),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
                if (manual.isEmpty)
                  FiraSurfaceCard(
                    padding: const EdgeInsets.all(FiraSpacing.lg),
                    child: Row(
                      children: [
                        Icon(
                          Icons.video_collection_outlined,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: FiraSpacing.md),
                        Expanded(
                          child: Text(
                            l10n.collectionsEmpty,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  FiraGroupedList(
                    children: [
                      for (final col in manual)
                        FiraListRow(
                          key: Key('collection_picker_row_${col.id}'),
                          icon: Icons.video_collection_outlined,
                          title: col.name,
                          badge: FiraMetaTag(label: '${col.itemCount}'),
                          enabled: !_busy,
                          trailing: Checkbox(
                            value: memberIds.contains(col.id),
                            onChanged: _busy
                                ? null
                                : (_) =>
                                      _toggle(col.id, memberIds.contains(col.id)),
                          ),
                          onTap: () =>
                              _toggle(col.id, memberIds.contains(col.id)),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
        FiraSheetFooter(
          children: [
            FilledButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: Text(l10n.connectClose),
            ),
          ],
        ),
      ],
    );
  }
}
