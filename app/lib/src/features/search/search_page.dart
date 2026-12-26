// 多语言极速检索页（拼音全拼/首字母、简繁互通、日文假名/罗马字），
// 支持历史搜索持久化、分组结果（电影 / 剧集与番剧 / 片单 / 演职员）与右键快捷菜单。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../layout/tv_focus.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../library/collections_page.dart';
import '../library/media_context_menu.dart';
import '../library/media_detail_page.dart';
import '../library/media_detail_sections.dart';
import '../library/person_detail_page.dart';
import '../library/poster_card.dart';
import '../sources/direct_item_detail_page.dart';
import '../sources/direct_server_browser_page.dart';
import '../sources/direct_server_browser_widgets.dart';

/// SQLite setting key storing recent search queries (max 10).
const String searchRecentQueriesSettingKey = 'search.recent_queries';
const int kMaxRecentSearchQueries = 10;

/// 平板/桌面搜索框最大宽度（居中悬浮 Liquid Glass 搜索条）。
const double kSearchBarMaxWidth = 680.0;

/// 根据自适应窗口分级计算搜索结果网格卡片最大列宽。
double resolveSearchGridMaxExtent(FiraAdaptiveInfo adaptive) =>
    switch (adaptive.widthClass) {
      WindowWidthClass.compact => 164.0,
      WindowWidthClass.medium => 176.0,
      WindowWidthClass.expanded => 186.0,
      WindowWidthClass.large || WindowWidthClass.extraLarge => 196.0,
    };

