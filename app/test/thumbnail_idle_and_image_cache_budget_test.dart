import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fira_player/src/features/player/device_memory_profile.dart';
import 'package:fira_player/src/features/player/live_thumbnail_preview.dart';
import 'package:fira_player/src/platform/memory_budget.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

class _ControllableThumbExtractor implements IdleReleasableThumbnailExtractor {
  int openCount = 0;
  int releaseCount = 0;
  int disposeCount = 0;
  bool workerOpen = false;
  final List<String> events = [];
  final List<Duration> extractedPositions = [];

  Completer<void>? releaseGate;
  Completer<void>? releaseStarted;

  @override
  Future<void> ensureOpened(
    String uri, {
    Map<String, String>? httpHeaders,
  }) async {
    if (workerOpen) return;
    workerOpen = true;
    openCount++;
    events.add('open:$openCount');
  }

  @override
  Future<Uint8List?> extractFrame(Duration position) async {
    if (!workerOpen) return null;
    extractedPositions.add(position);
    events.add('extract:${position.inSeconds}');
    return Uint8List.fromList([0x42, 0x4D, position.inSeconds & 0xFF, 0x01]);
  }

  @override
  Future<void> releaseWorker() async {
    releaseCount++;
    final seq = releaseCount;
    events.add('release:start:$seq');
    if (releaseStarted != null && !releaseStarted!.isCompleted) {
      releaseStarted!.complete();
    }
    final gate = releaseGate;
    if (gate != null) {
      await gate.future;
    }
    workerOpen = false;
    events.add('release:end:$seq');
  }

  @override
  Future<void> dispose() async {
    workerOpen = false;
    disposeCount++;
    events.add('dispose:$disposeCount');
  }
}

class _NonReleasableThumbExtractor implements LiveThumbnailFrameExtractor {
  int openCount = 0;
  int disposeCount = 0;
  bool disposed = false;

  @override
  Future<void> ensureOpened(
    String uri, {
    Map<String, String>? httpHeaders,
  }) async {
    if (disposed) throw StateError('already disposed');
    openCount++;
  }

  @override
  Future<Uint8List?> extractFrame(Duration position) async {
    if (disposed) throw StateError('already disposed');
    return Uint8List.fromList([0x42, 0x4D, position.inSeconds & 0xFF, 0x02]);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    disposeCount++;
  }
}

class _ThrowingOnceThumbExtractor implements IdleReleasableThumbnailExtractor {
  bool throwOnOpen = false;
  bool throwOnExtract = false;

  @override
  Future<void> ensureOpened(
    String uri, {
    Map<String, String>? httpHeaders,
  }) async {
    if (throwOnOpen) {
      throwOnOpen = false;
      throw StateError('transient open failure');
    }
  }

  @override
  Future<Uint8List?> extractFrame(Duration position) async {
    if (throwOnExtract) {
      throwOnExtract = false;
      throw StateError('transient extract failure');
    }
    return Uint8List.fromList([0x42, 0x4D, position.inSeconds & 0xFF, 0x03]);
  }

  @override
  Future<void> releaseWorker() async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  group('Desktop ImageCache budget & playback trim', () {
    test(
      'desktop ImageCache stays capped at 44 MiB / 180 entries after applyImageCacheBudget',
      () {
        final cache = ImageCache();
        FiraMemoryBudget.configureImageCache(
          cache: cache,
          isDesktopOverride: true,
        );
        expect(cache.maximumSizeBytes, 44 << 20);
        expect(cache.maximumSize, 180);

        final applied = FiraDeviceProfileClient.applyImageCacheBudget(
          FiraDeviceProfile.fallback(isAndroid: false),
          imageCacheOverride: cache,
        );
        expect(applied.tier, FiraDeviceMemoryTier.highRam);
        expect(applied.imageCacheMaxBytes, 44 << 20);
        expect(applied.imageCacheMaxEntries, 180);
        expect(cache.maximumSizeBytes, 44 << 20);
        expect(cache.maximumSize, 180);
      },
    );

    test('FiraMemoryBudget.trimForVideoPlayback clears cached and live images', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final cache = ImageCache();
      // Encode a real 2x2 BMP and load it into the ImageCache so we verify actual eviction.
      final bmp = encodeBgraToBmp24(
        bgraBytes: Uint8List(2 * 2 * 4),
        width: 2,
        height: 2,
        stride: 8,
      )!;
      final provider = MemoryImage(bmp);
      final key = await provider.obtainKey(ImageConfiguration.empty);
      final loaded = Completer<void>();
      final stream = cache.putIfAbsent(
        key,
        () => provider.loadImage(
          key,
          PaintingBinding.instance.instantiateImageCodecWithSize,
        ),
      )!;
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (info, _) {
          info.dispose();
          if (!loaded.isCompleted) loaded.complete();
        },
        onError: (err, st) {
          if (!loaded.isCompleted) loaded.completeError(err, st);
        },
      );
      stream.addListener(listener);
      await loaded.future;
      stream.removeListener(listener);

      expect(cache.currentSize, greaterThan(0));
      expect(cache.currentSizeBytes, greaterThan(0));

      FiraMemoryBudget.trimForVideoPlayback(cache: cache);
      expect(cache.currentSize, 0);
      expect(cache.currentSizeBytes, 0);
      expect(cache.liveImageCount, 0);
    });

