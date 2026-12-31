// Android OS background download progress notification bridge & throttle coordinator.
//
// Communicates with `FiraDownloadNotificationPlugin.kt` over
// `dev.fira.player/download_notifications`, safely no-oping on non-Android
// platforms and gracefully handling `MissingPluginException`/`PlatformException`.

import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, immutable, kIsWeb;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/fira_core_service.dart';
import '../bridge/fira_official_plugins_provider.dart';
import '../bridge/fira_yt_download_rpc_ext.dart';
import '../features/anime/community_sources_consent.dart';
import '../features/downloads/offline_web_download_manager.dart';

/// Native Android MethodChannel name matching `FiraDownloadNotificationPlugin`.
const String kDownloadNotificationsChannelName =
    'dev.fira.player/download_notifications';

/// Fixed aggregate progress notification ID (distinct from media session 9411).
const int kAggregateDownloadNotificationId = 9420;

/// Normalized download task state observed by [DownloadNotificationCoordinator].
enum DownloadNotifyStatus {
  queued,
  active,
  paused,
  completed,
  failed,
  cancelled,
}

/// Unified snapshot of one download task across Library, Web Sniffer, or yt-dlp.
@immutable
class DownloadNotifySnapshot {
  const DownloadNotifySnapshot({
    required this.key,
    required this.title,
    required this.status,
    this.bytesDone = 0,
    this.bytesTotal = 0,
    this.progressPercent,
    this.error,
  });

  final String key;
  final String title;
  final DownloadNotifyStatus status;
  final int bytesDone;
  final int bytesTotal;

  /// Optional explicit progress (0..100) when total bytes are unknown (e.g. yt-dlp).
  final int? progressPercent;
  final String? error;

  bool get isRunning =>
      status == DownloadNotifyStatus.queued ||
      status == DownloadNotifyStatus.active;
}

/// Platform client interface for Android download notifications.
abstract class DownloadNotificationClient {
  bool get isSupported;

  Future<bool> showProgress({
    required int id,
    required String title,
    String? subtitle,
    required int progress,
    required bool indeterminate,
    required int activeCount,
  });

  Future<bool> showComplete({
    required int id,
    required String title,
    String? subtitle,
  });

  Future<bool> showFailed({
    required int id,
    required String title,
    String? subtitle,
  });

  Future<bool> cancel(int id);

  Future<bool> cancelAll();
}

