// Real-time source scan & metadata scraping progress state + Riverpod controller.
//
// Subscribes automatically to [FiraCoreService.taskEvents], polls Rust's
// read-only SQLite progress snapshots while tasks are active (zero polling when
// idle, zero crashes in headless tests), and exposes explicit controller hooks
// so Dart-driven multi-source scans & unit tests drive smooth live progress.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fira_core_service.dart';

/// Live state for an active or recently completed source import/scan job.
@immutable
class FiraScanTaskProgress {
  const FiraScanTaskProgress({
    this.active = false,
    this.sourceId,
    this.sourceName = '',
    this.phase = 'idle',
    this.done = 0,
    this.total,
    this.currentLabel = '',
    this.added = 0,
    this.updated = 0,
    this.removed = 0,
    this.sourceIndex,
    this.sourceTotal,
    this.error,
    this.completedSummary,
    this.hasCompletionResult = false,
  });

  final bool active;
  final int? sourceId;
  final String sourceName;

  /// `'idle'` | `'walking'` | `'probing'` | `'artwork'` | `'finished'` | `'failed'`
  final String phase;
  final int done;
  final int? total;
  final String currentLabel;
  final int added;
  final int updated;
  final int removed;
  final int? sourceIndex;
  final int? sourceTotal;
  final String? error;
  final String? completedSummary;
  final bool hasCompletionResult;

  /// True while discovering files before the total item count is known.
  bool get isIndeterminate => active && (total == null || total! <= 0);

  /// Normalized completion fraction `[0.0, 1.0]`, or `null` when indeterminate.
  double? get fraction {
    if (!active && hasCompletionResult && error == null) return 1.0;
    final t = total;
    if (t == null || t <= 0) return null;
    return (done / t).clamp(0.0, 1.0);
  }

  /// Rounded percentage `0..100`, or `null` when indeterminate.
  int? get percent {
    final f = fraction;
    if (f == null) return null;
    return (f * 100).round().clamp(0, 100);
  }

  bool get isCompleted =>
      !active &&
      error == null &&
      (hasCompletionResult ||
          (completedSummary != null && completedSummary!.isNotEmpty));

  bool get isError => !active && error != null && error!.isNotEmpty;

  bool get isVisible => active || isCompleted || isError;

  FiraScanTaskProgress copyWith({
    bool? active,
    int? sourceId,
    bool clearSourceId = false,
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
    bool clearSourceIndex = false,
    int? sourceTotal,
    bool clearSourceTotal = false,
    String? error,
    bool clearError = false,
    String? completedSummary,
    bool clearCompletedSummary = false,
    bool? hasCompletionResult,
  }) => FiraScanTaskProgress(
    active: active ?? this.active,
    sourceId: clearSourceId ? null : (sourceId ?? this.sourceId),
    sourceName: sourceName ?? this.sourceName,
    phase: phase ?? this.phase,
    done: done ?? this.done,
    total: clearTotal ? null : (total ?? this.total),
    currentLabel: currentLabel ?? this.currentLabel,
    added: added ?? this.added,
    updated: updated ?? this.updated,
    removed: removed ?? this.removed,
    sourceIndex: clearSourceIndex ? null : (sourceIndex ?? this.sourceIndex),
    sourceTotal: clearSourceTotal ? null : (sourceTotal ?? this.sourceTotal),
    error: clearError ? null : (error ?? this.error),
    completedSummary: clearCompletedSummary
        ? null
        : (completedSummary ?? this.completedSummary),
    hasCompletionResult: hasCompletionResult ?? this.hasCompletionResult,
  );
}

/// Live state for an active or recently completed metadata scraping job.
@immutable
class FiraEnrichTaskProgress {
  const FiraEnrichTaskProgress({
    this.active = false,
    this.done = 0,
    this.total,
    this.currentTitle = '',
    this.matched = 0,
    this.pendingReview = 0,
    this.failed = 0,
    this.error,
    this.completedSummary,
    this.hasCompletionResult = false,
  });

  final bool active;
  final int done;
  final int? total;
  final String currentTitle;
  final int matched;
  final int pendingReview;
  final int failed;
  final String? error;
  final String? completedSummary;
  final bool hasCompletionResult;

  bool get isIndeterminate => active && (total == null || total! <= 0);

  double? get fraction {
    if (!active && hasCompletionResult && error == null) return 1.0;
    final t = total;
    if (t == null || t <= 0) return null;
    return (done / t).clamp(0.0, 1.0);
  }

  int? get percent {
    final f = fraction;
    if (f == null) return null;
    return (f * 100).round().clamp(0, 100);
  }

  bool get isCompleted =>
      !active &&
      error == null &&
      (hasCompletionResult ||
          (completedSummary != null && completedSummary!.isNotEmpty));

