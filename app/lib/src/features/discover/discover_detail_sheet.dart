// Detail sheet for Cinema Discovery & Trailers Hub:
// - Displays TMDB metadata, Watchlist toggle, "Play / Open from Library" CTA
//   when matched in local SQLite library, and official TMDB trailer links.

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_plugin_rpc_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_motion.dart';
import '../library/media_detail_page.dart';
import '../plugins/plugin_l10n.dart';
import 'discover_page.dart';

Future<void> showDiscoverDetailSheet(
  BuildContext context, {
  required FiraDiscoverMediaCard card,
  ValueChanged<int>? onOpenLibraryItem,
}) => showFiraAdaptiveSheet<void>(
  context: context,
  title: card.title,
  maxDialogWidth: 600,
  builder: (_) => _DiscoverDetailSheetBody(
    card: card,
    onOpenLibraryItem: onOpenLibraryItem,
  ),
);

class _DiscoverDetailSheetBody extends ConsumerStatefulWidget {
  const _DiscoverDetailSheetBody({
    required this.card,
    this.onOpenLibraryItem,
  });

  final FiraDiscoverMediaCard card;
  final ValueChanged<int>? onOpenLibraryItem;

  @override
  ConsumerState<_DiscoverDetailSheetBody> createState() =>
      _DiscoverDetailSheetBodyState();
}

