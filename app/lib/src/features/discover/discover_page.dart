// Official Modular Plugin: Cinema Discovery & Trailers Hub
// (`dev.fira.plugin.official-discover`, default OFF, App Store SAFE).
//
// Strictly metadata & official trailers only (`include_adult=false`), with
// TMDB API Key kept exclusively inside Rust OS keychain (`CRED_TMDB_API_KEY`).
// Cross-matches TMDB results against local SQLite library for instant
// "In Your Library -> Play" badges plus a local Watchlist.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_plugin_rpc_ext.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../plugins/plugin_l10n.dart';
import 'discover_detail_sheet.dart';
import 'discover_spotlight_widgets.dart';

const String kDiscoverWatchlistSettingKey = 'plugins.discover.watchlist_json';

/// Returns the profile-scoped setting key for Discover Watchlist so Kids Mode
/// and family profiles never share or leak watchlist entries across profiles.
String discoverWatchlistSettingKeyForProfile(int? profileId) {
  if (profileId == null || profileId <= 1) {
    return kDiscoverWatchlistSettingKey;
  }
  return '$kDiscoverWatchlistSettingKey.p$profileId';
}

/// Persisted local "Want to Watch" watchlist for Cinema Discovery Hub,
/// strictly scoped to the active family profile.
final discoverWatchlistProvider =
    NotifierProvider<DiscoverWatchlistNotifier, List<FiraDiscoverMediaCard>>(
      DiscoverWatchlistNotifier.new,
    );

class DiscoverWatchlistNotifier extends Notifier<List<FiraDiscoverMediaCard>> {
  int _hydrateGen = 0;
  int? _activeProfileId;

  @override
  List<FiraDiscoverMediaCard> build() {
    final profileId = ref.watch(
      activeFamilyProfileProvider.select((a) => a.asData?.value.id),
    );
    _activeProfileId = profileId;
    final gen = ++_hydrateGen;
    unawaited(_hydrate(profileId, gen));
    return const [];
  }

  Future<void> _hydrate(int? profileId, int gen) async {
    try {
      final key = discoverWatchlistSettingKeyForProfile(profileId);
      final raw = await ref.read(firaCoreProvider).getSetting(key);
      if (!ref.mounted || gen != _hydrateGen) return;
      if (raw == null || raw.trim().isEmpty) {
        state = const [];
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      state = [
        for (final item in decoded)
          if (item is Map<String, dynamic>)
            FiraDiscoverMediaCard.fromJson(item),
      ];
    } catch (_) {}
  }

  bool contains(FiraDiscoverMediaCard card) =>
      state.any((c) => c.watchlistKey == card.watchlistKey);

  Future<void> toggle(FiraDiscoverMediaCard card) async {
    final exists = contains(card);
    final next = exists
        ? state
              .where((c) => c.watchlistKey != card.watchlistKey)
              .toList(growable: false)
        : [card, ...state];
    state = next;
    try {
      final key = discoverWatchlistSettingKeyForProfile(_activeProfileId);
      await ref
          .read(firaCoreProvider)
          .setSetting(
            key,
            jsonEncode([for (final c in next) c.toJson()]),
          );
    } catch (_) {}
  }
}

enum _DiscoverTab { trending, upcoming, watchlist }

class DiscoverPage extends ConsumerStatefulWidget {
  const DiscoverPage({super.key, this.onOpenLibraryItem});

  /// Optional test hook when user taps "In Your Library -> Open/Play".
  final ValueChanged<int>? onOpenLibraryItem;

