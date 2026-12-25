// TMM + fnOS-style Live Candidate "Fix Match / 手动修正匹配" Dialog.
// Live read-only multi-provider search (`searchEnrichCandidates`),
// Movie/Series/Anime reclassification, provider filter, whole-series apply,
// optional Kodi/TMM `.nfo` + artwork export, and direct TMDB/Bangumi/IMDb IDs.

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../rust/frb_generated.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_motion.dart';
import 'media_detail_hero.dart';

/// Parsed external metadata identifier (`tmdb` / `bangumi` / `imdb`).
@immutable
class ParsedExternalMatchId {
  const ParsedExternalMatchId({required this.provider, required this.providerId});
  final String provider;
  final String providerId;
  String get displayLabel => '${provider.toUpperCase()} · $providerId';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ParsedExternalMatchId && provider == other.provider && providerId == other.providerId;

  @override
  int get hashCode => Object.hash(provider, providerId);
}

/// Result returned when a user binds a match inside [FixMatchDialog].
@immutable
class FixMatchResult {
  const FixMatchResult({
    required this.provider, required this.providerId, required this.title,
    this.year, this.candidateId, this.mediaKind, this.nfoWritten = false,
  });
  final String provider;
  final String providerId;
  final String title;
  final int? year;
  final int? candidateId;
  final String? mediaKind;
  final bool nfoWritten;
}

/// Parses a user-entered TMDB ID, Bangumi ID, IMDb ID (`tt...`), or URL.
ParsedExternalMatchId? parseDirectMatchId(String raw, {String preferredProvider = 'tmdb'}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final imdb = RegExp(r'(?:imdb(?:\.com/title/)?[:/]*)?(tt\d{5,12})', caseSensitive: false).firstMatch(trimmed);
  if (imdb != null) return ParsedExternalMatchId(provider: 'imdb', providerId: imdb.group(1)!.toLowerCase());
  final tmdb = RegExp(r'(?:tmdb[:/]+|themoviedb\.org/(?:movie|tv)/)(\d{1,10})', caseSensitive: false).firstMatch(trimmed);
  if (tmdb != null) return ParsedExternalMatchId(provider: 'tmdb', providerId: tmdb.group(1)!);
  final bgm = RegExp(r'(?:(?:bangumi|bgm)[:/]+|(?:bgm\.tv|bangumi\.tv)/subject/)(\d{1,10})', caseSensitive: false).firstMatch(trimmed);
  if (bgm != null) return ParsedExternalMatchId(provider: 'bangumi', providerId: bgm.group(1)!);
  if (RegExp(r'^\d{1,10}$').hasMatch(trimmed)) {
    final normalized = preferredProvider.toLowerCase();
    if (normalized == 'bangumi' || normalized == 'tmdb') {
      return ParsedExternalMatchId(provider: normalized, providerId: trimmed);
    }
  }
  return null;
}

/// Opens the live-search "Fix Match / 手动修正匹配" dialog for [item].
Future<FixMatchResult?> showFixMatchDialog(
  BuildContext context, {
  required FiraMediaItem item,
  List<FiraEnrichCandidate>? initialCandidates,
  String? initialQuery,
  int? initialYear,
  String? initialKind,
  String? rawFilePath,
  bool initialWriteNfo = false,
  bool autoSearchOnOpen = false,
}) => showDialog<FixMatchResult>(
  context: context,
  builder: (_) => FixMatchDialog(
    item: item,
    initialCandidates: initialCandidates,
    initialQuery: initialQuery,
    initialYear: initialYear,
    initialKind: initialKind,
    rawFilePath: rawFilePath,
    initialWriteNfo: initialWriteNfo,
    autoSearchOnOpen: autoSearchOnOpen,
  ),
);

enum _FixMatchMode { search, directId }

String _normalizeMatchKind(String raw) => switch (raw.trim().toLowerCase()) {
  'series' || 'tv' || 'episode' => 'series',
  'anime' => 'anime',
  _ => 'movie',
};

/// Dialog for manually fixing metadata match via live search or direct external ID.
class FixMatchDialog extends ConsumerStatefulWidget {
  const FixMatchDialog({
    super.key,
    required this.item,
    this.initialCandidates,
    this.initialQuery,
    this.initialYear,
    this.initialKind,
    this.rawFilePath,
    this.initialWriteNfo = false,
    this.autoSearchOnOpen = false,
  });

