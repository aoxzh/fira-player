// Clean-room MPL-2.0 stream resilience guards:
// 1. DirectLinkExpiryRefreshGuard: 1-shot silent refresh for HTTP 401/403/410
//    expired direct-link tokens (single-flight, no infinite retry loops).
// 2. StreamStallDowngradeGuard: sliding-window transcode stall detector with
//    seek-grace immunity and prompt cooldown.

import 'package:flutter/foundation.dart' show immutable;

import 'mpv_error_resilience.dart';

/// Outcome of a [DirectLinkExpiryRefreshGuard.tryRefresh] attempt.
enum DirectLinkRefreshStatus {
  notApplicable,
  refreshed,
  alreadyAttempted,
  inFlight,
  failed,
}

/// Structured result of an expired direct-link refresh check/attempt.
@immutable
class DirectLinkRefreshResult {
  const DirectLinkRefreshResult({
    required this.status,
    this.refreshedUrl,
    this.statusCode,
    this.error,
  });

  final DirectLinkRefreshStatus status;
  final String? refreshedUrl;
  final int? statusCode;
  final Object? error;

  bool get didRefresh =>
      status == DirectLinkRefreshStatus.refreshed &&
      refreshedUrl != null &&
      refreshedUrl!.isNotEmpty;
}

/// 1-shot silent HTTP 401 / 403 / 410 direct-link refresh guard.
///
/// Prevents infinite reload loops when a remote signed URL expires by allowing
/// at most [maxAttemptsPerMedia] (default `1`) automatic refresh per media key
/// and enforcing single-flight execution when multiple error events arrive in
/// rapid succession.
class DirectLinkExpiryRefreshGuard {
  DirectLinkExpiryRefreshGuard({
    this.maxAttemptsPerMedia = 1,
  }) : assert(maxAttemptsPerMedia >= 1);

  /// HTTP status codes indicating an expired or revoked temporary stream URL.
  static const Set<int> expiryStatusCodes = {401, 403, 410};

  static final RegExp _expiryTextRe = RegExp(
    r'(?:http(?:/[12](?:\.\d)?)?|status|code|error|returned|response)[^0-9]{0,16}(?:401|403|410)\b|'
    r'\b(?:401\s+unauthorized|403\s+forbidden|410\s+gone)\b|'
    r'token\s+expired|'
    r'signature\s+expired|'
    r'url\s+expired|'
    r'link\s+expired|'
    r'unauthorized|'
    r'forbidden|'
    r'http\s+gone',
    caseSensitive: false,
  );

  final int maxAttemptsPerMedia;

  final Map<String, int> _attemptsByMedia = <String, int>{};
  final Set<String> _inFlightMedia = <String>{};

  /// Returns `true` when [statusCode] or [errorMessage] indicates an HTTP
  /// 401 / 403 / 410 expired direct link.
  static bool isExpiryError({
    int? statusCode,
    String? errorMessage,
  }) {
    if (statusCode != null && expiryStatusCodes.contains(statusCode)) {
      return true;
    }
    final msg = errorMessage?.trim() ?? '';
    if (msg.isEmpty) return false;
    final extracted = MpvErrorClassifier.extractHttpStatusCode(msg);
    if (extracted != null && expiryStatusCodes.contains(extracted)) {
      return true;
    }
    return _expiryTextRe.hasMatch(msg);
  }

  /// Number of refresh attempts already consumed for [mediaKey].
  int attemptCount(String mediaKey) => _attemptsByMedia[mediaKey] ?? 0;

  /// Returns `true` if [mediaKey] has already exhausted its refresh budget.
  bool isExhausted(String mediaKey) =>
      attemptCount(mediaKey) >= maxAttemptsPerMedia;

  /// Returns `true` if a refresh is currently executing for [mediaKey].
  bool isInFlight(String mediaKey) => _inFlightMedia.contains(mediaKey);

