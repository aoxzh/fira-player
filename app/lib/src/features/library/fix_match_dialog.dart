// TMM + fnOS-style Live Candidate "Fix Match / 手动修正匹配" Adaptive Dialog.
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
import '../../widgets/fira_adaptive_sheet.dart';
import 'fix_match_dialog_parts.dart';
import 'library_state.dart';

export 'fix_match_dialog_parts.dart'
    show
        FixMatchResult,
        ParsedExternalMatchId,
        kManualOverwriteNextSettingKey,
        parseDirectMatchId;

/// Opens the live-search "Fix Match / 手动修正匹配" adaptive dialog for [item].
Future<FixMatchResult?> showFixMatchDialog(
  BuildContext context, {
  required FiraMediaItem item,
  List<FiraEnrichCandidate>? initialCandidates,
  String? initialQuery,
  int? initialYear,
  String? initialKind,
  String? rawFilePath,
  bool initialWriteNfo = false,
  bool initialOverwriteLocal = false,
  bool autoSearchOnOpen = false,
}) => showFiraAdaptiveDialog<FixMatchResult>(
  context: context,
  builder: (_) => FixMatchDialog(
    item: item,
    initialCandidates: initialCandidates,
    initialQuery: initialQuery,
    initialYear: initialYear,
    initialKind: initialKind,
    rawFilePath: rawFilePath,
    initialWriteNfo: initialWriteNfo,
    initialOverwriteLocal: initialOverwriteLocal,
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
    this.initialOverwriteLocal = false,
    this.autoSearchOnOpen = false,
  });

  final FiraMediaItem item;
  final List<FiraEnrichCandidate>? initialCandidates;
  final String? initialQuery;
  final int? initialYear;
  final String? initialKind;
  final String? rawFilePath;
  final bool initialWriteNfo;
  final bool initialOverwriteLocal;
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
  late bool _overwriteLocal;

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
    _overwriteLocal = widget.initialOverwriteLocal;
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
      final hooked = (core as FiraLibraryBridgeHooks).onSearchEnrichCandidates(
        query, year: year, kind: kind, provider: provider, limit: 15,
      );
      if (hooked != null) return hooked;
    }
    if (_hasNativeBridge(core)) {
      return core.searchEnrichCandidates(
        query, year: year, kind: kind, provider: provider, limit: 15,
      );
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
    // Evict stale in-memory FileImage cache so replaced TV posters, backdrops,
    // and episode stills refresh immediately after a Fix Match re-bind.
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    invalidateAllLibraryProviders(ref);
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
    final itemScoped = source
        .where((c) => c.mediaItemId == widget.item.id || widget.item.id <= 0)
        .toList();
    final pool = itemScoped.isNotEmpty ? itemScoped : source;
    final needle = (titleQuery ?? '').trim().toLowerCase();

    var matched = pool.where((c) {
      final okProvider =
          _searchProvider == null || c.provider.toLowerCase() == _searchProvider;
      final okTitle = needle.isEmpty ||
          c.title.toLowerCase().contains(needle) ||
          (c.originalTitle?.toLowerCase().contains(needle) ?? false) ||
          c.providerId.toLowerCase().contains(needle);
      final okYear =
          yearQuery == null || c.year == null || (c.year! - yearQuery).abs() <= 1;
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
    if (yearText.isNotEmpty &&
        (parsedYear == null || parsedYear < 1888 || parsedYear > 2100)) {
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
        final live = await _tryLiveSearch(
          core, query, year: parsedYear, kind: _targetKind, provider: _searchProvider,
        );
        if (live != null) {
          if (!mounted) return;
          setState(() {
            _liveCandidates = live;
            _showingLiveResults = true;
          });
          return;
        }
      }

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
        _visiblePendingCandidates = _filterPendingCandidates(
          merged, titleQuery: query, yearQuery: parsedYear,
        );
      });
    } catch (e) {
      if (mounted) setState(() => _statusError = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _signalManualOverwriteIfOptedIn(FiraCoreService core) async {
    if (!_overwriteLocal) return;
    try {
      await core.setSetting(kManualOverwriteNextSettingKey, '1');
    } catch (_) {}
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
      await _signalManualOverwriteIfOptedIn(core);
      final applied = await _tryLiveApply(
        core, widget.item.id,
        provider: provider, externalId: providerId, targetKind: _targetKind,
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
          overwriteLocal: _overwriteLocal,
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
      await _signalManualOverwriteIfOptedIn(core);
      if (widget.item.id > 0) {
        final applied = await _tryLiveApply(
          core, widget.item.id,
          provider: parsed.provider, externalId: parsed.providerId, targetKind: _targetKind,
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
              overwriteLocal: _overwriteLocal,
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
          jsonEncode({
            'provider': parsed.provider,
            'provider_id': parsed.providerId,
            'media_kind': _targetKind,
          }),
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
          overwriteLocal: _overwriteLocal,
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
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 520;
    final maxHeight = (size.height * 0.86).clamp(360.0, 760.0);
    final rawPath = widget.rawFilePath?.trim();

    return FiraAdaptiveDialog(
      maxWidth: 620,
      maxHeight: maxHeight,
      titleText: l10n.fixMatchDialogTitle,
      subtitle: widget.item.title,
      extraSubtitle: (rawPath != null && rawPath.isNotEmpty)
          ? Text(
              rawPath,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                fontSize: 11,
                color: colors.onSurfaceVariant,
              ),
            )
          : null,
      leading: Icon(
        Icons.auto_fix_high_rounded,
        size: 20,
        color: colors.onSurfaceVariant,
      ),
      onClose: () => Navigator.of(context).maybePop(),
      closeTooltip: l10n.connectClose,
      contentPadding: EdgeInsets.all(compact ? FiraSpacing.md : FiraSpacing.lg),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                ButtonSegment(
                  value: _FixMatchMode.search,
                  icon: compact ? null : const Icon(Icons.search_rounded, size: 17),
                  label: Text(
                    l10n.fixMatchSearchTitleTab,
                    key: const Key('fix_match_mode_search'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ButtonSegment(
                  value: _FixMatchMode.directId,
                  icon: compact ? null : const Icon(Icons.tag_rounded, size: 17),
                  label: Text(
                    l10n.fixMatchDirectIdTab,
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
            FiraSurfaceCard(
              isError: true,
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm,
              ),
              child: Text(
                _statusError!,
                style: textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          Flexible(
            child: _mode == _FixMatchMode.search
                ? _buildSearchBody(context, l10n, compact)
                : FixMatchDirectIdForm(
                    key: const ValueKey('fix_match_direct_id_body'),
                    idProvider: _idProvider,
                    idController: _idCtrl,
                    optionsBar: _buildOptions(l10n, includeProvider: false),
                    onSelectProvider: (provider) => setState(() {
                      _idProvider = provider;
                      _statusError = null;
                    }),
                    onIdChanged: (v) {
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
                    onPasteFromClipboard: _pasteIdFromClipboard,
                    onSubmit: _bindDirectId,
                  ),
          ),
        ],
      ),
      actions: _mode == _FixMatchMode.directId
          ? [
              TextButton(
                onPressed: () => Navigator.of(context).maybePop(),
                child: Text(l10n.connectCancel),
              ),
              FilledButton.icon(
                key: const Key('fix_match_bind_id_btn'),
                onPressed: _bindingDirectId ? null : _bindDirectId,
                icon: _bindingDirectId
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.link_rounded, size: 17),
                label: Text(l10n.fixMatchBindAndRefresh),
              ),
            ]
          : null,
    );
  }

  Widget _buildOptions(AppLocalizations l10n, {required bool includeProvider}) {
    return FixMatchOptionsBar(
      targetKind: _targetKind,
      includeProviderFilter: includeProvider,
      searchProvider: _searchProvider,
      isSeriesTarget: _isSeriesTarget,
      applyToSeries: _applyToSeries,
      writeNfo: _writeNfo,
      overwriteLocal: _overwriteLocal,
      kindLabel: (kind) => _kindLabel(kind, l10n),
      onSelectKind: (kind) {
        if (_targetKind == kind) return;
        setState(() {
          _targetKind = kind;
          if (kind == 'anime') _idProvider = 'bangumi';
        });
        if (_hasSearched && _mode == _FixMatchMode.search) _searchCandidates();
      },
      onSelectProvider: (provider) {
        if (_searchProvider == provider) return;
        setState(() {
          _searchProvider = provider;
          if (!_showingLiveResults) {
            _visiblePendingCandidates = _filterPendingCandidates(
              _pendingCandidates,
              titleQuery: _titleCtrl.text,
              yearQuery: int.tryParse(_yearCtrl.text.trim()),
            );
          }
        });
        if (_hasSearched && _mode == _FixMatchMode.search) _searchCandidates();
      },
      onToggleApplyToSeries: (v) => setState(() => _applyToSeries = v),
      onToggleWriteNfo: (v) => setState(() => _writeNfo = v),
      onToggleOverwriteLocal: (v) => setState(() => _overwriteLocal = v),
    );
  }

  Widget _buildSearchBody(
    BuildContext context,
    AppLocalizations l10n,
    bool compact,
  ) {
    final colors = context.firaColors;
    final titleField = TextField(
      key: const Key('fix_match_title_field'),
      controller: _titleCtrl,
      textInputAction: TextInputAction.search,
      onSubmitted: (_) => _searchCandidates(),
      decoration: InputDecoration(labelText: l10n.fixMatchTitleField),
    );
    final yearField = TextField(
      key: const Key('fix_match_year_field'),
      controller: _yearCtrl,
      keyboardType: TextInputType.number,
      onSubmitted: (_) => _searchCandidates(),
      decoration: InputDecoration(labelText: l10n.libraryYear),
    );
    final searchBtn = FilledButton.icon(
      key: const Key('fix_match_search_btn'),
      onPressed: _loading ? null : _searchCandidates,
      icon: _loading
          ? const SizedBox.square(
              dimension: 15,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.search_rounded, size: 17),
      label: Text(l10n.navSearch),
    );
    final resultCount = _showingLiveResults
        ? _liveCandidates.length
        : _visiblePendingCandidates.length;
    final disabled = _bindingKey != null || _bindingDirectId;

    return SingleChildScrollView(
      key: const ValueKey('fix_match_search_body'),
      child: Column(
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
          const SizedBox(height: FiraSpacing.sm + 2),
          _buildOptions(l10n, includeProvider: true),
          const SizedBox(height: FiraSpacing.sm + 2),
          if (_loading && resultCount == 0)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(FiraSpacing.xl),
                child: CircularProgressIndicator(),
              ),
            )
          else if (resultCount == 0)
            Center(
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
                      size: 32,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    Text(
                      _hasSearched
                          ? l10n.fixMatchNoCandidates
                          : l10n.fixMatchSearchPrompt,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var idx = 0; idx < resultCount; idx++) ...[
                  if (idx > 0) const SizedBox(height: FiraSpacing.sm),
                  if (_showingLiveResults)
                    _buildLiveCard(_liveCandidates[idx], disabled, l10n)
                  else
                    _buildPendingCard(
                      _visiblePendingCandidates[idx],
                      disabled,
                      l10n,
                    ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildLiveCard(
    FiraSearchEnrichCandidate c,
    bool disabled,
    AppLocalizations l10n,
  ) {
    final key = '${c.provider}:${c.providerId}';
    return FixMatchCandidateCard(
      key: Key('fix_match_live_candidate_${c.provider}_${c.providerId}'),
      bindKey: Key('fix_match_apply_${c.provider}_${c.providerId}'),
      busy: _bindingKey == key,
      disabled: disabled,
      provider: c.provider,
      mediaKindLabel: _kindLabel(c.mediaKind, l10n),
      title: c.title,
      originalTitle: c.originalTitle,
      year: c.year,
      overview: c.overview,
      rating: c.rating,
      posterUrl: c.posterUrl,
      confidence: c.confidence,
      onBind: () => _bindCandidate(
        key: key,
        provider: c.provider,
        providerId: c.providerId,
        title: c.title,
        year: c.year,
      ),
    );
  }

  Widget _buildPendingCard(
    FiraEnrichCandidate c,
    bool disabled,
    AppLocalizations l10n,
  ) {
    final key = 'pending:${c.id}';
    return FixMatchCandidateCard(
      key: Key('fix_match_candidate_${c.id}'),
      bindKey: Key('fix_match_bind_${c.id}'),
      busy: _bindingKey == key,
      disabled: disabled,
      provider: c.provider,
      mediaKindLabel: _kindLabel(c.mediaKind, l10n),
      title: c.title,
      originalTitle: c.originalTitle,
      year: c.year,
      overview: c.overview,
      rating: c.rating,
      posterUrl: c.posterUrl,
      confidence: c.confidence,
      onBind: () => _bindCandidate(
        key: key,
        provider: c.provider,
        providerId: c.providerId,
        title: c.title,
        year: c.year,
        pendingCandidateId: c.id,
      ),
    );
  }
}
