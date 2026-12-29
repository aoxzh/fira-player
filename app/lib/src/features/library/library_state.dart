// Persisted Library view/sort/filter preferences & density presets (SQLite settings).

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';

/// SQLite setting keys for Library state persistence.
const String librarySortBySettingKey = 'library.sort_by';
const String libraryKindSettingKey = 'library.kind';
const String libraryViewModeSettingKey = 'library.view_mode';
const String libraryQuickFiltersSettingKey = 'library.quick_filters';

/// Page size for incremental Library pagination (removes 200-item hard cap).
const int kLibraryPageSize = 200;

/// Grid vs 16:9 Backdrop Wall vs List vs Folder presentation mode in LibraryPage.
enum LibraryViewMode {
  grid('grid'),
  backdrop('backdrop'),
  list('list'),
  folder('folder');

  const LibraryViewMode(this.settingValue);
  final String settingValue;

  static LibraryViewMode fromSetting(String? raw) => switch (raw?.trim()) {
    'backdrop' || 'horizontal' => LibraryViewMode.backdrop,
    'list' => LibraryViewMode.list,
    'folder' => LibraryViewMode.folder,
    _ => LibraryViewMode.grid,
  };
}

/// Sort fields supported in LibraryPage, paired with Asc/Desc direction.
enum LibrarySortField {
  recent,
  rating,
  year,
  title;

  bool get defaultAscending => this == LibrarySortField.title;

  String toSortBy({required bool ascending}) => switch (this) {
    LibrarySortField.recent => ascending ? 'added_asc' : 'added_desc',
    LibrarySortField.rating => ascending ? 'rating_asc' : 'rating_desc',
    LibrarySortField.year => ascending ? 'year_asc' : 'year_desc',
    LibrarySortField.title => ascending ? 'title_asc' : 'title_desc',
  };

  /// Backend `FiraLibraryFilter.sortBy` key passed directly to SQL sorting
  /// (including `added_asc` and `rating_asc` sorted in SQL before `LIMIT`).
  static String toBackendSortBy(String sortBy) => switch (sortBy) {
    'added_asc' => 'added_asc',
    'title_asc' => 'title_asc',
    'title_desc' => 'title_desc',
    'year_desc' => 'year_desc',
    'year_asc' => 'year_asc',
    'rating_desc' => 'rating_desc',
    'rating_asc' => 'rating_asc',
    'added_desc' || _ => 'added_desc',
  };

  /// All sort directions (including `added_asc` and `rating_asc`) are sorted
  /// directly in SQL before pagination; client-side reversal is never needed.
  static bool requiresClientReverse(String sortBy) => false;

  static (LibrarySortField field, bool ascending) parseSortBy(String? raw) =>
      switch (raw?.trim()) {
        'added_asc' => (LibrarySortField.recent, true),
        'rating_desc' => (LibrarySortField.rating, false),
        'rating_asc' => (LibrarySortField.rating, true),
        'year_desc' => (LibrarySortField.year, false),
        'year_asc' => (LibrarySortField.year, true),
        'title_asc' => (LibrarySortField.title, true),
        'title_desc' => (LibrarySortField.title, false),
        'added_desc' || _ => (LibrarySortField.recent, false),
      };
}

/// Year range quick-filter presets.
enum LibraryYearRange {
  all,
  y2026,
  y2025,
  y2024,
  decade2020s,
  decade2010s,
  decade2000s,
  classic;

  int? get minYear => switch (this) {
    LibraryYearRange.all => null,
    LibraryYearRange.y2026 => 2026,
    LibraryYearRange.y2025 => 2025,
    LibraryYearRange.y2024 => 2024,
    LibraryYearRange.decade2020s => 2020,
    LibraryYearRange.decade2010s => 2010,
    LibraryYearRange.decade2000s => 2000,
    LibraryYearRange.classic => null,
  };

  int? get maxYear => switch (this) {
    LibraryYearRange.all => null,
    LibraryYearRange.y2026 => 2026,
    LibraryYearRange.y2025 => 2025,
    LibraryYearRange.y2024 => 2024,
    LibraryYearRange.decade2020s => 2029,
    LibraryYearRange.decade2010s => 2019,
    LibraryYearRange.decade2000s => 2009,
    LibraryYearRange.classic => 1999,
  };

  String localizedLabel(AppLocalizations l10n) => switch (this) {
    LibraryYearRange.all => l10n.libraryAllYears,
    LibraryYearRange.y2026 => '2026',
    LibraryYearRange.y2025 => '2025',
    LibraryYearRange.y2024 => '2024',
    LibraryYearRange.decade2020s => '2020s',
    LibraryYearRange.decade2010s => '2010s',
    LibraryYearRange.decade2000s => '2000s',
    LibraryYearRange.classic => l10n.libraryYearClassic,
  };
}