  /// Attempts a single silent refresh via [refreshLink] if the failure is an
  /// expiry error and [mediaKey] still has remaining 1-shot budget.
  Future<DirectLinkRefreshResult> tryRefresh({
    required String mediaKey,
    int? statusCode,
    String? errorMessage,
    required Future<String?> Function() refreshLink,
  }) async {
    final detectedCode =
        statusCode ??
        (errorMessage != null
            ? MpvErrorClassifier.extractHttpStatusCode(errorMessage)
            : null);

    if (!isExpiryError(statusCode: detectedCode, errorMessage: errorMessage)) {
      return DirectLinkRefreshResult(
        status: DirectLinkRefreshStatus.notApplicable,
        statusCode: detectedCode,
      );
    }

    if (_inFlightMedia.contains(mediaKey)) {
      return DirectLinkRefreshResult(
        status: DirectLinkRefreshStatus.inFlight,
        statusCode: detectedCode,
      );
    }

    final used = _attemptsByMedia[mediaKey] ?? 0;
    if (used >= maxAttemptsPerMedia) {
      return DirectLinkRefreshResult(
        status: DirectLinkRefreshStatus.alreadyAttempted,
        statusCode: detectedCode,
      );
    }

    _inFlightMedia.add(mediaKey);
    _attemptsByMedia[mediaKey] = used + 1;

    try {
      final nextUrl = (await refreshLink())?.trim();
      if (nextUrl != null && nextUrl.isNotEmpty) {
        return DirectLinkRefreshResult(
          status: DirectLinkRefreshStatus.refreshed,
          refreshedUrl: nextUrl,
          statusCode: detectedCode,
        );
      }
      return DirectLinkRefreshResult(
        status: DirectLinkRefreshStatus.failed,
        statusCode: detectedCode,
      );
    } catch (e) {
      return DirectLinkRefreshResult(
        status: DirectLinkRefreshStatus.failed,
        statusCode: detectedCode,
        error: e,
      );
    } finally {
      _inFlightMedia.remove(mediaKey);
    }
  }

  /// Clears attempt history for [mediaKey], or all keys when omitted.
  void reset([String? mediaKey]) {
    if (mediaKey == null) {
      _attemptsByMedia.clear();
      _inFlightMedia.clear();
    } else {
      _attemptsByMedia.remove(mediaKey);
      _inFlightMedia.remove(mediaKey);
    }
  }
}

/// Evaluation snapshot returned by [StreamStallDowngradeGuard].
@immutable
class StallDowngradeDecision {
  const StallDowngradeDecision({
    required this.shouldDowngrade,
    required this.stallsInWindow,
    required this.threshold,
    this.suppressedBySeekGrace = false,
    this.suppressedByCooldown = false,
    this.suggestedBitrateKbps,
  });

  final bool shouldDowngrade;
  final int stallsInWindow;
  final int threshold;
  final bool suppressedBySeekGrace;
  final bool suppressedByCooldown;
  final int? suggestedBitrateKbps;
}

/// Sliding-window playback stall guard that recommends stepping down transcode
/// bitrate/quality when repeated buffering stalls occur within [window].
///
/// Ignores transient buffering caused by user seeks (within [seekGracePeriod])
/// and enforces [cooldown] after a downgrade prompt or action.
class StreamStallDowngradeGuard {
  StreamStallDowngradeGuard({
    this.window = const Duration(seconds: 60),
    this.stallThreshold = 3,
    this.minStallDuration = const Duration(seconds: 3),
    this.seekGracePeriod = const Duration(seconds: 5),
    this.cooldown = const Duration(seconds: 45),
    DateTime Function()? clock,
  }) : assert(stallThreshold >= 1),
       _clock = clock ?? DateTime.now;

  final Duration window;
  final int stallThreshold;
  final Duration minStallDuration;
  final Duration seekGracePeriod;
  final Duration cooldown;
  final DateTime Function() _clock;

  final List<DateTime> _stallTimestamps = <DateTime>[];
  DateTime? _bufferingStartedAt;
  DateTime? _lastSeekAt;
  DateTime? _lastDowngradeAt;

  /// Standard descending transcode bitrate ladder (kbps) used by
  /// [suggestNextLowerBitrate].
  static const List<int> defaultBitrateLadderKbps = [
    40000,
    20000,
    12000,
    8000,
    4000,
    2000,
    1000,
  ];

  /// Returns the next lower bitrate tier below [currentBitrateKbps], or `null`
  /// if already at the lowest rung.
  static int? suggestNextLowerBitrate(
    int currentBitrateKbps, {
    List<int> ladderKbps = defaultBitrateLadderKbps,
  }) {
    final sortedDesc = List<int>.from(ladderKbps)..sort((a, b) => b.compareTo(a));
    for (final rung in sortedDesc) {
      if (rung < currentBitrateKbps) return rung;
    }
    return null;
  }

  /// Records that the user/player started seeking so immediate rebuffering is
  /// excluded from stall counting.
  void notifySeek({DateTime? now}) {
    _lastSeekAt = now ?? _clock();
    _bufferingStartedAt = null;
  }

  /// Tracks live buffering transitions. When a stall lasting at least
  /// [minStallDuration] completes (outside seek grace), it is recorded in the
  /// sliding window and evaluated.
  StallDowngradeDecision onBufferingChanged({
    required bool buffering,
    required bool isPlaying,
    int? currentBitrateKbps,
    DateTime? now,
  }) {
    final ts = now ?? _clock();
    _pruneExpired(ts);

    if (buffering) {
      if (isPlaying && !_isWithinSeekGrace(ts)) {
        _bufferingStartedAt ??= ts;
      }
      return _buildDecision(
        ts,
        shouldDowngrade: false,
        suppressedBySeekGrace: _isWithinSeekGrace(ts),
        currentBitrateKbps: currentBitrateKbps,
      );
    }

    final started = _bufferingStartedAt;
    _bufferingStartedAt = null;
    if (started == null) {
      return _buildDecision(
        ts,
        shouldDowngrade: false,
        currentBitrateKbps: currentBitrateKbps,
      );
    }
    final duration = ts.difference(started);
    if (duration < minStallDuration) {
      return _buildDecision(
        ts,
        shouldDowngrade: false,
        currentBitrateKbps: currentBitrateKbps,
      );
    }
    return recordStall(
      stallDuration: duration,
      currentBitrateKbps: currentBitrateKbps,
      now: ts,
    );
  }

