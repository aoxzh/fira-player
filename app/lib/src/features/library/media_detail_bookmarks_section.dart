// F2: Media Detail Saved Scenes / Video Bookmarks Horizontal Jump Strip.
//
// Displays timestamped bookmarks saved for the active item under the active
// family profile right inside `MediaDetailPage`. Tapping any scene card jumps
// straight into `VideoPlayerPage` at `bookmark.positionMs`.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_motion.dart';
import '../player/player_bookmarks_sheet.dart';
import 'bookmarks_hub_page.dart';

String _detailBmL10n(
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

/// Loads video bookmarks for [itemUid] scoped to the active family profile.
final itemVideoBookmarksProvider =
    FutureProvider.family<List<FiraVideoBookmark>, String>((
      ref,
      itemUid,
    ) async {
      final clean = itemUid.trim();
      if (clean.isEmpty) return const [];
      ref.watch(libraryRefreshTickProvider);
      final active = await ref.watch(activeFamilyProfileProvider.future);
      final repo = FiraBookmarkRepository(core: ref.read(firaCoreProvider));
      final list = await repo.listBookmarks(
        itemUid: clean,
        profileId: active.id,
      );
      if (active.isOwner && active.id != 0) {
        // Seamlessly surface legacy pre-v0.4.3 profileId=0 bookmarks for Owner.
        final legacy = await repo.listBookmarks(itemUid: clean, profileId: 0);
        if (legacy.isNotEmpty) {
          final seenIds = <int>{for (final b in list) b.id};
          final merged = <FiraVideoBookmark>[
            ...list,
            for (final b in legacy)
              if (seenIds.add(b.id)) b,
          ]..sort((a, b) => a.positionMs.compareTo(b.positionMs));
          return merged;
        }
      }
      return list;
    });

/// Horizontal Saved Scenes / Video Bookmarks jump strip for `MediaDetailPage`.
class MediaDetailBookmarksSection extends ConsumerWidget {
  const MediaDetailBookmarksSection({
    super.key,
    required this.itemUid,
    required this.onJumpToPositionMs,
    this.initialBookmarks,
  });

  final String itemUid;
  final ValueChanged<int> onJumpToPositionMs;
  @visibleForTesting
  final List<FiraVideoBookmark>? initialBookmarks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bookmarks =
        initialBookmarks ??
        ref.watch(itemVideoBookmarksProvider(itemUid)).asData?.value ??
        const <FiraVideoBookmark>[];
    if (bookmarks.isEmpty) return const SizedBox.shrink();

    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      key: const Key('media_detail_bookmarks_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FiraSectionHeader(
          title: _detailBmL10n(
            locale,
            en: 'Saved Scenes',
            zhHans: '已保存场景书签',
            zhHant: '已儲存場景書籤',
            ja: '保存済みシーン',
          ),
          count: bookmarks.length,
          trailing: TextButton.icon(
            key: const Key('detail_open_bookmarks_hub_btn'),
            onPressed: () => Navigator.of(context).push(
              FiraCinemaPageRoute<void>(
                builder: (_) => const BookmarksHubPage(),
              ),
            ),
            icon: const Icon(Icons.bookmarks_outlined, size: 16),
            label: Text(
              _detailBmL10n(
                locale,
                en: 'All Bookmarks',
                zhHans: '全部书签',
                zhHant: '全部書籤',
                ja: 'すべて見る',
              ),
            ),
          ),
        ),
        const SizedBox(height: FiraSpacing.sm),
        SizedBox(
          height: 92,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: bookmarks.length,
            separatorBuilder: (_, _) => const SizedBox(width: FiraSpacing.sm),
            itemBuilder: (ctx, idx) {
              final bm = bookmarks[idx];
              final label = bm.label.trim().isNotEmpty
                  ? bm.label.trim()
                  : formatBookmarkTimestampMs(bm.positionMs);
              return SizedBox(
                width: 210,
                child: FiraSurfaceCard(
                  padding: EdgeInsets.zero,
                  child: Material(
                    type: MaterialType.transparency,
                    borderRadius: BorderRadius.circular(FiraRadius.card),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: Key('detail_bookmark_card_${bm.id}'),
                      onTap: () => onJumpToPositionMs(bm.positionMs),
                      child: Padding(
                        padding: const EdgeInsets.all(FiraSpacing.sm + 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                FiraMetaTag(
                                  label: formatBookmarkTimestampMs(
                                    bm.positionMs,
                                  ),
                                  tone: FiraMetaTagTone.accent,
                                ),
                                const Spacer(),
                                InkWell(
                                  key: Key('detail_bookmark_delete_${bm.id}'),
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.pill,
                                  ),
                                  onTap: () async {
                                    final repo = FiraBookmarkRepository(
                                      core: ref.read(firaCoreProvider),
                                    );
                                    await repo.deleteBookmark(
                                      id: bm.id,
                                      itemUid: bm.itemUid,
                                      profileId: bm.profileId,
                                    );
                                    ref
                                        .read(
                                          libraryRefreshTickProvider.notifier,
                                        )
                                        .bump();
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 15,
                                      color: colors.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              bm.note.trim().isNotEmpty
                                  ? bm.note.trim()
                                  : _detailBmL10n(
                                      locale,
                                      en: 'Tap to jump to scene',
                                      zhHans: '点击直接跳转至此场景',
                                      zhHant: '點擊直接跳轉至此場景',
                                      ja: 'タップしてシーンへ移動',
                                    ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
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
  }
}
