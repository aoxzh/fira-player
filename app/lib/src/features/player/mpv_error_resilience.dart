// Clean-room MPL-2.0 libmpv error classifier and playback-advance self-healer.
//
// Filters non-fatal hardware-decoder / GPU probe noise (such as
// `AVHWDeviceContext` or hwdec fallback probes) while preserving fatal I/O,
// HTTP, network, and demuxer failures, and auto-dismisses transient error
// banners once natural playback advances smoothly without seek/buffer jumps.

import 'package:flutter/foundation.dart' show immutable;

/// Classification bucket for a raw `libmpv` error stream event.
enum MpvErrorSeverity {
  /// Non-fatal hardware probe, option lookup, or decoder fallback noise that
  /// should be logged for diagnostics but never block playback UI.
  ignoredNonFatal,

  /// Potentially recoverable playback warning or unclassified error that may
  /// surface if playback stalls, and auto-clears once natural playback resumes.
  transient,

  /// Unrecoverable I/O, HTTP 4xx/5xx, network, or demux/format error that must
  /// always be surfaced to the user (or handled by recovery guards).
  fatal,
}

/// High-level diagnostic category produced by [MpvErrorClassifier].
enum MpvErrorCategory {
  empty,
  hardwareProbe,
  optionOrProperty,
  httpError,
  networkIo,
  demuxOrFormat,
  genericTransient,
}

/// Result of classifying a single `libmpv` error line.
@immutable
class MpvErrorClassification {
  const MpvErrorClassification({
    required this.severity,
    required this.category,
    required this.message,
    this.httpStatusCode,
  });

  final MpvErrorSeverity severity;
  final MpvErrorCategory category;
  final String message;
  final int? httpStatusCode;

  bool get isIgnoredNonFatal => severity == MpvErrorSeverity.ignoredNonFatal;
  bool get isTransient => severity == MpvErrorSeverity.transient;
  bool get isFatal => severity == MpvErrorSeverity.fatal;
}

/// Pure, stateless classifier for `libmpv` `player.stream.error` messages.
abstract final class MpvErrorClassifier {
  static final RegExp _httpStatusRe = RegExp(
    r'\b(?:http(?:\s+error)?|status(?:\s+code)?|server\s+returned)\D{0,12}([45]\d{2})\b',
    caseSensitive: false,
  );

  static final RegExp _fatalIoNetworkRe = RegExp(
    r'failed to open(?!\s+(?:vaapi|vdpau|d3d11va|dxva2|nvdec|cuda|videotoolbox|mediacodec|vulkan|hwdec|drm|gpu)\b)|'
    r'error opening|'
    r'unable to open|'
    r'could not open (?:file|stream|url|uri|input|resource)|'
    r'no such file or directory|'
    r'permission denied|'
    r'connection refused|'
    r'connection reset|'
    r'connection timed out|'
    r'operation timed out|'
    r'\btimed out\b|'
    r'network is unreachable|'
    r'no route to host|'
    r'could not resolve host|'
    r'name or service not known|'
    r'temporary failure in name resolution|'
    r'broken pipe|'
    r'input/output error|'
    r'\bi/o error\b|'
    r'protocol not found|'
    r'protocol not on whitelist|'
    r'tls (?:handshake|fatal|error)|'
    r'ssl (?:handshake|fatal|error)|'
    r'certificate verify failed|'
    r'server returned 4\d\d|'
    r'server returned 5\d\d',
    caseSensitive: false,
  );

  static final RegExp _fatalDemuxRe = RegExp(
    r'failed to recognize file format|'
    r'invalid data found when processing input|'
    r'moov atom not found|'
    r'no video or audio streams selected|'
    r'stream not found|'
    r'demuxer (?:failed|error)|'
    r'format not supported|'
    r'unsupported container|'
    r'file is empty|'
    r'invalid argument while opening',
    caseSensitive: false,
  );

  static final RegExp _nonFatalHwProbeRe = RegExp(
    r'avhwdevicecontext|'
    r'hwdec(?:\s+failed|\s+fallback|\s+init|\s+probe|:|\b.*fallback)|'
    r'falling back to software|'
    r'hardware decoding (?:failed|not supported|unavailable)|'
    r'failed to create (?:direct3d|d3d11|dxva2|vaapi|vdpau|vulkan|cuda|egl|opengl|hwdevice)|'
    r'failed to (?:open|initialize|init) (?:vaapi|vdpau|d3d11va|dxva2|nvdec|cuda|videotoolbox|mediacodec|vulkan|hwdec)|'
    r'cannot load lib(?:cuda|nvcuvid|va|vdpau|vulkan)|'
    r'could not (?:open|create|initialize) (?:hardware|hw|vaapi|d3d11|dxva2|cuda|mediacodec|videotoolbox)|'
    r'mediacodec.*(?:fallback|not supported|failed to init|configure failed)|'
    r'videotoolbox.*(?:fallback|not supported|failed)|'
    r'd3d11va.*(?:fallback|not supported|failed)|'
    r'vaapi.*(?:fallback|not supported|failed)|'
    r'nvdec.*(?:fallback|not supported|failed)|'
    r'unsupported (?:hardware|hw) (?:pixel format|profile|codec)|'
    r'using software decoding',
    caseSensitive: false,
  );