/// Decodes a JSON list of recent search queries safely.
List<String> decodeRecentSearchQueries(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <String>[];
    final seen = <String>{};
    for (final entry in decoded) {
      final q = entry?.toString().trim() ?? '';
      if (q.isNotEmpty && seen.add(q.toLowerCase())) {
        out.add(q);
        if (out.length >= kMaxRecentSearchQueries) break;
      }
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Prepends [query] into [existing], deduplicating case-insensitively and capping at 10.
List<String> recordRecentSearchQuery(List<String> existing, String query) {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return existing;
  final needle = trimmed.toLowerCase();
  return <String>[
    trimmed,
    for (final q in existing)
      if (q.toLowerCase() != needle) q,
  ].take(kMaxRecentSearchQueries).toList(growable: false);
}

/// 36 keys laid out as an embedded 6×6 DPAD A–Z / 0–9 TV keyboard.
const List<String> kTvSearchKeyboardKeys = <String>[
  'A', 'B', 'C', 'D', 'E', 'F',
  'G', 'H', 'I', 'J', 'K', 'L',
  'M', 'N', 'O', 'P', 'Q', 'R',
  'S', 'T', 'U', 'V', 'W', 'X',
  'Y', 'Z', '0', '1', '2', '3',
  '4', '5', '6', '7', '8', '9',
];

/// Federated search result bucket for one Zero-Index Direct Mode remote server.
@immutable
class SearchRemoteServerGroup {
  const SearchRemoteServerGroup({
    required this.source,
    this.items = const [],
    this.totalCount = 0,
    this.error,
  });

  final FiraSource source;
  final List<FiraDirectMediaItem> items;
  final int totalCount;
  final String? error;
}

enum _SearchKindFilter { all, movie, series, people, uhdHdr, remote }

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    this.initialQuery,
    this.initialResults,
    this.initialCollections,
    this.initialPeople,
    this.initialRemoteGroups,
  });

  final String? initialQuery;
  final List<FiraMediaItem>? initialResults;
  final List<FiraCollectionSummary>? initialCollections;
  final List<FiraPersonDetail>? initialPeople;
  final List<SearchRemoteServerGroup>? initialRemoteGroups;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  static const int _remoteSearchLimit = 24;
  static const Duration _remoteSearchTimeout = Duration(seconds: 6);

  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  List<FiraMediaItem> _results = const [];
  List<FiraCollectionSummary> _matchedCollections = const [];
  List<FiraPersonDetail> _matchedPeople = const [];
  List<SearchRemoteServerGroup> _remoteGroups = const [];
  List<String> _recentQueries = const [];
  _SearchKindFilter _filter = _SearchKindFilter.all;
  bool _searching = false;
  bool _searchingRemote = false;
  bool _hasDirectSources = false;
  bool _useSystemIme = false;
  bool _focused = false;
  int _searchGen = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery ?? '');
    if (widget.initialResults != null) {
      _results = widget.initialResults!;
    }
    if (widget.initialCollections != null) {
      _matchedCollections = widget.initialCollections!;
    }
    if (widget.initialPeople != null) {
      _matchedPeople = widget.initialPeople!;
    }
    if (widget.initialRemoteGroups != null) {
      _remoteGroups = widget.initialRemoteGroups!;
      _hasDirectSources = _remoteGroups.isNotEmpty;
    }
    _focusNode.addListener(_onFocusChanged);
    unawaited(_loadRecentQueries());
  }

  Future<void> _loadRecentQueries() async {
    try {
      final saved = await ref
          .read(firaCoreProvider)
          .getSetting(searchRecentQueriesSettingKey);
      if (!mounted) return;
      final decoded = decodeRecentSearchQueries(saved);
      if (decoded.isNotEmpty) {
        setState(() => _recentQueries = decoded);
      }
    } catch (_) {}
  }

  Future<void> _saveRecentQuery(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    final next = recordRecentSearchQuery(_recentQueries, trimmed);
    if (mounted) setState(() => _recentQueries = next);
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(searchRecentQueriesSettingKey, jsonEncode(next));
    } catch (_) {}
  }

  Future<void> _removeRecentQuery(String query) async {
    final next = _recentQueries
        .where((q) => q.toLowerCase() != query.toLowerCase())
        .toList(growable: false);
    if (mounted) setState(() => _recentQueries = next);
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(searchRecentQueriesSettingKey, jsonEncode(next));
    } catch (_) {}
  }

  Future<void> _clearRecentQueries() async {
    if (mounted) setState(() => _recentQueries = const []);
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(searchRecentQueriesSettingKey, '[]');
    } catch (_) {}
  }

  void _onFocusChanged() {
    if (!mounted || _focused == _focusNode.hasFocus) return;
    setState(() => _focused = _focusNode.hasFocus);
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      _searchGen++;
      setState(() {
        _results = const [];
        _matchedCollections = const [];
        _matchedPeople = const [];
        _remoteGroups = const [];
        _filter = _SearchKindFilter.all;
        _searching = false;
        _searchingRemote = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    _debounce = Timer(const Duration(milliseconds: 120), () {
      unawaited(_runSearch(q));
    });
  }

  void _onSubmitted(String value) {
    final q = value.trim();
    if (q.isEmpty) return;
    _debounce?.cancel();
    unawaited(_saveRecentQuery(q));
    setState(() {
      _searching = true;
      _error = null;
    });
    unawaited(_runSearch(q));
  }

  void _applyRecentQuery(String query) {
    _controller
      ..text = query
      ..selection = TextSelection.collapsed(offset: query.length);
    _onSubmitted(query);
  }

  void _appendTvKey(String key) {
    final next = '${_controller.text}$key';
    _controller
      ..text = next
      ..selection = TextSelection.collapsed(offset: next.length);
    _onQueryChanged(next);
  }

  void _backspaceTvKey() {
    final current = _controller.text;
    if (current.isEmpty) return;
    final next = current.substring(0, current.length - 1);
    _controller
      ..text = next
      ..selection = TextSelection.collapsed(offset: next.length);
    _onQueryChanged(next);
  }

  void _clearTvKey() {
    if (_controller.text.isEmpty) return;
    _controller.clear();
    _onQueryChanged('');
  }

  void _toggleTvSystemIme(bool useSystemIme) {
    setState(() => _useSystemIme = useSystemIme);
    if (useSystemIme) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    } else {
      _focusNode.unfocus();
    }
  }

  Future<void> _runSearch(String q) async {
    final gen = ++_searchGen;
    final core = ref.read(firaCoreProvider);
    final needle = q.toLowerCase();

    // Fire federated direct-mode remote server search concurrently so local
    // SQLite results remain instant and never block on network I/O.
    unawaited(_runRemoteSearch(q, gen));

    try {
      final hits = await core.searchMedia(q);

      // Match local collections by name/description.
      var matchedCols = const <FiraCollectionSummary>[];
      try {
        final allCols =
            ref.read(collectionsProvider).asData?.value ??
            await core.listCollections();
        matchedCols = allCols
            .where(
              (c) =>
                  c.name.toLowerCase().contains(needle) ||
                  c.description.toLowerCase().contains(needle),
            )
            .toList(growable: false);
      } catch (_) {}

      // Match people via existing bridge APIs.
      var matchedPeople = const <FiraPersonDetail>[];
      try {
        final personId = await core.findPersonByName(q);
        if (personId != null && personId > 0) {
          final detail = await core.getPersonDetail(personId);
          if (detail != null) {
            matchedPeople = [detail];
          }
        }
      } catch (_) {}

      if (!mounted || gen != _searchGen || _controller.text.trim() != q) return;
      setState(() {
        _results = hits;
        _matchedCollections = matchedCols;
        _matchedPeople = matchedPeople;
        _searching = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _results = const [];
        _matchedCollections = const [];
        _matchedPeople = const [];
        _searching = false;
        _error = '$e';
      });
    }
  }

  Future<void> _runRemoteSearch(String q, int gen) async {
    final core = ref.read(firaCoreProvider);
    List<FiraSource> allSources;
    try {
      allSources =
          ref.read(sourcesProvider).asData?.value ?? await core.listSources();
    } catch (_) {
      return;
    }
    final directSources = allSources
        .where((s) => s.enabled && s.scanMode == 'direct')
        .toList(growable: false);
    if (directSources.isEmpty) {
      if (!mounted || gen != _searchGen) return;
      if (_searchingRemote || _remoteGroups.isNotEmpty || _hasDirectSources) {
        setState(() {
          _hasDirectSources = false;
          _searchingRemote = false;
          _remoteGroups = const [];
        });
      }
      return;
    }

    if (!mounted || gen != _searchGen || _controller.text.trim() != q) return;
    setState(() {
      _hasDirectSources = true;
      _searchingRemote = true;
      _remoteGroups = const [];
    });

    final groups = await Future.wait<SearchRemoteServerGroup>(
      directSources.map((src) async {
        try {
          final page = await core
              .directBrowseItems(
                src.id,
                searchTerm: q,
                limit: _remoteSearchLimit,
                offset: 0,
              )
              .timeout(_remoteSearchTimeout);
          return SearchRemoteServerGroup(
            source: src,
            items: page.items,
            totalCount: page.totalCount > 0
                ? page.totalCount
                : page.items.length,
          );
        } catch (e) {
          return SearchRemoteServerGroup(source: src, error: '$e');
        }
      }),
    );

    if (!mounted || gen != _searchGen || _controller.text.trim() != q) return;
    setState(() {
      _remoteGroups = groups;
      _searchingRemote = false;
    });
  }

  int get _remoteHitCount =>
      _remoteGroups.fold<int>(0, (sum, g) => sum + g.items.length);

  bool get _hasRemoteActivity =>
      _searchingRemote ||
      _remoteGroups.any((g) => g.items.isNotEmpty || g.error != null);

  List<FiraMediaItem> get _movieResults => _results
      .where(
        (m) => m.kind != 'series' && m.kind != 'anime' && m.kind != 'episode',
      )
      .toList(growable: false);

  List<FiraMediaItem> get _seriesResults => _results
      .where(
        (m) => m.kind == 'series' || m.kind == 'anime' || m.kind == 'episode',
      )
      .toList(growable: false);

  List<FiraMediaItem> get _filteredResults {
    return switch (_filter) {
      _SearchKindFilter.all => _results,
      _SearchKindFilter.movie => _movieResults,
      _SearchKindFilter.series => _seriesResults,
      _SearchKindFilter.people || _SearchKindFilter.remote => const [],
      _SearchKindFilter.uhdHdr =>
        _results
            .where((m) => m.resolutionBadge == '4K' || m.hdrBadge != null)
            .toList(growable: false),
    };
  }

  static String _t(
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

  Widget _buildPeopleWrap(
    BuildContext context,
    AppLocalizations l10n,
    FiraColors colors,
    TextTheme textTheme,
  ) => Wrap(
    spacing: FiraSpacing.sm,
    runSpacing: FiraSpacing.sm,
    children: [
      for (final person in _matchedPeople)
        InkWell(
          key: Key('search_person_${person.id}'),
          onTap: () => _openPerson(person),
          borderRadius: BorderRadius.circular(FiraRadius.pill),
          child: Container(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.xs + 2,
              FiraSpacing.xs + 2,
              FiraSpacing.md,
              FiraSpacing.xs + 2,
            ),
            decoration: BoxDecoration(
              color: colors.surfaceElevated,
              borderRadius: BorderRadius.circular(FiraRadius.pill),
              border: Border.all(color: colors.hairlineBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SearchPersonAvatar(person: person),
                const SizedBox(width: FiraSpacing.sm),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      person.name,
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (person.credits.isNotEmpty)
                      Text(
                        l10n.searchPersonCreditsCount(person.credits.length),
                        style: textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
    ],
  );

  Future<void> _openDetail(FiraMediaItem item) async {
    final q = _controller.text.trim();
    if (q.isNotEmpty) unawaited(_saveRecentQuery(q));
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => MediaDetailPage(initialItem: item),
      ),
    );
  }

  Future<void> _openPerson(FiraPersonDetail person) async {
    final q = _controller.text.trim();
    if (q.isNotEmpty) unawaited(_saveRecentQuery(q));
    final parsedRoles = person.roles.map(parsePersonRole).toSet().toList();
    final data = PersonDetailData(
      name: person.name,
      originalName: person.originalName,
      avatarPath: person.profileImagePath,
      roles: parsedRoles.isEmpty ? const [PersonRole.actor] : parsedRoles,
      biography: person.biography,
      credits: [
        for (final c in person.credits)
          PersonCreditEntry.fromMediaItem(
            c.item,
            role: parsePersonRole(c.role),
            character: c.characterName,
          ),
      ],
    );
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => PersonDetailPage(
          person: data,
          onCreditTap: (credit) {
            final match = person.credits
                .where((c) => c.item.id == credit.itemId)
                .map((c) => c.item)
                .firstOrNull;
            if (match != null) {
              Navigator.of(context).push(
                FiraCinemaPageRoute<void>(
                  builder: (_) => MediaDetailPage(initialItem: match),
                ),
              );
            }
          },
        ),
      ),
    );
  }

  Future<void> _openCollection() async {
    final q = _controller.text.trim();
    if (q.isNotEmpty) unawaited(_saveRecentQuery(q));
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(builder: (_) => const CollectionsPage()),
    );
  }

  Future<void> _openRemoteItem(
    FiraSource source,
    FiraDirectMediaItem item,
  ) async {
    final q = _controller.text.trim();
    if (q.isNotEmpty) unawaited(_saveRecentQuery(q));
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => DirectItemDetailPage(
          source: source,
          remoteId: item.remoteId,
          initialItem: item,
        ),
      ),
    );
  }

  Future<void> _openRemoteServer(FiraSource source) async {
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => DirectServerBrowserPage(source: source),
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  Widget _buildSearchPosterTile(BuildContext context, FiraMediaItem item, int idx) {
    return FiraEntrance(
      staggerIndex: idx,
      offset: const Offset(0, 12),
      child: FiraPressScale(
        pressedScale: 0.97,
        hoverScale: 1.0,
        borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
        child: PosterCard(
          item: item,
          onTap: () => _openDetail(item),
          onSecondaryTapUp: (pos) => handleMediaCardSecondaryTap(
            context: context,
            ref: ref,
            item: item,
            globalPosition: pos,
          ),
          onLongPress: () =>
              handleMediaCardLongPress(context: context, ref: ref, item: item),
        ),
      ),
    );
  }

  Widget _buildPosterSliverGrid(
    List<FiraMediaItem> items,
    double gutter,
    double maxCrossAxisExtent,
  ) => SliverPadding(
    padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
    sliver: SliverGrid(
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: maxCrossAxisExtent,
        childAspectRatio: 0.58,
        mainAxisSpacing: FiraSpacing.lg,
        crossAxisSpacing: FiraSpacing.md,
      ),
      delegate: SliverChildBuilderDelegate(
        (context, idx) => _buildSearchPosterTile(context, items[idx], idx),
        childCount: items.length,
      ),
    ),
  );

  List<Widget> _buildRemoteSectionSlivers(
    BuildContext context, {
    required Locale locale,
    required double gutter,
    required double maxCrossAxisExtent,
  }) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final remoteTitle = _t(
      locale,
      en: 'Remote Servers',
      zhHans: '远程服务器',
      zhHant: '遠端伺服器',
      ja: 'リモートサーバー',
    );
    final slivers = <Widget>[
      SliverPadding(
        padding: EdgeInsets.fromLTRB(
          gutter,
          FiraSpacing.sm,
          gutter,
          FiraSpacing.sm,
        ),
        sliver: SliverToBoxAdapter(
          child: FiraSectionHeader(
            key: const Key('search_section_remote'),
            title: remoteTitle,
            count: _remoteHitCount > 0 ? _remoteHitCount : null,
          ),
        ),
      ),
    ];

    if (_searchingRemote) {
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
          sliver: SliverToBoxAdapter(
            child: Row(
              key: const Key('search_remote_loading'),
              children: [
                SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.accent,
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                Text(
                  _t(
                    locale,
                    en: 'Searching remote servers…',
                    zhHans: '正在检索远程直连服务器…',
                    zhHant: '正在搜尋遠端直連伺服器…',
                    ja: 'リモートサーバーを検索中…',
                  ),
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return slivers;
    }

    for (final group in _remoteGroups) {
      if (group.items.isEmpty && group.error == null) continue;
      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.xs,
            gutter,
            FiraSpacing.xs,
          ),
          sliver: SliverToBoxAdapter(
            child: Row(
              key: Key('search_remote_server_header_${group.source.id}'),
              children: [
                Icon(
                  Icons.dns_outlined,
                  size: 16,
                  color: group.error != null
                      ? colors.warning
                      : colors.onSurfaceVariant,
                ),
                const SizedBox(width: FiraSpacing.xs + 2),
                Expanded(
                  child: Text(
                    group.error != null
                        ? '${group.source.name} · ${_t(locale, en: 'Unavailable', zhHans: '暂时不可用', zhHant: '暫時無法連線', ja: '接続できません')}'
                        : '${group.source.name} (${group.totalCount})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelLarge?.copyWith(
                      color: group.error != null
                          ? colors.warning
                          : colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (group.error == null && group.items.isNotEmpty)
                  TextButton(
                    key: Key('search_remote_browse_${group.source.id}'),
                    onPressed: () => _openRemoteServer(group.source),
                    child: Text(
                      _t(
                        locale,
                        en: 'Browse',
                        zhHans: '浏览服务器',
                        zhHant: '瀏覽伺服器',
                        ja: 'サーバーを開く',
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      if (group.items.isNotEmpty) {
        slivers.add(
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: maxCrossAxisExtent,
                childAspectRatio: 0.58,
                mainAxisSpacing: FiraSpacing.lg,
                crossAxisSpacing: FiraSpacing.md,
              ),
              delegate: SliverChildBuilderDelegate((context, idx) {
                final item = group.items[idx];
                return DirectPosterCard(
                  item: item,
                  onTap: () => _openRemoteItem(group.source, item),
                );
              }, childCount: group.items.length),
            ),
          ),
        );
      }
    }

    return slivers;
  }

  Widget _buildGroupedResults(
    BuildContext context, {
    required AppLocalizations l10n,
    required Locale locale,
    required double gutter,
    required double maxCrossAxisExtent,
    required double bottomClearance,
  }) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final movies = _movieResults;
    final series = _seriesResults;

    SliverPadding headerSliver(Key key, String title, int count) =>
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.sm, gutter, FiraSpacing.sm),
          sliver: SliverToBoxAdapter(
            child: FiraSectionHeader(key: key, title: title, count: count),
          ),
        );

    return CustomScrollView(
      key: ValueKey(
        'search_grouped_${movies.length}_${series.length}_${_matchedCollections.length}_${_matchedPeople.length}_${_remoteHitCount}_$_searchingRemote',
      ),
      slivers: [
        if (movies.isNotEmpty) ...[
          headerSliver(const Key('search_section_movies'), l10n.libraryMovies, movies.length),
          _buildPosterSliverGrid(movies, gutter, maxCrossAxisExtent),
        ],
        if (series.isNotEmpty) ...[
          headerSliver(const Key('search_section_series'), l10n.librarySeries, series.length),
          _buildPosterSliverGrid(series, gutter, maxCrossAxisExtent),
        ],
        if (_matchedCollections.isNotEmpty) ...[
          headerSliver(
            const Key('search_section_collections'),
            l10n.searchCollectionsSection,
            _matchedCollections.length,
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
            sliver: SliverToBoxAdapter(
              child: Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                children: [
                  for (final col in _matchedCollections)
                    ActionChip(
                      key: Key('search_collection_${col.id}'),
                      avatar: Icon(
                        col.isSmart
                            ? Icons.auto_awesome_rounded
                            : Icons.video_collection_outlined,
                        size: 16,
                        color: colors.onSurfaceVariant,
                      ),
                      label: Text('${col.name} (${col.itemCount})'),
                      onPressed: _openCollection,
                    ),
                ],
              ),
            ),
          ),
        ],
        if (_matchedPeople.isNotEmpty) ...[
          headerSliver(
            const Key('search_section_people'),
            l10n.personTitle,
            _matchedPeople.length,
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.lg),
            sliver: SliverToBoxAdapter(
              child: _buildPeopleWrap(context, l10n, colors, textTheme),
            ),
          ),
        ],
        if (_hasRemoteActivity)
          ..._buildRemoteSectionSlivers(
            context,
            locale: locale,
            gutter: gutter,
            maxCrossAxisExtent: maxCrossAxisExtent,
          ),
        SliverToBoxAdapter(child: SizedBox(height: bottomClearance)),
      ],
    );
  }

  Widget _buildEmptyWithRecents(
    BuildContext context, {
    required AppLocalizations l10n,
    required double gutter,
    required double bottomClearance,
  }) {
    if (_recentQueries.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(bottom: bottomClearance),
        child: FiraEmptyState(
          key: const ValueKey('search_empty_prompt'),
          pose: FiraMascotPose.thinking,
          title: l10n.navSearch,
          body: l10n.searchEmptyPrompt,
        ),
      );
    }
    return SingleChildScrollView(
      key: const ValueKey('search_recent_container'),
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.md,
        gutter,
        bottomClearance,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FiraSectionHeader(
            title: l10n.searchRecentTitle,
            trailing: TextButton.icon(
              key: const Key('search_clear_recent_btn'),
              onPressed: () => unawaited(_clearRecentQueries()),
              icon: const Icon(Icons.delete_sweep_outlined, size: 17),
              label: Text(l10n.commonClear),
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              for (var i = 0; i < _recentQueries.length; i++)
                InputChip(
                  key: Key('search_recent_chip_$i'),
                  avatar: const Icon(Icons.history_rounded, size: 16),
                  label: Text(_recentQueries[i]),
                  onPressed: () => _applyRecentQuery(_recentQueries[i]),
                  onDeleted: () =>
                      unawaited(_removeRecentQuery(_recentQueries[i])),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xl),
          FiraEmptyState(
            pose: FiraMascotPose.thinking,
            title: l10n.navSearch,
            body: l10n.searchEmptyPrompt,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final adaptive = FiraAdaptiveInfo.of(context);
    final isTv = context.uiProfile.isTv;
    final locale = Localizations.localeOf(context);
    final gutter = adaptive.horizontalGutter;
    final maxGridExtent = resolveSearchGridMaxExtent(adaptive);
    final dur = FiraMotion.resolveDuration(context, FiraDurations.fast);
    final bottomClearance = adaptive.shellBottomClearanceFor(context);

    // Automatically re-run active search whenever a NAS/local scan completes.
    ref.listen<int>(libraryRefreshTickProvider, (prev, next) {
      if (prev != next) {
        final q = _controller.text.trim();
        if (q.isNotEmpty) unawaited(_runSearch(q));
      }
    });

    final query = _controller.text.trim();
    final filtered = _filteredResults;
    final remoteHits = _remoteHitCount;
    final hasAnyHits =
        _results.isNotEmpty ||
        _matchedCollections.isNotEmpty ||
        _matchedPeople.isNotEmpty ||
        remoteHits > 0;
    final showRemoteChip =
        _hasDirectSources || _remoteGroups.isNotEmpty || _searchingRemote;
    final hasResults =
        (hasAnyHits || (_searchingRemote && query.isNotEmpty)) &&
        !_searching &&
        _error == null;

    final Widget body;
    if (_searching) {
      body = const Center(
        key: ValueKey('search_loading'),
        child: FiraEntrance(
          offset: Offset(0, 8),
          child: FiraMascot(pose: FiraMascotPose.flying, size: 108),
        ),
      );
    } else if (query.isEmpty && !hasAnyHits) {
      body = _buildEmptyWithRecents(
        context,
        l10n: l10n,
        gutter: gutter,
        bottomClearance: bottomClearance,
      );
    } else if (_error != null) {
      body = FiraEmptyState(
        key: const ValueKey('search_error'),
        pose: FiraMascotPose.shocked,
        title: l10n.navSearch,
        body: _error,
      );
    } else if (_filter == _SearchKindFilter.all &&
        (hasAnyHits || _hasRemoteActivity)) {
      body = _buildGroupedResults(
        context,
        l10n: l10n,
        locale: locale,
        gutter: gutter,
        maxCrossAxisExtent: maxGridExtent,
        bottomClearance: bottomClearance,
      );
    } else if (_filter == _SearchKindFilter.people) {
      body = _matchedPeople.isEmpty
          ? FiraEmptyState(
              key: const ValueKey('search_no_results_people'),
              pose: FiraMascotPose.thinking,
              title: l10n.searchNoResults,
            )
          : SingleChildScrollView(
              key: ValueKey('search_people_only_${_matchedPeople.length}'),
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.sm,
                gutter,
                bottomClearance,
              ),
              child: _buildPeopleWrap(
                context,
                l10n,
                colors,
                Theme.of(context).textTheme,
              ),
            );
    } else if (_filter == _SearchKindFilter.remote) {
      body = !_hasRemoteActivity
          ? FiraEmptyState(
              key: const ValueKey('search_no_results_remote'),
              pose: FiraMascotPose.thinking,
              title: l10n.searchNoResults,
            )
          : CustomScrollView(
              key: ValueKey(
                'search_remote_only_${remoteHits}_$_searchingRemote',
              ),
              slivers: [
                ..._buildRemoteSectionSlivers(
                  context,
                  locale: locale,
                  gutter: gutter,
                  maxCrossAxisExtent: maxGridExtent,
                ),
                SliverToBoxAdapter(child: SizedBox(height: bottomClearance)),
              ],
            );
    } else if (filtered.isEmpty) {
      body = FiraEmptyState(
        key: ValueKey('search_no_results_${_filter.name}'),
        pose: FiraMascotPose.thinking,
        title: l10n.searchNoResults,
      );
    } else {
      body = GridView.builder(
        key: ValueKey('search_grid_${_filter.name}_${filtered.length}'),
        padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.sm, gutter, bottomClearance),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: maxGridExtent,
          childAspectRatio: 0.58,
          mainAxisSpacing: FiraSpacing.lg,
          crossAxisSpacing: FiraSpacing.md,
        ),
        itemCount: filtered.length,
        itemBuilder: (context, idx) =>
            _buildSearchPosterTile(context, filtered[idx], idx),
      );
    }

    final totalCount =
        _results.length +
        _matchedCollections.length +
        _matchedPeople.length +
        remoteHits;
    final activeFilteredCount = switch (_filter) {
      _SearchKindFilter.all => totalCount,
      _SearchKindFilter.people => _matchedPeople.length,
      _SearchKindFilter.remote => remoteHits,
      _ => filtered.length,
    };
    final isTraditionalZh =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    final resultSummaryLabel = _filter == _SearchKindFilter.all
        ? switch (locale.languageCode) {
            'ja' => '$totalCount 件の結果',
            'zh' => isTraditionalZh ? '共找到 $totalCount 筆結果' : '共找到 $totalCount 条结果',
            _ => '$totalCount results',
          }
        : switch (locale.languageCode) {
            'ja' => '$activeFilteredCount / $totalCount 件を表示',
            'zh' =>
              isTraditionalZh
                  ? '顯示 $activeFilteredCount / $totalCount 筆'
                  : '显示 $activeFilteredCount / $totalCount 条',
            _ => 'Showing $activeFilteredCount of $totalCount',
          };
    final remoteChipLabel = _t(
      locale,
      en: 'Remote Servers',
      zhHans: '远程服务器',
      zhHant: '遠端伺服器',
      ja: 'リモートサーバー',
    );
    final constrainSearchBar = !adaptive.isCompact;
    final showTvDpadKeyboard = isTv && !_useSystemIme;

    final resultsPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.xl,
            gutter,
            FiraSpacing.sm,
          ),
          child: Center(
            child: ConstrainedBox(
              key: const Key('search_bar_constraint'),
              constraints: BoxConstraints(
                maxWidth: constrainSearchBar
                    ? kSearchBarMaxWidth
                    : double.infinity,
              ),
              child: FiraGlassSurface(
                key: const Key('search_glass_bar'),
                tier: FiraGlassTier.pill,
                enableDesktopBlur: true,
                showShadow: true,
                tintColor: _focused
                    ? colors.accent.withValues(alpha: 0.08)
                    : null,
                rimWidth: _focused ? 1.25 : 0.75,
                borderRadius: BorderRadius.circular(FiraRadius.pill),
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.xs,
                  vertical: 2,
                ),
                child: TextField(
                  key: const Key('search_input_field'),
                  controller: _controller,
                  focusNode: _focusNode,
                  keyboardType: showTvDpadKeyboard
                      ? TextInputType.none
                      : TextInputType.text,
                  textInputAction: TextInputAction.search,
                  onChanged: _onQueryChanged,
                  onSubmitted: _onSubmitted,
                  decoration: InputDecoration(
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.sm,
                      vertical: FiraSpacing.md,
                    ),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      color: _focused
                          ? colors.accent
                          : colors.onSurfaceVariant,
                    ),
                    hintText: l10n.searchHint,
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isTv && _useSystemIme)
                          IconButton(
                            key: const Key('tv_keyboard_dpad_toggle'),
                            tooltip: _t(
                              locale,
                              en: 'DPAD Keyboard',
                              zhHans: '遥控器键盘',
                              zhHant: '遙控器鍵盤',
                              ja: 'リモコンキーボード',
                            ),
                            onPressed: () => _toggleTvSystemIme(false),
                            icon: const Icon(Icons.dialpad_rounded, size: 20),
                          ),
                        AnimatedSwitcher(
                          duration: dur,
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: ScaleTransition(scale: anim, child: child),
                          ),
                          child: _controller.text.isEmpty
                              ? const SizedBox.shrink(
                                  key: ValueKey('clear_empty'),
                                )
                              : IconButton(
                                  key: const Key('search_clear_btn'),
                                  onPressed: () {
                                    _controller.clear();
                                    _onQueryChanged('');
                                  },
                                  icon: const Icon(Icons.close_rounded),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        FiraAnimatedSwitch(
          alignment: constrainSearchBar
              ? Alignment.center
              : Alignment.centerLeft,
          duration: FiraDurations.fast,
          slideOffset: const Offset(0, -0.08),
          child: hasResults
              ? Padding(
                  key: const ValueKey('search_chips_bar'),
                  padding: EdgeInsets.fromLTRB(
                    gutter,
                    FiraSpacing.xs,
                    gutter,
                    FiraSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final (idx, spec) in [
                                ('search_chip_all', l10n.searchAllCount(totalCount), _SearchKindFilter.all),
                                ('search_chip_movie', _movieResults.isEmpty ? l10n.libraryMovies : '${l10n.libraryMovies} (${_movieResults.length})', _SearchKindFilter.movie),
                                ('search_chip_series', _seriesResults.isEmpty ? l10n.personFilterSeries : '${l10n.personFilterSeries} (${_seriesResults.length})', _SearchKindFilter.series),
                                ('search_chip_people', _matchedPeople.isEmpty ? l10n.personTitle : '${l10n.personTitle} (${_matchedPeople.length})', _SearchKindFilter.people),
                                ('search_chip_uhd', '4K / HDR', _SearchKindFilter.uhdHdr),
                                if (showRemoteChip)
                                  (
                                    'search_chip_remote',
                                    remoteHits > 0
                                        ? '$remoteChipLabel ($remoteHits)'
                                        : remoteChipLabel,
                                    _SearchKindFilter.remote,
                                  ),
                              ].indexed) ...[
                                if (idx > 0) const SizedBox(width: FiraSpacing.sm),
                                _SearchFilterChip(
                                  key: Key(spec.$1),
                                  label: spec.$2,
                                  selected: _filter == spec.$3,
                                  onTap: () => setState(() => _filter = spec.$3),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.md),
                      Text(
                        resultSummaryLabel,
                        key: const Key('search_result_summary'),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                )
              : const SizedBox.shrink(key: ValueKey('search_chips_hidden')),
        ),
        Expanded(
          child: FiraAnimatedSwitch(
            alignment: Alignment.topCenter,
            duration: FiraDurations.normal,
            slideOffset: const Offset(0, 0.02),
            child: body,
          ),
        ),
      ],
    );

    if (!showTvDpadKeyboard) return resultsPane;

    return Row(
      key: const Key('search_tv_split_layout'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FocusTraversalGroup(
          child: _TvDpadSearchKeyboard(
            locale: locale,
            onKeyTap: _appendTvKey,
            onBackspace: _backspaceTvKey,
            onSpace: () => _appendTvKey(' '),
            onClear: _clearTvKey,
            onSwitchToSystemIme: () => _toggleTvSystemIme(true),
          ),
        ),
        VerticalDivider(width: 1, thickness: 0.75, color: colors.hairlineBorder),
        Expanded(child: FocusTraversalGroup(child: resultsPane)),
      ],
    );
  }
}

/// Embedded TV 6×6 DPAD A–Z / 0–9 keyboard for instant Pinyin-initial search.
class _TvDpadSearchKeyboard extends StatelessWidget {
  const _TvDpadSearchKeyboard({
    required this.locale,
    required this.onKeyTap,
    required this.onBackspace,
    required this.onSpace,
    required this.onClear,
    required this.onSwitchToSystemIme,
  });

  final Locale locale;
  final ValueChanged<String> onKeyTap;
  final VoidCallback onBackspace;
  final VoidCallback onSpace;
  final VoidCallback onClear;
  final VoidCallback onSwitchToSystemIme;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    Widget actionButton({
      required Key key,
      required IconData icon,
      required String label,
      required VoidCallback onActivate,
    }) => Expanded(
      child: TvFocusableCard(
        key: key,
        onActivate: onActivate,
        borderRadius: FiraRadius.control,
        focusedScale: 1.04,
        semanticLabel: label,
        child: Container(
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.surfaceVariant,
            borderRadius: BorderRadius.circular(FiraRadius.control),
            border: Border.all(color: colors.hairlineBorder, width: 0.75),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: colors.onSurfaceVariant),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return Container(
      key: const Key('tv_dpad_keyboard'),
      width: 328,
      color: Theme.of(context).colorScheme.surface,
      padding: const EdgeInsets.fromLTRB(
        FiraSpacing.lg,
        FiraSpacing.xl,
        FiraSpacing.md,
        FiraSpacing.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.keyboard_alt_outlined, size: 16, color: colors.accent),
                const SizedBox(width: FiraSpacing.xs),
                Expanded(
                  child: Text(
                    _SearchPageState._t(
                      locale,
                      en: 'Initials or keyword',
                      zhHans: '拼音首字母 / 关键字',
                      zhHant: '拼音首字母 / 關鍵字',
                      ja: '頭文字 / キーワード',
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.md),
            Row(
              children: [
                actionButton(
                  key: const Key('tv_keyboard_backspace'),
                  icon: Icons.backspace_outlined,
                  label: _SearchPageState._t(
                    locale,
                    en: 'Del',
                    zhHans: '退格',
                    zhHant: '退格',
                    ja: '削除',
                  ),
                  onActivate: onBackspace,
                ),
                const SizedBox(width: FiraSpacing.xs),
                actionButton(
                  key: const Key('tv_keyboard_space'),
                  icon: Icons.space_bar_rounded,
                  label: _SearchPageState._t(
                    locale,
                    en: 'Space',
                    zhHans: '空格',
                    zhHant: '空白',
                    ja: '空白',
                  ),
                  onActivate: onSpace,
                ),
                const SizedBox(width: FiraSpacing.xs),
                actionButton(
                  key: const Key('tv_keyboard_clear'),
                  icon: Icons.clear_all_rounded,
                  label: _SearchPageState._t(
                    locale,
                    en: 'Clear',
                    zhHans: '清空',
                    zhHant: '清除',
                    ja: '消去',
                  ),
                  onActivate: onClear,
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),
            GridView.builder(
              key: const Key('tv_keyboard_grid'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: kTvSearchKeyboardKeys.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 6,
                crossAxisSpacing: FiraSpacing.xs,
                mainAxisSpacing: FiraSpacing.xs,
                childAspectRatio: 1.0,
              ),
              itemBuilder: (context, idx) {
                final ch = kTvSearchKeyboardKeys[idx];
                return TvFocusableCard(
                  key: Key('tv_key_$ch'),
                  autofocus: idx == 0,
                  onActivate: () => onKeyTap(ch),
                  borderRadius: FiraRadius.control,
                  focusedScale: 1.08,
                  semanticLabel: ch,
                  child: Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.surfaceElevated,
                      borderRadius: BorderRadius.circular(FiraRadius.control),
                      border: Border.all(
                        color: colors.hairlineBorder,
                        width: 0.75,
                      ),
                    ),
                    child: Text(
                      ch,
                      style: textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: FiraSpacing.md),
            TvFocusableCard(
              key: const Key('tv_keyboard_ime_toggle'),
              onActivate: onSwitchToSystemIme,
              borderRadius: FiraRadius.control,
              focusedScale: 1.03,
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md),
                decoration: BoxDecoration(
                  color: colors.surfaceElevated,
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                  border: Border.all(
                    color: colors.hairlineBorder,
                    width: 0.75,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.keyboard_rounded,
                      size: 17,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: FiraSpacing.xs + 2),
                    Text(
                      _SearchPageState._t(
                        locale,
                        en: 'System Keyboard',
                        zhHans: '切换系统输入法',
                        zhHant: '切換系統輸入法',
                        ja: 'システムキーボード',
                      ),
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchPersonAvatar extends StatelessWidget {
  const _SearchPersonAvatar({required this.person});

  final FiraPersonDetail person;

  String _initials(String name) {
    final t = name.trim();
    if (t.isEmpty) return '?';
    final parts = t.split(RegExp(r'\s+'));
    if (parts.length >= 2) return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
    return (t.length >= 2 ? t.substring(0, 2) : t).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final path = person.profileImagePath?.trim() ?? '';
    Widget fallback() => CircleAvatar(
      radius: 16,
      backgroundColor: colors.surfaceVariant,
      child: Text(
        _initials(person.name),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: colors.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    if (path.isEmpty) return fallback();
    final isNet = path.startsWith('http://') || path.startsWith('https://');
    return ClipOval(
      child: isNet
          ? Image.network(path, width: 32, height: 32, fit: BoxFit.cover, cacheWidth: 96, errorBuilder: (_, _, _) => fallback())
          : Image.file(File(path), width: 32, height: 32, fit: BoxFit.cover, cacheWidth: 96, errorBuilder: (_, _, _) => fallback()),
    );
  }
}

class _SearchFilterChip extends StatelessWidget {
  const _SearchFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.fast);
    return FiraPressScale(
      onTap: onTap,
      pressedScale: 0.95,
      hoverScale: 1.03,
      borderRadius: BorderRadius.circular(FiraRadius.control),
      child: AnimatedContainer(
        duration: dur,
        curve: FiraCurves.expressive,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : colors.surfaceVariant,
          borderRadius: BorderRadius.circular(FiraRadius.control),
          border: Border.all(
            color: selected
                ? colors.accent.withValues(alpha: 0.6)
                : colors.hairlineBorder,
            width: selected ? 1.0 : 0.75,
          ),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: selected ? colors.accent : colors.onSurfaceVariant,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
