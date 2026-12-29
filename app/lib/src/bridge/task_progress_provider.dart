// Real-time source scan & metadata scraping progress state + Riverpod controller.
//
// Subscribes automatically to [FiraCoreService.taskEvents], polls Rust's
// read-only SQLite progress snapshots while tasks are active (zero polling when
// idle, zero crashes in headless tests), supports cooperative cancellation &
// retry hooks, and exposes explicit controller methods for multi-source scans.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fira_core_service.dart';
import 'task_progress_models.dart';

export 'task_progress_models.dart';

/// Riverpod provider tracking live source import/scan & metadata scraping progress.
final firaTaskProgressProvider =
    NotifierProvider<FiraTaskProgressNotifier, FiraTaskProgressState>(
      FiraTaskProgressNotifier.new,
    );

class FiraTaskProgressNotifier extends Notifier<FiraTaskProgressState> {
  static const Duration _pollInterval = Duration(milliseconds: 250);
  static const Duration defaultAutoHideDuration = Duration(seconds: 4);

  StreamSubscription<FiraCoreTaskEvent>? _eventSub;
  Timer? _pollTimer;
  Timer? _scanHideTimer;
  Timer? _enrichHideTimer;
  Timer? _subtitleBatchHideTimer;
  VoidCallback? _scanCancelCallback;
  VoidCallback? _scanRetryCallback;
  VoidCallback? _enrichCancelCallback;
  VoidCallback? _enrichRetryCallback;
  VoidCallback? _subtitleBatchCancelCallback;
  bool _pollInFlight = false;
  int _scanStartedAtMs = 0;
  int _enrichStartedAtMs = 0;

  @override
  FiraTaskProgressState build() {
    final core = ref.watch(firaCoreProvider);
    _eventSub?.cancel();
    _eventSub = core.taskEvents.listen(_handleCoreEvent);
    ref.onDispose(_disposeTimers);
    return const FiraTaskProgressState();
  }

  void _disposeTimers() {
    _eventSub?.cancel();
    _eventSub = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    _scanHideTimer?.cancel();
    _scanHideTimer = null;
    _enrichHideTimer?.cancel();
    _enrichHideTimer = null;
    _subtitleBatchHideTimer?.cancel();
    _subtitleBatchHideTimer = null;
    _scanCancelCallback = null;
    _scanRetryCallback = null;
    _enrichCancelCallback = null;
    _enrichRetryCallback = null;
    _subtitleBatchCancelCallback = null;
  }

  void _handleCoreEvent(FiraCoreTaskEvent event) {
    switch (event.kind) {
      case FiraCoreTaskEventKind.scanStarted:
        startScan(
          sourceId: event.sourceId ?? state.scan.sourceId,
          sourceName: (event.sourceName != null && event.sourceName!.isNotEmpty)
              ? event.sourceName!
              : state.scan.sourceName,
          preserveExistingMetadata: true,
        );
      case FiraCoreTaskEventKind.scanFinished:
        finishScan(
          sourceId: event.sourceId ?? state.scan.sourceId,
          sourceName: (event.sourceName != null && event.sourceName!.isNotEmpty)
              ? event.sourceName!
              : state.scan.sourceName,
          added: event.added,
          updated: event.updated,
        );
      case FiraCoreTaskEventKind.scanFailed:
        finishScan(
          sourceId: event.sourceId ?? state.scan.sourceId,
          sourceName: (event.sourceName != null && event.sourceName!.isNotEmpty)
              ? event.sourceName!
              : state.scan.sourceName,
          error: event.error ?? 'Scan failed',
        );
      case FiraCoreTaskEventKind.enrichStarted:
        startEnrich(preserveExistingMetadata: true);
      case FiraCoreTaskEventKind.enrichFinished:
        if (event.processed == 0 &&
            event.autoApplied == 0 &&
            event.pendingReview == 0 &&
            event.noMatch == 0) {
          clearEnrich();
        } else {
          finishEnrich(
            done: event.processed,
            total: event.processed,
            matched: event.autoApplied,
            pendingReview: event.pendingReview,
            failed: event.noMatch,
          );
        }
      case FiraCoreTaskEventKind.enrichFailed:
        finishEnrich(error: event.error ?? 'Metadata scraping failed');
    }
  }