  static final RegExp _nonFatalOptionRe = RegExp(
    r'error setting option|'
    r'option [a-z0-9_-]+ (?:was )?not found|'
    r'property [a-z0-9_/-]+ not found|'
    r'unknown (?:option|property)|'
    r'vo/gpu(?:-next)?.*(?:warning|unsupported feature)',
    caseSensitive: false,
  );

  /// Extracts an HTTP 4xx/5xx status code from [rawMessage], if present.
  static int? extractHttpStatusCode(String rawMessage) {
    final match = _httpStatusRe.firstMatch(rawMessage);
    if (match == null) return null;
    return int.tryParse(match.group(1) ?? '');
  }

  /// Classifies [rawMessage] with fatal checks prioritized over non-fatal
  /// hardware/option probes so genuine stream failures are never masked.
  static MpvErrorClassification classify(String rawMessage) {
    final msg = rawMessage.trim();
    if (msg.isEmpty) {
      return const MpvErrorClassification(
        severity: MpvErrorSeverity.ignoredNonFatal,
        category: MpvErrorCategory.empty,
        message: '',
      );
    }

    final httpCode = extractHttpStatusCode(msg);
    if (httpCode != null) {
      return MpvErrorClassification(
        severity: MpvErrorSeverity.fatal,
        category: MpvErrorCategory.httpError,
        message: msg,
        httpStatusCode: httpCode,
      );
    }

    if (_fatalIoNetworkRe.hasMatch(msg)) {
      return MpvErrorClassification(
        severity: MpvErrorSeverity.fatal,
        category: MpvErrorCategory.networkIo,
        message: msg,
      );
    }

    if (_fatalDemuxRe.hasMatch(msg)) {
      return MpvErrorClassification(
        severity: MpvErrorSeverity.fatal,
        category: MpvErrorCategory.demuxOrFormat,
        message: msg,
      );
    }

    if (_nonFatalHwProbeRe.hasMatch(msg)) {
      return MpvErrorClassification(
        severity: MpvErrorSeverity.ignoredNonFatal,
        category: MpvErrorCategory.hardwareProbe,
        message: msg,
      );
    }

    if (_nonFatalOptionRe.hasMatch(msg)) {
      return MpvErrorClassification(
        severity: MpvErrorSeverity.ignoredNonFatal,
        category: MpvErrorCategory.optionOrProperty,
        message: msg,
      );
    }

    return MpvErrorClassification(
      severity: MpvErrorSeverity.transient,
      category: MpvErrorCategory.genericTransient,
      message: msg,
    );
  }

  /// Returns `true` when [rawMessage] is benign hardware-probe or option noise.
  static bool isNonFatalHardwareProbe(String rawMessage) =>
      classify(rawMessage).isIgnoredNonFatal;

  /// Returns `true` when [rawMessage] is a fatal I/O, HTTP, network, or demux error.
  static bool isFatalError(String rawMessage) => classify(rawMessage).isFatal;

  /// Decides whether an incoming error should be shown in the player overlay.
  ///
  /// - `ignoredNonFatal` never surfaces, even during cold start.
  /// - `fatal` always surfaces (regardless of [activelyRendering]).
  /// - `transient` surfaces only when playback is not already actively rendering.
  static bool shouldSurfaceOverlay({
    required String rawMessage,
    required bool activelyRendering,
  }) {
    final c = classify(rawMessage);
    return switch (c.severity) {
      MpvErrorSeverity.ignoredNonFatal => false,
      MpvErrorSeverity.fatal => true,
      MpvErrorSeverity.transient => !activelyRendering,
    };
  }
}

/// Tracks active transient errors and auto-clears them once natural playback
/// advances by at least [minNaturalAdvance] (default `600ms`) across at least
/// [minConsecutiveTicks] (default `2`) monotonic position ticks.
///
/// Immune to seek jumps, backward jumps, paused ticks, and buffering spikes.
class MpvStreamErrorSelfHealState {
  MpvStreamErrorSelfHealState({
    this.minNaturalAdvance = const Duration(milliseconds: 600),
    this.minConsecutiveTicks = 2,
    this.maxSingleTickDelta = const Duration(milliseconds: 1500),
    this.autoClearFatal = false,
  });