  bool get isError => !active && error != null && error!.isNotEmpty;

  bool get isVisible => active || isCompleted || isError;

  FiraEnrichTaskProgress copyWith({
    bool? active,
    int? done,
    int? total,
    bool clearTotal = false,
    String? currentTitle,
    int? matched,
    int? pendingReview,
    int? failed,
    String? error,
    bool clearError = false,
    String? completedSummary,
    bool clearCompletedSummary = false,
    bool? hasCompletionResult,
  }) => FiraEnrichTaskProgress(
    active: active ?? this.active,
    done: done ?? this.done,
    total: clearTotal ? null : (total ?? this.total),
    currentTitle: currentTitle ?? this.currentTitle,
    matched: matched ?? this.matched,
    pendingReview: pendingReview ?? this.pendingReview,
    failed: failed ?? this.failed,
    error: clearError ? null : (error ?? this.error),
    completedSummary: clearCompletedSummary
        ? null
        : (completedSummary ?? this.completedSummary),
    hasCompletionResult: hasCompletionResult ?? this.hasCompletionResult,
  );
}

/// Live state for an active or recently completed batch season subtitle download job.
@immutable
class FiraSubtitleBatchTaskProgress {
  const FiraSubtitleBatchTaskProgress({
    this.active = false,
    this.seriesId,
    this.seriesTitle = '',
    this.seasonNo,
    this.done = 0,
    this.total = 0,
    this.matched = 0,
    this.skipped = 0,
    this.failed = 0,
    this.cancelled = false,
    this.currentEpisodeLabel = '',
    this.error,
    this.completedSummary,
    this.hasCompletionResult = false,
  });

  final bool active;
  final int? seriesId;
  final String seriesTitle;
  final int? seasonNo;
  final int done;
  final int total;
  final int matched;
  final int skipped;
  final int failed;
  final bool cancelled;
  final String currentEpisodeLabel;
  final String? error;
  final String? completedSummary;
  final bool hasCompletionResult;

  bool get isIndeterminate => active && total <= 0;

  double? get fraction {
    if (!active && hasCompletionResult && error == null && !cancelled) {
      return 1.0;
    }
    if (total <= 0) return null;
    return (done / total).clamp(0.0, 1.0);
  }

  int? get percent {
    final f = fraction;
    if (f == null) return null;
    return (f * 100).round().clamp(0, 100);
  }

  bool get isCompleted =>
      !active &&
      error == null &&
      !cancelled &&
      (hasCompletionResult ||
          (completedSummary != null && completedSummary!.isNotEmpty));

  bool get isError => !active && error != null && error!.isNotEmpty;

  bool get isVisible => active || isCompleted || isError || cancelled;

  bool matchesSeason(int? targetSeriesId, int? targetSeasonNo) =>
      targetSeriesId != null &&
      targetSeasonNo != null &&
      seriesId == targetSeriesId &&
      seasonNo == targetSeasonNo;

  FiraSubtitleBatchTaskProgress copyWith({
    bool? active,
    int? seriesId,
    bool clearSeriesId = false,
    String? seriesTitle,
    int? seasonNo,
    bool clearSeasonNo = false,
    int? done,
    int? total,
    int? matched,
    int? skipped,
    int? failed,
    bool? cancelled,
    String? currentEpisodeLabel,
    String? error,
    bool clearError = false,
    String? completedSummary,
    bool clearCompletedSummary = false,
    bool? hasCompletionResult,
  }) => FiraSubtitleBatchTaskProgress(
    active: active ?? this.active,
    seriesId: clearSeriesId ? null : (seriesId ?? this.seriesId),
    seriesTitle: seriesTitle ?? this.seriesTitle,
    seasonNo: clearSeasonNo ? null : (seasonNo ?? this.seasonNo),
    done: done ?? this.done,
    total: total ?? this.total,
    matched: matched ?? this.matched,
    skipped: skipped ?? this.skipped,
    failed: failed ?? this.failed,
    cancelled: cancelled ?? this.cancelled,
    currentEpisodeLabel: currentEpisodeLabel ?? this.currentEpisodeLabel,
    error: clearError ? null : (error ?? this.error),
    completedSummary: clearCompletedSummary
        ? null
        : (completedSummary ?? this.completedSummary),
    hasCompletionResult: hasCompletionResult ?? this.hasCompletionResult,
  );
}

/// Combined real-time progress state for concurrent scan, metadata & subtitle batch jobs.
@immutable
class FiraTaskProgressState {
  const FiraTaskProgressState({
    this.scan = const FiraScanTaskProgress(),
    this.enrich = const FiraEnrichTaskProgress(),
    this.subtitleBatch = const FiraSubtitleBatchTaskProgress(),
    this.collapsed = false,
    this.dismissed = false,
  });

