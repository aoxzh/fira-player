// F1: Batch Multi-Select Library Management Controller & Zero-FRB Bridge.
//
// Supports:
// - Toggle selection mode, single item toggle, desktop Shift+Click range selection,
//   Select All, Invert Selection, and Clear;
// - Atomic zero-FRB batch RPC (`__fira_cmd__:library:batch_action`) with clean
//   fallback for pure-Dart test fakes;
// - Strict active family profile scoping & provider invalidation.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';

/// Zero-FRB command key for atomic library batch mutations.
const String kFiraCmdLibraryBatchAction = '__fira_cmd__:library:batch_action';

/// Zero-FRB result lookup prefix (pop-on-read in Rust).
const String kFiraCmdResultLibraryBatchPrefix =
    '__fira_cmd_result__:library_batch:';

/// Supported batch mutation kinds matching Rust `batch_actions.rs`.
enum FiraBatchActionKind {
  markWatched('mark_watched'),
  markUnwatched('mark_unwatched'),
  setFavorite('set_favorite'),
  unsetFavorite('unset_favorite'),
  addToCollection('add_to_collection'),
  removeFromCollection('remove_from_collection'),
  clearProgress('clear_progress'),
  exportNfo('export_nfo');

  const FiraBatchActionKind(this.rpcValue);
  final String rpcValue;
}

/// Summary report returned after executing a batch library action.
@immutable
class FiraBatchActionReport {
  const FiraBatchActionReport({
    required this.action,
    required this.requested,
    required this.succeeded,
    this.skipped = 0,
    this.failed = 0,
    this.errors = const <String>[],
  });

  final String action;
  final int requested;
  final int succeeded;
  final int skipped;
  final int failed;
  final List<String> errors;

  factory FiraBatchActionReport.fromJson(Map<String, dynamic> json) {
    int readInt(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    final rawErrs = json['errors'];
    return FiraBatchActionReport(
      action: (json['action'] ?? '').toString(),
      requested: readInt(json['requested']),
      succeeded: readInt(json['succeeded']),
      skipped: readInt(json['skipped']),
      failed: readInt(json['failed']),
      errors: rawErrs is List
          ? [for (final e in rawErrs) e.toString()]
          : const <String>[],
    );
  }
}

int _batchReqCounter = 0;

/// Extension exposing zero-FRB batch library actions on [FiraCoreService].
extension FiraLibraryBatchBridgeExt on FiraCoreService {
  Future<FiraBatchActionReport> executeBatchLibraryAction({
    required FiraBatchActionKind action,
    required List<int> itemIds,
    int? profileId,
    int? collectionId,
    bool overwriteNfo = false,
    bool includeEpisodes = true,
    bool includeArtwork = true,
  }) async {
    final cleanIds = <int>[];
    final seen = <int>{};
    for (final id in itemIds) {
      if (id > 0 && seen.add(id)) cleanIds.add(id);
    }
    if (cleanIds.isEmpty) {
      return FiraBatchActionReport(
        action: action.rpcValue,
        requested: 0,
        succeeded: 0,
      );
    }

    final reqId =
        'batch_${DateTime.now().microsecondsSinceEpoch}_${++_batchReqCounter}';
    final payload = <String, Object?>{
      'req_id': reqId,
      'action': action.rpcValue,
      'item_ids': cleanIds,
      if (profileId != null && profileId > 0) 'profile_id': profileId,
      if (collectionId != null && collectionId > 0)
        'collection_id': collectionId,
      'overwrite_nfo': overwriteNfo,
      'include_episodes': includeEpisodes,
      'include_artwork': includeArtwork,
    };

    await setSetting(kFiraCmdLibraryBatchAction, jsonEncode(payload));
    final raw = await getSetting('$kFiraCmdResultLibraryBatchPrefix$reqId');
    if (raw != null && raw.trim().isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return FiraBatchActionReport.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    }

    // Fallback path for pure-Dart widget test fakes that do not handle the
    // Rust `__fira_cmd__:library:batch_action` RPC.
    return _fallbackSequentialBatch(
      action: action,
      itemIds: cleanIds,
      collectionId: collectionId,
      overwriteNfo: overwriteNfo,
      includeEpisodes: includeEpisodes,
      includeArtwork: includeArtwork,
    );
  }