/// Infuse-style poster wall density presets.
enum LibraryGridDensity {
  compact(
    settingValue: 'compact',
    maxCrossAxisExtent: 144,
    childAspectRatio: 0.57,
    mainAxisSpacing: FiraSpacing.md,
    crossAxisSpacing: FiraSpacing.sm + 2,
  ),
  standard(
    settingValue: 'standard',
    maxCrossAxisExtent: 196,
    childAspectRatio: 0.58,
    mainAxisSpacing: FiraSpacing.lg,
    crossAxisSpacing: FiraSpacing.md,
  ),
  large(
    settingValue: 'large',
    maxCrossAxisExtent: 256,
    childAspectRatio: 0.59,
    mainAxisSpacing: FiraSpacing.xl,
    crossAxisSpacing: FiraSpacing.lg,
  );

  const LibraryGridDensity({
    required this.settingValue,
    required this.maxCrossAxisExtent,
    required this.childAspectRatio,
    required this.mainAxisSpacing,
    required this.crossAxisSpacing,
  });

  final String settingValue;
  final double maxCrossAxisExtent;
  final double childAspectRatio;
  final double mainAxisSpacing;
  final double crossAxisSpacing;

  String localizedLabel(AppLocalizations l10n) => switch (this) {
    LibraryGridDensity.compact => l10n.libraryDensityCompact,
    LibraryGridDensity.standard => l10n.libraryDensityStandard,
    LibraryGridDensity.large => l10n.libraryDensityLarge,
  };

  IconData get icon => switch (this) {
    LibraryGridDensity.compact => Icons.apps_rounded,
    LibraryGridDensity.standard => Icons.grid_view_rounded,
    LibraryGridDensity.large => Icons.view_agenda_outlined,
  };

  static LibraryGridDensity fromSetting(String? raw) => switch (raw?.trim()) {
    'compact' => LibraryGridDensity.compact,
    'large' => LibraryGridDensity.large,
    _ => LibraryGridDensity.standard,
  };
}

/// Persists poster wall density via `library.grid_density` with clean in-memory fallback.
final libraryGridDensityProvider =
    NotifierProvider<LibraryGridDensityNotifier, LibraryGridDensity>(
      LibraryGridDensityNotifier.new,
    );

class LibraryGridDensityNotifier extends Notifier<LibraryGridDensity> {
  static const String settingKey = 'library.grid_density';
  bool _hydrated = false;

  @override
  LibraryGridDensity build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(_hydrate());
    }
    return LibraryGridDensity.standard;
  }

  Future<void> _hydrate() async {
    try {
      final saved = await ref.read(firaCoreProvider).getSetting(settingKey);
      if (saved != null && saved.trim().isNotEmpty) {
        state = LibraryGridDensity.fromSetting(saved);
      }
    } catch (_) {}
  }

  Future<void> set(LibraryGridDensity density) async {
    state = density;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(settingKey, density.settingValue);
    } catch (_) {}
  }
}

/// Persisted Library filter/sort/view preferences.
@immutable
class LibraryPreferencesState {
  const LibraryPreferencesState({
    this.kind,
    this.sortBy = 'added_desc',
    this.viewMode = LibraryViewMode.grid,
    this.favoritesOnly = false,
    this.hideWatched = false,
    this.hdrOnly = false,
    this.uhdOnly = false,
  });

  /// `null` for All, or `'movie'` | `'series'` | `'anime'`.
  final String? kind;
  final String sortBy;
  final LibraryViewMode viewMode;
  final bool favoritesOnly;
  final bool hideWatched;
  final bool hdrOnly;
  final bool uhdOnly;

  LibrarySortField get sortField => LibrarySortField.parseSortBy(sortBy).$1;
  bool get sortAscending => LibrarySortField.parseSortBy(sortBy).$2;
  bool get isTitleSorted => sortBy == 'title_asc' || sortBy == 'title_desc';