  final FiraScanTaskProgress scan;
  final FiraEnrichTaskProgress enrich;
  final FiraSubtitleBatchTaskProgress subtitleBatch;
  final bool collapsed;
  final bool dismissed;

  bool get hasActiveTask => scan.active || enrich.active;
  bool get hasAnyActiveTask => hasActiveTask || subtitleBatch.active;
  bool get hasVisibleTask => !dismissed && (scan.isVisible || enrich.isVisible);
  bool get hasVisibleSubtitleBatch => !dismissed && subtitleBatch.isVisible;

  bool isSourceScanning(int sourceId) =>
      scan.active && scan.sourceId == sourceId;

  FiraScanTaskProgress? activeScanForSource(int sourceId) =>
      isSourceScanning(sourceId) ? scan : null;

  FiraTaskProgressState copyWith({
    FiraScanTaskProgress? scan,
    FiraEnrichTaskProgress? enrich,
    FiraSubtitleBatchTaskProgress? subtitleBatch,
    bool? collapsed,
    bool? dismissed,
  }) => FiraTaskProgressState(
    scan: scan ?? this.scan,
    enrich: enrich ?? this.enrich,
    subtitleBatch: subtitleBatch ?? this.subtitleBatch,
    collapsed: collapsed ?? this.collapsed,
    dismissed: dismissed ?? this.dismissed,
  );
}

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
        error: (snapError != null && snapError.isNotEmpty) ? snapError : null,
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
      if (snapTotal == 0 &&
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
          error: (snapError != null && snapError.isNotEmpty) ? snapError : null,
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
  }) {
    _scanHideTimer?.cancel();
    _scanHideTimer = null;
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
      ),
    );
    _ensurePolling();
  }

  /// Marks the active scan finished (with optional brief summary before auto-hiding).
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
    Duration? autoHideAfter = defaultAutoHideDuration,
  }) {
    _scanHideTimer?.cancel();
    _scanHideTimer = null;
    final resolvedTotal = total ?? done ?? state.scan.total ?? state.scan.done;
    final resolvedDone = done ?? resolvedTotal;
    final effectiveSummary = (error == null) ? summary : null;
    state = state.copyWith(
      dismissed: false,
      scan: state.scan.copyWith(
        active: false,
        sourceId: sourceId,
        sourceName: sourceName,
        phase: error != null ? 'failed' : 'finished',
        done: resolvedDone,
        total: resolvedTotal > 0 ? resolvedTotal : null,
        currentLabel: '',
        added: added,
        updated: updated,
        removed: removed,
        error: error,
        clearError: error == null,
        completedSummary: effectiveSummary,
        clearCompletedSummary: effectiveSummary == null,
        hasCompletionResult: error == null,
      ),
    );
    _ensurePolling();
    if (autoHideAfter != null && autoHideAfter > Duration.zero) {
      _scanHideTimer = Timer(autoHideAfter, () {
        if (!state.scan.active) {
          clearScan();
        }
      });
    }
  }

  /// Activates live metadata scraping progress tracking immediately.
  void startEnrich({
    int? total,
    String currentTitle = '',
    bool preserveExistingMetadata = false,
  }) {
    _enrichHideTimer?.cancel();
    _enrichHideTimer = null;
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
      ),
    );
    _ensurePolling();
  }

  /// Marks metadata scraping finished (with brief confirmation before auto-hiding).
  void finishEnrich({
    int? done,
    int? total,
    int matched = 0,
    int pendingReview = 0,
    int failed = 0,
    String? summary,
    String? error,
    Duration? autoHideAfter = defaultAutoHideDuration,
  }) {
    _enrichHideTimer?.cancel();
    _enrichHideTimer = null;
    final resolvedTotal =
        total ?? done ?? state.enrich.total ?? state.enrich.done;
    final resolvedDone = done ?? resolvedTotal;
    final effectiveSummary = (error == null) ? summary : null;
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
        error: error,
        clearError: error == null,
        completedSummary: effectiveSummary,
        clearCompletedSummary: effectiveSummary == null,
        hasCompletionResult: error == null,
      ),
    );
    _ensurePolling();
    if (autoHideAfter != null && autoHideAfter > Duration.zero) {
      _enrichHideTimer = Timer(autoHideAfter, () {
        if (!state.enrich.active) {
          clearEnrich();
        }
      });
    }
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
    state = state.copyWith(scan: const FiraScanTaskProgress());
    _ensurePolling();
  }

  void clearEnrich() {
    _enrichHideTimer?.cancel();
    _enrichHideTimer = null;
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
    _subtitleBatchCancelCallback = null;
    state = const FiraTaskProgressState();
    _ensurePolling();
  }
}
