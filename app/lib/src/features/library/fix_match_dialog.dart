// Infuse-style 1-Tap "Fix Match / 手动修正匹配" Dialog.
// Supports (a) searching metadata candidates by custom title + optional year, and
// (b) binding directly via TMDB ID, Bangumi ID, or IMDb ID (`tt...`).

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_motion.dart';
import '../../widgets/tech_badge.dart';
import 'media_detail_hero.dart';

/// Parsed external metadata identifier (`tmdb` / `bangumi` / `imdb`).
@immutable
class ParsedExternalMatchId {
  const ParsedExternalMatchId({
    required this.provider,
    required this.providerId,
  });

  /// Canonical provider key: `'tmdb'`, `'bangumi'`, or `'imdb'`.
  final String provider;

  /// Canonical provider ID (e.g. `'27205'`, `'400602'`, `'tt1375666'`).
  final String providerId;

  String get displayLabel => '${provider.toUpperCase()} · $providerId';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ParsedExternalMatchId &&
          provider == other.provider &&
          providerId == other.providerId;

  @override
  int get hashCode => Object.hash(provider, providerId);
}

/// Result returned when a user binds a match inside [FixMatchDialog].
@immutable
class FixMatchResult {
  const FixMatchResult({
    required this.provider,
    required this.providerId,
    required this.title,
    this.year,
    this.candidateId,
  });

  final String provider;
  final String providerId;
  final String title;
  final int? year;
  final int? candidateId;
}