class _DiscoverDetailSheetBodyState
    extends ConsumerState<_DiscoverDetailSheetBody> {
  bool _loadingVideos = true;
  List<FiraDiscoverVideoItem> _videos = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadVideos());
    });
  }

  Future<void> _loadVideos() async {
    try {
      final resp = await ref
          .read(firaCoreProvider)
          .discoverVideos(
            mediaType: widget.card.mediaType,
            tmdbId: widget.card.tmdbId,
          );
      if (mounted) {
        setState(() {
          _videos = resp.videos;
          _loadingVideos = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingVideos = false);
    }
  }

  Future<void> _openInLibrary() async {
    final itemId = widget.card.inLibraryItemId;
    if (itemId == null || itemId <= 0) return;

    // Enforce active family profile / Kids Mode content rating restrictions
    // before opening any local library item.
    FiraUserProfile? activeProfile;
    try {
      activeProfile = await ref.read(activeFamilyProfileProvider.future);
    } catch (_) {
      activeProfile = ref.read(activeFamilyProfileProvider).asData?.value;
    }
    final hasRatingRestriction =
        activeProfile != null &&
        (activeProfile.isKids || activeProfile.maxRating != null);
    if (hasRatingRestriction) {
      var allowed = false;
      try {
        final scoped = await ref
            .read(firaCoreProvider)
            .listMediaForProfile(profileId: activeProfile.id, limit: 500);
        allowed = scoped.any((m) => m.id == itemId);
      } catch (_) {
        allowed = false;
      }
      if (!allowed) {
        if (!mounted) return;
        final l10n = Localizations.of<AppLocalizations>(
          context,
          AppLocalizations,
        );
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              l10n?.mediaProfileRestrictedBody ??
                  pluginText(
                    context,
                    en: 'This title is restricted by the active family profile content rating.',
                    zhHans: '该影片受当前家庭档案内容分级限制，无法打开。',
                    zhHant: '此影片受目前家庭檔案內容分級限制，無法開啟。',
                    ja: 'このタイトルは現在のファミリープロフィールの年齢制限により制限されています。',
                  ),
            ),
          ),
        );
        return;
      }
    }

    if (widget.onOpenLibraryItem != null) {
      widget.onOpenLibraryItem!(itemId);
      return;
    }
    try {
      final detail = await ref.read(firaCoreProvider).getMediaDetail(itemId);
      if (detail == null || !mounted) return;
      Navigator.of(context).pop();
      await Navigator.of(context).push(
        FiraCinemaPageRoute<void>(
          builder: (_) => MediaDetailPage(
            initialItem: detail.summary,
            initialDetail: detail,
          ),
        ),
      );
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final colors = context.firaColors;
    final watchlist = ref.watch(discoverWatchlistProvider);
    final inWatchlist = watchlist.any((c) => c.watchlistKey == card.watchlistKey);

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              FiraMetaTag(label: card.mediaType == 'tv' ? 'TV' : 'MOVIE'),
              if (card.year != null) FiraMetaTag(label: '${card.year}'),
              if (card.rating != null && card.rating! > 0)
                FiraMetaTag(label: '★ ${card.rating!.toStringAsFixed(1)}'),
              if (card.isInLibrary)
                FiraMetaTag(
                  label: pluginText(
                    context,
                    en: 'In Your Library',
                    zhHans: '已在本地片库',
                    zhHant: '已在本機片庫',
                    ja: 'ライブラリに所持',
                  ),
                  tone: FiraMetaTagTone.success,
                ),
            ],
          ),
          if (card.overview != null && card.overview!.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.md),
            Text(
              card.overview!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            children: [
              if (card.isInLibrary)
                FilledButton.icon(
                  key: const Key('discover_detail_play_library_btn'),
                  onPressed: () => unawaited(_openInLibrary()),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(
                    pluginText(
                      context,
                      en: 'Open in Library',
                      zhHans: '在片库中打开播放',
                      zhHant: '在片庫中開啟播放',
                      ja: 'ライブラリで開く',
                    ),
                  ),
                ),
              OutlinedButton.icon(
                key: const Key('discover_detail_watchlist_btn'),
                onPressed: () => unawaited(
                  ref.read(discoverWatchlistProvider.notifier).toggle(card),
                ),
                icon: Icon(
                  inWatchlist
                      ? Icons.bookmark_added_rounded
                      : Icons.bookmark_add_outlined,
                  size: 18,
                ),
                label: Text(
                  inWatchlist
                      ? pluginText(
                          context,
                          en: 'In Watchlist',
                          zhHans: '已加入想看',
                          zhHant: '已加入想看',
                          ja: 'ウォッチリスト済',
                        )
                      : pluginText(
                          context,
                          en: 'Add to Watchlist',
                          zhHans: '加入想看清单',
                          zhHant: '加入想看清單',
                          ja: 'ウォッチリストに追加',
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.lg),
          FiraSectionHeader(
            title: pluginText(
              context,
              en: 'Official Trailers & Clips',
              zhHans: '官方预告片与花絮',
              zhHant: '官方預告片與花絮',
              ja: '公式予告編 & クリップ',
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          if (_loadingVideos)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: FiraSpacing.md),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_videos.isEmpty)
            Text(
              pluginText(
                context,
                en: 'No official trailers available from TMDB for this title.',
                zhHans: 'TMDB 暂无该作品的官方预告片。',
                zhHant: 'TMDB 暫無該作品的官方預告片。',
                ja: 'この作品の公式予告編は TMDB にありません。',
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            )
          else
            Column(
              children: [
                for (final v in _videos.take(8))
                  Padding(
                    padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
                    child: FiraSurfaceCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.md,
                        vertical: FiraSpacing.sm,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.ondemand_video_rounded,
                            size: 20,
                            color: colors.accent,
                          ),
                          const SizedBox(width: FiraSpacing.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  v.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  '${v.site} · ${v.videoType}${v.official ? " · Official" : ""}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(
                                        color: colors.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          if (v.url != null)
                            IconButton(
                              tooltip: pluginText(
                                context,
                                en: 'Copy Official Trailer URL',
                                zhHans: '复制预告片链接',
                                zhHant: '複製預告片連結',
                                ja: '予告編 URL をコピー',
                              ),
                              onPressed: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: v.url!),
                                );
                                if (!context.mounted) return;
                                ScaffoldMessenger.maybeOf(context)
                                    ?.showSnackBar(
                                      SnackBar(content: Text(v.url!)),
                                    );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 18),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
