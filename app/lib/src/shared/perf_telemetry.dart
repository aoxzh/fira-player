// Lightweight zero-overhead P95 latency telemetry for Fira Player.
//
// Tracks rolling nearest-rank p50 / p95 / p99 latencies in fixed-capacity
// Float64List ring buffers with zero heap allocations on the recording path.
// Covers the three release-tracked latency dimensions:
//   1. Large-library first-screen load (`libraryFirstScreen`)
//   2. Playback startup to first frame / ready (`playbackStartup`)
//   3. Seek recovery time (`seekRecovery`)

import 'package:flutter/foundation.dart';

/// Core latency dimensions tracked across releases.
enum PerfMetricKind {
  libraryFirstScreen('library_first_screen'),
  playbackStartup('playback_startup'),
  seekRecovery('seek_recovery');

  const PerfMetricKind(this.key);

  /// Stable machine-readable metric identifier for diagnostic logs & JSON exports.
  final String key;
}

/// Immutable statistical snapshot computed on demand from a [PerfLatencyWindow].
@immutable
class P95MetricSnapshot {
  const P95MetricSnapshot({
    required this.metric,
    required this.count,
    required this.totalRecorded,
    required this.minMs,
    required this.meanMs,
    required this.p50Ms,
    required this.p95Ms,
    required this.p99Ms,
    required this.maxMs,
  });

  final PerfMetricKind metric;
  final int count;
  final int totalRecorded;
  final double minMs;
  final double meanMs;
  final double p50Ms;
  final double p95Ms;
  final double p99Ms;
  final double maxMs;

  bool get isEmpty => count == 0;

  Map<String, Object> toJson() => <String, Object>{
    'metric': metric.key,
    'count': count,
    'total_recorded': totalRecorded,
    'min_ms': _round2(minMs),
    'mean_ms': _round2(meanMs),
    'p50_ms': _round2(p50Ms),
    'p95_ms': _round2(p95Ms),
    'p99_ms': _round2(p99Ms),
    'max_ms': _round2(maxMs),
  };

  String formatCompact() {
    if (isEmpty) {
      return '${metric.key}: no samples';
    }
    return '${metric.key}: n=$count p50=${p50Ms.toStringAsFixed(1)}ms '
        'p95=${p95Ms.toStringAsFixed(1)}ms max=${maxMs.toStringAsFixed(1)}ms';
  }
}

/// Fixed-capacity ring buffer storing millisecond timings in a pre-allocated [Float64List].
///
/// Recording is O(1) with zero heap allocations; percentile sorting occurs only
/// when [snapshot] is explicitly requested (e.g. diagnostics or test assertions).
class PerfLatencyWindow {
  PerfLatencyWindow({required this.metric, int capacity = 256})
    : assert(capacity > 0, 'capacity must be positive'),
      _capacity = capacity,
      _buffer = Float64List(capacity);

  final PerfMetricKind metric;
  final int _capacity;
  final Float64List _buffer;
  int _count = 0;
  int _writeIndex = 0;
  int _totalRecorded = 0;

  int get count => _count;
  int get totalRecorded => _totalRecorded;
  int get capacity => _capacity;

  /// Records an elapsed [Duration] in milliseconds (fractional precision).
  void recordDuration(Duration elapsed) {
    recordMs(elapsed.inMicroseconds / 1000.0);
  }

  /// Records a non-negative finite millisecond measurement.
  void recordMs(double ms) {
    if (!ms.isFinite || ms < 0) return;
    _buffer[_writeIndex] = ms;
    _writeIndex = (_writeIndex + 1) % _capacity;
    if (_count < _capacity) {
      _count++;
    }
    _totalRecorded++;
  }

  /// Clears all samples in this window.
  void clear() {
    _count = 0;
    _writeIndex = 0;
    _totalRecorded = 0;
  }

  /// Computes a nearest-rank percentile snapshot over the active window.
  P95MetricSnapshot snapshot() {
    if (_count == 0) {
      return P95MetricSnapshot(
        metric: metric,
        count: 0,
        totalRecorded: _totalRecorded,
        minMs: 0,
        meanMs: 0,
        p50Ms: 0,
        p95Ms: 0,
        p99Ms: 0,
        maxMs: 0,
      );
    }
    final sorted = List<double>.generate(_count, (i) => _buffer[i], growable: false)
      ..sort();
    var sum = 0.0;
    for (var i = 0; i < _count; i++) {
      sum += sorted[i];
    }
    return P95MetricSnapshot(
      metric: metric,
      count: _count,
      totalRecorded: _totalRecorded,
      minMs: sorted.first,
      meanMs: sum / _count,
      p50Ms: _nearestRank(sorted, 0.50),
      p95Ms: _nearestRank(sorted, 0.95),
      p99Ms: _nearestRank(sorted, 0.99),
      maxMs: sorted.last,
    );
  }
}

/// Process-wide P95 latency telemetry registry for diagnostics and QA inspection.
class FiraPerfTelemetry {
  FiraPerfTelemetry({int windowCapacity = 256})
    : _windows = <PerfMetricKind, PerfLatencyWindow>{
        for (final kind in PerfMetricKind.values)
          kind: PerfLatencyWindow(metric: kind, capacity: windowCapacity),
      };

  static final FiraPerfTelemetry instance = FiraPerfTelemetry();

  final Map<PerfMetricKind, PerfLatencyWindow> _windows;

  /// Records an elapsed duration for [metric].
  void record(PerfMetricKind metric, Duration elapsed) {
    _windows[metric]?.recordDuration(elapsed);
  }

  /// Records a millisecond value for [metric].
  void recordMs(PerfMetricKind metric, double ms) {
    _windows[metric]?.recordMs(ms);
  }

  /// Measures an async operation and records its elapsed duration even on completion.
  Future<T> measureAsync<T>(
    PerfMetricKind metric,
    Future<T> Function() action,
  ) async {
    final sw = Stopwatch()..start();
    try {
      return await action();
    } finally {
      sw.stop();
      record(metric, sw.elapsed);
    }
  }

  /// Returns a point-in-time snapshot for [metric].
  P95MetricSnapshot snapshot(PerfMetricKind metric) =>
      _windows[metric]!.snapshot();

  /// Returns snapshots for all tracked metrics in declaration order.
  List<P95MetricSnapshot> allSnapshots() => <P95MetricSnapshot>[
    for (final kind in PerfMetricKind.values) _windows[kind]!.snapshot(),
  ];

  /// Formats a concise single-line diagnostic summary suitable for `fira-app.log`.
  String formatDiagnosticSummary() =>
      allSnapshots().map((s) => s.formatCompact()).join(' | ');

  /// Exports all metrics as a JSON-compatible map.
  Map<String, Object> toJson() => <String, Object>{
    'metrics': <Map<String, Object>>[
      for (final s in allSnapshots()) s.toJson(),
    ],
  };

  /// Resets all windows (primarily for tests or diagnostic reset).
  void reset() {
    for (final w in _windows.values) {
      w.clear();
    }
  }
}

double _nearestRank(List<double> sorted, double percentile) {
  final idx = (sorted.length * percentile).ceil() - 1;
  final clamped = idx.clamp(0, sorted.length - 1);
  return sorted[clamped];
}

double _round2(double v) => (v * 100.0).round() / 100.0;
