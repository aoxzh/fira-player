// Modular Actors & Tags cloud and Library (Favorites · Wanted · History) views
// extracted from `NsfwOnlinePanel` to keep every feature file well under 1000 lines.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_store.dart';
import 'nsfw_vault_widgets.dart';

enum NsfwLibrarySection { favorites, wanted, history }

/// Interactive Actors, Tags & Studios chip cloud aggregated from active source
/// (`/api/index` + discovered works) and isolated library entries.
class NsfwOnlineEntitiesView extends ConsumerWidget {
  const NsfwOnlineEntitiesView({
    super.key,
    required this.remoteEntities,
    required this.discoverItems,
    required this.loading,
    required this.gutter,
    required this.bottomPadding,
    required this.onSearchEntity,
  });

  final NsfwEntityIndex remoteEntities;
  final List<NsfwVideoSummary> discoverItems;
  final bool loading;
  final double gutter;
  final double bottomPadding;
  final ValueChanged<String> onSearchEntity;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nl = NsfwL10n.of(context);
    final library = ref.watch(nsfwOnlineLibraryProvider);

    final actorCounts = <String, int>{
      for (final a in remoteEntities.actors) a.name: a.count,
    };
    final tagCounts = <String, int>{
      for (final t in remoteEntities.tags) t.name: t.count,
    };
    final studioCounts = <String, int>{
      for (final s in remoteEntities.studios) s.name: s.count,
    };

    for (final item in discoverItems) {
      for (final a in item.actors) {
        actorCounts[a] = (actorCounts[a] ?? 0) + 1;
      }
      for (final t in item.tags) {
        tagCounts[t] = (tagCounts[t] ?? 0) + 1;
      }
      if (item.studio != null && item.studio!.isNotEmpty) {
        studioCounts[item.studio!] = (studioCounts[item.studio!] ?? 0) + 1;
      }
    }
    for (final entry in library) {
      for (final a in entry.actors) {
        actorCounts[a] = (actorCounts[a] ?? 0) + 1;
      }
      for (final t in entry.tags) {
        tagCounts[t] = (tagCounts[t] ?? 0) + 1;
      }
    }

