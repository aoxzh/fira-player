// 多语言极速检索页（拼音全拼/首字母、简繁互通、日文假名/罗马字）。

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../library/media_detail_page.dart';
import '../library/poster_card.dart';

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key});

  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  List<FiraMediaItem> _results = const [];
  bool _searching = false;
  int _searchGen = 0;
  String? _error;

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      _searchGen++;
      setState(() {
        _results = const [];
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

  Future<void> _openDetail(FiraMediaItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MediaDetailPage(initialItem: item),
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    // Automatically re-run active search whenever a NAS/local scan completes.
    ref.listen<int>(libraryRefreshTickProvider, (prev, next) {
      if (prev != next) {
        final q = _controller.text.trim();
        if (q.isNotEmpty) unawaited(_runSearch(q));
      }
    });

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            gutter,
            FiraSpacing.xl,
            gutter,
            FiraSpacing.md,
          ),
          child: TextField(
            controller: _controller,
            onChanged: _onQueryChanged,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: l10n.searchHint,
              suffixIcon: _controller.text.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        _controller.clear();
                        _onQueryChanged('');
                      },
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
        ),
        Expanded(
          child: _searching
              ? const Center(
                  child: FiraMascot(pose: FiraMascotPose.flying, size: 108),
                )
              : _controller.text.trim().isEmpty
              ? FiraEmptyState(
                  pose: FiraMascotPose.thinking,
                  title: l10n.navSearch,
                  body: l10n.searchEmptyPrompt,
                )
              : _error != null
              ? FiraEmptyState(
                  pose: FiraMascotPose.shocked,
                  title: l10n.navSearch,
                  body: _error,
                )
              : _results.isEmpty
              ? FiraEmptyState(
                  pose: FiraMascotPose.thinking,
                  title: l10n.searchNoResults,
                )
              : GridView.builder(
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
                  itemCount: _results.length,
                  itemBuilder: (context, idx) => PosterCard(
                    item: _results[idx],
                    onTap: () => _openDetail(_results[idx]),
                  ),
                ),
        ),
      ],
    );
  }
}