  final Duration minNaturalAdvance;
  final int minConsecutiveTicks;
  final Duration maxSingleTickDelta;
  final bool autoClearFatal;

  String? _activeError;
  MpvErrorSeverity? _activeSeverity;
  Duration? _lastBaselinePosition;
  Duration _accumulatedNaturalAdvance = Duration.zero;
  int _consecutiveNaturalTicks = 0;
  bool _isBuffering = false;
  bool _awaitingPostSeekBaseline = false;

  String? get activeError => _activeError;
  MpvErrorSeverity? get activeSeverity => _activeSeverity;
  bool get hasActiveError => _activeError != null;
  Duration get accumulatedNaturalAdvance => _accumulatedNaturalAdvance;
  int get consecutiveNaturalTicks => _consecutiveNaturalTicks;

  /// Processes a raw `libmpv` error and returns the updated overlay message
  /// (or `null` if the error was filtered/suppressed and no prior error exists).
  String? onError(
    String rawMessage, {
    required bool activelyRendering,
  }) {
    final classification = MpvErrorClassifier.classify(rawMessage);
    if (classification.isIgnoredNonFatal) {
      return _activeError;
    }
    if (classification.isTransient && activelyRendering) {
      return _activeError;
    }
    _activeError = classification.message;
    _activeSeverity = classification.severity;
    _resetAdvanceWindow();
    return _activeError;
  }

  /// Must be called when the user or engine initiates a seek so the ensuing
  /// position jump establishes a fresh baseline instead of counting as advance.
  void notifySeekStarted() {
    _awaitingPostSeekBaseline = true;
    _resetAdvanceWindow();
  }

  /// Must be called when buffering starts or stops. Entering or exiting
  /// buffering resets the natural-advance window so post-buffer catch-up jumps
  /// cannot falsely clear an active error.
  void notifyBufferingChanged(bool buffering) {
    if (_isBuffering == buffering) return;
    _isBuffering = buffering;
    _resetAdvanceWindow();
  }

  /// Feeds a playback position tick. Returns `true` if an active error was
  /// auto-cleared on this tick.
  bool onPositionTick({
    required Duration position,
    required bool isPlaying,
    bool? isBuffering,
    bool hasVideoFrame = true,
    double playbackSpeed = 1.0,
  }) {
    if (isBuffering != null) {
      notifyBufferingChanged(isBuffering);
    }
    if (_activeError == null) {
      _lastBaselinePosition = position;
      return false;
    }
    if (_activeSeverity == MpvErrorSeverity.fatal && !autoClearFatal) {
      return false;
    }
    if (!isPlaying || _isBuffering || !hasVideoFrame) {
      _resetAdvanceWindow();
      return false;
    }
    if (_awaitingPostSeekBaseline || _lastBaselinePosition == null) {
      _awaitingPostSeekBaseline = false;
      _lastBaselinePosition = position;
      _accumulatedNaturalAdvance = Duration.zero;
      _consecutiveNaturalTicks = 0;
      return false;
    }

    final delta = position - _lastBaselinePosition!;
    final safeSpeed = playbackSpeed.isFinite
        ? playbackSpeed.clamp(0.25, 4.0)
        : 1.0;
    final maxAllowedDelta = Duration(
      milliseconds: (maxSingleTickDelta.inMilliseconds * safeSpeed).round(),
    );

    if (delta <= Duration.zero || delta > maxAllowedDelta) {
      // Stalled, backward jump, or seek/discontinuity jump -> re-baseline.
      _lastBaselinePosition = position;
      _accumulatedNaturalAdvance = Duration.zero;
      _consecutiveNaturalTicks = 0;
      return false;
    }

    _lastBaselinePosition = position;
    _accumulatedNaturalAdvance += delta;
    _consecutiveNaturalTicks += 1;

    if (_consecutiveNaturalTicks >= minConsecutiveTicks &&
        _accumulatedNaturalAdvance >= minNaturalAdvance) {
      clearError();
      return true;
    }
    return false;
  }

  /// Explicitly clears any active error and resets tracking state.
  void clearError() {
    _activeError = null;
    _activeSeverity = null;
    _resetAdvanceWindow();
  }

  /// Resets all state for a newly opened media item.
  void reset() {
    _activeError = null;
    _activeSeverity = null;
    _isBuffering = false;
    _awaitingPostSeekBaseline = false;
    _resetAdvanceWindow();
  }

  void _resetAdvanceWindow() {
    _lastBaselinePosition = null;
    _accumulatedNaturalAdvance = Duration.zero;
    _consecutiveNaturalTicks = 0;
  }
}