  final FiraMediaItem item;
  final List<FiraEnrichCandidate>? initialCandidates;
  final String? initialQuery;
  final int? initialYear;
  final String? initialKind;
  final String? rawFilePath;
  final bool initialWriteNfo;
  final bool autoSearchOnOpen;

  @override
  ConsumerState<FixMatchDialog> createState() => _FixMatchDialogState();
}

class _FixMatchDialogState extends ConsumerState<FixMatchDialog> {
  _FixMatchMode _mode = _FixMatchMode.search;
  late final TextEditingController _titleCtrl;
  late final TextEditingController _yearCtrl;
  final TextEditingController _idCtrl = TextEditingController();

  late String _targetKind;
  String? _searchProvider;
  String _idProvider = 'tmdb';
  bool _applyToSeries = true;
  late bool _writeNfo;

  List<FiraEnrichCandidate> _pendingCandidates = const [];
  List<FiraEnrichCandidate> _visiblePendingCandidates = const [];
  List<FiraSearchEnrichCandidate> _liveCandidates = const [];
  bool _showingLiveResults = false;
  bool _loading = false;
  String? _bindingKey;
  bool _bindingDirectId = false;
  String? _statusError;
  bool _hasSearched = false;

  bool get _isSeriesTarget => _targetKind == 'series' || _targetKind == 'anime';