  @override
  ConsumerState<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends ConsumerState<DiscoverPage> {
  _DiscoverTab _tab = _DiscoverTab.trending;
  DiscoverGenreFilter _selectedGenre = DiscoverGenreFilter.all;
  String _mediaType = 'all'; // all | movie | tv
  String _timeWindow = 'week'; // day | week
  bool _loading = false;
  FiraDiscoverFeedResponse? _feed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadFeed());
    });
  }

  String _tmdbLanguage(Locale locale) {
    return switch (locale.languageCode.toLowerCase()) {
      'ja' => 'ja-JP',
      'zh' =>
        (locale.scriptCode == 'Hant' ||
                locale.countryCode == 'TW' ||
                locale.countryCode == 'HK')
            ? 'zh-TW'
            : 'zh-CN',
      _ => 'en-US',
    };
  }

  Future<void> _loadFeed() async {
    if (_tab == _DiscoverTab.watchlist) return;
    setState(() => _loading = true);
    try {
      final lang = _tmdbLanguage(Localizations.localeOf(context));
      final core = ref.read(firaCoreProvider);
      final resp = _tab == _DiscoverTab.trending
          ? await core.discoverTrending(
              mediaType: _mediaType,
              timeWindow: _timeWindow,
              language: lang,
            )
          : await core.discoverUpcoming(language: lang);
      if (mounted) {
        setState(() {
          _feed = resp;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _feed = FiraDiscoverFeedResponse(
            configured: true,
            items: const [],
            error: '$e',
          );
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final watchlist = ref.watch(discoverWatchlistProvider);
    final canPop = Navigator.of(context).canPop();
    final hasActiveItems = _tab == _DiscoverTab.watchlist
        ? watchlist.isNotEmpty
        : (_feed?.configured == true && (_feed?.items.isNotEmpty ?? false));

    return Scaffold(
      key: const Key('discover_page'),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.sm,
              ),
              child: FiraPageHeader(
                leading: canPop
                    ? IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.arrow_back_rounded),
                      )
                    : null,
                title: pluginText(
                  context,
                  en: 'Cinema Discovery & Trailers',
                  zhHans: '影院发现与预告片',
                  zhHant: '影院探索與預告片',
                  ja: 'シネマ発見 & 予告編',
                ),
                actions: [
                  IconButton(
                    tooltip: pluginText(
                      context,
                      en: 'Refresh',
                      zhHans: '刷新',
                      zhHant: '重新整理',
                      ja: '更新',
                    ),
                    onPressed: _loading ? null : () => unawaited(_loadFeed()),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<_DiscoverTab>(
                    key: const Key('discover_tab_selector'),
                    segments: [
                      ButtonSegment(
                        value: _DiscoverTab.trending,
                        label: Text(
                          pluginText(
                            context,
                            en: 'Trending',
                            zhHans: '热门趋势',
                            zhHant: '熱門趨勢',
                            ja: 'トレンド',
                          ),
                        ),
                      ),
                      ButtonSegment(
                        value: _DiscoverTab.upcoming,
                        label: Text(
                          pluginText(
                            context,
                            en: 'Upcoming',
                            zhHans: '即将上映',
                            zhHant: '即將上映',
                            ja: '公開予定',
                          ),
                        ),
                      ),
                      ButtonSegment(
                        value: _DiscoverTab.watchlist,
                        label: Text(
                          '${pluginText(context, en: "Watchlist", zhHans: "想看清单", zhHant: "想看清單", ja: "ウォッチリスト")} (${watchlist.length})',
                        ),
                      ),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (sel) {
                      setState(() => _tab = sel.first);
                      if (_tab != _DiscoverTab.watchlist) {
                        unawaited(_loadFeed());
                      }
                    },
                  ),
                  if (_tab == _DiscoverTab.trending) ...[
                    ChoiceChip(
                      label: Text(
                        pluginText(
                          context,
                          en: 'All',
                          zhHans: '全部',
                          zhHant: '全部',
                          ja: 'すべて',
                        ),
                      ),
                      selected: _mediaType == 'all',
                      onSelected: (_) {
                        setState(() => _mediaType = 'all');
                        unawaited(_loadFeed());
                      },
                    ),
                    ChoiceChip(
                      label: Text(
                        pluginText(
                          context,
                          en: 'Movies',
                          zhHans: '电影',
                          zhHant: '電影',
                          ja: '映画',
                        ),
                      ),
                      selected: _mediaType == 'movie',
                      onSelected: (_) {
                        setState(() => _mediaType = 'movie');
                        unawaited(_loadFeed());
                      },
                    ),
                    ChoiceChip(
                      label: Text(
                        pluginText(
                          context,
                          en: 'TV',
                          zhHans: '剧集',
                          zhHant: '劇集',
                          ja: 'TV',
                        ),
                      ),
                      selected: _mediaType == 'tv',
                      onSelected: (_) {
                        setState(() => _mediaType = 'tv');
                        unawaited(_loadFeed());
                      },
                    ),
                    ChoiceChip(
                      label: Text(
                        _timeWindow == 'day'
                            ? pluginText(
                                context,
                                en: 'Today',
                                zhHans: '今日',
                                zhHant: '今日',
                                ja: '今日',
                              )
                            : pluginText(
                                context,
                                en: 'This Week',
                                zhHans: '本周',
                                zhHant: '本週',
                                ja: '今週',
                              ),
                      ),
                      selected: true,
                      onSelected: (_) {
                        setState(
                          () => _timeWindow = _timeWindow == 'week'
                              ? 'day'
                              : 'week',
                        );
                        unawaited(_loadFeed());
                      },
                    ),
                  ],
                ],
              ),
            ),
            if (hasActiveItems) ...[
              const SizedBox(height: FiraSpacing.xs),
              DiscoverGenreFilterBar(
                selectedGenre: _selectedGenre,
                gutter: gutter,
                onSelected: (genre) => setState(() => _selectedGenre = genre),
              ),
            ],
            const SizedBox(height: FiraSpacing.sm),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: _buildBody(context, colors, gutter, watchlist),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    FiraColors colors,
    double gutter,
    List<FiraDiscoverMediaCard> watchlist,
  ) {
    if (_tab == _DiscoverTab.watchlist) {
      if (watchlist.isEmpty) {
        return Center(
          child: Padding(
            padding: EdgeInsets.all(gutter),
            child: FiraEmptyState(
              pose: FiraMascotPose.thinking,
              title: pluginText(
                context,
                en: 'Your Watchlist Is Empty',
                zhHans: '想看清单还是空的',
                zhHant: '想看清單還是空的',
                ja: 'ウォッチリストは空です',
              ),
              body: pluginText(
                context,
                en: 'Tap any trending or upcoming title to bookmark it for later.',
                zhHans: '点击任意热门或即将上映的影片，即可加入本地想看清单。',
                zhHant: '點擊任意熱門或即將上映的影片，即可加入本機想看清單。',
                ja: 'トレンドや公開予定の作品をタップして保存できます。',
              ),
              mascotSize: 108,
            ),
          ),
        );
      }
      return _buildFeedContent(context, colors, gutter, watchlist);
    }

    final feed = _feed;
    if (feed == null && _loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (feed == null || !feed.configured) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(gutter),
          child: FiraEmptyState(
            pose: FiraMascotPose.thinking,
            title: pluginText(
              context,
              en: 'Configure Your TMDB API Key',
              zhHans: '请先配置个人 TMDB API Key',
              zhHant: '請先設定個人 TMDB API Key',
              ja: 'TMDB API キーを設定してください',
            ),
            body: pluginText(
              context,
              en: 'Cinema Discovery uses your personal TMDB key stored securely in OS keychain to browse trending titles, trailers, and highlight items already in your local/NAS library.',
              zhHans: '影院发现使用您保存在系统钥匙串中的个人 TMDB 密钥拉取热门榜单与官方预告片，并自动标注片库中已拥有的影片。',
              zhHant: '影院探索使用您儲存在系統鑰匙圈中的個人 TMDB 金鑰取得熱門榜單與官方預告片，並自動標註片庫中已擁有的影片。',
              ja: 'OS キーチェーンに保存された個人の TMDB キーを使用してトレンドや公式予告編を取得し、ローカルライブラリの一致作品を表示します。',
            ),
            mascotSize: 112,
          ),
        ),
      );
    }
    if (feed.error != null && feed.error!.isNotEmpty && feed.items.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(gutter),
          child: FiraEmptyState(
            pose: FiraMascotPose.shocked,
            title: pluginText(
              context,
              en: 'Could Not Load Discovery Feed',
              zhHans: '无法加载发现榜单',
              zhHant: '無法載入探索榜單',
              ja: 'ディスカバリーを読み込めませんでした',
            ),
            body: feed.error!,
            mascotSize: 108,
            primaryAction: FilledButton.icon(
              onPressed: () => unawaited(_loadFeed()),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(
                pluginText(
                  context,
                  en: 'Retry',
                  zhHans: '重试',
                  zhHant: '重試',
                  ja: '再試行',
                ),
              ),
            ),
          ),
        ),
      );
    }
    return _buildFeedContent(context, colors, gutter, feed.items);
  }

  void _openCardDetail(FiraDiscoverMediaCard card) {
    unawaited(
      showDiscoverDetailSheet(
        context,
        card: card,
        onOpenLibraryItem: widget.onOpenLibraryItem,
      ),
    );
  }

  Widget _buildFeedContent(
    BuildContext context,
    FiraColors colors,
    double gutter,
    List<FiraDiscoverMediaCard> rawItems,
  ) {
    final filtered = filterDiscoverByGenre(rawItems, _selectedGenre);
    if (rawItems.isNotEmpty && filtered.isEmpty) {
      return DiscoverGenreEmptyState(
        genre: _selectedGenre,
        gutter: gutter,
        onReset: () => setState(() => _selectedGenre = DiscoverGenreFilter.all),
      );
    }
    final spotlightItems = selectDiscoverSpotlightItems(filtered, maxItems: 5);
    final grid = _buildGrid(context, colors, gutter, filtered);
    if (spotlightItems.isEmpty) return grid;
    return NestedScrollView(
      key: const Key('discover_nested_scroll'),
      headerSliverBuilder: (_, _) => [
        SliverToBoxAdapter(
          child: DiscoverHeroSpotlight(
            items: spotlightItems,
            gutter: gutter,
            onTapCard: _openCardDetail,
          ),
        ),
      ],
      body: grid,
    );
  }

  Widget _buildGrid(
    BuildContext context,
    FiraColors colors,
    double gutter,
    List<FiraDiscoverMediaCard> items,
  ) {
    final bottomClearance = FiraAdaptiveInfo.of(
      context,
    ).shellBottomClearanceFor(context);
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.xs,
        gutter,
        bottomClearance,
      ),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 190,
        childAspectRatio: 0.58,
        crossAxisSpacing: FiraSpacing.md,
        mainAxisSpacing: FiraSpacing.md,
      ),
      itemCount: items.length,
      itemBuilder: (ctx, idx) {
        final card = items[idx];
        return RepaintBoundary(
          child: FiraSurfaceCard(
            key: Key('discover_card_${card.tmdbId}'),
            padding: EdgeInsets.zero,
            onTap: () => _openCardDetail(card),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(
                        color: colors.surfaceElevated,
                        child: card.posterUrl != null &&
                                card.posterUrl!.isNotEmpty
                            ? Image.network(
                                card.posterUrl!,
                                fit: BoxFit.cover,
                                cacheWidth: 360,
                                gaplessPlayback: true,
                                filterQuality: FilterQuality.low,
                                errorBuilder: (_, _, _) => Icon(
                                  Icons.movie_outlined,
                                  color: colors.onSurfaceVariant,
                                ),
                              )
                            : Icon(
                                Icons.movie_outlined,
                                color: colors.onSurfaceVariant,
                              ),
                      ),
                      if (card.isInLibrary)
                        Positioned(
                          top: FiraSpacing.xs,
                          left: FiraSpacing.xs,
                          child: FiraMetaTag(
                            key: Key('discover_in_library_badge_${card.tmdbId}'),
                            label: pluginText(
                              context,
                              en: 'In Library',
                              zhHans: '片库已有',
                              zhHant: '片庫已有',
                              ja: 'ライブラリ済',
                            ),
                            tone: FiraMetaTagTone.success,
                          ),
                        ),
                      if (card.rating != null && card.rating! > 0)
                        Positioned(
                          bottom: FiraSpacing.xs,
                          right: FiraSpacing.xs,
                          child: FiraCinemaOverlayBadge(
                            label: '★ ${card.rating!.toStringAsFixed(1)}',
                          ),
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(FiraSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        card.mediaType == 'tv' ? 'TV' : 'Movie',
                        if (card.year != null) '${card.year}',
                      ].join(' · '),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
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