  Future<FiraBatchActionReport> _fallbackSequentialBatch({
    required FiraBatchActionKind action,
    required List<int> itemIds,
    int? collectionId,
    required bool overwriteNfo,
    required bool includeEpisodes,
    required bool includeArtwork,
  }) async {
    var succeeded = 0;
    var failed = 0;
    final errors = <String>[];

    if (action == FiraBatchActionKind.exportNfo) {
      try {
        final rep = await batchWriteNfo(
          itemIds: itemIds,
          overwrite: overwriteNfo,
          includeEpisodes: includeEpisodes,
          includeArtwork: includeArtwork,
        );
        return FiraBatchActionReport(
          action: action.rpcValue,
          requested: itemIds.length,
          succeeded: rep.written,
          skipped: rep.skipped,
          failed: rep.failed,
          errors: rep.errors,
        );
      } catch (e) {
        return FiraBatchActionReport(
          action: action.rpcValue,
          requested: itemIds.length,
          succeeded: 0,
          failed: itemIds.length,
          errors: ['$e'],
        );
      }
    }

    for (final id in itemIds) {
      try {
        switch (action) {
          case FiraBatchActionKind.markWatched:
            await setItemWatched(id, watched: true);
          case FiraBatchActionKind.markUnwatched:
            await setItemWatched(id, watched: false);
          case FiraBatchActionKind.setFavorite:
            await setFavorite(id, true);
          case FiraBatchActionKind.unsetFavorite:
            await setFavorite(id, false);
          case FiraBatchActionKind.addToCollection:
            if (collectionId == null) {
              throw ArgumentError('collectionId is required');
            }
            await addToCollection(collectionId: collectionId, itemId: id);
          case FiraBatchActionKind.removeFromCollection:
            if (collectionId == null) {
              throw ArgumentError('collectionId is required');
            }
            await removeFromCollection(collectionId: collectionId, itemId: id);
          case FiraBatchActionKind.clearProgress:
            await clearWatchProgress(id);
          case FiraBatchActionKind.exportNfo:
            break;
        }
        succeeded++;
      } catch (e) {
        failed++;
        if (errors.length < 20) errors.add('#$id: $e');
      }
    }

    return FiraBatchActionReport(
      action: action.rpcValue,
      requested: itemIds.length,
      succeeded: succeeded,
      failed: failed,
      errors: errors,
    );
  }
}

/// Immutable state for Library batch multi-selection mode.
@immutable
class LibraryBatchState {
  const LibraryBatchState({
    this.active = false,
    this.selectedIds = const <int>{},
    this.anchorItemId,
    this.busy = false,
    this.lastError,
  });

  final bool active;
  final Set<int> selectedIds;
  final int? anchorItemId;
  final bool busy;
  final String? lastError;

  int get count => selectedIds.length;
  bool get hasSelection => selectedIds.isNotEmpty;
  bool isSelected(int itemId) => selectedIds.contains(itemId);

  /// Returns the selected items in [visibleItems] presentation order.
  List<FiraMediaItem> orderedSelection(List<FiraMediaItem> visibleItems) => [
    for (final item in visibleItems)
      if (selectedIds.contains(item.id)) item,
  ];

  LibraryBatchState copyWith({
    bool? active,
    Set<int>? selectedIds,
    int? anchorItemId,
    bool clearAnchor = false,
    bool? busy,
    String? lastError,
    bool clearError = false,
  }) => LibraryBatchState(
    active: active ?? this.active,
    selectedIds: selectedIds ?? this.selectedIds,
    anchorItemId: clearAnchor ? null : (anchorItemId ?? this.anchorItemId),
    busy: busy ?? this.busy,
    lastError: clearError ? null : (lastError ?? this.lastError),
  );
}

/// Global Riverpod controller for Library batch multi-select mode.
final libraryBatchControllerProvider =
    NotifierProvider<LibraryBatchController, LibraryBatchState>(
      LibraryBatchController.new,
    );

class LibraryBatchController extends Notifier<LibraryBatchState> {
  @override
  LibraryBatchState build() => const LibraryBatchState();

  /// Enters batch selection mode, optionally pre-selecting [initialItemId].
  void enter({int? initialItemId}) {
    final nextIds = <int>{
      ...state.selectedIds,
      if (initialItemId != null && initialItemId > 0) initialItemId,
    };
    state = state.copyWith(
      active: true,
      selectedIds: Set<int>.unmodifiable(nextIds),
      anchorItemId: initialItemId ?? state.anchorItemId,
      clearError: true,
    );
  }

  /// Exits batch selection mode and clears selected IDs.
  void exit() {
    state = const LibraryBatchState();
  }