  FiraLibraryFilter toFilter({
    String? genre,
    LibraryYearRange yearRange = LibraryYearRange.all,
    List<String> videoCodecs = const <String>[],
    List<String> resolutions = const <String>[],
    List<String> dynamicRanges = const <String>[],
    String? watchedStateOverride,
    double? minRating,
    String? recognitionStatus,
    int limit = kLibraryPageSize,
    int offset = 0,
  }) {
    final effectiveWatched =
        (watchedStateOverride != null && watchedStateOverride != 'all')
        ? watchedStateOverride
        : (hideWatched ? 'unwatched' : 'all');
    final sortedCodecs = videoCodecs.isEmpty
        ? const <String>[]
        : (List<String>.of(videoCodecs)..sort());
    final sortedResolutions = resolutions.isEmpty
        ? const <String>[]
        : (List<String>.of(resolutions)..sort());
    final sortedDynamicRanges = dynamicRanges.isEmpty
        ? const <String>[]
        : (List<String>.of(dynamicRanges)..sort());
    return FiraLibraryFilter(
      kind: kind ?? 'all',
      genre: genre,
      yearMin: yearRange.minYear,
      yearMax: yearRange.maxYear,
      hdrOnly: hdrOnly,
      minResolutionHeight: uhdOnly ? 2160 : null,
      videoCodecs: sortedCodecs,
      resolutions: sortedResolutions,
      dynamicRanges: sortedDynamicRanges,
      minRating: minRating,
      recognitionStatus: recognitionStatus,
      watchedState: effectiveWatched,
      favoritesOnly: favoritesOnly,
      sortBy: LibrarySortField.toBackendSortBy(sortBy),
      limit: limit,
      offset: offset,
    );
  }

  LibraryPreferencesState copyWith({
    Object? kind = _sentinel,
    String? sortBy,
    LibraryViewMode? viewMode,
    bool? favoritesOnly,
    bool? hideWatched,
    bool? hdrOnly,
    bool? uhdOnly,
  }) => LibraryPreferencesState(
    kind: identical(kind, _sentinel) ? this.kind : kind as String?,
    sortBy: sortBy ?? this.sortBy,
    viewMode: viewMode ?? this.viewMode,
    favoritesOnly: favoritesOnly ?? this.favoritesOnly,
    hideWatched: hideWatched ?? this.hideWatched,
    hdrOnly: hdrOnly ?? this.hdrOnly,
    uhdOnly: uhdOnly ?? this.uhdOnly,
  );

  String encodeQuickFiltersJson() => jsonEncode(<String, bool>{
    'favoritesOnly': favoritesOnly,
    'hideWatched': hideWatched,
    'hdrOnly': hdrOnly,
    'uhdOnly': uhdOnly,
  });
}

const Object _sentinel = Object();

/// Persists Library kind, sortBy, viewMode, and quick filter toggles in SQLite settings.
final libraryPreferencesProvider =
    NotifierProvider<LibraryPreferencesNotifier, LibraryPreferencesState>(
      LibraryPreferencesNotifier.new,
    );

class LibraryPreferencesNotifier extends Notifier<LibraryPreferencesState> {
  bool _hydrated = false;

  @override
  LibraryPreferencesState build() {
    if (!_hydrated) {
      _hydrated = true;
      unawaited(_hydrate());
    }
    return const LibraryPreferencesState();
  }

  Future<void> _hydrate() async {
    try {
      final core = ref.read(firaCoreProvider);
      final savedKind = await core.getSetting(libraryKindSettingKey);
      final savedSort = await core.getSetting(librarySortBySettingKey);
      final savedView = await core.getSetting(libraryViewModeSettingKey);
      final savedFilters = await core.getSetting(libraryQuickFiltersSettingKey);

      String? kind = state.kind;
      if (savedKind != null && savedKind.trim().isNotEmpty) {
        final trimmed = savedKind.trim();
        kind = trimmed == 'all' ? null : trimmed;
      }

      String sortBy = state.sortBy;
      if (savedSort != null && savedSort.trim().isNotEmpty) {
        final parsed = LibrarySortField.parseSortBy(savedSort);
        sortBy = parsed.$1.toSortBy(ascending: parsed.$2);
      }

      final viewMode = savedView != null && savedView.trim().isNotEmpty
          ? LibraryViewMode.fromSetting(savedView)
          : state.viewMode;

      var favoritesOnly = state.favoritesOnly;
      var hideWatched = state.hideWatched;
      var hdrOnly = state.hdrOnly;
      var uhdOnly = state.uhdOnly;
      if (savedFilters != null && savedFilters.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(savedFilters);
          if (decoded is Map) {
            if (decoded['favoritesOnly'] is bool) {
              favoritesOnly = decoded['favoritesOnly'] as bool;
            }
            if (decoded['hideWatched'] is bool) {
              hideWatched = decoded['hideWatched'] as bool;
            }
            if (decoded['hdrOnly'] is bool) {
              hdrOnly = decoded['hdrOnly'] as bool;
            }
            if (decoded['uhdOnly'] is bool) {
              uhdOnly = decoded['uhdOnly'] as bool;
            }
          }
        } catch (_) {}
      }

      state = LibraryPreferencesState(
        kind: kind,
        sortBy: sortBy,
        viewMode: viewMode,
        favoritesOnly: favoritesOnly,
        hideWatched: hideWatched,
        hdrOnly: hdrOnly,
        uhdOnly: uhdOnly,
      );
    } catch (_) {}
  }

  Future<void> setKind(String? kind) async {
    state = state.copyWith(kind: kind);
    await _persist(libraryKindSettingKey, kind ?? 'all');
  }

  Future<void> setSortField(LibrarySortField field) async {
    final nextSortBy = field.toSortBy(ascending: field.defaultAscending);
    state = state.copyWith(sortBy: nextSortBy);
    await _persist(librarySortBySettingKey, nextSortBy);
  }

  Future<void> toggleSortDirection() async {
    final nextSortBy = state.sortField.toSortBy(
      ascending: !state.sortAscending,
    );
    state = state.copyWith(sortBy: nextSortBy);
    await _persist(librarySortBySettingKey, nextSortBy);
  }

  Future<void> setViewMode(LibraryViewMode mode) async {
    state = state.copyWith(viewMode: mode);
    await _persist(libraryViewModeSettingKey, mode.settingValue);
  }

  Future<void> setQuickFilters({
    bool? favoritesOnly,
    bool? hideWatched,
    bool? hdrOnly,
    bool? uhdOnly,
  }) async {
    state = state.copyWith(
      favoritesOnly: favoritesOnly,
      hideWatched: hideWatched,
      hdrOnly: hdrOnly,
      uhdOnly: uhdOnly,
    );
    await _persist(
      libraryQuickFiltersSettingKey,
      state.encodeQuickFiltersJson(),
    );
  }

  Future<void> clearQuickFilters() => setQuickFilters(
    favoritesOnly: false,
    hideWatched: false,
    hdrOnly: false,
    uhdOnly: false,
  );

  Future<void> _persist(String key, String value) async {
    try {
      await ref.read(firaCoreProvider).setSetting(key, value);
    } catch (_) {}
  }
}

