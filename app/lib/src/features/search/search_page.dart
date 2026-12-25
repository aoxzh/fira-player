// 多语言极速检索页（拼音全拼/首字母、简繁互通、日文假名/罗马字）。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../library/media_detail_page.dart';
import '../library/poster_card.dart';

enum _SearchKindFilter { all, movie, series, uhdHdr }

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({
    super.key,
    this.initialQuery,
    this.initialResults,
  });

  final String? initialQuery;
  final List<FiraMediaItem>? initialResults;

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();
  Timer? _debounce;
  List<FiraMediaItem> _results = const [];
  _SearchKindFilter _filter = _SearchKindFilter.all;
  bool _searching = false;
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
    _focusNode.addListener(_onFocusChanged);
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
        _filter = _SearchKindFilter.all;
        _searching = false;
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

  Future<void> _runSearch(String q) async {
    final gen = ++_searchGen;
    try {
      final hits = await ref.read(firaCoreProvider).searchMedia(q);
      if (!mounted || gen != _searchGen || _controller.text.trim() != q) return;
      setState(() {
        _results = hits;
        _searching = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _results = const [];
        _searching = false;
        _error = '$e';
      });
    }
  }

  List<FiraMediaItem> get _filteredResults {
    return switch (_filter) {
      _SearchKindFilter.all => _results,
      _SearchKindFilter.movie =>
        _results.where((m) => m.kind == 'movie').toList(growable: false),
      _SearchKindFilter.series =>
        _results
            .where((m) => m.kind == 'series' || m.kind == 'episode')
            .toList(growable: false),
      _SearchKindFilter.uhdHdr =>
        _results
            .where((m) => m.resolutionBadge == '4K' || m.hdrBadge != null)
            .toList(growable: false),
    };
  }

  Future<void> _openDetail(FiraMediaItem item) async {
    await Navigator.of(context).push(
      FiraCinemaPageRoute<void>(
        builder: (_) => MediaDetailPage(initialItem: item),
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;
    final dur = FiraMotion.resolveDuration(context, FiraDurations.fast);

    // Automatically re-run active search whenever a NAS/local scan completes.
    ref.listen<int>(libraryRefreshTickProvider, (prev, next) {
      if (prev != next) {
        final q = _controller.text.trim();
        if (q.isNotEmpty) unawaited(_runSearch(q));
      }
    });

    final query = _controller.text.trim();
    final filtered = _filteredResults;
    final hasResults = _results.isNotEmpty && !_searching && _error == null;

    final Widget body;
    if (_searching) {
      body = const Center(
        key: ValueKey('search_loading'),
        child: FiraEntrance(
          offset: Offset(0, 8),
          child: FiraMascot(pose: FiraMascotPose.flying, size: 108),
        ),
      );
    } else if (query.isEmpty && _results.isEmpty) {
      body = FiraEmptyState(
        key: const ValueKey('search_empty_prompt'),
        pose: FiraMascotPose.thinking,
        title: l10n.navSearch,
        body: l10n.searchEmptyPrompt,
      );
    } else if (_error != null) {
      body = FiraEmptyState(
        key: const ValueKey('search_error'),
        pose: FiraMascotPose.shocked,
        title: l10n.navSearch,
        body: _error,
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
        padding: EdgeInsets.fromLTRB(
          gutter,
          FiraSpacing.sm,
          gutter,
          FiraSpacing.xxl,
        ),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 196,
          childAspectRatio: 0.58,
          mainAxisSpacing: FiraSpacing.lg,
          crossAxisSpacing: FiraSpacing.md,
        ),
        itemCount: filtered.length,
        itemBuilder: (context, idx) => FiraEntrance(
          staggerIndex: idx,
          offset: const Offset(0, 12),
          child: FiraPressScale(
            pressedScale: 0.97,
            hoverScale: 1.0,
            borderRadius: BorderRadius.circular(FiraRadius.posterGrid),
            child: PosterCard(
              item: filtered[idx],
              onTap: () => _openDetail(filtered[idx]),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.xl,
            gutter,
            FiraSpacing.sm,
          ),
          child: AnimatedContainer(
            duration: dur,
            curve: FiraCurves.standard,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(FiraRadius.md),
              boxShadow: _focused
                  ? [
                      BoxShadow(
                        color: colors.accent.withValues(alpha: 0.16),
                        blurRadius: 18,
                        spreadRadius: -4,
                      ),
                    ]
                  : const [],
            ),
            child: TextField(
              key: const Key('search_input_field'),
              controller: _controller,
              focusNode: _focusNode,
              onChanged: _onQueryChanged,
              decoration: InputDecoration(
                prefixIcon: Icon(
                  Icons.search_rounded,
                  color: _focused ? colors.accent : colors.onSurfaceVariant,
                ),
                hintText: l10n.searchHint,
                suffixIcon: AnimatedSwitcher(
                  duration: dur,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: ScaleTransition(scale: anim, child: child),
                  ),
                  child: _controller.text.isEmpty
                      ? const SizedBox.shrink(key: ValueKey('clear_empty'))
                      : IconButton(
                          key: const Key('search_clear_btn'),
                          onPressed: () {
                            _controller.clear();
                            _onQueryChanged('');
                          },
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
          ),
        ),
        FiraAnimatedSwitch(
          alignment: Alignment.centerLeft,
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
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _SearchFilterChip(
                          key: const Key('search_chip_all'),
                          label: zh
                              ? '全部 (${_results.length})'
                              : 'All (${_results.length})',
                          selected: _filter == _SearchKindFilter.all,
                          onTap: () =>
                              setState(() => _filter = _SearchKindFilter.all),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        _SearchFilterChip(
                          key: const Key('search_chip_movie'),
                          label: zh ? '电影' : 'Movies',
                          selected: _filter == _SearchKindFilter.movie,
                          onTap: () =>
                              setState(() => _filter = _SearchKindFilter.movie),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        _SearchFilterChip(
                          key: const Key('search_chip_series'),
                          label: zh ? '剧集' : 'Series',
                          selected: _filter == _SearchKindFilter.series,
                          onTap: () => setState(
                            () => _filter = _SearchKindFilter.series,
                          ),
                        ),
                        const SizedBox(width: FiraSpacing.sm),
                        _SearchFilterChip(
                          key: const Key('search_chip_uhd'),
                          label: '4K / HDR',
                          selected: _filter == _SearchKindFilter.uhdHdr,
                          onTap: () => setState(
                            () => _filter = _SearchKindFilter.uhdHdr,
                          ),
                        ),
                      ],
                    ),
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
      borderRadius: BorderRadius.circular(FiraRadius.pill),
      child: AnimatedContainer(
        duration: dur,
        curve: FiraCurves.expressive,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : colors.surfaceVariant,
          borderRadius: BorderRadius.circular(FiraRadius.pill),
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
