import 'package:fira_player/src/shared/perf_telemetry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PerfLatencyWindow & FiraPerfTelemetry', () {
    test('empty window reports zeroed snapshot', () {
      final win = PerfLatencyWindow(metric: PerfMetricKind.libraryFirstScreen);
      final snap = win.snapshot();
      expect(snap.isEmpty, isTrue);
      expect(snap.count, 0);
      expect(snap.totalRecorded, 0);
      expect(snap.p95Ms, 0);
      expect(snap.formatCompact(), contains('no samples'));
    });

    test('computes exact nearest-rank p50, p95, p99 and ignores invalid inputs', () {
      final win = PerfLatencyWindow(
        metric: PerfMetricKind.playbackStartup,
        capacity: 100,
      );
      win.recordMs(-5.0);
      win.recordMs(double.nan);
      win.recordMs(double.infinity);
      for (var i = 1; i <= 20; i++) {
        win.recordMs(i.toDouble());
      }

      final snap = win.snapshot();
      expect(snap.count, 20);
      expect(snap.totalRecorded, 20);
      expect(snap.minMs, 1.0);
      expect(snap.p50Ms, 10.0);
      expect(snap.p95Ms, 19.0);
      expect(snap.p99Ms, 20.0);
      expect(snap.maxMs, 20.0);
      expect(snap.meanMs, closeTo(10.5, 0.001));
    });

    test('evicts oldest samples when fixed ring buffer wraps around', () {
      final win = PerfLatencyWindow(
        metric: PerfMetricKind.seekRecovery,
        capacity: 10,
      );
      for (var i = 1; i <= 10; i++) {
        win.recordMs(i.toDouble());
      }
      for (var i = 101; i <= 110; i++) {
        win.recordMs(i.toDouble());
      }
      final snap = win.snapshot();
      expect(snap.count, 10);
      expect(snap.totalRecorded, 20);
      expect(snap.minMs, 101.0);
      expect(snap.p95Ms, 110.0);
    });

    test('FiraPerfTelemetry measureAsync records latency and exports summary/JSON', () async {
      final telemetry = FiraPerfTelemetry(windowCapacity: 32);
      final result = await telemetry.measureAsync(
        PerfMetricKind.libraryFirstScreen,
        () async {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          return 42;
        },
      );
      expect(result, 42);

      telemetry.record(
        PerfMetricKind.playbackStartup,
        const Duration(milliseconds: 45),
      );
      telemetry.recordMs(PerfMetricKind.seekRecovery, 18.5);

      final firstSnap = telemetry.snapshot(PerfMetricKind.libraryFirstScreen);
      expect(firstSnap.count, 1);
      expect(firstSnap.p95Ms, greaterThanOrEqualTo(0.0));

      final summary = telemetry.formatDiagnosticSummary();
      expect(summary, contains('library_first_screen: n=1'));
      expect(summary, contains('playback_startup: n=1'));
      expect(summary, contains('seek_recovery: n=1'));

      final json = telemetry.toJson();
      final metrics = json['metrics'] as List<Map<String, Object>>;
      expect(metrics.length, 3);
      expect(metrics[2]['p95_ms'], 18.5);
    });
  });
}
