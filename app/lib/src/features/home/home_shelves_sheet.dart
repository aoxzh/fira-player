// Customizable Home Screen shelves configuration & "Customize Home" sheet
// (enable/disable, drag-reorder via ReorderableListView, and pin custom/smart collections).

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

/// SQLite setting key persisting Home shelf visibility, order, and pinned collections.
const String homeShelvesConfigSettingKey = 'home.shelves_config';

/// Shelf types available on the Home Screen.
enum HomeShelfKind {
  heroBanner('hero'),
  myMediaLibraries('my_media_libraries'),
  continueWatching('continue_watching'),
  nextUp('next_up'),
  recentlyAdded('recently_added'),
  favorites('favorites'),
  unwatched('unwatched'),
  topRated('top_rated'),
  pinnedCollection('pinned_collection');

  const HomeShelfKind(this.wireValue);
  final String wireValue;

  static HomeShelfKind? fromWire(String? raw) => switch (raw?.trim()) {
    'hero' => HomeShelfKind.heroBanner,
    'my_media_libraries' => HomeShelfKind.myMediaLibraries,
    'continue_watching' => HomeShelfKind.continueWatching,
    'next_up' => HomeShelfKind.nextUp,
    'recently_added' => HomeShelfKind.recentlyAdded,
    'favorites' => HomeShelfKind.favorites,
    'unwatched' => HomeShelfKind.unwatched,
    'top_rated' => HomeShelfKind.topRated,
    'pinned_collection' => HomeShelfKind.pinnedCollection,
    _ => null,
  };
}

/// Single configurable shelf entry on the Home Screen.
@immutable
class HomeShelfEntry {
  const HomeShelfEntry({
    required this.id,
    required this.kind,
    required this.enabled,
    this.collectionId,
    this.collectionName,
  });

  final String id;
  final HomeShelfKind kind;
  final bool enabled;
  final int? collectionId;
  final String? collectionName;

  HomeShelfEntry copyWith({
    bool? enabled,
    String? collectionName,
  }) => HomeShelfEntry(
    id: id,
    kind: kind,
    enabled: enabled ?? this.enabled,
    collectionId: collectionId,
    collectionName: collectionName ?? this.collectionName,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'kind': kind.wireValue,
    'enabled': enabled,
    if (collectionId != null) 'collectionId': collectionId,
    if (collectionName != null) 'collectionName': collectionName,
  };

  static HomeShelfEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = HomeShelfKind.fromWire(raw['kind']?.toString());
    final id = raw['id']?.toString().trim() ?? '';
    if (kind == null || id.isEmpty) return null;
    final enabled = raw['enabled'] is bool ? raw['enabled'] as bool : true;
    final colId = raw['collectionId'] is num
        ? (raw['collectionId'] as num).toInt()
        : null;
    final colName = raw['collectionName']?.toString();
    if (kind == HomeShelfKind.pinnedCollection &&
        (colId == null || colId <= 0)) {
      return null;
    }
    return HomeShelfEntry(
      id: id,
      kind: kind,
      enabled: enabled,
      collectionId: colId,
      collectionName: colName,
    );
  }

  String displayTitle(AppLocalizations l10n) => switch (kind) {
    HomeShelfKind.heroBanner => l10n.homeShelfHeroBanner,
    HomeShelfKind.myMediaLibraries => _myMediaShelfTitle(l10n.localeName),
    HomeShelfKind.continueWatching => l10n.homeContinueWatching,
    HomeShelfKind.nextUp => l10n.homeShelfNextUp,
    HomeShelfKind.recentlyAdded => l10n.homeRecentlyAdded,
    HomeShelfKind.favorites => l10n.homeShelfFavorites,
    HomeShelfKind.unwatched => l10n.homeShelfUnwatched,
    HomeShelfKind.topRated => l10n.homeShelfTopRated,
    HomeShelfKind.pinnedCollection =>
      collectionName?.trim().isNotEmpty == true
          ? collectionName!.trim()
          : l10n.homeShelfPinnedCollection,
  };

  IconData get icon => switch (kind) {
    HomeShelfKind.heroBanner => Icons.view_carousel_rounded,
    HomeShelfKind.myMediaLibraries => Icons.collections_bookmark_outlined,
    HomeShelfKind.continueWatching => Icons.play_circle_outline_rounded,
    HomeShelfKind.nextUp => Icons.skip_next_rounded,
    HomeShelfKind.recentlyAdded => Icons.new_releases_outlined,
    HomeShelfKind.favorites => Icons.favorite_outline_rounded,
    HomeShelfKind.unwatched => Icons.visibility_off_outlined,
    HomeShelfKind.topRated => Icons.star_outline_rounded,
    HomeShelfKind.pinnedCollection => Icons.video_collection_outlined,
  };
}