  /// Checks whether an ongoing buffering episode has already crossed
  /// [minStallDuration], counting it immediately without waiting for recovery.
  StallDowngradeDecision checkActiveStall({
    int? currentBitrateKbps,
    DateTime? now,
  }) {
    final ts = now ?? _clock();
    _pruneExpired(ts);
    final started = _bufferingStartedAt;
    if (started == null) {
      return _buildDecision(
        ts,
        shouldDowngrade: false,
        currentBitrateKbps: currentBitrateKbps,
      );
    }
    final elapsed = ts.difference(started);
    if (elapsed < minStallDuration) {
      return _buildDecision(
        ts,
        shouldDowngrade: false,
        currentBitrateKbps: currentBitrateKbps,
      );
    }
    _bufferingStartedAt = null;
    return recordStall(
      stallDuration: elapsed,
      currentBitrateKbps: currentBitrateKbps,
      now: ts,
    );
  }

  /// Records a stall event in the sliding window and returns whether a quality
  /// downgrade should be triggered/prompted.
  StallDowngradeDecision recordStall({
    Duration? stallDuration,
    int? currentBitrateKbps,
    DateTime? now,
  }) {
    final ts = now ?? _clock();
    _pruneExpired(ts);

    if (stallDuration != null && stallDuration < minStallDuration) {
      return _buildDecision(
        ts,
        shouldDowngrade: false,
        currentBitrateKbps: currentBitrateKbps,
      );
    }

    if (_isWithinSeekGrace(ts)) {
      return _buildDecision(
        ts,
        shouldDowngrade: false,
        suppressedBySeekGrace: true,
        currentBitrateKbps: currentBitrateKbps,
      );
    }

    _stallTimestamps.add(ts);

    if (_isWithinCooldown(ts)) {
      return _buildDecision(
        ts,
        shouldDowngrade: false,
        suppressedByCooldown: true,
        currentBitrateKbps: currentBitrateKbps,
      );
    }

    final triggered = _stallTimestamps.length >= stallThreshold;
    return _buildDecision(
      ts,
      shouldDowngrade: triggered,
      currentBitrateKbps: currentBitrateKbps,
    );
  }

  /// Marks that a downgrade action or prompt was handled, clearing accumulated
  /// stalls and starting [cooldown].
  void markDowngradeHandled({DateTime? now}) {
    _lastDowngradeAt = now ?? _clock();
    _stallTimestamps.clear();
    _bufferingStartedAt = null;
  }

  /// Current number of active stalls inside the sliding window.
  int stallsInWindow({DateTime? now}) {
    _pruneExpired(now ?? _clock());
    return _stallTimestamps.length;
  }

  /// Clears all stall history, seek grace, and cooldown state.
  void reset() {
    _stallTimestamps.clear();
    _bufferingStartedAt = null;
    _lastSeekAt = null;
    _lastDowngradeAt = null;
  }

  bool _isWithinSeekGrace(DateTime ts) {
    final seekAt = _lastSeekAt;
    if (seekAt == null) return false;
    final delta = ts.difference(seekAt);
    return !delta.isNegative && delta < seekGracePeriod;
  }

  bool _isWithinCooldown(DateTime ts) {
    final last = _lastDowngradeAt;
    if (last == null) return false;
    final delta = ts.difference(last);
    return !delta.isNegative && delta < cooldown;
  }

  void _pruneExpired(DateTime ts) {
    final cutoff = ts.subtract(window);
    _stallTimestamps.removeWhere((t) => t.isBefore(cutoff));
  }

  StallDowngradeDecision _buildDecision(
    DateTime ts, {
    required bool shouldDowngrade,
    bool suppressedBySeekGrace = false,
    bool suppressedByCooldown = false,
    int? currentBitrateKbps,
  }) {
    final nextBitrate = currentBitrateKbps != null
        ? suggestNextLowerBitrate(currentBitrateKbps)
        : null;
    return StallDowngradeDecision(
      shouldDowngrade: shouldDowngrade,
      stallsInWindow: _stallTimestamps.length,
      threshold: stallThreshold,
      suppressedBySeekGrace: suppressedBySeekGrace,
      suppressedByCooldown: suppressedByCooldown,
      suggestedBitrateKbps: nextBitrate,
    );
  }
}