  /// Toggles [itemId]; when [shiftRange] is true and [visibleItems] contains
  /// both [state.anchorItemId] and [itemId], selects the contiguous slice.
  void toggleItem(
    int itemId, {
    List<FiraMediaItem>? visibleItems,
    bool shiftRange = false,
  }) {
    if (itemId <= 0) return;
    final next = Set<int>.of(state.selectedIds);
    final anchor = state.anchorItemId;

    if (shiftRange && anchor != null && visibleItems != null) {
      final anchorIdx = visibleItems.indexWhere((m) => m.id == anchor);
      final targetIdx = visibleItems.indexWhere((m) => m.id == itemId);
      if (anchorIdx >= 0 && targetIdx >= 0) {
        final lo = anchorIdx < targetIdx ? anchorIdx : targetIdx;
        final hi = anchorIdx < targetIdx ? targetIdx : anchorIdx;
        for (var i = lo; i <= hi; i++) {
          final id = visibleItems[i].id;
          if (id > 0) next.add(id);
        }
        state = state.copyWith(
          active: true,
          selectedIds: Set<int>.unmodifiable(next),
          anchorItemId: itemId,
          clearError: true,
        );
        return;
      }
    }

    if (!next.remove(itemId)) {
      next.add(itemId);
    }
    state = state.copyWith(
      active: true,
      selectedIds: Set<int>.unmodifiable(next),
      anchorItemId: itemId,
      clearError: true,
    );
  }

  /// Selects all valid items in [visibleItems].
  void selectAll(Iterable<FiraMediaItem> visibleItems) {
    final ids = <int>{
      for (final item in visibleItems)
        if (item.id > 0) item.id,
    };
    state = state.copyWith(
      active: true,
      selectedIds: Set<int>.unmodifiable(ids),
      clearError: true,
    );
  }

  /// Inverts selection against [visibleItems].
  void invertSelection(Iterable<FiraMediaItem> visibleItems) {
    final next = <int>{};
    for (final item in visibleItems) {
      if (item.id > 0 && !state.selectedIds.contains(item.id)) {
        next.add(item.id);
      }
    }
    state = state.copyWith(
      active: true,
      selectedIds: Set<int>.unmodifiable(next),
      clearAnchor: true,
      clearError: true,
    );
  }

  /// Clears selected IDs while staying in selection mode.
  void clearSelection() {
    state = state.copyWith(
      selectedIds: const <int>{},
      clearAnchor: true,
      clearError: true,
    );
  }

  /// Removes IDs no longer present in the visible list after filter/profile change.
  void pruneToVisible(Iterable<FiraMediaItem> visibleItems) {
    if (state.selectedIds.isEmpty) return;
    final visibleIds = <int>{for (final m in visibleItems) m.id};
    final filtered = state.selectedIds.where(visibleIds.contains).toSet();
    if (filtered.length != state.selectedIds.length) {
      state = state.copyWith(selectedIds: Set<int>.unmodifiable(filtered));
    }
  }

  /// Executes [action] on all currently selected items for the active profile.
  Future<FiraBatchActionReport?> executeAction(
    FiraBatchActionKind action, {
    int? collectionId,
    bool overwriteNfo = false,
    bool exitOnSuccess = true,
  }) async {
    if (state.busy || state.selectedIds.isEmpty) return null;
    state = state.copyWith(busy: true, clearError: true);
    try {
      final core = ref.read(firaCoreProvider);
      int? activeProfileId =
          ref.read(activeFamilyProfileProvider).asData?.value.id;
      if (activeProfileId == null) {
        try {
          activeProfileId = (await core.getActiveProfile()).id;
        } catch (_) {}
      }
      final report = await core.executeBatchLibraryAction(
        action: action,
        itemIds: state.selectedIds.toList(growable: false),
        profileId: activeProfileId,
        collectionId: collectionId,
        overwriteNfo: overwriteNfo,
      );
      if (!ref.mounted) return report;
      if (report.succeeded > 0) {
        ref.read(libraryRefreshTickProvider.notifier).bump();
        ref.invalidate(continueWatchingProvider);
        ref.invalidate(collectionsProvider);
        ref.invalidate(viewingStatsProvider);
      }
      if (exitOnSuccess && report.failed == 0) {
        state = const LibraryBatchState();
      } else {
        state = state.copyWith(busy: false);
      }
      return report;
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(busy: false, lastError: '$e');
      }
      rethrow;
    }
  }
}