String _myMediaShelfTitle(String localeName) {
  final lower = localeName.toLowerCase();
  if (lower.startsWith('ja')) return 'マイメディア';
  if (lower.startsWith('zh')) {
    return (lower.contains('hant') ||
            lower.contains('tw') ||
            lower.contains('hk'))
        ? '我的媒體庫'
        : '我的媒体库';
  }
  return 'My Media';
}

/// Default Home Screen shelf order & visibility.
List<HomeShelfEntry> defaultHomeShelves() => const <HomeShelfEntry>[
  HomeShelfEntry(
    id: 'hero',
    kind: HomeShelfKind.heroBanner,
    enabled: true,
  ),
  HomeShelfEntry(
    id: 'my_media_libraries',
    kind: HomeShelfKind.myMediaLibraries,
    enabled: true,
  ),
  HomeShelfEntry(
    id: 'continue_watching',
    kind: HomeShelfKind.continueWatching,
    enabled: true,
  ),
  HomeShelfEntry(
    id: 'next_up',
    kind: HomeShelfKind.nextUp,
    enabled: true,
  ),
  HomeShelfEntry(
    id: 'recently_added',
    kind: HomeShelfKind.recentlyAdded,
    enabled: true,
  ),
  HomeShelfEntry(
    id: 'favorites',
    kind: HomeShelfKind.favorites,
    enabled: false,
  ),
  HomeShelfEntry(
    id: 'unwatched',
    kind: HomeShelfKind.unwatched,
    enabled: false,
  ),
  HomeShelfEntry(
    id: 'top_rated',
    kind: HomeShelfKind.topRated,
    enabled: false,
  ),
];

/// Decodes a persisted JSON string into a normalized list of [HomeShelfEntry],
/// ensuring all built-in shelves remain present.
List<HomeShelfEntry> decodeHomeShelvesConfig(String? raw) {
  final defaults = defaultHomeShelves();
  if (raw == null || raw.trim().isEmpty) return defaults;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return defaults;
    final parsed = <HomeShelfEntry>[];
    final seenIds = <String>{};
    for (final entry in decoded) {
      final item = HomeShelfEntry.fromJson(entry);
      if (item != null && seenIds.add(item.id)) {
        parsed.add(item);
      }
    }
    if (parsed.isEmpty) return defaults;
    for (final def in defaults) {
      if (seenIds.add(def.id)) {
        parsed.add(def);
      }
    }
    return parsed;
  } catch (_) {
    return defaults;
  }
}

/// Encodes [shelves] to JSON for `home.shelves_config`.
String encodeHomeShelvesConfig(List<HomeShelfEntry> shelves) =>
    jsonEncode([for (final s in shelves) s.toJson()]);

/// Riverpod provider holding and persisting Home Screen shelf configuration.
final homeShelvesConfigProvider =
    NotifierProvider<HomeShelvesConfigNotifier, List<HomeShelfEntry>>(
      HomeShelvesConfigNotifier.new,
    );

class HomeShelvesConfigNotifier extends Notifier<List<HomeShelfEntry>> {
  bool _hydrated = false;

  @override
  List<HomeShelfEntry> build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(_hydrate());
    }
    return defaultHomeShelves();
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref
          .read(firaCoreProvider)
          .getSetting(homeShelvesConfigSettingKey);
      if (saved != null && saved.trim().isNotEmpty) {
        state = decodeHomeShelvesConfig(saved);
      }
    } catch (_) {}
  }

  Future<void> toggleShelf(String id, bool enabled) async {
    state = [
      for (final s in state) s.id == id ? s.copyWith(enabled: enabled) : s,
    ];
    await _persist();
  }

  Future<void> reorderShelves(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex || oldIndex < 0 || oldIndex >= state.length) {
      return;
    }
    final list = List<HomeShelfEntry>.of(state);
    final moved = list.removeAt(oldIndex);
    final target = newIndex.clamp(0, list.length);
    list.insert(target, moved);
    state = list;
    await _persist();
  }

  Future<void> pinCollection(FiraCollectionSummary collection) async {
    final id = 'collection:${collection.id}';
    if (state.any((s) => s.id == id)) {
      await toggleShelf(id, true);
      return;
    }
    state = [
      ...state,
      HomeShelfEntry(
        id: id,
        kind: HomeShelfKind.pinnedCollection,
        enabled: true,
        collectionId: collection.id,
        collectionName: collection.name,
      ),
    ];
    await _persist();
  }

  Future<void> unpinCollection(int collectionId) async {
    final id = 'collection:$collectionId';
    state = state.where((s) => s.id != id).toList(growable: false);
    await _persist();
  }

  Future<void> resetDefaults() async {
    state = defaultHomeShelves();
    await _persist();
  }

  Future<void> _persist() async {
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(
            homeShelvesConfigSettingKey,
            encodeHomeShelvesConfig(state),
          );
    } catch (_) {}
  }
}