    test('main.dart guards applyImageCacheBudget to Android and VideoPlayerPage trims on initState', () {
      final dartMain = File('lib/main.dart').readAsStringSync();
      expect(dartMain, contains('if (profile.isAndroid)'));
      expect(
        dartMain,
        contains('FiraDeviceProfileClient.applyImageCacheBudget(profile)'),
      );

      final playerPage = File(
        'lib/src/features/player/video_player_page.dart',
      ).readAsStringSync();
      expect(playerPage, contains('FiraMemoryBudget.trimForVideoPlayback();'));
    });
  });

  group('LiveThumbnailPreviewController idle teardown & lower RAM options', () {
    test('worker options use 1 decode thread, zero back-buffer, and tighter default LRU', () {
      final localOpts = buildMpvThumbnailWorkerOptions(isNetwork: false);
      expect(localOpts['hwdec'], 'no');
      expect(localOpts['vo'], 'null');
      expect(localOpts['screenshot-sw'], 'yes');
      expect(localOpts['vd-lavc-threads'], '1');
      expect(localOpts['demuxer-max-back-bytes'], '0');
      expect(localOpts['cache'], 'no');
      expect(localOpts['demuxer-max-bytes'], '256KiB');

      final netOpts = buildMpvThumbnailWorkerOptions(isNetwork: true);
      expect(netOpts['vd-lavc-threads'], '1');
      expect(netOpts['demuxer-max-back-bytes'], '0');
      expect(netOpts['cache'], 'yes');
      expect(netOpts['demuxer-max-bytes'], '4MiB');

      final controller = LiveThumbnailPreviewController(
        uri: 'file:///demo.mkv',
        extractor: _ControllableThumbExtractor(),
      );
      expect(controller.maxCacheEntries, 32);
      expect(controller.idleReleaseTimeout, const Duration(seconds: 20));
    });

    test(
      'auto-releases worker after idleReleaseTimeout, preserves LRU cache, and reopens transparently',
      () async {
        final extractor = _ControllableThumbExtractor();
        final controller = LiveThumbnailPreviewController(
          uri: 'file:///movie.mkv',
          extractor: extractor,
          debounceDuration: Duration.zero,
          idleReleaseTimeout: const Duration(milliseconds: 45),
        );

        // 1. First uncached request opens worker and populates LRU cache.
        final f1 = await controller.requestFrame(const Duration(seconds: 10));
        expect(f1?.imageBytes, isNotEmpty);
        expect(extractor.openCount, 1);
        expect(extractor.releaseCount, 0);
        expect(controller.isWorkerActive, isTrue);
        expect(controller.cacheLength, 1);

        // 2. After idleReleaseTimeout, worker tears down while LRU stays intact.
        await Future<void>.delayed(const Duration(milliseconds: 90));
        expect(extractor.releaseCount, 1);
        expect(extractor.disposeCount, 0);
        expect(extractor.workerOpen, isFalse);
        expect(controller.isWorkerActive, isFalse);
        expect(controller.cacheLength, 1);

        // 3. Cached bucket returns immediately WITHOUT reopening worker.
        final cached = await controller.requestFrame(
          const Duration(seconds: 10),
        );
        expect(cached?.imageBytes, equals(f1!.imageBytes));
        expect(extractor.openCount, 1);
        expect(controller.isWorkerActive, isFalse);

        // 4. Uncached bucket transparently reopens worker and extracts frame.
        final f2 = await controller.requestFrame(const Duration(seconds: 30));
        expect(f2?.imageBytes, isNotEmpty);
        expect(extractor.openCount, 2);
        expect(controller.isWorkerActive, isTrue);
        expect(controller.cacheLength, 2);

        // 5. Idle teardown fires again cleanly after second burst.
        await Future<void>.delayed(const Duration(milliseconds: 90));
        expect(extractor.releaseCount, 2);
        expect(controller.isWorkerActive, isFalse);
        expect(controller.cacheLength, 2);

        // 6. Permanent dispose clears cache and disposes extractor cleanly.
        await controller.dispose();
        expect(controller.isDisposed, isTrue);
        expect(controller.cacheLength, 0);
        expect(extractor.disposeCount, 1);
        expect(
          await controller.requestFrame(const Duration(seconds: 50)),
          isNull,
        );
      },
    );

    test(
      'awaits in-progress idle teardown before reopening on concurrent extractFrame',
      () async {
        final extractor = _ControllableThumbExtractor();
        final controller = LiveThumbnailPreviewController(
          uri: 'file:///movie.mkv',
          extractor: extractor,
          debounceDuration: Duration.zero,
          idleReleaseTimeout: const Duration(milliseconds: 30),
        );

        await controller.requestFrame(const Duration(seconds: 10));
        expect(extractor.openCount, 1);

        // Pause the upcoming idle teardown mid-flight.
        extractor.releaseStarted = Completer<void>();
        extractor.releaseGate = Completer<void>();

        await extractor.releaseStarted!.future.timeout(
          const Duration(seconds: 2),
        );
        expect(extractor.releaseCount, 1);

        // Issue a new uncached frame request WHILE teardown is still in progress.
        final pendingFrame = controller.requestFrame(
          const Duration(seconds: 40),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        // Must NOT reopen before releaseWorker() finishes!
        expect(extractor.openCount, 1);

        // Complete teardown -> controller must now reopen cleanly and extract 40s.
        extractor.releaseGate!.complete();
        final frame = await pendingFrame;
        expect(frame?.imageBytes, isNotEmpty);
        expect(extractor.openCount, 2);
        expect(extractor.events, [
          'open:1',
          'extract:10',
          'release:start:1',
          'release:end:1',
          'open:2',
          'extract:40',
        ]);

        await controller.dispose();
        expect(extractor.disposeCount, 1);
      },
    );

    test(
      'supersedes stale scrub and handles dispose safely while idle teardown is in flight',
      () async {
        final extractor = _ControllableThumbExtractor();
        final controller = LiveThumbnailPreviewController(
          uri: 'file:///movie.mkv',
          extractor: extractor,
          debounceDuration: Duration.zero,
          idleReleaseTimeout: const Duration(milliseconds: 30),
        );

        await controller.requestFrame(const Duration(seconds: 10));

        // 1. Rapid scrub B -> C during paused idle teardown only extracts C.
        extractor.releaseStarted = Completer<void>();
        extractor.releaseGate = Completer<void>();
        await extractor.releaseStarted!.future.timeout(
          const Duration(seconds: 2),
        );

        final reqB = controller.requestFrame(const Duration(seconds: 40));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final reqC = controller.requestFrame(const Duration(seconds: 60));
        await Future<void>.delayed(const Duration(milliseconds: 10));

        extractor.releaseGate!.complete();
        expect(await reqB, isNull);
        final resC = await reqC;
        expect(resC?.imageBytes, isNotEmpty);
        expect(extractor.extractedPositions, [
          const Duration(seconds: 10),
          const Duration(seconds: 60),
        ]);

        // 2. dispose() while next idle teardown is in progress cancels pending request without reopening.
        extractor.releaseStarted = Completer<void>();
        extractor.releaseGate = Completer<void>();
        await extractor.releaseStarted!.future.timeout(
          const Duration(seconds: 2),
        );

        final reqAfterTeardown = controller.requestFrame(
          const Duration(seconds: 80),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        final disposeFuture = controller.dispose();
        extractor.releaseGate!.complete();

        await disposeFuture;
        expect(await reqAfterTeardown, isNull);
        expect(extractor.openCount, 2);
        expect(extractor.disposeCount, 1);
        expect(controller.isDisposed, isTrue);
      },
    );

    test('cached scrub while worker is active defers idle release', () async {
      final extractor = _ControllableThumbExtractor();
      final controller = LiveThumbnailPreviewController(
        uri: 'file:///movie.mkv',
        extractor: extractor,
        debounceDuration: Duration.zero,
        idleReleaseTimeout: const Duration(milliseconds: 80),
      );

      await controller.requestFrame(const Duration(seconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 45));
      // Active cached scrub resets the 80ms timer.
      final hit = await controller.requestFrame(const Duration(seconds: 10));
      expect(hit?.imageBytes, isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(extractor.releaseCount, 0);
      expect(controller.isWorkerActive, isTrue);

      // Once truly idle past 80ms, worker releases cleanly.
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(extractor.releaseCount, 1);
      expect(controller.isWorkerActive, isFalse);

      await controller.dispose();
    });

    test('MpvLiveThumbnailExtractor releaseWorker and dispose are safe and idempotent', () async {
      final extractor = MpvLiveThumbnailExtractor(libmpvPath: null);
      await extractor.ensureOpened('https://example.com/video.mp4');
      expect(extractor.isWorkerRunning, isFalse);
      await extractor.releaseWorker();
      await extractor.releaseWorker();
      // Remains reopenable after releaseWorker().
      await extractor.ensureOpened('https://example.com/video.mp4');
      expect(extractor.isWorkerRunning, isFalse);
      await extractor.dispose();
      await extractor.dispose();
      expect(await extractor.extractFrame(const Duration(seconds: 5)), isNull);
    });

    test(
      'non-IdleReleasableThumbnailExtractor is never disposed on idle and disposes once on controller.dispose',
      () async {
        final extractor = _NonReleasableThumbExtractor();
        final controller = LiveThumbnailPreviewController(
          uri: 'file:///movie.mkv',
          extractor: extractor,
          debounceDuration: Duration.zero,
          idleReleaseTimeout: const Duration(milliseconds: 25),
        );

        final f1 = await controller.requestFrame(const Duration(seconds: 10));
        expect(f1?.imageBytes, isNotEmpty);

        // Wait past idleReleaseTimeout and call releaseWorker() explicitly.
        await Future<void>.delayed(const Duration(milliseconds: 60));
        await controller.releaseWorker();
        expect(extractor.disposeCount, 0);
        expect(extractor.disposed, isFalse);

        // Subsequent uncached request still succeeds without hitting disposed state.
        final f2 = await controller.requestFrame(const Duration(seconds: 30));
        expect(f2?.imageBytes, isNotEmpty);

        await controller.dispose();
        expect(extractor.disposeCount, 1);
      },
    );

    test(
      'extractor exceptions in ensureOpened or extractFrame complete with null without hanging queue',
      () async {
        final extractor = _ThrowingOnceThumbExtractor()..throwOnOpen = true;
        final controller = LiveThumbnailPreviewController(
          uri: 'file:///movie.mkv',
          extractor: extractor,
          debounceDuration: Duration.zero,
          idleReleaseTimeout: const Duration(seconds: 20),
        );

        // 1. ensureOpened throws -> resolves cleanly to null (no hang / uncaught error).
        final failedOpen = await controller.requestFrame(
          const Duration(seconds: 10),
        );
        expect(failedOpen, isNull);

        // 2. extractFrame throws -> resolves cleanly to null.
        extractor.throwOnExtract = true;
        final failedExtract = await controller.requestFrame(
          const Duration(seconds: 20),
        );
        expect(failedExtract, isNull);

        // 3. Subsequent request succeeds normally.
        final ok = await controller.requestFrame(const Duration(seconds: 30));
        expect(ok?.imageBytes, isNotEmpty);

        await controller.dispose();
      },
    );
  });
}