  void _ensurePolling() {
    if (!state.hasActiveTask) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    final core = ref.read(firaCoreProvider);
    if (!core.nativeAvailable) return;
    _pollTimer ??= Timer.periodic(_pollInterval, (_) => unawaited(_pollOnce()));
  }

  Future<void> _pollOnce() async {
    if (_pollInFlight || !state.hasActiveTask) return;
    final core = ref.read(firaCoreProvider);
    if (!core.nativeAvailable) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }
    _pollInFlight = true;
    try {
      if (state.scan.active) {
        final raw = await core.readProgressSnapshotJson(kFiraProgressScanKey);
        if (raw != null && state.scan.active) {
          applyScanSnapshotJson(raw);
        }
      }
      if (state.enrich.active) {
        final raw = await core.readProgressSnapshotJson(kFiraProgressEnrichKey);
        if (raw != null && state.enrich.active) {
          applyEnrichSnapshotJson(raw);
        }
      }
    } catch (_) {
      // Never crash UI or tests on transient bridge read errors.
    } finally {
      _pollInFlight = false;
      if (!state.hasActiveTask) {
        _pollTimer?.cancel();
        _pollTimer = null;
      }
    }
  }

  /// Applies a raw JSON snapshot payload emitted by Rust (`SETTING_PROGRESS_SCAN`).
  void applyScanSnapshotJson(Map<String, dynamic> json) {
    final updatedAtMs = (json['updated_at_ms'] as num?)?.toInt() ?? 0;
    if (_scanStartedAtMs > 0 &&
        updatedAtMs > 0 &&
        updatedAtMs < _scanStartedAtMs - 1500) {
      return;
    }
    final snapActive = json['active'] == true;
    final snapFinished = json['finished'] == true;
    final snapCancelled = json['cancelled'] == true;
    final snapSourceId = (json['source_id'] as num?)?.toInt();
    final snapSourceName = (json['source_name'] as String?)?.trim() ?? '';
    final snapPhase = (json['phase'] as String?)?.trim() ?? 'walking';
    final snapDone = (json['done'] as num?)?.toInt() ?? 0;
    final snapTotal = (json['total'] as num?)?.toInt();
    final snapLabel = (json['current_label'] as String?)?.trim() ?? '';
    final snapAdded = (json['added'] as num?)?.toInt() ?? 0;
    final snapUpdated = (json['updated'] as num?)?.toInt() ?? 0;
    final snapRemoved = (json['removed'] as num?)?.toInt() ?? 0;
    final snapSourceIdx = (json['source_index'] as num?)?.toInt();
    final snapSourceTotal = (json['source_total'] as num?)?.toInt();
    final snapError = (json['error'] as String?)?.trim();

    if (snapActive) {
      updateScan(
        sourceId: snapSourceId ?? state.scan.sourceId,
        sourceName: snapSourceName.isNotEmpty
            ? snapSourceName
            : state.scan.sourceName,
        phase: snapPhase,
        done: snapDone,
        total: snapTotal,
        clearTotal: snapTotal == null,
        currentLabel: snapLabel,
        added: snapAdded,
        updated: snapUpdated,
        removed: snapRemoved,
        sourceIndex: snapSourceIdx,
        sourceTotal: snapSourceTotal,
      );
    } else if (snapFinished && state.scan.active) {
      finishScan(
        sourceId: snapSourceId ?? state.scan.sourceId,
        sourceName: snapSourceName.isNotEmpty
            ? snapSourceName
            : state.scan.sourceName,
        done: snapDone,
        total: snapTotal ?? snapDone,
        added: snapAdded,
        updated: snapUpdated,
        removed: snapRemoved,
        cancelled: snapCancelled || state.scan.cancelling,
        error: (!snapCancelled && snapError != null && snapError.isNotEmpty)
            ? snapError
            : null,
      );
    }
  }

  /// Applies a raw JSON snapshot payload emitted by Rust (`SETTING_PROGRESS_ENRICH`).
  void applyEnrichSnapshotJson(Map<String, dynamic> json) {
    final updatedAtMs = (json['updated_at_ms'] as num?)?.toInt() ?? 0;
    if (_enrichStartedAtMs > 0 &&
        updatedAtMs > 0 &&
        updatedAtMs < _enrichStartedAtMs - 1500) {
      return;
    }
    final snapActive = json['active'] == true;
    final snapFinished = json['finished'] == true;
    final snapCancelled = json['cancelled'] == true;
    final snapDone = (json['done'] as num?)?.toInt() ?? 0;
    final snapTotal = (json['total'] as num?)?.toInt() ?? 0;
    final snapTitle = (json['current_title'] as String?)?.trim() ?? '';
    final snapMatched = (json['matched'] as num?)?.toInt() ?? 0;
    final snapPending = (json['pending_review'] as num?)?.toInt() ?? 0;
    final snapFailed = (json['failed'] as num?)?.toInt() ?? 0;
    final snapError = (json['error'] as String?)?.trim();

    if (snapActive) {
      updateEnrich(
        done: snapDone,
        total: snapTotal > 0 ? snapTotal : null,
        currentTitle: snapTitle,
        matched: snapMatched,
        pendingReview: snapPending,
        failed: snapFailed,
      );
    } else if (snapFinished && state.enrich.active) {
      if (!snapCancelled &&
          snapTotal == 0 &&
          snapMatched == 0 &&
          snapPending == 0 &&
          snapFailed == 0 &&
          (snapError == null || snapError.isEmpty)) {
        clearEnrich();
      } else {
        finishEnrich(
          done: snapDone,
          total: snapTotal > 0 ? snapTotal : snapDone,
          matched: snapMatched,
          pendingReview: snapPending,
          failed: snapFailed,
          cancelled: snapCancelled || state.enrich.cancelling,
          error: (!snapCancelled && snapError != null && snapError.isNotEmpty)
              ? snapError
              : null,
        );
      }
    }
  }

  /// Activates live scan progress tracking immediately.
  void startScan({
    int? sourceId,
    String sourceName = '',
    int? total,
    String currentLabel = '',
    int? sourceIndex,
    int? sourceTotal,
    bool preserveExistingMetadata = false,
    VoidCallback? onCancel,
    VoidCallback? onRetry,
  }) {
    _scanHideTimer?.cancel();
    _scanHideTimer = null;
    if (onCancel != null) _scanCancelCallback = onCancel;
    if (onRetry != null) _scanRetryCallback = onRetry;
    if (!preserveExistingMetadata || !state.scan.active) {
      _scanStartedAtMs = DateTime.now().millisecondsSinceEpoch;
    }
    final alreadySameActive =
        preserveExistingMetadata &&
        state.scan.active &&
        (sourceId == null || state.scan.sourceId == sourceId);
    if (alreadySameActive) {
      if (sourceName.isNotEmpty && state.scan.sourceName.isEmpty) {
        state = state.copyWith(
          dismissed: false,
          scan: state.scan.copyWith(sourceName: sourceName),
        );
      }
      _ensurePolling();
      return;
    }
    state = state.copyWith(
      dismissed: false,
      scan: FiraScanTaskProgress(
        active: true,
        sourceId: sourceId,
        sourceName: sourceName,
        phase: (total != null && total > 0) ? 'probing' : 'walking',
        done: 0,
        total: total,
        currentLabel: currentLabel,
        sourceIndex: sourceIndex,
        sourceTotal: sourceTotal,
      ),
    );
    _ensurePolling();
  }

  /// Updates incremental scan progress (`done / total`, current file/stage).
  void updateScan({
    int? sourceId,
    String? sourceName,
    String? phase,
    int? done,
    int? total,
    bool clearTotal = false,
    String? currentLabel,
    int? added,
    int? updated,
    int? removed,
    int? sourceIndex,
    int? sourceTotal,
  }) {
    _scanHideTimer?.cancel();
    _scanHideTimer = null;
    state = state.copyWith(
      dismissed: false,
      scan: state.scan.copyWith(
        active: true,
        sourceId: sourceId,
        sourceName: sourceName,
        phase: phase,
        done: done,
        total: total,
        clearTotal: clearTotal,
        currentLabel: currentLabel,
        added: added,
        updated: updated,
        removed: removed,
        sourceIndex: sourceIndex,
        sourceTotal: sourceTotal,
        clearError: true,
        clearCompletedSummary: true,
        hasCompletionResult: false,
        cancelled: false,
      ),
    );
    _ensurePolling();
  }

  /// Marks the active scan finished, failed, or cancelled.
  void finishScan({
    int? sourceId,
    String? sourceName,
    int? done,
    int? total,
    int added = 0,
    int updated = 0,
    int removed = 0,
    String? summary,
    String? error,
    bool cancelled = false,
    Duration? autoHideAfter = defaultAutoHideDuration,
  }) {
    _scanHideTimer?.cancel();
    _scanHideTimer = null;
    _scanCancelCallback = null;
    final resolvedTotal = total ?? done ?? state.scan.total ?? state.scan.done;
    final resolvedDone = done ?? resolvedTotal;
    final effectiveError = cancelled ? null : error;
    final effectiveSummary = (effectiveError == null && !cancelled)
        ? summary
        : null;
    state = state.copyWith(
      dismissed: false,
      scan: state.scan.copyWith(
        active: false,
        sourceId: sourceId,
        sourceName: sourceName,
        phase: cancelled
            ? 'cancelled'
            : (effectiveError != null ? 'failed' : 'finished'),
        done: resolvedDone,
        total: resolvedTotal > 0 ? resolvedTotal : null,
        currentLabel: '',
        added: added,
        updated: updated,
        removed: removed,
        error: effectiveError,
        clearError: effectiveError == null,
        completedSummary: effectiveSummary,
        clearCompletedSummary: effectiveSummary == null,
        hasCompletionResult: effectiveError == null && !cancelled,
        cancelling: false,
        cancelled: cancelled,
      ),
    );
    _ensurePolling();
    // Keep failed states visible so users can tap Retry or View Error; auto-hide completed/cancelled.
    if (effectiveError == null &&
        autoHideAfter != null &&
        autoHideAfter > Duration.zero) {
      _scanHideTimer = Timer(autoHideAfter, () {
        if (!ref.mounted) return;
        if (!state.scan.active) {
          clearScan();
        }
      });
    }
  }

  /// Cooperatively requests cancellation of the active scan via Rust RPC + Dart hook.
  Future<void> cancelScan({int? sourceId}) async {
    final targetSourceId = sourceId ?? state.scan.sourceId;
    if (state.scan.active) {
      state = state.copyWith(
        scan: state.scan.copyWith(cancelling: true),
      );
    }
    _scanCancelCallback?.call();
    await ref.read(firaCoreProvider).cancelScan(sourceId: targetSourceId);
  }

  /// Retries the most recently failed scan job.
  void retryScan() {
    final retryCb = _scanRetryCallback;
    if (retryCb != null) {
      retryCb();
      return;
    }
    final failedSourceId = state.scan.sourceId;
    if (failedSourceId != null) {
      final sourceName = state.scan.sourceName;
      startScan(sourceId: failedSourceId, sourceName: sourceName);
      unawaited(
        ref.read(firaCoreProvider).scanSource(failedSourceId).then(
          (res) => finishScan(
            sourceId: failedSourceId,
            sourceName: sourceName,
            added: res.$1,
            updated: res.$2,
          ),
          onError: (Object e) => finishScan(
            sourceId: failedSourceId,
            sourceName: sourceName,
            error: '$e',
          ),
        ),
      );
    }
  }

  /// Activates live metadata scraping progress tracking immediately.
  void startEnrich({
    int? total,
    String currentTitle = '',
    bool preserveExistingMetadata = false,
    VoidCallback? onCancel,
    VoidCallback? onRetry,
  }) {
    _enrichHideTimer?.cancel();
    _enrichHideTimer = null;
    if (onCancel != null) _enrichCancelCallback = onCancel;
    if (onRetry != null) _enrichRetryCallback = onRetry;
    if (!preserveExistingMetadata || !state.enrich.active) {
      _enrichStartedAtMs = DateTime.now().millisecondsSinceEpoch;
    }
    if (preserveExistingMetadata && state.enrich.active) {
      _ensurePolling();
      return;
    }
    state = state.copyWith(
      dismissed: false,
      enrich: FiraEnrichTaskProgress(
        active: true,
        done: 0,
        total: total,
        currentTitle: currentTitle,
      ),
    );
    _ensurePolling();
  }

  /// Updates incremental metadata scraping progress (`done / total`, current title).
  void updateEnrich({
    int? done,
    int? total,
    bool clearTotal = false,
    String? currentTitle,
    int? matched,
    int? pendingReview,
    int? failed,
  }) {
    _enrichHideTimer?.cancel();
    _enrichHideTimer = null;
    state = state.copyWith(
      dismissed: false,
      enrich: state.enrich.copyWith(
        active: true,
        done: done,
        total: total,
        clearTotal: clearTotal,
        currentTitle: currentTitle,
        matched: matched,
        pendingReview: pendingReview,
        failed: failed,
        clearError: true,
        clearCompletedSummary: true,
        hasCompletionResult: false,
        cancelled: false,
      ),
    );
    _ensurePolling();
  }

  /// Marks metadata scraping finished, failed, or cancelled.
  void finishEnrich({
    int? done,
    int? total,
    int matched = 0,
    int pendingReview = 0,
    int failed = 0,
    String? summary,
    String? error,
    bool cancelled = false,
    Duration? autoHideAfter = defaultAutoHideDuration,
  }) {
    _enrichHideTimer?.cancel();
    _enrichHideTimer = null;
    _enrichCancelCallback = null;
    final resolvedTotal =
        total ?? done ?? state.enrich.total ?? state.enrich.done;
    final resolvedDone = done ?? resolvedTotal;
    final effectiveError = cancelled ? null : error;
    final effectiveSummary = (effectiveError == null && !cancelled)
        ? summary
        : null;
    state = state.copyWith(
      dismissed: false,
      enrich: state.enrich.copyWith(
        active: false,
        done: resolvedDone,
        total: resolvedTotal > 0 ? resolvedTotal : null,
        currentTitle: '',
        matched: matched,
        pendingReview: pendingReview,
        failed: failed,
        error: effectiveError,
        clearError: effectiveError == null,
        completedSummary: effectiveSummary,
        clearCompletedSummary: effectiveSummary == null,
        hasCompletionResult: effectiveError == null && !cancelled,
        cancelling: false,
        cancelled: cancelled,
      ),
    );
    _ensurePolling();
    if (effectiveError == null &&
        autoHideAfter != null &&
        autoHideAfter > Duration.zero) {
      _enrichHideTimer = Timer(autoHideAfter, () {
        if (!ref.mounted) return;
        if (!state.enrich.active) {
          clearEnrich();
        }
      });
    }
  }

  /// Cooperatively requests cancellation of active metadata enrichment via Rust RPC + Dart hook.
  Future<void> cancelEnrich() async {
    if (state.enrich.active) {
      state = state.copyWith(
        enrich: state.enrich.copyWith(cancelling: true),
      );
    }
    _enrichCancelCallback?.call();
    await ref.read(firaCoreProvider).cancelEnrich();
  }

  /// Retries the most recently failed metadata enrichment job.
  void retryEnrich() {
    final retryCb = _enrichRetryCallback;
    if (retryCb != null) {
      retryCb();
      return;
    }
    startEnrich();
    unawaited(
      ref.read(firaCoreProvider).enrichLibrary().then(
        (stats) => finishEnrich(
          done: stats.processed,
          total: stats.processed,
          matched: stats.autoApplied,
          pendingReview: stats.pendingReview,
          failed: stats.noMatch,
        ),
        onError: (Object e) => finishEnrich(error: '$e'),
      ),
    );
  }

  /// Activates live batch season subtitle download progress tracking.
  void startSubtitleBatch({
    int? seriesId,
    String seriesTitle = '',
    int? seasonNo,
    required int total,
    String currentEpisodeLabel = '',
    VoidCallback? onCancel,
  }) {
    _subtitleBatchHideTimer?.cancel();
    _subtitleBatchHideTimer = null;
    _subtitleBatchCancelCallback = onCancel;
    state = state.copyWith(
      dismissed: false,
      subtitleBatch: FiraSubtitleBatchTaskProgress(
        active: true,
        seriesId: seriesId,
        seriesTitle: seriesTitle,
        seasonNo: seasonNo,
        done: 0,
        total: total < 0 ? 0 : total,
        matched: 0,
        skipped: 0,
        failed: 0,
        cancelled: false,
        currentEpisodeLabel: currentEpisodeLabel,
      ),
    );
  }

  /// Updates live batch season subtitle download progress.
  void updateSubtitleBatch({
    int? done,
    int? total,
    int? matched,
    int? skipped,
    int? failed,
    String? currentEpisodeLabel,
  }) {
    _subtitleBatchHideTimer?.cancel();
    _subtitleBatchHideTimer = null;
    state = state.copyWith(
      dismissed: false,
      subtitleBatch: state.subtitleBatch.copyWith(
        active: true,
        done: done,
        total: total,
        matched: matched,
        skipped: skipped,
        failed: failed,
        cancelled: false,
        currentEpisodeLabel: currentEpisodeLabel,
        clearError: true,
        clearCompletedSummary: true,
        hasCompletionResult: false,
      ),
    );
  }

  /// Marks the active batch season subtitle download job finished or cancelled.
  void finishSubtitleBatch({
    int? done,
    int? total,
    int? matched,
    int? skipped,
    int? failed,
    bool cancelled = false,
    String? summary,
    String? error,
    Duration? autoHideAfter = defaultAutoHideDuration,
  }) {
    _subtitleBatchHideTimer?.cancel();
    _subtitleBatchHideTimer = null;
    _subtitleBatchCancelCallback = null;
    final resolvedTotal = total ?? state.subtitleBatch.total;
    final resolvedDone = done ?? state.subtitleBatch.done;
    final effectiveSummary = (error == null) ? summary : null;
    state = state.copyWith(
      dismissed: false,
      subtitleBatch: state.subtitleBatch.copyWith(
        active: false,
        done: resolvedDone,
        total: resolvedTotal,
        matched: matched ?? state.subtitleBatch.matched,
        skipped: skipped ?? state.subtitleBatch.skipped,
        failed: failed ?? state.subtitleBatch.failed,
        cancelled: cancelled,
        currentEpisodeLabel: '',
        error: error,
        clearError: error == null,
        completedSummary: effectiveSummary,
        clearCompletedSummary: effectiveSummary == null,
        hasCompletionResult: error == null && !cancelled,
      ),
    );
    if (autoHideAfter != null && autoHideAfter > Duration.zero) {
      _subtitleBatchHideTimer = Timer(autoHideAfter, () {
        if (!ref.mounted) return;
        if (!state.subtitleBatch.active) {
          clearSubtitleBatch();
        }
      });
    }
  }

  /// Requests cancellation of the currently active batch subtitle download job.
  void requestCancelSubtitleBatch() {
    _subtitleBatchCancelCallback?.call();
  }

  void clearSubtitleBatch() {
    _subtitleBatchHideTimer?.cancel();
    _subtitleBatchHideTimer = null;
    _subtitleBatchCancelCallback = null;
    state = state.copyWith(
      subtitleBatch: const FiraSubtitleBatchTaskProgress(),
    );
  }

  void clearScan() {
    _scanHideTimer?.cancel();
    _scanHideTimer = null;
    _scanCancelCallback = null;
    state = state.copyWith(scan: const FiraScanTaskProgress());
    _ensurePolling();
  }

  void clearEnrich() {
    _enrichHideTimer?.cancel();
    _enrichHideTimer = null;
    _enrichCancelCallback = null;
    state = state.copyWith(enrich: const FiraEnrichTaskProgress());
    _ensurePolling();
  }

  void toggleCollapsed() {
    state = state.copyWith(collapsed: !state.collapsed);
  }

  void dismiss() {
    _scanHideTimer?.cancel();
    _enrichHideTimer?.cancel();
    _subtitleBatchHideTimer?.cancel();
    state = state.copyWith(
      dismissed: true,
      scan: state.scan.active ? state.scan : const FiraScanTaskProgress(),
      enrich: state.enrich.active
          ? state.enrich
          : const FiraEnrichTaskProgress(),
      subtitleBatch: state.subtitleBatch.active
          ? state.subtitleBatch
          : const FiraSubtitleBatchTaskProgress(),
    );
  }

  void clearAll() {
    _scanHideTimer?.cancel();
    _enrichHideTimer?.cancel();
    _subtitleBatchHideTimer?.cancel();
    _scanCancelCallback = null;
    _scanRetryCallback = null;
    _enrichCancelCallback = null;
    _enrichRetryCallback = null;
    _subtitleBatchCancelCallback = null;
    state = const FiraTaskProgressState();
    _ensurePolling();
  }
}