/// Opens the "Customize Home" adaptive sheet allowing users to enable/disable,
/// reorder, and pin collections onto the Home Screen.
Future<void> showHomeShelvesSheet(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: l10n.homeCustomizeTitle,
    subtitle: l10n.homeCustomizeSubtitle,
    sideSheetWidth: 420,
    builder: (_) => const HomeShelvesSheet(embeddedInAdaptiveSheet: true),
  );
}

class HomeShelvesSheet extends ConsumerWidget {
  const HomeShelvesSheet({
    super.key,
    this.embeddedInAdaptiveSheet = false,
  });

  final bool embeddedInAdaptiveSheet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final shelves = ref.watch(homeShelvesConfigProvider);
    final notifier = ref.read(homeShelvesConfigProvider.notifier);
    final collectionsAsync = ref.watch(collectionsProvider);
    final collections = collectionsAsync.asData?.value ?? const [];
    final pinnedIds = {
      for (final s in shelves)
        if (s.kind == HomeShelfKind.pinnedCollection && s.collectionId != null)
          s.collectionId!,
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!embeddedInAdaptiveSheet)
          FiraSheetHeader(
            title: l10n.homeCustomizeTitle,
            subtitle: l10n.homeCustomizeSubtitle,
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
                ReorderableListView.builder(
                  key: const Key('home_shelves_reorder_list'),
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: shelves.length,
                  onReorderItem: (oldIndex, newIndex) =>
                      unawaited(notifier.reorderShelves(oldIndex, newIndex)),
                  itemBuilder: (context, index) {
                    final shelf = shelves[index];
                    final isPinned =
                        shelf.kind == HomeShelfKind.pinnedCollection;
                    return Padding(
                      key: ValueKey('home_shelf_row_${shelf.id}'),
                      padding: const EdgeInsets.only(
                        bottom: FiraSpacing.xs + 2,
                      ),
                      child: FiraSurfaceCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: FiraSpacing.md,
                          vertical: FiraSpacing.xs + 2,
                        ),
                        child: Row(
                          children: [
                            ReorderableDragStartListener(
                              index: index,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: FiraSpacing.xs,
                                  vertical: FiraSpacing.xs,
                                ),
                                child: Icon(
                                  Icons.drag_indicator_rounded,
                                  size: 18,
                                  color: colors.onSurfaceVariant.withValues(
                                    alpha: 0.72,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: FiraSpacing.xs),
                            Icon(
                              shelf.icon,
                              size: 19,
                              color: shelf.enabled
                                  ? colors.onSurface
                                  : colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: FiraSpacing.md),
                            Expanded(
                              child: Text(
                                shelf.displayTitle(l10n),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                  color: shelf.enabled
                                      ? colors.onSurface
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                            if (isPinned && shelf.collectionId != null)
                              IconButton(
                                key: Key(
                                  'home_unpin_collection_${shelf.collectionId}',
                                ),
                                tooltip: l10n.homeShelfUnpin,
                                visualDensity: VisualDensity.compact,
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 17,
                                  color: colors.onSurfaceVariant,
                                ),
                                onPressed: () => unawaited(
                                  notifier.unpinCollection(shelf.collectionId!),
                                ),
                              ),
                            Switch(
                              key: Key('home_shelf_toggle_${shelf.id}'),
                              value: shelf.enabled,
                              onChanged: (v) =>
                                  unawaited(notifier.toggleShelf(shelf.id, v)),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                if (collections.isNotEmpty) ...[
                  const SizedBox(height: FiraSpacing.md),
                  FiraSectionHeader(
                    title: l10n.homePinCollectionsHeading,
                    count: collections.length,
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  Wrap(
                    spacing: FiraSpacing.sm,
                    runSpacing: FiraSpacing.sm,
                    children: [
                      for (final c in collections)
                        FilterChip(
                          key: Key('home_pin_collection_${c.id}'),
                          avatar: Icon(
                            c.isSmart
                                ? Icons.auto_awesome_outlined
                                : Icons.video_collection_outlined,
                            size: 15,
                            color: pinnedIds.contains(c.id)
                                ? colors.accent
                                : colors.onSurfaceVariant,
                          ),
                          label: Text('${c.name} (${c.itemCount})'),
                          selected: pinnedIds.contains(c.id),
                          onSelected: (selected) => unawaited(
                            selected
                                ? notifier.pinCollection(c)
                                : notifier.unpinCollection(c.id),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        FiraSheetFooter(
          leading: TextButton.icon(
            key: const Key('home_shelves_reset_btn'),
            onPressed: () => unawaited(notifier.resetDefaults()),
            icon: const Icon(Icons.restart_alt_rounded, size: 17),
            label: Text(l10n.homeCustomizeReset),
          ),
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