/// Parses a user-entered TMDB ID, Bangumi ID, IMDb ID (`tt...`), or URL.
ParsedExternalMatchId? parseDirectMatchId(
  String raw, {
  String preferredProvider = 'tmdb',
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final imdbMatch = RegExp(
    r'(?:imdb(?:\.com/title/)?[:/]*)?(tt\d{5,12})',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (imdbMatch != null) {
    return ParsedExternalMatchId(
      provider: 'imdb',
      providerId: imdbMatch.group(1)!.toLowerCase(),
    );
  }

  final tmdbExplicit = RegExp(
    r'(?:tmdb[:/]+|themoviedb\.org/(?:movie|tv)/)(\d{1,10})',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (tmdbExplicit != null) {
    return ParsedExternalMatchId(
      provider: 'tmdb',
      providerId: tmdbExplicit.group(1)!,
    );
  }

  final bgmExplicit = RegExp(
    r'(?:(?:bangumi|bgm)[:/]+|(?:bgm\.tv|bangumi\.tv)/subject/)(\d{1,10})',
    caseSensitive: false,
  ).firstMatch(trimmed);
  if (bgmExplicit != null) {
    return ParsedExternalMatchId(
      provider: 'bangumi',
      providerId: bgmExplicit.group(1)!,
    );
  }

  if (RegExp(r'^\d{1,10}$').hasMatch(trimmed)) {
    final normalized = preferredProvider.toLowerCase();
    if (normalized == 'bangumi' || normalized == 'tmdb') {
      return ParsedExternalMatchId(
        provider: normalized,
        providerId: trimmed,
      );
    }
  }

  return null;
}

/// Opens the Infuse-style "Fix Match / 手动修正匹配" dialog for [item].
Future<FixMatchResult?> showFixMatchDialog(
  BuildContext context, {
  required FiraMediaItem item,
  List<FiraEnrichCandidate>? initialCandidates,
}) {
  return showDialog<FixMatchResult>(
    context: context,
    builder: (_) => FixMatchDialog(
      item: item,
      initialCandidates: initialCandidates,
    ),
  );
}

enum _FixMatchMode { search, directId }

/// Dialog for manually fixing metadata match via search or direct external ID.
class FixMatchDialog extends ConsumerStatefulWidget {
  const FixMatchDialog({
    super.key,
    required this.item,
    this.initialCandidates,
  });

  final FiraMediaItem item;
  final List<FiraEnrichCandidate>? initialCandidates;

  @override
  ConsumerState<FixMatchDialog> createState() => _FixMatchDialogState();
}

class _FixMatchDialogState extends ConsumerState<FixMatchDialog> {
  _FixMatchMode _mode = _FixMatchMode.search;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _yearCtrl;
  final TextEditingController _idCtrl = TextEditingController();

  String _idProvider = 'tmdb';
  List<FiraEnrichCandidate> _allCandidates = const [];
  List<FiraEnrichCandidate> _visibleCandidates = const [];
  bool _loading = false;
  int? _bindingCandidateId;
  bool _bindingDirectId = false;
  String? _statusError;
  bool _hasSearched = false;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.item.title);
    _yearCtrl = TextEditingController(
      text: widget.item.year != null ? '${widget.item.year}' : '',
    );
    if (widget.item.kind == 'anime') {
      _idProvider = 'bangumi';
    }
    if (widget.initialCandidates != null) {
      _allCandidates = widget.initialCandidates!;
      _visibleCandidates = _filterCandidates(_allCandidates);
    } else {
      Future<void>.microtask(_loadInitialCandidates);
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _yearCtrl.dispose();
    _idCtrl.dispose();
    super.dispose();
  }

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode.startsWith('zh');

  Future<void> _loadInitialCandidates() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _statusError = null;
    });
    try {
      final list = await ref
          .read(firaCoreProvider)
          .listEnrichCandidates(limit: 100);
      if (!mounted) return;
      setState(() {
        _allCandidates = list;
        _visibleCandidates = _filterCandidates(list);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<FiraEnrichCandidate> _filterCandidates(
    List<FiraEnrichCandidate> source, {
    String? titleQuery,
    int? yearQuery,
  }) {
    final itemScoped = source
        .where((c) => c.mediaItemId == widget.item.id || widget.item.id <= 0)
        .toList();
    final pool = itemScoped.isNotEmpty ? itemScoped : source;
    final needle = (titleQuery ?? '').trim().toLowerCase();

    var matched = pool.where((c) {
      final matchesTitle =
          needle.isEmpty ||
          c.title.toLowerCase().contains(needle) ||
          (c.originalTitle?.toLowerCase().contains(needle) ?? false) ||
          c.providerId.toLowerCase().contains(needle);
      final matchesYear =
          yearQuery == null ||
          c.year == null ||
          (c.year! - yearQuery).abs() <= 1;
      return matchesTitle && matchesYear;
    }).toList();

    if (matched.isEmpty && needle.isEmpty && yearQuery == null) {
      matched = List<FiraEnrichCandidate>.from(pool);
    }

    matched.sort((a, b) {
      final aExactYear = yearQuery != null && a.year == yearQuery ? 1 : 0;
      final bExactYear = yearQuery != null && b.year == yearQuery ? 1 : 0;
      if (aExactYear != bExactYear) return bExactYear.compareTo(aExactYear);
      return b.confidence.compareTo(a.confidence);
    });
    return matched;
  }

  Future<void> _searchCandidates() async {
    if (_loading) return;
    final query = _titleCtrl.text.trim();
    final yearText = _yearCtrl.text.trim();
    final parsedYear = yearText.isEmpty ? null : int.tryParse(yearText);
    if (yearText.isNotEmpty &&
        (parsedYear == null || parsedYear < 1888 || parsedYear > 2100)) {
      setState(() {
        _statusError = _isZh(context)
            ? '请输入 4 位有效年份（例如 2024）'
            : 'Enter a valid 4-digit year (e.g. 2024)';
      });
      return;
    }

    setState(() {
      _loading = true;
      _hasSearched = true;
      _statusError = null;
    });

    final core = ref.read(firaCoreProvider);
    try {
      if (widget.item.id > 0 && query.isNotEmpty) {
        try {
          await core.setSetting(
            'enrich.manual_query.${widget.item.id}',
            jsonEncode({
              'title': query,
              'year': ?parsedYear,
              'kind': widget.item.kind,
            }),
          );
        } catch (_) {}
        await core.enrichMediaItem(widget.item.id);
      }
      final fetched = await core.listEnrichCandidates(limit: 100);
      final merged = fetched.isNotEmpty ? fetched : _allCandidates;
      if (!mounted) return;
      setState(() {
        _allCandidates = merged;
        _visibleCandidates = _filterCandidates(
          merged,
          titleQuery: query,
          yearQuery: parsedYear,
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _bindCandidate(FiraEnrichCandidate candidate) async {
    if (_bindingCandidateId != null || _bindingDirectId) return;
    setState(() {
      _bindingCandidateId = candidate.id;
      _statusError = null;
    });
    try {
      await ref
          .read(firaCoreProvider)
          .resolveEnrichCandidate(candidate.id, accept: true);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(mediaDetailProvider(widget.item.id));
      ref.invalidate(enrichCandidatesProvider);
      if (!mounted) return;
      Navigator.of(context).pop(
        FixMatchResult(
          provider: candidate.provider,
          providerId: candidate.providerId,
          title: candidate.title,
          year: candidate.year,
          candidateId: candidate.id,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _bindingCandidateId = null);
    }
  }

  Future<void> _bindDirectId() async {
    if (_bindingDirectId || _bindingCandidateId != null) return;
    final parsed = parseDirectMatchId(
      _idCtrl.text,
      preferredProvider: _idProvider,
    );
    if (parsed == null) {
      setState(() {
        _statusError = _isZh(context)
            ? '无效的 ID 格式：请输入 TMDB / Bangumi 数字 ID 或 IMDb tt 编号'
            : 'Invalid ID: enter numeric TMDB/Bangumi ID or IMDb tt... ID';
      });
      return;
    }

    setState(() {
      _bindingDirectId = true;
      _statusError = null;
    });
    final core = ref.read(firaCoreProvider);
    try {
      FiraEnrichCandidate? exact = _allCandidates.where((c) {
        return (c.mediaItemId == widget.item.id || widget.item.id <= 0) &&
            c.provider.toLowerCase() == parsed.provider &&
            c.providerId.toLowerCase() == parsed.providerId.toLowerCase();
      }).firstOrNull;

      if (exact != null) {
        await core.resolveEnrichCandidate(exact.id, accept: true);
      } else {
        if (widget.item.id > 0) {
          await core.setSetting(
            'enrich.manual_match.${widget.item.id}',
            jsonEncode({
              'provider': parsed.provider,
              'provider_id': parsed.providerId,
              'media_kind': widget.item.kind,
            }),
          );
          await core.enrichMediaItem(widget.item.id);
          final refreshed = await core.listEnrichCandidates(limit: 100);
          exact = refreshed.where((c) {
            return c.mediaItemId == widget.item.id &&
                c.provider.toLowerCase() == parsed.provider &&
                c.providerId.toLowerCase() == parsed.providerId.toLowerCase();
          }).firstOrNull;
          if (exact != null) {
            await core.resolveEnrichCandidate(exact.id, accept: true);
          }
        }
      }

      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(mediaDetailProvider(widget.item.id));
      ref.invalidate(enrichCandidatesProvider);
      if (!mounted) return;
      Navigator.of(context).pop(
        FixMatchResult(
          provider: parsed.provider,
          providerId: parsed.providerId,
          title: exact?.title ?? widget.item.title,
          year: exact?.year ?? widget.item.year,
          candidateId: exact?.id,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _bindingDirectId = false);
    }
  }

  Future<void> _pasteIdFromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim();
      if (text == null || text.isEmpty || !mounted) return;
      setState(() {
        _idCtrl.text = text;
        final auto = parseDirectMatchId(text, preferredProvider: _idProvider);
        if (auto != null) _idProvider = auto.provider;
        _statusError = null;
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final zh = _isZh(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 520;
    final maxHeight = (size.height * 0.82).clamp(320.0, 680.0);

    return Dialog(
      insetPadding: EdgeInsets.symmetric(
        horizontal: compact ? FiraSpacing.md : FiraSpacing.xl,
        vertical: FiraSpacing.lg,
      ),
      backgroundColor: colors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.xl),
        side: BorderSide(color: colors.outline),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
        child: Padding(
          padding: EdgeInsets.all(compact ? FiraSpacing.md : FiraSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_fix_high_rounded, color: colors.accent),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          zh ? '手动修正匹配' : 'Fix Match',
                          style: textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          widget.item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: zh ? '关闭' : 'Close',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.md),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<_FixMatchMode>(
                  key: const Key('fix_match_mode_segmented'),
                  showSelectedIcon: !compact,
                  style: compact
                      ? const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: WidgetStatePropertyAll(
                            EdgeInsets.symmetric(horizontal: FiraSpacing.xs),
                          ),
                        )
                      : null,
                  segments: [
                    ButtonSegment<_FixMatchMode>(
                      value: _FixMatchMode.search,
                      icon: compact
                          ? null
                          : const Icon(Icons.search_rounded, size: 17),
                      label: Text(
                        zh ? '搜索片名' : 'Search Title',
                        key: const Key('fix_match_mode_search'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ButtonSegment<_FixMatchMode>(
                      value: _FixMatchMode.directId,
                      icon: compact
                          ? null
                          : const Icon(Icons.tag_rounded, size: 17),
                      label: Text(
                        zh ? '指定 ID' : 'Direct ID',
                        key: const Key('fix_match_mode_id'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) => setState(() {
                    _mode = s.first;
                    _statusError = null;
                  }),
                ),
              ),
              if (_statusError != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                    vertical: FiraSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: colors.danger.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(FiraRadius.sm),
                    border: Border.all(
                      color: colors.danger.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    _statusError!,
                    style: textTheme.bodySmall?.copyWith(color: colors.danger),
                  ),
                ),
              ],
              const SizedBox(height: FiraSpacing.md),
              Flexible(
                child: AnimatedSwitcher(
                  duration: FiraMotion.resolveDuration(
                    context,
                    FiraDurations.fast,
                  ),
                  child: _mode == _FixMatchMode.search
                      ? _buildSearchBody(context, zh, compact)
                      : _buildDirectIdBody(context, zh),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBody(BuildContext context, bool zh, bool compact) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final titleField = TextField(
      key: const Key('fix_match_title_field'),
      controller: _titleCtrl,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _searchCandidates(),
      decoration: InputDecoration(
        labelText: zh ? '影片或剧集名称' : 'Title',
        isDense: true,
        border: const OutlineInputBorder(),
      ),
    );
    final yearField = TextField(
      key: const Key('fix_match_year_field'),
      controller: _yearCtrl,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: zh ? '年份' : 'Year',
        isDense: true,
        border: const OutlineInputBorder(),
      ),
    );
    final searchBtn = FilledButton.icon(
      key: const Key('fix_match_search_btn'),
      onPressed: _loading ? null : _searchCandidates,
      icon: _loading
          ? const SizedBox.square(
              dimension: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.search_rounded, size: 18),
      label: Text(zh ? '搜索' : 'Search'),
    );

    return Column(
      key: const ValueKey('fix_match_search_body'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (compact) ...[
          titleField,
          const SizedBox(height: FiraSpacing.sm),
          Row(
            children: [
              Expanded(child: yearField),
              const SizedBox(width: FiraSpacing.sm),
              searchBtn,
            ],
          ),
        ] else
          Row(
            children: [
              Expanded(flex: 3, child: titleField),
              const SizedBox(width: FiraSpacing.sm),
              SizedBox(width: 96, child: yearField),
              const SizedBox(width: FiraSpacing.sm),
              searchBtn,
            ],
          ),
        const SizedBox(height: FiraSpacing.md),
        Flexible(
          child: _loading && _visibleCandidates.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(FiraSpacing.xl),
                    child: CircularProgressIndicator(),
                  ),
                )
              : _visibleCandidates.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: FiraSpacing.xl,
                      horizontal: FiraSpacing.md,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.movie_filter_outlined,
                          size: 36,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        Text(
                          _hasSearched
                              ? (zh
                                    ? '未找到匹配候选，可切换到「指定 ID」直接输入 TMDB / Bangumi / IMDb 编号'
                                    : 'No candidates matched. Switch to "Direct ID" to bind via TMDB, Bangumi, or IMDb ID.')
                              : (zh
                                    ? '输入更准确的片名和年份后点击「搜索」，或切换到「指定 ID」直接绑定'
                                    : 'Search by custom title & year, or switch to Direct ID to bind directly.'),
                          textAlign: TextAlign.center,
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: _visibleCandidates.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: FiraSpacing.sm),
                  itemBuilder: (context, idx) => _buildCandidateCard(
                    context,
                    _visibleCandidates[idx],
                    zh,
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildCandidateCard(
    BuildContext context,
    FiraEnrichCandidate c,
    bool zh,
  ) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final busy = _bindingCandidateId == c.id;
    final pct = (c.confidence * 100).round().clamp(0, 100);
    final providerTone = switch (c.provider.toLowerCase()) {
      'bangumi' => TechBadgeTone.flame,
      'imdb' => TechBadgeTone.gold,
      _ => TechBadgeTone.cyan,
    };

    return DecoratedBox(
      key: Key('fix_match_candidate_${c.id}'),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(color: colors.outline),
      ),
      child: Padding(
        padding: const EdgeInsets.all(FiraSpacing.sm + 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(FiraRadius.sm),
              child: SizedBox(
                width: 48,
                height: 72,
                child: MediaDetailArtwork(
                  path: c.posterUrl,
                  seed: c.title,
                  isBackdrop: false,
                ),
              ),
            ),
            const SizedBox(width: FiraSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TechBadge(
                        label: c.provider.toUpperCase(),
                        tone: providerTone,
                      ),
                      TechBadge(
                        label: '$pct%',
                        tone: TechBadgeTone.gold,
                      ),
                      if (c.rating != null && c.rating! > 0)
                        TechBadge(
                          label: '★ ${c.rating!.toStringAsFixed(1)}',
                          tone: TechBadgeTone.neutral,
                        ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.xs),
                  Text(
                    c.year != null ? '${c.title} (${c.year})' : c.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (c.originalTitle != null &&
                      c.originalTitle!.trim().isNotEmpty &&
                      c.originalTitle != c.title)
                    Text(
                      c.originalTitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  if (c.overview != null && c.overview!.trim().isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      c.overview!.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: FiraSpacing.sm),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonalIcon(
                      key: Key('fix_match_bind_${c.id}'),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed:
                          (_bindingCandidateId != null || _bindingDirectId)
                          ? null
                          : () => _bindCandidate(c),
                      icon: busy
                          ? const SizedBox.square(
                              dimension: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check_rounded, size: 16),
                      label: Text(zh ? '绑定匹配' : 'Bind Match'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDirectIdBody(BuildContext context, bool zh) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final parsed = parseDirectMatchId(
      _idCtrl.text,
      preferredProvider: _idProvider,
    );
    final hintText = switch (_idProvider) {
      'bangumi' => '400602 / bgm:400602',
      'imdb' => 'tt1375666',
      _ => '27205 / tmdb:27205',
    };

    return SingleChildScrollView(
      key: const ValueKey('fix_match_direct_id_body'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            zh ? '选择数据源' : 'Metadata Source',
            style: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: FiraSpacing.xs),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final entry in const [
                ('tmdb', 'TMDB ID'),
                ('bangumi', 'Bangumi ID'),
                ('imdb', 'IMDb ID (tt...)'),
              ])
                ChoiceChip(
                  key: Key('fix_match_provider_${entry.$1}'),
                  label: Text(entry.$2),
                  selected: _idProvider == entry.$1,
                  onSelected: (_) => setState(() {
                    _idProvider = entry.$1;
                    _statusError = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          TextField(
            key: const Key('fix_match_id_field'),
            controller: _idCtrl,
            onChanged: (v) {
              final detected = parseDirectMatchId(
                v,
                preferredProvider: _idProvider,
              );
              setState(() {
                if (detected != null &&
                    (v.toLowerCase().contains('tt') ||
                        v.toLowerCase().contains('tmdb') ||
                        v.toLowerCase().contains('bgm') ||
                        v.toLowerCase().contains('bangumi'))) {
                  _idProvider = detected.provider;
                }
                _statusError = null;
              });
            },
            onSubmitted: (_) => _bindDirectId(),
            decoration: InputDecoration(
              labelText: zh
                  ? '输入或粘贴 TMDB / Bangumi / IMDb ID'
                  : 'Paste TMDB, Bangumi, or IMDb ID',
              hintText: hintText,
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                tooltip: zh ? '粘贴' : 'Paste',
                onPressed: _pasteIdFromClipboard,
                icon: const Icon(Icons.content_paste_rounded, size: 18),
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          if (parsed != null)
            Wrap(
              spacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  Icons.verified_rounded,
                  size: 16,
                  color: colors.cinemaCyan,
                ),
                TechBadge(
                  key: const Key('fix_match_parsed_id_badge'),
                  label: parsed.displayLabel,
                  tone: parsed.provider == 'bangumi'
                      ? TechBadgeTone.flame
                      : parsed.provider == 'imdb'
                      ? TechBadgeTone.gold
                      : TechBadgeTone.cyan,
                ),
              ],
            )
          else
            Text(
              zh
                  ? '支持直接粘贴数字 ID、tt1375666 或 TMDB / Bangumi / IMDb 详情页链接。'
                  : 'Supports numeric IDs, tt1375666, or full TMDB / Bangumi / IMDb URLs.',
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          const SizedBox(height: FiraSpacing.lg),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  child: Text(zh ? '取消' : 'Cancel'),
                ),
                FilledButton.icon(
                  key: const Key('fix_match_bind_id_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.cinemaWhiteButton,
                    foregroundColor: colors.cinemaWhiteInk,
                  ),
                  onPressed: _bindingDirectId ? null : _bindDirectId,
                  icon: _bindingDirectId
                      ? const SizedBox.square(
                          dimension: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.link_rounded, size: 18),
                  label: Text(zh ? '绑定并刷新元数据' : 'Bind & Refresh'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