/// Default `MethodChannel`-backed client that no-ops outside Android.
class MethodChannelDownloadNotificationClient
    implements DownloadNotificationClient {
  const MethodChannelDownloadNotificationClient({
    this.channel = const MethodChannel(kDownloadNotificationsChannelName),
    this.isAndroidOverride,
  });

  final MethodChannel channel;
  final bool Function()? isAndroidOverride;

  @override
  bool get isSupported {
    final override = isAndroidOverride;
    if (override != null) return override();
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  }

  Future<bool> _invoke(String method, [Map<String, Object?>? args]) async {
    if (!isSupported) return false;
    try {
      final res = await channel.invokeMethod<dynamic>(method, args);
      return res == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> showProgress({
    required int id,
    required String title,
    String? subtitle,
    required int progress,
    required bool indeterminate,
    required int activeCount,
  }) => _invoke('showProgress', <String, Object?>{
    'id': id,
    'title': title,
    'subtitle': subtitle,
    'progress': progress.clamp(0, 100),
    'indeterminate': indeterminate,
    'activeCount': activeCount,
  });

  @override
  Future<bool> showComplete({
    required int id,
    required String title,
    String? subtitle,
  }) => _invoke('showComplete', <String, Object?>{
    'id': id,
    'title': title,
    'subtitle': subtitle,
  });

  @override
  Future<bool> showFailed({
    required int id,
    required String title,
    String? subtitle,
  }) => _invoke('showFailed', <String, Object?>{
    'id': id,
    'title': title,
    'subtitle': subtitle,
  });

  @override
  Future<bool> cancel(int id) => _invoke('cancel', <String, Object?>{'id': id});

  @override
  Future<bool> cancelAll() => _invoke('cancelAll');
}

/// Pure throttle & transition diff state machine for download notifications.
///
/// Guarantees:
/// - Progress updates emit only on start, count/title/indeterminate change,
///   `>= throttleInterval` elapsed (default 800ms), or `>= minProgressDelta`
///   percent change (default 2%).
/// - Terminal completion/failure notifications are deduplicated per task key
///   and suppressed for tasks that were already terminal on the first snapshot.
/// - Cancelling/removing a task cancels its terminal notification cleanly.
class DownloadNotificationCoordinator {
  DownloadNotificationCoordinator({
    required this.client,
    DateTime Function()? clock,
    this.throttleInterval = const Duration(milliseconds: 800),
    this.minProgressDelta = 2,
    this.aggregateNotificationId = kAggregateDownloadNotificationId,
  }) : _clock = clock ?? DateTime.now;

  final DownloadNotificationClient client;
  final DateTime Function() _clock;
  final Duration throttleInterval;
  final int minProgressDelta;
  final int aggregateNotificationId;

  final Map<String, DownloadNotifyStatus> _previousStatuses = {};
  final Set<String> _terminalNotifiedKeys = {};
  final Map<String, int> _activeTerminalIds = {};
  final List<List<DownloadNotifySnapshot>> _pendingBatches = [];

  bool _syncing = false;
  bool _disposed = false;
  bool _hasActiveNotification = false;
  DateTime? _lastProgressEmitAt;
  int? _lastProgressPercent;
  bool _lastIndeterminate = false;
  int _lastActiveCount = 0;
  String? _lastAggregateTitle;
  Completer<void>? _drainCompleter;

  /// Computes a deterministic positive notification ID outside reserved IDs.
  static int terminalIdForKey(String key) {
    // FNV-1a 32-bit hash mapped safely into 10_000..999_999.
    var hash = 0x811c9dc5;
    for (final unit in key.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return 10000 + (hash % 990000);
  }

  /// Diffs [snapshots] against prior state and dispatches throttled calls.
  /// Concurrent calls are serialized in FIFO order to prevent duplicate alerts
  /// or out-of-order `showProgress`/`cancel` interleaving.
  Future<void> sync(List<DownloadNotifySnapshot> snapshots) {
    if (_disposed || !client.isSupported) return Future.value();
    _pendingBatches.add(List<DownloadNotifySnapshot>.unmodifiable(snapshots));
    if (_syncing) {
      return _drainCompleter?.future ?? Future.value();
    }
    final completer = Completer<void>();
    _drainCompleter = completer;
    _syncing = true;
    unawaited(_drainPending(completer));
    return completer.future;
  }

  Future<void> _drainPending(Completer<void> completer) async {
    try {
      while (_pendingBatches.isNotEmpty) {
        if (_disposed || !client.isSupported) {
          _pendingBatches.clear();
          break;
        }
        final batch = _pendingBatches.removeAt(0);
        await _runSync(batch);
      }
    } finally {
      _syncing = false;
      _drainCompleter = null;
      if (!completer.isCompleted) completer.complete();
    }
  }

  Future<void> _runSync(List<DownloadNotifySnapshot> snapshots) async {
    if (_disposed || !client.isSupported) return;

    final now = _clock();
    final currentKeys = <String>{};
    final activeTasks = <DownloadNotifySnapshot>[];
    final ops = <Future<bool> Function()>[];

    for (final task in snapshots) {
      currentKeys.add(task.key);
      if (task.isRunning) activeTasks.add(task);

      final prev = _previousStatuses[task.key];
      final isTerminal =
          task.status == DownloadNotifyStatus.completed ||
          task.status == DownloadNotifyStatus.failed;
      final prevWasTerminal =
          prev == DownloadNotifyStatus.completed ||
          prev == DownloadNotifyStatus.failed;

      if (prev == null) {
        // Newly observed terminal tasks (e.g. cold-start hydration of Library,
        // Web Sniffer, or yt-dlp history) are silently recorded without alerting.
        if (isTerminal) {
          _terminalNotifiedKeys.add(task.key);
        }
      } else if (task.isRunning || task.status == DownloadNotifyStatus.paused) {
        // Task was retried/restarted: allow future terminal notification.
        _terminalNotifiedKeys.remove(task.key);
      } else if (task.status == DownloadNotifyStatus.cancelled) {
        _terminalNotifiedKeys.remove(task.key);
        final nid = _activeTerminalIds.remove(task.key);
        if (nid != null) {
          ops.add(() => client.cancel(nid));
        }
      } else if (isTerminal &&
          !prevWasTerminal &&
          prev != task.status &&
          !_terminalNotifiedKeys.contains(task.key)) {
        _terminalNotifiedKeys.add(task.key);
        final nid = terminalIdForKey(task.key);
        _activeTerminalIds[task.key] = nid;
        if (task.status == DownloadNotifyStatus.completed) {
          final subtitle = task.title;
          ops.add(
            () => client.showComplete(
              id: nid,
              title: 'Download complete',
              subtitle: subtitle,
            ),
          );
        } else {
          final detail = (task.error?.trim().isNotEmpty ?? false)
              ? '${task.title} · ${task.error!.trim()}'
              : task.title;
          ops.add(
            () => client.showFailed(
              id: nid,
              title: 'Download failed',
              subtitle: detail,
            ),
          );
        }
      }

      _previousStatuses[task.key] = task.status;
    }

    // Clean up removed/cleared tasks and dismiss any terminal notification shown.
    final removedKeys = _previousStatuses.keys
        .where((k) => !currentKeys.contains(k))
        .toList(growable: false);
    for (final k in removedKeys) {
      _previousStatuses.remove(k);
      _terminalNotifiedKeys.remove(k);
      final nid = _activeTerminalIds.remove(k);
      if (nid != null) {
        ops.add(() => client.cancel(nid));
      }
    }

    // Aggregate active progress notification.
    if (activeTasks.isEmpty) {
      if (_hasActiveNotification) {
        _hasActiveNotification = false;
        _lastProgressEmitAt = null;
        _lastProgressPercent = null;
        _lastIndeterminate = false;
        _lastActiveCount = 0;
        _lastAggregateTitle = null;
        final aggId = aggregateNotificationId;
        ops.add(() => client.cancel(aggId));
      }
    } else {
      final aggregate = _computeAggregateProgress(activeTasks);
      final activeCount = activeTasks.length;
      final title = activeCount == 1
          ? activeTasks.first.title
          : 'Downloading $activeCount items';
      final subtitle = activeCount == 1
          ? (aggregate.indeterminate ? 'Downloading…' : '${aggregate.percent}%')
          : (aggregate.indeterminate
                ? activeTasks.first.title
                : '${activeTasks.first.title} · ${aggregate.percent}%');

      final elapsedOk =
          _lastProgressEmitAt == null ||
          now.difference(_lastProgressEmitAt!) >= throttleInterval;
      final deltaOk =
          !aggregate.indeterminate &&
          (_lastProgressPercent == null ||
              (aggregate.percent - _lastProgressPercent!).abs() >=
                  minProgressDelta);
      final stateChanged =
          !_hasActiveNotification ||
          activeCount != _lastActiveCount ||
          aggregate.indeterminate != _lastIndeterminate ||
          title != _lastAggregateTitle;

      if (stateChanged || elapsedOk || deltaOk) {
        _hasActiveNotification = true;
        _lastProgressEmitAt = now;
        _lastProgressPercent = aggregate.indeterminate
            ? null
            : aggregate.percent;
        _lastIndeterminate = aggregate.indeterminate;
        _lastActiveCount = activeCount;
        _lastAggregateTitle = title;
        final aggId = aggregateNotificationId;
        final pct = aggregate.percent;
        final indet = aggregate.indeterminate;
        ops.add(
          () => client.showProgress(
            id: aggId,
            title: title,
            subtitle: subtitle,
            progress: pct,
            indeterminate: indet,
            activeCount: activeCount,
          ),
        );
      }
    }

    for (final op in ops) {
      if (_disposed) break;
      await op();
    }
  }

  ({int percent, bool indeterminate}) _computeAggregateProgress(
    List<DownloadNotifySnapshot> activeTasks,
  ) {
    var totalBytes = 0;
    var doneBytes = 0;
    var allHaveBytes = true;
    var hasUnknownTask = false;
    final perTaskPercents = <int>[];

    for (final t in activeTasks) {
      if (t.bytesTotal > 0) {
        final clampedDone = t.bytesDone.clamp(0, t.bytesTotal);
        totalBytes += t.bytesTotal;
        doneBytes += clampedDone;
        perTaskPercents.add(((clampedDone / t.bytesTotal) * 100).round());
      } else {
        allHaveBytes = false;
        if (t.progressPercent != null) {
          perTaskPercents.add(t.progressPercent!.clamp(0, 100));
        } else {
          hasUnknownTask = true;
        }
      }
    }

    if (hasUnknownTask) {
      return (percent: 0, indeterminate: true);
    }
    if (allHaveBytes && totalBytes > 0) {
      final pct = ((doneBytes / totalBytes) * 100).round().clamp(0, 100);
      return (percent: pct, indeterminate: false);
    }
    if (perTaskPercents.isNotEmpty) {
      final avg =
          (perTaskPercents.reduce((a, b) => a + b) / perTaskPercents.length)
              .round()
              .clamp(0, 100);
      return (percent: avg, indeterminate: false);
    }
    return (percent: 0, indeterminate: true);
  }

  /// Releases coordinator resources and ignores subsequent updates.
  void dispose() {
    _disposed = true;
    _pendingBatches.clear();
  }
}

/// Converts Library, Web Sniffer, and `yt-download` lists into unified snapshots.
List<DownloadNotifySnapshot> buildDownloadNotifySnapshots({
  required List<FiraOfflineDownload> libraryItems,
  required List<WebDownloadTask> webTasks,
  required List<FiraYtDownloadTask> ytTasks,
}) {
  DownloadNotifyStatus mapLibStatus(String status) => switch (status) {
    'queued' => DownloadNotifyStatus.queued,
    'downloading' => DownloadNotifyStatus.active,
    'paused' => DownloadNotifyStatus.paused,
    'completed' => DownloadNotifyStatus.completed,
    'cancelled' => DownloadNotifyStatus.cancelled,
    _ => DownloadNotifyStatus.failed,
  };

  DownloadNotifyStatus mapWebStatus(WebDownloadStatus status) => switch (status) {
    WebDownloadStatus.queued => DownloadNotifyStatus.queued,
    WebDownloadStatus.downloading => DownloadNotifyStatus.active,
    WebDownloadStatus.paused => DownloadNotifyStatus.paused,
    WebDownloadStatus.completed => DownloadNotifyStatus.completed,
    WebDownloadStatus.cancelled => DownloadNotifyStatus.cancelled,
    WebDownloadStatus.failed => DownloadNotifyStatus.failed,
  };

  DownloadNotifyStatus mapYtStatus(String status) => switch (status) {
    'queued' => DownloadNotifyStatus.queued,
    'probing' || 'downloading' || 'merging' => DownloadNotifyStatus.active,
    'completed' => DownloadNotifyStatus.completed,
    'cancelled' => DownloadNotifyStatus.cancelled,
    _ => DownloadNotifyStatus.failed,
  };

  return <DownloadNotifySnapshot>[
    for (final d in libraryItems)
      DownloadNotifySnapshot(
        key: 'lib:${d.itemId}',
        title: d.title,
        status: mapLibStatus(d.status),
        bytesDone: d.bytesDone,
        bytesTotal: d.bytesTotal,
        error: d.error,
      ),
    for (final w in webTasks)
      DownloadNotifySnapshot(
        key: 'web:${w.id}',
        title: w.title,
        status: mapWebStatus(w.status),
        bytesDone: w.bytesReceived,
        bytesTotal: w.totalBytes,
        error: w.errorMessage,
      ),
    for (final y in ytTasks)
      DownloadNotifySnapshot(
        key: 'yt:${y.id}',
        title: y.title,
        status: mapYtStatus(y.status),
        bytesDone: y.bytesDone,
        bytesTotal: y.bytesTotal,
        progressPercent: y.progress > 0
            ? (y.progress * 100).round().clamp(0, 100)
            : null,
        error: y.error,
      ),
  ];
}

/// Injectable platform client provider (overrideable in tests).
final downloadNotificationClientProvider = Provider<DownloadNotificationClient>(
  (_) => const MethodChannelDownloadNotificationClient(),
);

/// Watches Library, Web Sniffer, and optional `yt-download` tasks when running
/// on Android and dispatches throttled OS download notifications.
final downloadNotificationBridgeProvider =
    Provider<DownloadNotificationCoordinator>((ref) {
      final client = ref.watch(downloadNotificationClientProvider);
      final coordinator = DownloadNotificationCoordinator(client: client);
      Timer? pollTimer;

      if (!client.isSupported) {
        ref.onDispose(coordinator.dispose);
        return coordinator;
      }

      List<FiraOfflineDownload> libItems = const [];
      List<WebDownloadTask> webTasks = const [];
      List<FiraYtDownloadTask> ytTasks = const [];

      void syncPollTimer() {
        final bindingName = WidgetsBinding.instance.runtimeType.toString();
        if (bindingName.contains('Test')) return;
        final needsPoll =
            libItems.any((d) => d.isActive) || ytTasks.any((t) => t.isActive);
        if (needsPoll && pollTimer == null) {
          pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
            if (!ref.mounted) return;
            if (libItems.any((d) => d.isActive)) {
              ref.invalidate(offlineDownloadsProvider);
            }
            if (ref.read(officialYtDownloadPluginProvider) &&
                !ref.read(communityAppStoreChannelProvider) &&
                ytTasks.any((t) => t.isActive)) {
              ref.invalidate(ytDownloadTasksProvider);
            }
          });
        } else if (!needsPoll && pollTimer != null) {
          pollTimer?.cancel();
          pollTimer = null;
        }
      }

      void push() {
        syncPollTimer();
        unawaited(
          coordinator.sync(
            buildDownloadNotifySnapshots(
              libraryItems: libItems,
              webTasks: webTasks,
              ytTasks: ytTasks,
            ),
          ),
        );
      }

      ref.listen<AsyncValue<List<FiraOfflineDownload>>>(
        offlineDownloadsProvider,
        (_, next) {
          if (next.hasValue) {
            libItems = next.value!;
            push();
          }
        },
        fireImmediately: true,
      );

      ref.listen<List<WebDownloadTask>>(
        offlineWebDownloadManagerProvider,
        (_, next) {
          webTasks = next;
          push();
        },
        fireImmediately: true,
      );

      ProviderSubscription<AsyncValue<List<FiraYtDownloadTask>>>? ytSub;

      void syncYtSubscription() {
        final enabled =
            ref.read(officialYtDownloadPluginProvider) &&
            !ref.read(communityAppStoreChannelProvider);
        if (enabled && ytSub == null) {
          ytSub = ref.listen<AsyncValue<List<FiraYtDownloadTask>>>(
            ytDownloadTasksProvider,
            (_, next) {
              if (next.hasValue) {
                ytTasks = next.value!;
                push();
              }
            },
            fireImmediately: true,
          );
        } else if (!enabled && ytSub != null) {
          ytSub?.close();
          ytSub = null;
          if (ytTasks.isNotEmpty) {
            ytTasks = const [];
          }
          push();
        }
      }

      ref.listen<bool>(
        officialYtDownloadPluginProvider,
        (_, _) => syncYtSubscription(),
      );
      ref.listen<bool>(
        communityAppStoreChannelProvider,
        (_, _) => syncYtSubscription(),
      );
      syncYtSubscription();

      ref.onDispose(() {
        ytSub?.close();
        ytSub = null;
        pollTimer?.cancel();
        pollTimer = null;
        coordinator.dispose();
      });

      return coordinator;
    });
