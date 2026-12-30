// SPDX-License-Identifier: MPL-2.0
// Android Tier 2 HDR10 `libmpv` underlay `SurfaceView` controller.
//
// Bridges `dev.fira.player/mpv_hdr_surface` & `dev.fira.player/mpv_hdr_surface_events`
// to drive `libmpv` `vo=gpu-next` + `gpu-api=vulkan` + `target-colorspace-hint=yes`
// directly onto a `COLOR_MODE_HDR` `SurfaceView` composited beneath Flutter's
// transparent UI overlay — without creating a `media_kit_video` `VideoController`
// (`SurfaceTextureEntry`), preventing `VideoOutput.java` from clobbering `wid`.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:flutter/services.dart'
    show EventChannel, MethodChannel, MissingPluginException;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:media_kit/media_kit.dart';

import 'player_video_dsp.dart';

/// Snapshot of the native Android `SurfaceView` backing Tier 2 `libmpv` HDR10.
@immutable
class AndroidMpvHdrSurfaceState {
  const AndroidMpvHdrSurfaceState({
    this.attached = false,
    this.wid = 0,
    this.width = 0,
    this.height = 0,
    this.hdrColorModeActive = false,
  });

  factory AndroidMpvHdrSurfaceState.fromMap(Map<dynamic, dynamic> raw) {
    return AndroidMpvHdrSurfaceState(
      attached: raw['attached'] == true,
      wid: (raw['wid'] as num?)?.toInt() ?? 0,
      width: (raw['width'] as num?)?.toInt() ?? 0,
      height: (raw['height'] as num?)?.toInt() ?? 0,
      hdrColorModeActive: raw['hdrColorModeActive'] == true,
    );
  }

  final bool attached;
  final int wid;
  final int width;
  final int height;
  final bool hdrColorModeActive;

  bool get hasValidSurface => attached && wid != 0 && width > 0 && height > 0;
}

/// Manages lifecycle, exact `libmpv` property ordering, and `vo=gpu-next`
/// verification/fallback for Android Tier 2 HDR10 (`SurfaceView` + Vulkan).
class AndroidMpvHdrSurfaceController {
  AndroidMpvHdrSurfaceController({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    this._isAndroidOverride,
    this.setPropertyOverride,
    this.getPropertyOverride,
    this.surfaceReadyTimeout = const Duration(milliseconds: 1500),
    this.voVerifyTimeout = const Duration(milliseconds: 1200),
    this.voVerifyPollInterval = const Duration(milliseconds: 60),
    this.onSurfaceLostFallback,
    this.isInPipMode,
  }) : _methodChannel = methodChannel ?? defaultMethodChannel,
       _eventChannel = eventChannel ?? defaultEventChannel;

  static const MethodChannel defaultMethodChannel = MethodChannel(
    'dev.fira.player/mpv_hdr_surface',
  );
  static const EventChannel defaultEventChannel = EventChannel(
    'dev.fira.player/mpv_hdr_surface_events',
  );

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final bool? _isAndroidOverride;
  final MpvPropertySetter? setPropertyOverride;
  final MpvPropertyGetter? getPropertyOverride;
  final Duration surfaceReadyTimeout;
  final Duration voVerifyTimeout;
  final Duration voVerifyPollInterval;
  final void Function(String reason)? onSurfaceLostFallback;
  final bool Function()? isInPipMode;

  AndroidMpvHdrSurfaceState _state = const AndroidMpvHdrSurfaceState();
  Player? _boundPlayer;
  StreamSubscription<dynamic>? _eventSub;
  Completer<AndroidMpvHdrSurfaceState>? _surfaceReadyCompleter;
  bool _disposed = false;
  bool _lifecycleSuspended = false;
  int _attachGeneration = 0;
  int _appliedWid = 0;
  int _appliedWidth = 0;
  int _appliedHeight = 0;
  Future<void> _opQueue = Future<void>.value();