  @override
  void initState() {
    super.initState();
    final seedTitle = (widget.initialQuery ?? '').trim().isNotEmpty
        ? widget.initialQuery!.trim()
        : widget.item.title;
    final seedYear = widget.initialYear ?? widget.item.year;
    _titleCtrl = TextEditingController(text: seedTitle);
    _yearCtrl = TextEditingController(text: seedYear != null ? '$seedYear' : '');
    _targetKind = _normalizeMatchKind(widget.initialKind ?? widget.item.kind);
    _writeNfo = widget.initialWriteNfo;
    if (_targetKind == 'anime') _idProvider = 'bangumi';

    if (widget.initialCandidates != null) {
      _pendingCandidates = widget.initialCandidates!;
      _visiblePendingCandidates = _filterPendingCandidates(_pendingCandidates);
    } else if (widget.autoSearchOnOpen && seedTitle.isNotEmpty) {
      Future<void>.microtask(_searchCandidates);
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

  bool _hasNativeBridge(FiraCoreService core) =>
      core.nativeAvailable && RustLib.instance.initialized;

  Future<List<FiraSearchEnrichCandidate>?> _tryLiveSearch(
    FiraCoreService core,
    String query, {
    int? year,
    required String kind,
    String? provider,
  }) async {
    if (core is FiraLibraryBridgeHooks) {
      final hooked = (core as FiraLibraryBridgeHooks).onSearchEnrichCandidates(query, year: year, kind: kind, provider: provider, limit: 15);
      if (hooked != null) return hooked;
    }
    if (_hasNativeBridge(core)) {
      return core.searchEnrichCandidates(query, year: year, kind: kind, provider: provider, limit: 15);
    }
    return null;
  }

  Future<FiraApplyEnrichResult?> _tryLiveApply(
    FiraCoreService core,
    int itemId, {
    required String provider,
    required String externalId,
    String? targetKind,
  }) async {
    if (core is FiraLibraryBridgeHooks) {
      final hooked = (core as FiraLibraryBridgeHooks).onApplyEnrichCandidate(
        itemId,
        provider: provider,
        externalId: externalId,
        targetKind: targetKind,
        applyToSeries: _applyToSeries,
        writeNfo: _writeNfo,
      );
      if (hooked != null) return hooked;
    }
    if (_hasNativeBridge(core)) {
      return core.applyEnrichCandidate(
        itemId,
        provider: provider,
        externalId: externalId,
        targetKind: targetKind,
        applyToSeries: _applyToSeries,
        writeNfo: _writeNfo,
      );
    }
    return null;
  }

  void _invalidateLibraryState() {
    ref.read(libraryRefreshTickProvider.notifier).bump();
    ref.invalidate(mediaDetailProvider(widget.item.id));
    ref.invalidate(enrichCandidatesProvider);
  }

  Future<void> _loadInitialCandidates() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _statusError = null;
    });
    try {
      final list = await ref.read(firaCoreProvider).listEnrichCandidates(limit: 100);
      if (!mounted) return;
      setState(() {
        _pendingCandidates = list;
        _visiblePendingCandidates = _filterPendingCandidates(list);
      });
    } catch (e) {
      if (mounted) setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<FiraEnrichCandidate> _filterPendingCandidates(
    List<FiraEnrichCandidate> source, {
    String? titleQuery,
    int? yearQuery,
  }) {
    final itemScoped = source.where((c) => c.mediaItemId == widget.item.id || widget.item.id <= 0).toList();
    final pool = itemScoped.isNotEmpty ? itemScoped : source;
    final needle = (titleQuery ?? '').trim().toLowerCase();

    var matched = pool.where((c) {
      final okProvider = _searchProvider == null || c.provider.toLowerCase() == _searchProvider;
      final okTitle = needle.isEmpty ||
          c.title.toLowerCase().contains(needle) ||
          (c.originalTitle?.toLowerCase().contains(needle) ?? false) ||
          c.providerId.toLowerCase().contains(needle);
      final okYear = yearQuery == null || c.year == null || (c.year! - yearQuery).abs() <= 1;
      return okProvider && okTitle && okYear;
    }).toList();

    if (matched.isEmpty && needle.isEmpty && yearQuery == null && _searchProvider == null) {
      matched = List<FiraEnrichCandidate>.from(pool);
    }
    matched.sort((a, b) {
      final aExact = yearQuery != null && a.year == yearQuery ? 1 : 0;
      final bExact = yearQuery != null && b.year == yearQuery ? 1 : 0;
      if (aExact != bExact) return bExact.compareTo(aExact);
      return b.confidence.compareTo(a.confidence);
    });
    return matched;
  }

  Future<void> _searchCandidates() async {
    if (_loading) return;
    final query = _titleCtrl.text.trim();
    final yearText = _yearCtrl.text.trim();
    final parsedYear = yearText.isEmpty ? null : int.tryParse(yearText);
    if (yearText.isNotEmpty && (parsedYear == null || parsedYear < 1888 || parsedYear > 2100)) {
      setState(() => _statusError = AppLocalizations.of(context).fixMatchInvalidYearError);
      return;
    }

    setState(() {
      _loading = true;
      _hasSearched = true;
      _statusError = null;
    });

    final core = ref.read(firaCoreProvider);
    try {
      if (query.isNotEmpty) {
        final live = await _tryLiveSearch(core, query, year: parsedYear, kind: _targetKind, provider: _searchProvider);
        if (live != null) {
          if (!mounted) return;
          setState(() {
            _liveCandidates = live;
            _showingLiveResults = true;
          });
          return;
        }
      }

      // Legacy fallback for pure-Dart test fakes without live search hooks.
      if (widget.item.id > 0 && query.isNotEmpty) {
        try {
          await core.setSetting(
            'enrich.manual_query.${widget.item.id}',
            jsonEncode({'title': query, 'year': ?parsedYear, 'kind': _targetKind}),
          );
        } catch (_) {}
        await core.enrichMediaItem(widget.item.id);
      }
      final fetched = await core.listEnrichCandidates(limit: 100);
      final merged = fetched.isNotEmpty ? fetched : _pendingCandidates;
      if (!mounted) return;
      setState(() {
        _showingLiveResults = false;
        _pendingCandidates = merged;
        _visiblePendingCandidates = _filterPendingCandidates(merged, titleQuery: query, yearQuery: parsedYear);
      });
    } catch (e) {
      if (mounted) setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _bindCandidate({
    required String key,
    required String provider,
    required String providerId,
    required String title,
    int? year,
    int? pendingCandidateId,
  }) async {
    if (_bindingKey != null || _bindingDirectId) return;
    setState(() {
      _bindingKey = key;
      _statusError = null;
    });
    final core = ref.read(firaCoreProvider);
    try {
      final applied = await _tryLiveApply(
        core,
        widget.item.id,
        provider: provider,
        externalId: providerId,
        targetKind: _targetKind,
      );
      if (applied == null && pendingCandidateId != null) {
        await core.resolveEnrichCandidate(pendingCandidateId, accept: true);
      }
      _invalidateLibraryState();
      if (!mounted) return;
      Navigator.of(context).pop(
        FixMatchResult(
          provider: provider,
          providerId: providerId,
          title: applied?.title ?? title,
          year: applied?.year ?? year,
          candidateId: pendingCandidateId,
          mediaKind: applied?.mediaKind ?? _targetKind,
          nfoWritten: applied?.nfoWritten ?? false,
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _bindingKey = null);
    }
  }

  Future<void> _bindDirectId() async {
    if (_bindingDirectId || _bindingKey != null) return;
    final parsed = parseDirectMatchId(_idCtrl.text, preferredProvider: _idProvider);
    if (parsed == null) {
      setState(() => _statusError = AppLocalizations.of(context).fixMatchInvalidIdError);
      return;
    }

    setState(() {
      _bindingDirectId = true;
      _statusError = null;
    });
    final core = ref.read(firaCoreProvider);
    try {
      if (widget.item.id > 0) {
        final applied = await _tryLiveApply(
          core,
          widget.item.id,
          provider: parsed.provider,
          externalId: parsed.providerId,
          targetKind: _targetKind,
        );
        if (applied != null) {
          _invalidateLibraryState();
          if (!mounted) return;
          Navigator.of(context).pop(
            FixMatchResult(
              provider: parsed.provider,
              providerId: parsed.providerId,
              title: applied.title,
              year: applied.year,
              mediaKind: applied.mediaKind,
              nfoWritten: applied.nfoWritten,
            ),
          );
          return;
        }
      }

      FiraEnrichCandidate? exact = _pendingCandidates
          .where((c) =>
              (c.mediaItemId == widget.item.id || widget.item.id <= 0) &&
              c.provider.toLowerCase() == parsed.provider &&
              c.providerId.toLowerCase() == parsed.providerId.toLowerCase())
          .firstOrNull;
      if (exact != null) {
        await core.resolveEnrichCandidate(exact.id, accept: true);
      } else if (widget.item.id > 0) {
        await core.setSetting(
          'enrich.manual_match.${widget.item.id}',
          jsonEncode({'provider': parsed.provider, 'provider_id': parsed.providerId, 'media_kind': _targetKind}),
        );
        await core.enrichMediaItem(widget.item.id);
        final refreshed = await core.listEnrichCandidates(limit: 100);
        exact = refreshed
            .where((c) =>
                c.mediaItemId == widget.item.id &&
                c.provider.toLowerCase() == parsed.provider &&
                c.providerId.toLowerCase() == parsed.providerId.toLowerCase())
            .firstOrNull;
        if (exact != null) await core.resolveEnrichCandidate(exact.id, accept: true);
      }

      _invalidateLibraryState();
      if (!mounted) return;
      Navigator.of(context).pop(
        FixMatchResult(
          provider: parsed.provider,
          providerId: parsed.providerId,
          title: exact?.title ?? widget.item.title,
          year: exact?.year ?? widget.item.year,
          candidateId: exact?.id,
          mediaKind: _targetKind,
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _bindingDirectId = false);
    }
  }

  Future<void> _pasteIdFromClipboard() async {
    try {
      final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
      if (text == null || text.isEmpty || !mounted) return;
      setState(() {
        _idCtrl.text = text;
        final auto = parseDirectMatchId(text, preferredProvider: _idProvider);
        if (auto != null) _idProvider = auto.provider;
        _statusError = null;
      });
    } catch (_) {}
  }

  String _kindLabel(String kind, AppLocalizations l10n) => switch (kind) {
    'series' => l10n.librarySeries,
    'anime' => l10n.libraryAnime,
    _ => l10n.libraryMovies,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 520;
    final maxHeight = (size.height * 0.86).clamp(340.0, 760.0);

    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: compact ? FiraSpacing.md : FiraSpacing.xl, vertical: FiraSpacing.lg),
      backgroundColor: colors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.card),
        side: BorderSide(color: colors.hairlineBorder),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 620, maxHeight: maxHeight),
        child: Padding(
          padding: EdgeInsets.all(compact ? FiraSpacing.md : FiraSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_fix_high_rounded, size: 20, color: colors.onSurfaceVariant),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(l10n.fixMatchDialogTitle, style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                        Text(
                          widget.item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                        if (widget.rawFilePath != null && widget.rawFilePath!.trim().isNotEmpty)
                          Text(
                            widget.rawFilePath!.trim(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              fontFamily: 'monospace',
                              fontSize: 11,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.connectClose,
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
                          padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: FiraSpacing.xs)),
                        )
                      : null,
                  segments: [
                    ButtonSegment(
                      value: _FixMatchMode.search,
                      icon: compact ? null : const Icon(Icons.search_rounded, size: 17),
                      label: Text(l10n.fixMatchSearchTitleTab, key: const Key('fix_match_mode_search'), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    ButtonSegment(
                      value: _FixMatchMode.directId,
                      icon: compact ? null : const Icon(Icons.tag_rounded, size: 17),
                      label: Text(l10n.fixMatchDirectIdTab, key: const Key('fix_match_mode_id'), maxLines: 1, overflow: TextOverflow.ellipsis),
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
                FiraSurfaceCard(
                  isError: true,
                  padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.md, vertical: FiraSpacing.sm),
                  child: Text(_statusError!, style: textTheme.bodySmall?.copyWith(color: colors.danger)),
                ),
              ],
              const SizedBox(height: FiraSpacing.md),
              Flexible(
                child: AnimatedSwitcher(
                  duration: FiraMotion.resolveDuration(context, FiraDurations.fast),
                  child: _mode == _FixMatchMode.search
                      ? _buildSearchBody(context, l10n, isZh, compact)
                      : _buildDirectIdBody(context, l10n, isZh),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOptionCheckbox({
    required Key key,
    required bool value,
    required String label,
    required ValueChanged<bool> onChanged,
  }) => InkWell(
    key: key,
    borderRadius: BorderRadius.circular(FiraRadius.tag),
    onTap: () => onChanged(!value),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 20,
            height: 20,
            child: Checkbox(value: value, onChanged: (v) => onChanged(v ?? false), materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
          ),
          const SizedBox(width: FiraSpacing.xs),
          Flexible(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.firaColors.onSurfaceVariant),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildTargetKindAndOptions(BuildContext context, AppLocalizations l10n, bool isZh, {required bool includeProviderFilter}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Wrap(
        spacing: FiraSpacing.xs,
        runSpacing: FiraSpacing.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final kind in const ['movie', 'series', 'anime'])
            ChoiceChip(
              key: Key('fix_match_kind_$kind'),
              visualDensity: VisualDensity.compact,
              label: Text(_kindLabel(kind, l10n)),
              selected: _targetKind == kind,
              onSelected: (_) {
                if (_targetKind == kind) return;
                setState(() {
                  _targetKind = kind;
                  if (kind == 'anime') _idProvider = 'bangumi';
                });
                if (_hasSearched && _mode == _FixMatchMode.search) _searchCandidates();
              },
            ),
          if (includeProviderFilter) ...[
            SizedBox(height: 18, child: VerticalDivider(width: FiraSpacing.sm, color: context.firaColors.hairlineBorder)),
            for (final entry in <(String?, String, String)>[
              (null, 'all', l10n.libraryAll),
              ('tmdb', 'tmdb', 'TMDb'),
              ('bangumi', 'bangumi', 'Bangumi'),
              ('itunes', 'itunes', 'iTunes'),
            ])
              ChoiceChip(
                key: Key('fix_match_search_provider_${entry.$2}'),
                visualDensity: VisualDensity.compact,
                label: Text(entry.$3),
                selected: _searchProvider == entry.$1,
                onSelected: (_) {
                  if (_searchProvider == entry.$1) return;
                  setState(() {
                    _searchProvider = entry.$1;
                    if (!_showingLiveResults) {
                      _visiblePendingCandidates = _filterPendingCandidates(_pendingCandidates, titleQuery: _titleCtrl.text, yearQuery: int.tryParse(_yearCtrl.text.trim()));
                    }
                  });
                  if (_hasSearched && _mode == _FixMatchMode.search) _searchCandidates();
                },
              ),
          ],
        ],
      ),
      const SizedBox(height: FiraSpacing.xs),
      Wrap(
        spacing: FiraSpacing.md,
        runSpacing: FiraSpacing.xxs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (_isSeriesTarget)
            _buildOptionCheckbox(
              key: const Key('fix_match_apply_series_toggle'),
              value: _applyToSeries,
              label: isZh ? '应用到整部剧集' : 'Apply to whole series',
              onChanged: (v) => setState(() => _applyToSeries = v),
            ),
          _buildOptionCheckbox(
            key: const Key('fix_match_write_nfo_toggle'),
            value: _writeNfo,
            label: isZh ? '同时写入 Kodi/TMM .nfo 与海报' : 'Write Kodi/TMM .nfo + artwork',
            onChanged: (v) => setState(() => _writeNfo = v),
          ),
        ],
      ),
    ],
  );

  Widget _buildSearchBody(BuildContext context, AppLocalizations l10n, bool isZh, bool compact) {
    final colors = context.firaColors;
    final titleField = TextField(
      key: const Key('fix_match_title_field'),
      controller: _titleCtrl,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _searchCandidates(),
      decoration: InputDecoration(labelText: l10n.fixMatchTitleField, isDense: true, border: const OutlineInputBorder()),
    );
    final yearField = TextField(
      key: const Key('fix_match_year_field'),
      controller: _yearCtrl,
      keyboardType: TextInputType.number,
      onSubmitted: (_) => _searchCandidates(),
      decoration: InputDecoration(labelText: l10n.libraryYear, isDense: true, border: const OutlineInputBorder()),
    );
    final searchBtn = FilledButton.icon(
      key: const Key('fix_match_search_btn'),
      onPressed: _loading ? null : _searchCandidates,
      icon: _loading
          ? const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.search_rounded, size: 18),
      label: Text(l10n.navSearch),
    );
    final resultCount = _showingLiveResults ? _liveCandidates.length : _visiblePendingCandidates.length;

    return Column(
      key: const ValueKey('fix_match_search_body'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (compact) ...[
          titleField,
          const SizedBox(height: FiraSpacing.sm),
          Row(children: [Expanded(child: yearField), const SizedBox(width: FiraSpacing.sm), searchBtn]),
        ] else
          Row(children: [
            Expanded(flex: 3, child: titleField),
            const SizedBox(width: FiraSpacing.sm),
            SizedBox(width: 96, child: yearField),
            const SizedBox(width: FiraSpacing.sm),
            searchBtn,
          ]),
        const SizedBox(height: FiraSpacing.sm),
        _buildTargetKindAndOptions(context, l10n, isZh, includeProviderFilter: true),
        const SizedBox(height: FiraSpacing.sm),
        Flexible(
          child: _loading && resultCount == 0
              ? const Center(child: Padding(padding: EdgeInsets.all(FiraSpacing.xl), child: CircularProgressIndicator()))
              : resultCount == 0
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: FiraSpacing.xl, horizontal: FiraSpacing.md),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.movie_filter_outlined, size: 32, color: colors.onSurfaceVariant),
                        const SizedBox(height: FiraSpacing.sm),
                        Text(
                          _hasSearched ? l10n.fixMatchNoCandidates : l10n.fixMatchSearchPrompt,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: resultCount,
                  separatorBuilder: (_, _) => const SizedBox(height: FiraSpacing.sm),
                  itemBuilder: (context, idx) {
                    if (_showingLiveResults) {
                      final c = _liveCandidates[idx];
                      final key = '${c.provider}:${c.providerId}';
                      return _buildCandidateRow(
                        context,
                        cardKey: Key('fix_match_live_candidate_${c.provider}_${c.providerId}'),
                        bindKey: Key('fix_match_apply_${c.provider}_${c.providerId}'),
                        busy: _bindingKey == key,
                        provider: c.provider, mediaKind: c.mediaKind, title: c.title,
                        originalTitle: c.originalTitle, year: c.year, overview: c.overview,
                        rating: c.rating, posterUrl: c.posterUrl, confidence: c.confidence,
                        onBind: () => _bindCandidate(key: key, provider: c.provider, providerId: c.providerId, title: c.title, year: c.year),
                        l10n: l10n,
                      );
                    }
                    final c = _visiblePendingCandidates[idx];
                    final key = 'pending:${c.id}';
                    return _buildCandidateRow(
                      context,
                      cardKey: Key('fix_match_candidate_${c.id}'),
                      bindKey: Key('fix_match_bind_${c.id}'),
                      busy: _bindingKey == key,
                      provider: c.provider, mediaKind: c.mediaKind, title: c.title,
                      originalTitle: c.originalTitle, year: c.year, overview: c.overview,
                      rating: c.rating, posterUrl: c.posterUrl, confidence: c.confidence,
                      onBind: () => _bindCandidate(key: key, provider: c.provider, providerId: c.providerId, title: c.title, year: c.year, pendingCandidateId: c.id),
                      l10n: l10n,
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildCandidateRow(
    BuildContext context, {
    required Key cardKey, required Key bindKey, required bool busy,
    required String provider, required String mediaKind, required String title,
    required String? originalTitle, required int? year, required String? overview,
    required double? rating, required String? posterUrl, required double confidence,
    required VoidCallback onBind, required AppLocalizations l10n,
  }) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final pct = (confidence * 100).round().clamp(0, 100);
    final disabled = _bindingKey != null || _bindingDirectId;

    return FiraSurfaceCard(
      key: cardKey,
      backgroundColor: colors.surfaceVariant,
      padding: const EdgeInsets.all(FiraSpacing.sm + 2),
      onTap: disabled ? null : onBind,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(FiraRadius.tag),
            child: SizedBox(width: 48, height: 72, child: MediaDetailArtwork(path: posterUrl, seed: title, isBackdrop: false)),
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
                    FiraMetaTag(label: provider.toUpperCase()),
                    FiraMetaTag(label: '$pct%', tone: pct >= 85 ? FiraMetaTagTone.success : FiraMetaTagTone.neutral),
                    FiraMetaTag(label: _kindLabel(mediaKind, l10n)),
                    if (rating != null && rating > 0) FiraMetaTag(label: '★ ${rating.toStringAsFixed(1)}'),
                  ],
                ),
                const SizedBox(height: FiraSpacing.xs),
                Text(year != null ? '$title ($year)' : title, maxLines: 2, overflow: TextOverflow.ellipsis, style: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                if (originalTitle != null && originalTitle.trim().isNotEmpty && originalTitle != title)
                  Text(originalTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
                if (overview != null && overview.trim().isNotEmpty) ...[
                  const SizedBox(height: FiraSpacing.xs),
                  Text(overview.trim(), maxLines: 2, overflow: TextOverflow.ellipsis, style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
                ],
                const SizedBox(height: FiraSpacing.sm),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    key: bindKey,
                    style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: disabled ? null : onBind,
                    icon: busy
                        ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.check_rounded, size: 16),
                    label: Text(l10n.fixMatchBindMatch),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDirectIdBody(BuildContext context, AppLocalizations l10n, bool isZh) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final parsed = parseDirectMatchId(_idCtrl.text, preferredProvider: _idProvider);
    final hintText = switch (_idProvider) {
      'bangumi' => '400602 / bgm:400602',
      'imdb' => 'tt1375666',
      _ => '27205 / tmdb:27205',
    };

    return Column(
      key: const ValueKey('fix_match_direct_id_body'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.fixMatchMetadataSource, style: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: FiraSpacing.xs),
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    for (final entry in const [('tmdb', 'TMDB ID'), ('bangumi', 'Bangumi ID'), ('imdb', 'IMDb ID (tt...)')])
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
                    final detected = parseDirectMatchId(v, preferredProvider: _idProvider);
                    setState(() {
                      if (detected != null &&
                          (v.toLowerCase().contains('tt') || v.toLowerCase().contains('tmdb') || v.toLowerCase().contains('bgm') || v.toLowerCase().contains('bangumi'))) {
                        _idProvider = detected.provider;
                      }
                      _statusError = null;
                    });
                  },
                  onSubmitted: (_) => _bindDirectId(),
                  decoration: InputDecoration(
                    labelText: l10n.fixMatchPasteIdLabel,
                    hintText: hintText,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: l10n.openUrlPasteTooltip,
                      onPressed: _pasteIdFromClipboard,
                      icon: const Icon(Icons.content_paste_rounded, size: 18),
                    ),
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                if (parsed != null)
                  FiraMetaTag(key: const Key('fix_match_parsed_id_badge'), icon: Icons.verified_rounded, label: parsed.displayLabel, tone: FiraMetaTagTone.success)
                else
                  Text(l10n.fixMatchIdHelperText, style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
                const SizedBox(height: FiraSpacing.md),
                _buildTargetKindAndOptions(context, l10n, isZh, includeProviderFilter: false),
              ],
            ),
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.end,
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(onPressed: () => Navigator.of(context).maybePop(), child: Text(l10n.connectCancel)),
              FilledButton.icon(
                key: const Key('fix_match_bind_id_btn'),
                onPressed: _bindingDirectId ? null : _bindDirectId,
                icon: _bindingDirectId
                    ? const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.link_rounded, size: 18),
                label: Text(l10n.fixMatchBindAndRefresh),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