/// Invalidates all Riverpod providers backed by the Rust media library & source
/// catalog (used after destructive mutations such as deleting a media source so
/// Home, Library, Search, Collections, Stats, Health, Offline, and Sources
/// views reflect the updated SQLite state immediately).
void invalidateAllLibraryProviders(WidgetRef ref) {
  ref.read(libraryRefreshTickProvider.notifier).bump();
  ref.invalidate(sourcesProvider);
  ref.invalidate(continueWatchingProvider);
  ref.invalidate(nextUpEpisodesProvider);
  ref.invalidate(libraryMediaProvider);
  ref.invalidate(homeRecentMediaProvider);
  ref.invalidate(filteredLibraryMediaProvider);
  ref.invalidate(libraryGenresProvider);
  ref.invalidate(collectionsProvider);
  ref.invalidate(collectionItemsProvider);
  ref.invalidate(itemCollectionIdsProvider);
  ref.invalidate(viewingStatsProvider);
  ref.invalidate(offlineDownloadsProvider);
  ref.invalidate(offlineStorageProvider);
  ref.invalidate(healthSummaryProvider);
  ref.invalidate(healthDuplicatesProvider);
  ref.invalidate(healthIssuesProvider);
  ref.invalidate(enrichCandidatesProvider);
  ref.invalidate(mediaDetailProvider);
  ref.invalidate(similarItemsProvider);
  ref.invalidate(itemVersionsProvider);
  ref.invalidate(itemCreditsProvider);
}

/// Container-scoped equivalent of [invalidateAllLibraryProviders] safe to run
/// after a modal dialog or sheet has popped and disposed its own [WidgetRef].
void invalidateAllLibraryProvidersInContainer(ProviderContainer container) {
  container.read(libraryRefreshTickProvider.notifier).bump();
  container.invalidate(sourcesProvider);
  container.invalidate(continueWatchingProvider);
  container.invalidate(nextUpEpisodesProvider);
  container.invalidate(libraryMediaProvider);
  container.invalidate(homeRecentMediaProvider);
  container.invalidate(filteredLibraryMediaProvider);
  container.invalidate(libraryGenresProvider);
  container.invalidate(collectionsProvider);
  container.invalidate(collectionItemsProvider);
  container.invalidate(itemCollectionIdsProvider);
  container.invalidate(viewingStatsProvider);
  container.invalidate(offlineDownloadsProvider);
  container.invalidate(offlineStorageProvider);
  container.invalidate(healthSummaryProvider);
  container.invalidate(healthDuplicatesProvider);
  container.invalidate(healthIssuesProvider);
  container.invalidate(enrichCandidatesProvider);
  container.invalidate(mediaDetailProvider);
  container.invalidate(similarItemsProvider);
  container.invalidate(itemVersionsProvider);
  container.invalidate(itemCreditsProvider);
}
