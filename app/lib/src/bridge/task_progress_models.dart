// Immutable progress snapshot models shared by [FiraTaskProgressNotifier] and
// [FiraTaskProgressBanner].

import 'package:flutter/foundation.dart';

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
    this.cancelling = false,
    this.cancelled = false,
  });

  final bool active;
  final int? sourceId;
  final String sourceName;

  /// `'idle'` | `'walking'` | `'probing'` | `'artwork'` | `'finished'` | `'failed'` | `'cancelled'`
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
  final bool cancelling;
  final bool cancelled;

  /// True while discovering files before the total item count is known.
  bool get isIndeterminate => active && (total == null || total! <= 0);

  /// Normalized completion fraction `[0.0, 1.0]`, or `null` when indeterminate.
  double? get fraction {
    if (!active && hasCompletionResult && error == null && !cancelled) {
      return 1.0;
    }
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
      !cancelled &&
      (hasCompletionResult ||
          (completedSummary != null && completedSummary!.isNotEmpty));

  bool get isError => !active && !cancelled && error != null && error!.isNotEmpty;

  bool get isCancelled => !active && cancelled;

  bool get isVisible => active || isCompleted || isError || isCancelled;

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
    bool? cancelling,
    bool? cancelled,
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
    cancelling: cancelling ?? this.cancelling,
    cancelled: cancelled ?? this.cancelled,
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
    this.cancelling = false,
    this.cancelled = false,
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
  final bool cancelling;
  final bool cancelled;

  bool get isIndeterminate => active && (total == null || total! <= 0);

  double? get fraction {
    if (!active && hasCompletionResult && error == null && !cancelled) {
      return 1.0;
    }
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
      !cancelled &&
      (hasCompletionResult ||
          (completedSummary != null && completedSummary!.isNotEmpty));

  bool get isError => !active && !cancelled && error != null && error!.isNotEmpty;

  bool get isCancelled => !active && cancelled;

  bool get isVisible => active || isCompleted || isError || isCancelled;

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
    bool? cancelling,
    bool? cancelled,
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
    cancelling: cancelling ?? this.cancelling,
    cancelled: cancelled ?? this.cancelled,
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