  AndroidMpvHdrSurfaceState get state => _state;
  bool get isAttached => _state.attached && !_disposed;
  bool get isDisposed => _disposed;
  bool get _isAndroid => _isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  Future<T> _enqueueOp<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _opQueue = _opQueue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Exact ordered `(key, value)` sequence required by Android `libmpv` when
  /// binding `vo=gpu-next` + Vulkan onto a native `SurfaceView` `GlobalRef` `wid`.
  static List<MapEntry<String, String>> buildAndroidHdr10MpvPropertyOrder({
    required int wid,
    required int width,
    required int height,
  }) => <MapEntry<String, String>>[
    const MapEntry('vo', 'null'),
    MapEntry('android-surface-size', '${width}x$height'),
    MapEntry('wid', wid.toString()),
    const MapEntry('gpu-api', 'vulkan'),
    const MapEntry('hwdec', 'no'),
    const MapEntry('vd-lavc-threads', '0'),
    const MapEntry('target-colorspace-hint', 'yes'),
    const MapEntry('vid', 'auto'),
    const MapEntry('force-window', 'yes'),
    const MapEntry('vo', 'gpu-next'),
  ];

  Future<bool> _setProp(Player? player, String key, String value) async {
    final setter = setPropertyOverride;
    if (setter != null) {
      try {
        await setter(key, value);
        return true;
      } catch (_) {
        return false;
      }
    }
    final platform = player?.platform;
    if (platform is! NativePlayer) return false;
    try {
      await platform.setProperty(key, value);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _getProp(Player? player, String key) async {
    final getter = getPropertyOverride;
    if (getter != null) {
      try {
        return (await getter(key))?.trim();
      } catch (_) {
        return null;
      }
    }
    final platform = player?.platform;
    if (platform is! NativePlayer) return null;
    try {
      return (await platform.getProperty(key)).trim();
    } catch (_) {
      return null;
    }
  }

  void _ensureEventSubscription() {
    if (_eventSub != null) return;
    try {
      _eventSub = _eventChannel.receiveBroadcastStream().listen(
        (dynamic event) {
          if (event is Map) {
            unawaited(_handleSurfaceEvent(event));
          }
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  Future<void> _handleSurfaceEvent(Map<dynamic, dynamic> raw) async {
    if (_disposed) return;
    final type = raw['type']?.toString() ?? '';
    switch (type) {
      case 'surfaceReady':
        final wid = (raw['wid'] as num?)?.toInt() ?? 0;
        final width = (raw['width'] as num?)?.toInt() ?? 0;
        final height = (raw['height'] as num?)?.toInt() ?? 0;
        if (wid == 0 || width <= 0 || height <= 0) return;
        _state = AndroidMpvHdrSurfaceState(
          attached: true,
          wid: wid,
          width: width,
          height: height,
          hdrColorModeActive: _state.hdrColorModeActive,
        );
        final waiter = _surfaceReadyCompleter;
        if (waiter != null && !waiter.isCompleted) {
          waiter.complete(_state);
        } else if (_boundPlayer != null && !_lifecycleSuspended) {
          final player = _boundPlayer!;
          final gen = _attachGeneration;
          await _enqueueOp(() => _applyLatestStateLocked(player, gen));
        }
        return;
      case 'surfaceChanged':
        final width = (raw['width'] as num?)?.toInt() ?? 0;
        final height = (raw['height'] as num?)?.toInt() ?? 0;
        final wid = (raw['wid'] as num?)?.toInt() ?? _state.wid;
        if (width <= 0 || height <= 0) return;
        _state = AndroidMpvHdrSurfaceState(
          attached: true,
          wid: wid,
          width: width,
          height: height,
          hdrColorModeActive: _state.hdrColorModeActive,
        );
        final player = _boundPlayer;
        if (player == null || _lifecycleSuspended) return;
        final gen = _attachGeneration;
        await _enqueueOp(() => _applySurfaceChangedLocked(player, gen));
        return;
      case 'surfaceDestroyed':
        _state = AndroidMpvHdrSurfaceState(
          attached: _state.attached,
          wid: 0,
          width: _state.width,
          height: _state.height,
          hdrColorModeActive: _state.hdrColorModeActive,
        );
        final player = _boundPlayer;
        await _enqueueOp(() => _releaseMpvSurfaceLocked(player));
        return;
    }
  }

  Future<void> _releaseMpvSurfaceLocked(Player? player) async {
    _appliedWid = 0;
    _appliedWidth = 0;
    _appliedHeight = 0;
    if (player == null && setPropertyOverride == null) return;
    await _setProp(player, 'vo', 'null');
    await _setProp(player, 'wid', '0');
  }

  Future<void> _applySurfaceChangedLocked(Player player, int expectedGen) async {
    if (_disposed ||
        _lifecycleSuspended ||
        expectedGen != _attachGeneration ||
        !identical(_boundPlayer, player)) {
      return;
    }
    final latest = _state;
    if (!latest.hasValidSurface) return;
    if (latest.wid != 0 && latest.wid != _appliedWid) {
      await _applyLatestStateLocked(player, expectedGen);
      return;
    }
    if (latest.width != _appliedWidth || latest.height != _appliedHeight) {
      final ok = await _setProp(
        player,
        'android-surface-size',
        '${latest.width}x${latest.height}',
      );
      if (ok &&
          !_disposed &&
          !_lifecycleSuspended &&
          expectedGen == _attachGeneration &&
          _state.wid == latest.wid) {
        _appliedWidth = latest.width;
        _appliedHeight = latest.height;
      }
    }
  }

  Future<bool> _applyLatestStateLocked(
    Player player,
    int expectedGen,
  ) async {
    final target = _state;
    if (!target.hasValidSurface ||
        _disposed ||
        _lifecycleSuspended ||
        expectedGen != _attachGeneration ||
        !identical(_boundPlayer, player)) {
      return false;
    }
    if (_appliedWid == target.wid &&
        _appliedWidth == target.width &&
        _appliedHeight == target.height) {
      return true;
    }
    try {
      final sequence = buildAndroidHdr10MpvPropertyOrder(
        wid: target.wid,
        width: target.width,
        height: target.height,
      );
      var ok = true;
      for (final entry in sequence) {
        if (_disposed ||
            _lifecycleSuspended ||
            expectedGen != _attachGeneration ||
            _state.wid != target.wid) {
          ok = false;
          break;
        }
        final applied = await _setProp(player, entry.key, entry.value);
        if (!applied && (entry.key == 'wid' || entry.key == 'vo')) {
          ok = false;
        }
      }
      if (ok &&
          !_disposed &&
          !_lifecycleSuspended &&
          expectedGen == _attachGeneration &&
          _state.wid == target.wid) {
        _appliedWid = target.wid;
        _appliedWidth = target.width;
        _appliedHeight = target.height;
        // If dimensions changed mid-apply for the same wid, sync the latest size.
        final postState = _state;
        if (postState.width > 0 &&
            postState.height > 0 &&
            (postState.width != target.width ||
                postState.height != target.height)) {
          final resized = await _setProp(
            player,
            'android-surface-size',
            '${postState.width}x${postState.height}',
          );
          if (resized &&
              !_disposed &&
              expectedGen == _attachGeneration &&
              _state.wid == target.wid) {
            _appliedWidth = postState.width;
            _appliedHeight = postState.height;
          }
        }
      }
      final platform = player.platform;
      if (ok &&
          platform != null &&
          !platform.videoControllerCompleter.isCompleted) {
        platform.videoControllerCompleter.complete();
      }
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// Attaches the native HDR `SurfaceView` underlay, waits for a valid surface
  /// handle (`wid`, `width`, `height`), and configures `libmpv` in exact order.
  ///
  /// Does NOT create a `media_kit_video` `VideoController`.
  Future<bool> attachAndConfigureMpv(Player player) async {
    if (_disposed || !_isAndroid) return false;
    final gen = ++_attachGeneration;
    _boundPlayer = player;
    _lifecycleSuspended = false;
    _ensureEventSubscription();
    final readyCompleter = Completer<AndroidMpvHdrSurfaceState>();
    _surfaceReadyCompleter = readyCompleter;

    try {
      final raw = await _methodChannel.invokeMapMethod<String, dynamic>(
        'attach',
      );
      if (_disposed ||
          gen != _attachGeneration ||
          raw == null ||
          raw['attached'] != true) {
        if (identical(_surfaceReadyCompleter, readyCompleter)) {
          _surfaceReadyCompleter = null;
        }
        return false;
      }
      final immediate = AndroidMpvHdrSurfaceState.fromMap(raw);
      // Do not overwrite a valid surfaceReady event that arrived before the
      // attach MethodChannel reply resolved.
      if (immediate.hasValidSurface || !readyCompleter.isCompleted) {
        _state = immediate;
      } else if (!_state.attached) {
        _state = AndroidMpvHdrSurfaceState(
          attached: true,
          wid: _state.wid,
          width: _state.width,
          height: _state.height,
          hdrColorModeActive: immediate.hdrColorModeActive,
        );
      }
      AndroidMpvHdrSurfaceState ready = immediate;
      if (!immediate.hasValidSurface) {
        try {
          ready = readyCompleter.isCompleted
              ? await readyCompleter.future
              : await readyCompleter.future.timeout(surfaceReadyTimeout);
        } on TimeoutException {
          if (identical(_surfaceReadyCompleter, readyCompleter)) {
            _surfaceReadyCompleter = null;
          }
          await detach();
          return false;
        }
      }
      if (identical(_surfaceReadyCompleter, readyCompleter)) {
        _surfaceReadyCompleter = null;
      }
      if (_disposed || gen != _attachGeneration || !ready.hasValidSurface) {
        await detach();
        return false;
      }
      if (!_state.hasValidSurface) {
        _state = ready;
      }
      final applied = await _enqueueOp(() => _applyLatestStateLocked(player, gen));
      if (!applied || _disposed || gen != _attachGeneration) {
        await detach();
        return false;
      }
      return true;
    } on MissingPluginException {
      if (identical(_surfaceReadyCompleter, readyCompleter)) {
        _surfaceReadyCompleter = null;
      }
      return false;
    } catch (_) {
      if (identical(_surfaceReadyCompleter, readyCompleter)) {
        _surfaceReadyCompleter = null;
      }
      await detach();
      return false;
    }
  }

  /// Verifies that `libmpv` actually activated `vo=gpu-next` on Vulkan after
  /// playback starts. On failure/timeout, completes [detach] first (so
  /// [isAttached] is already `false`) and then invokes [onSurfaceLostFallback]
  /// so the caller can fall back to `FiraActivePlaybackKernel.libmpvTexture`.
  Future<bool> verifyGpuNextActive(
    Player player, {
    Duration? timeout,
    Duration? pollInterval,
  }) async {
    if (_disposed || !isAttached) return false;
    final limit = timeout ?? voVerifyTimeout;
    final step = pollInterval ?? voVerifyPollInterval;
    final deadline = DateTime.now().add(limit);
    while (!_disposed && isAttached) {
      final vo = (await _getProp(player, 'current-vo'))?.toLowerCase() ?? '';
      if (vo == 'gpu-next') {
        return true;
      }
      if (DateTime.now().isAfter(deadline)) break;
      await Future<void>.delayed(step);
    }
    if (!_disposed && isAttached) {
      await detach();
      onSurfaceLostFallback?.call('vo=gpu-next failed to initialize on Vulkan');
    }
    return false;
  }

  /// Handles Android lifecycle transitions so Vulkan surface loss never races
  /// with `libmpv` rendering, while keeping PiP and multi-window video alive.
  Future<void> handleAppLifecycleState(
    AppLifecycleState lifecycle, {
    bool isInPipMode = false,
  }) async {
    if (_disposed || !isAttached) return;
    // Never tear down on `inactive` (notification shade / split-screen focus /
    // PiP transition): SurfaceView remains alive until `surfaceDestroyed`.
    if (lifecycle == AppLifecycleState.inactive) return;
    if (lifecycle == AppLifecycleState.paused) {
      if (isInPipMode || (this.isInPipMode?.call() ?? false)) {
        return;
      }
      _lifecycleSuspended = true;
      final player = _boundPlayer;
      await _enqueueOp(() => _releaseMpvSurfaceLocked(player));
      return;
    }
    if (lifecycle == AppLifecycleState.resumed && _lifecycleSuspended) {
      final gen = _attachGeneration;
      _lifecycleSuspended = false;
      await setHdrColorMode(true);
      if (_disposed || !isAttached || gen != _attachGeneration) return;
      final latest = await getState();
      if (_disposed || !isAttached || gen != _attachGeneration) return;
      if (latest != null) _state = latest;
      final player = _boundPlayer;
      if (player != null &&
          _state.hasValidSurface &&
          !_disposed &&
          isAttached &&
          gen == _attachGeneration) {
        await _enqueueOp(() => _applyLatestStateLocked(player, gen));
      }
    }
  }

  /// Enables or disables `ActivityInfo.COLOR_MODE_HDR` on the host window.
  Future<bool> setHdrColorMode(bool enabled) async {
    if (_disposed || !_isAndroid) return false;
    try {
      final ok = await _methodChannel.invokeMethod<bool>('setHdrColorMode', {
        'enabled': enabled,
      });
      if (ok == true) {
        _state = AndroidMpvHdrSurfaceState(
          attached: _state.attached,
          wid: _state.wid,
          width: _state.width,
          height: _state.height,
          hdrColorModeActive: enabled,
        );
        return true;
      }
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Fetches the current native surface state snapshot.
  Future<AndroidMpvHdrSurfaceState?> getState() async {
    if (_disposed || !_isAndroid) return null;
    try {
      final raw = await _methodChannel.invokeMapMethod<String, dynamic>(
        'getState',
      );
      if (raw == null) return null;
      return AndroidMpvHdrSurfaceState.fromMap(raw);
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Immediately clears `vo=null` and `wid=0`, unsubscribes from events, and
  /// detaches the native HDR `SurfaceView`.
  Future<void> detach() async {
    _attachGeneration++;
    _lifecycleSuspended = false;
    final waiter = _surfaceReadyCompleter;
    _surfaceReadyCompleter = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(const AndroidMpvHdrSurfaceState());
    }
    final sub = _eventSub;
    _eventSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    final player = _boundPlayer;
    _boundPlayer = null;
    final hadSurface = _state.attached || _state.wid != 0;
    _state = const AndroidMpvHdrSurfaceState();
    if (hadSurface || setPropertyOverride != null) {
      await _enqueueOp(() => _releaseMpvSurfaceLocked(player));
    }
    if (hadSurface && _isAndroid) {
      try {
        await _methodChannel.invokeMethod<void>('detach');
      } catch (_) {}
    }
  }

  /// Permanently tears down the controller and native underlay.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _attachGeneration++;
    _lifecycleSuspended = false;
    final waiter = _surfaceReadyCompleter;
    _surfaceReadyCompleter = null;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(const AndroidMpvHdrSurfaceState());
    }
    final sub = _eventSub;
    _eventSub = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    final player = _boundPlayer;
    _boundPlayer = null;
    _state = const AndroidMpvHdrSurfaceState();
    await _enqueueOp(() => _releaseMpvSurfaceLocked(player));
    if (_isAndroid) {
      try {
        await _methodChannel.invokeMethod<void>('dispose');
      } catch (_) {}
    }
  }
}