    if (loading && actorCounts.isEmpty && tagCounts.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (actorCounts.isEmpty && tagCounts.isEmpty && studioCounts.isEmpty) {
      return FiraEmptyState(
        key: const Key('nsfw_entities_empty_view'),
        pose: FiraMascotPose.thinking,
        title: nl.entitiesEmptyTitle,
        body: nl.entitiesEmptyBody,
      );
    }

    List<MapEntry<String, int>> sortedEntries(Map<String, int> m) {
      final list = m.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      return list.take(40).toList(growable: false);
    }

    final actors = sortedEntries(actorCounts);
    final tags = sortedEntries(tagCounts);
    final studios = sortedEntries(studioCounts);

    return ListView(
      key: const Key('nsfw_entities_list'),
      padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.xs, gutter, bottomPadding),
      children: [
        if (actors.isNotEmpty) ...[
          FiraSectionHeader(title: nl.performersSection, count: actors.length),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final a in actors)
                ActionChip(
                  key: Key('nsfw_entity_actor_${a.key}'),
                  avatar: const Icon(Icons.person_outline_rounded, size: 15),
                  label: Text('${a.key} (${a.value})'),
                  onPressed: () => onSearchEntity(a.key),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.lg),
        ],
        if (tags.isNotEmpty) ...[
          FiraSectionHeader(title: nl.tagsSection, count: tags.length),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final t in tags)
                ActionChip(
                  key: Key('nsfw_entity_tag_${t.key}'),
                  avatar: const Icon(Icons.tag_rounded, size: 15),
                  label: Text('${t.key} (${t.value})'),
                  onPressed: () => onSearchEntity(t.key),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.lg),
        ],
        if (studios.isNotEmpty) ...[
          FiraSectionHeader(title: nl.studiosSection, count: studios.length),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final s in studios)
                ActionChip(
                  key: Key('nsfw_entity_studio_${s.key}'),
                  avatar: const Icon(Icons.business_outlined, size: 15),
                  label: Text('${s.key} (${s.value})'),
                  onPressed: () => onSearchEntity(s.key),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Segmented Library surface: Favorites · Wanted (with manual release-code add) · History.
class NsfwOnlineLibraryView extends ConsumerStatefulWidget {
  const NsfwOnlineLibraryView({
    super.key,
    required this.blurThumbnails,
    required this.gutter,
    required this.bottomPadding,
    required this.onOpenDetail,
    required this.onSearchQuery,
  });

  final bool blurThumbnails;
  final double gutter;
  final double bottomPadding;
  final ValueChanged<NsfwVideoSummary> onOpenDetail;
  final ValueChanged<String> onSearchQuery;

  @override
  ConsumerState<NsfwOnlineLibraryView> createState() =>
      _NsfwOnlineLibraryViewState();
}

class _NsfwOnlineLibraryViewState extends ConsumerState<NsfwOnlineLibraryView> {
  final TextEditingController _wantedCtrl = TextEditingController();
  NsfwLibrarySection _section = NsfwLibrarySection.favorites;

  @override
  void dispose() {
    _wantedCtrl.dispose();
    super.dispose();
  }

  Future<void> _addWantedCode() async {
    final text = _wantedCtrl.text.trim();
    if (text.isEmpty) return;
    await ref.read(nsfwOnlineLibraryProvider.notifier).addWantedCode(text);
    _wantedCtrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final nl = NsfwL10n.of(context);
    final entries = ref.watch(nsfwOnlineLibraryProvider);
    final favorites = entries.where((e) => e.isFavorite).toList(growable: false);
    final wanted = entries.where((e) => e.isWanted).toList(growable: false);
    final history = entries
        .where((e) => e.hasWatchHistory)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.gutter,
            0,
            widget.gutter,
            FiraSpacing.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: SegmentedButton<NsfwLibrarySection>(
                  key: const Key('nsfw_library_segments'),
                  showSelectedIcon: false,
                  style: SegmentedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  segments: [
                    ButtonSegment(
                      value: NsfwLibrarySection.favorites,
                      label: Text(
                        '${nl.segFavorites} (${favorites.length})',
                        key: const Key('nsfw_lib_seg_favorites'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ButtonSegment(
                      value: NsfwLibrarySection.wanted,
                      label: Text(
                        '${nl.segWanted} (${wanted.length})',
                        key: const Key('nsfw_lib_seg_wanted'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ButtonSegment(
                      value: NsfwLibrarySection.history,
                      label: Text(
                        '${nl.segHistory} (${history.length})',
                        key: const Key('nsfw_lib_seg_history'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  selected: {_section},
                  onSelectionChanged: (v) => setState(() => _section = v.first),
                ),
              ),
              if (_section == NsfwLibrarySection.history &&
                  history.isNotEmpty) ...[
                const SizedBox(width: FiraSpacing.xs),
                IconButton(
                  key: const Key('nsfw_online_clear_history_btn'),
                  tooltip: l10n.nsfwOnlineClearHistory,
                  onPressed: () async {
                    await ref
                        .read(nsfwOnlineLibraryProvider.notifier)
                        .clearHistory(includeFavorites: false);
                    if (!context.mounted) return;
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      SnackBar(content: Text(l10n.nsfwOnlineHistoryCleared)),
                    );
                  },
                  icon: const Icon(Icons.delete_sweep_outlined, size: 19),
                ),
              ],
            ],
          ),
        ),
        if (_section == NsfwLibrarySection.wanted)
          Padding(
            padding: EdgeInsets.fromLTRB(
              widget.gutter,
              0,
              widget.gutter,
              FiraSpacing.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('nsfw_wanted_code_input'),
                    controller: _wantedCtrl,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => unawaited(_addWantedCode()),
                    decoration: InputDecoration(
                      hintText: nl.wantedCodeHint,
                      isDense: true,
                      prefixIcon: const Icon(
                        Icons.bookmark_add_outlined,
                        size: 18,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FilledButton(
                  key: const Key('nsfw_wanted_add_btn'),
                  onPressed: () => unawaited(_addWantedCode()),
                  child: Text(nl.addWantedCode),
                ),
              ],
            ),
          ),
        Expanded(
          child: switch (_section) {
            NsfwLibrarySection.favorites => _buildEntryList(
              context,
              listKey: const Key('nsfw_online_favorites_list'),
              entries: favorites,
              emptyTitle: l10n.nsfwOnlineEmptyFavoritesTitle,
              emptyBody: l10n.nsfwOnlineEmptyFavoritesBody,
              showProgress: false,
            ),
            NsfwLibrarySection.wanted => _buildEntryList(
              context,
              listKey: const Key('nsfw_online_wanted_list'),
              entries: wanted,
              emptyTitle: nl.wantedEmptyTitle,
              emptyBody: nl.wantedEmptyBody,
              showProgress: false,
              searchOnTap: true,
            ),
            NsfwLibrarySection.history => _buildEntryList(
              context,
              listKey: const Key('nsfw_online_history_list'),
              entries: history,
              emptyTitle: l10n.nsfwOnlineEmptyHistoryTitle,
              emptyBody: l10n.nsfwOnlineEmptyHistoryBody,
              showProgress: true,
            ),
          },
        ),
      ],
    );
  }

  Widget _buildEntryList(
    BuildContext context, {
    required Key listKey,
    required List<NsfwWatchEntry> entries,
    required String emptyTitle,
    required String emptyBody,
    required bool showProgress,
    bool searchOnTap = false,
  }) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    if (entries.isEmpty) {
      return FiraEmptyState(
        pose: FiraMascotPose.sleeping,
        title: emptyTitle,
        body: emptyBody,
      );
    }

    return ListView.separated(
      key: listKey,
      padding: EdgeInsets.fromLTRB(
        widget.gutter,
        FiraSpacing.xs,
        widget.gutter,
        widget.bottomPadding,
      ),
      itemCount: entries.length,
      separatorBuilder: (_, _) => const SizedBox(height: FiraSpacing.sm),
      itemBuilder: (context, index) {
        final entry = entries[index];
        final summary = NsfwVideoSummary(
          sourceId: entry.sourceId,
          itemId: entry.itemId,
          title: entry.title,
          code: entry.code,
          coverUrl: entry.coverUrl,
          detailUrl: entry.detailUrl,
          actors: entry.actors,
          tags: entry.tags,
          durationSec: entry.durationMs > 0 ? entry.durationMs ~/ 1000 : null,
        );
        return FiraSurfaceCard(
          key: Key('nsfw_library_entry_${entry.itemId}'),
          padding: const EdgeInsets.all(FiraSpacing.sm + 2),
          child: InkWell(
            onTap: () {
              if (searchOnTap || entry.sourceId == 'wanted_manual') {
                widget.onSearchQuery(entry.code ?? entry.title);
              } else {
                widget.onOpenDetail(summary);
              }
            },
            child: Row(
              children: [
                NsfwDiscreetPosterThumb(
                  url: entry.coverUrl,
                  width: 72,
                  height: 48,
                  blurThumbnail: widget.blurThumbnails,
                  fallbackLabel: entry.code ?? entry.title,
                ),
                const SizedBox(width: FiraSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (entry.code != null && entry.code!.isNotEmpty)
                            entry.code!,
                          if (entry.lastStreamLabel != null &&
                              entry.lastStreamLabel!.isNotEmpty)
                            entry.lastStreamLabel!,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      if (showProgress && entry.progressRatio > 0) ...[
                        const SizedBox(height: FiraSpacing.xs),
                        LinearProgressIndicator(
                          key: Key('nsfw_history_progress_${entry.itemId}'),
                          value: entry.progressRatio,
                          minHeight: 3,
                          backgroundColor: colors.surfaceVariant,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            colors.accent,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  key: Key('nsfw_library_delete_${entry.itemId}'),
                  tooltip: NsfwL10n.of(context).delete,
                  onPressed: () => ref
                      .read(nsfwOnlineLibraryProvider.notifier)
                      .removeEntry(entry.key),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
