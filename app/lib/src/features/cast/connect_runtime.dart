// 局域网遥控运行时：启动 Connect、轮询事件并共享设备/远端状态。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';

/// 本机作为被控端收到的配对请求（需显示 6 位配对码）。
class ConnectIncomingPairing {
  const ConnectIncomingPairing({
    required this.peerId,
    required this.peerName,
    required this.code,
  });

  final String peerId;
  final String peerName;
  final String code;
}

/// 远端（DLNA 接收端或另一台 Fira）请求在主界面直接打开播放的目标。
class ConnectIncomingPlay {
  const ConnectIncomingPlay({required this.target, this.autoPlay = true});

  final FiraPlaybackTarget target;
  final bool autoPlay;
}

/// 远端手机遥控器在非播放页面发送的全局界面导航 / 输入动作（D-Pad / 返回 / 菜单 / 文本）。
class ConnectIncomingUiAction {
  const ConnectIncomingUiAction({
    required this.seq,
    required this.kind,
    this.text,
  });

  final int seq;
  final String kind;
  final String? text;
}

/// Connect 运行时快照。
class ConnectRuntimeState {
  const ConnectRuntimeState({
    this.started = false,
    this.port = 0,
    this.settings = const FiraConnectSettings(
      deviceId: '',
      deviceName: 'Fira Player',
      allowControl: true,
      port: 0,
      started: false,
    ),
    this.devices = const [],
    this.remoteStates = const {},
    this.controllers = const [],
    this.incomingPairing,
    this.incomingPlay,
    this.incomingUiAction,
  });

  final bool started;
  final int port;
  final FiraConnectSettings settings;
  final List<FiraConnectDevice> devices;
  final Map<String, FiraRemoteState> remoteStates;
  final List<String> controllers;
  final ConnectIncomingPairing? incomingPairing;
  final ConnectIncomingPlay? incomingPlay;
  final ConnectIncomingUiAction? incomingUiAction;

  ConnectRuntimeState copyWith({
    bool? started,
    int? port,
    FiraConnectSettings? settings,
    List<FiraConnectDevice>? devices,
    Map<String, FiraRemoteState>? remoteStates,
    List<String>? controllers,
    ConnectIncomingPairing? incomingPairing,
    bool clearIncomingPairing = false,
    ConnectIncomingPlay? incomingPlay,
    bool clearIncomingPlay = false,
    ConnectIncomingUiAction? incomingUiAction,
    bool clearIncomingUiAction = false,
  }) {
    return ConnectRuntimeState(
      started: started ?? this.started,
      port: port ?? this.port,
      settings: settings ?? this.settings,
      devices: devices ?? this.devices,
      remoteStates: remoteStates ?? this.remoteStates,
      controllers: controllers ?? this.controllers,
      incomingPairing: clearIncomingPairing
          ? null
          : (incomingPairing ?? this.incomingPairing),
      incomingPlay: clearIncomingPlay
          ? null
          : (incomingPlay ?? this.incomingPlay),
      incomingUiAction: clearIncomingUiAction
          ? null
          : (incomingUiAction ?? this.incomingUiAction),
    );
  }
}

/// 全局 Connect 运行时控制器。
class ConnectRuntimeNotifier extends Notifier<ConnectRuntimeState> {
  static const Duration activePollInterval = Duration(milliseconds: 900);
  static const List<Duration> idlePollSchedule = <Duration>[
    Duration(milliseconds: 900),
    Duration(seconds: 3),
    Duration(seconds: 8),
    Duration(seconds: 15),
  ];

  Timer? _timer;
  bool _cycleStarted = false;
  bool _polling = false;
  bool _playerActive = false;
  bool _appBackgrounded = false;
  int _idleEmptyPolls = 0;
  Duration _currentPollInterval = activePollInterval;
  int _uiActionSeq = 0;

  @visibleForTesting
  Duration get currentPollInterval => _currentPollInterval;

  bool get _hasActiveRemoteSession =>
      _playerActive ||
      state.incomingPairing != null ||
      state.controllers.isNotEmpty ||
      state.remoteStates.isNotEmpty ||
      state.devices.any((d) => d.paired || d.connected);

  void _scheduleNextPoll({Duration? overrideDelay}) {
    _timer?.cancel();
    _timer = null;
    if (!ref.mounted || !state.started || state.port <= 0 || _appBackgrounded) {
      return;
    }
    final delay = overrideDelay ?? _computeNextPollInterval();
    _currentPollInterval = delay;
    _timer = Timer(delay, () => unawaited(_pollEvents()));
  }

  Duration _computeNextPollInterval() {
    if (_hasActiveRemoteSession) {
      _idleEmptyPolls = 0;
      return activePollInterval;
    }
    final idx = _idleEmptyPolls.clamp(0, idlePollSchedule.length - 1);
    return idlePollSchedule[idx];
  }

  void setPlayerActive(bool active) {
    _playerActive = active;
    if (active) {
      _idleEmptyPolls = 0;
      if (state.started && state.port > 0 && !_appBackgrounded) {
        _scheduleNextPoll(overrideDelay: activePollInterval);
      }
    }
  }

  /// Pauses FFI event polling while the app is hidden/paused to eliminate
  /// background wakeups, and resumes cleanly when foregrounded.
  void setAppBackgrounded(bool backgrounded) {
    if (_appBackgrounded == backgrounded) return;
    _appBackgrounded = backgrounded;
    if (backgrounded) {
      _timer?.cancel();
      _timer = null;
    } else if (state.started && state.port > 0) {
      _idleEmptyPolls = 0;
      _scheduleNextPoll(overrideDelay: activePollInterval);
    }
  }

  void clearIncomingPlay() {
    if (state.incomingPlay != null) {
      state = state.copyWith(clearIncomingPlay: true);
    }
  }

  void clearIncomingUiAction() {
    if (state.incomingUiAction != null) {
      state = state.copyWith(clearIncomingUiAction: true);
    }
  }

  @override
  ConnectRuntimeState build() {
    ref.onDispose(() => _timer?.cancel());
    _appBackgrounded = ref.read(appLifecycleBackgroundedProvider);
    ref.listen<bool>(appLifecycleBackgroundedProvider, (_, bg) {
      setAppBackgrounded(bg);
    });
    Future<void>.microtask(_init);
    return const ConnectRuntimeState();
  }

  Future<void> _init() async {
    if (_cycleStarted) return;
    _cycleStarted = true;
    try {
      final core = ref.read(firaCoreProvider);
      final port = await core.connectStart();
      final settings = await core.connectSettings();
      if (!ref.mounted) return;
      state = state.copyWith(
        started: settings.started || port > 0,
        port: port > 0 ? port : settings.port,
        settings: settings,
      );
      if (port > 0) {
        await refresh();
        if (!ref.mounted) return;
        _idleEmptyPolls = 0;
        _scheduleNextPoll(overrideDelay: activePollInterval);
      }
    } catch (e) {
      debugPrint('Connect startup skipped: $e');
    }
  }

  Future<void> _pollEvents() async {
    if (_polling || !ref.mounted || _appBackgrounded) return;
    _polling = true;
    var receivedActivity = false;
    try {
      final core = ref.read(firaCoreProvider);
      final events = await core.connectPollEvents();
      if (events.isNotEmpty) receivedActivity = true;
      for (final event in events) {
        if (!ref.mounted) return;
        _applyEvent(event);
      }
      if (!_playerActive && ref.mounted) {
        final commands = await core.connectPollCommands();
        if (commands.isNotEmpty) receivedActivity = true;
        for (final cmd in commands) {
          if (cmd.kind == 'play_queue' && cmd.targets.isNotEmpty) {
            final idx = (cmd.start ?? 0).clamp(0, cmd.targets.length - 1);
            final raw = cmd.targets[idx];
            final target = FiraPlaybackTarget(
              itemId: raw.itemId,
              itemUid: raw.itemUid,
              title: raw.title,
              subtitle: raw.subtitle,
              uri: raw.uri,
              viaProxy: raw.viaProxy,
              container: raw.container,
              sizeBytes: raw.sizeBytes,
              resumePositionMs: cmd.positionMs ?? raw.resumePositionMs,
              durationMs: raw.durationMs,
              externalSubtitles: raw.externalSubtitles,
            );
            state = state.copyWith(
              incomingPlay: ConnectIncomingPlay(
                target: target,
                autoPlay: cmd.play ?? true,
              ),
            );
          } else if (cmd.kind == 'dpad_up' ||
              cmd.kind == 'dpad_down' ||
              cmd.kind == 'dpad_left' ||
              cmd.kind == 'dpad_right' ||
              cmd.kind == 'dpad_select' ||
              cmd.kind == 'back' ||
              cmd.kind == 'menu') {
            _uiActionSeq += 1;
            state = state.copyWith(
              incomingUiAction: ConnectIncomingUiAction(
                seq: _uiActionSeq,
                kind: cmd.kind,
              ),
            );
          } else if (cmd.kind.startsWith('text:')) {
            final text = cmd.kind.substring(5).trim();
            if (text.isNotEmpty) {
              _uiActionSeq += 1;
              state = state.copyWith(
                incomingUiAction: ConnectIncomingUiAction(
                  seq: _uiActionSeq,
                  kind: 'text',
                  text: text,
                ),
              );
            }
          }
        }
      }
    } catch (_) {
      // Ignore transient polling errors while the core restarts.
    } finally {
      _polling = false;
      if (ref.mounted && state.started && state.port > 0 && !_appBackgrounded) {
        if (receivedActivity || _hasActiveRemoteSession) {
          _idleEmptyPolls = 0;
        } else if (_idleEmptyPolls < idlePollSchedule.length - 1) {
          _idleEmptyPolls += 1;
        }
        _scheduleNextPoll();
      }
    }
  }

  void _applyEvent(FiraConnectEvent event) {
    switch (event.kind) {
      case 'devices_changed':
        state = state.copyWith(devices: event.devices);
      case 'pairing_code':
        state = state.copyWith(
          incomingPairing: ConnectIncomingPairing(
            peerId: event.peerId,
            peerName: event.peerName,
            code: event.code,
          ),
        );
      case 'pairing_finished':
        final current = state.incomingPairing;
        if (current != null &&
            (event.peerId.isEmpty || current.peerId == event.peerId)) {
          state = state.copyWith(clearIncomingPairing: true);
        }
      case 'remote_state':
        final next = Map<String, FiraRemoteState>.from(state.remoteStates);
        final remote = event.state;
        if (remote != null) next[event.deviceId] = remote;
        state = state.copyWith(remoteStates: next);
      case 'session_closed':
        final next = Map<String, FiraRemoteState>.from(state.remoteStates)
          ..remove(event.deviceId);
        state = state.copyWith(remoteStates: next);
        unawaited(refresh());
      case 'controllers_changed':
        state = state.copyWith(controllers: event.names);
    }
  }

  /// 重新拉取本机设置与局域网设备列表。
  Future<void> refresh() async {
    if (!ref.mounted) return;
    try {
      final core = ref.read(firaCoreProvider);
      final results = await Future.wait<Object>([
        core.connectDevices(),
        core.connectSettings(),
      ]);
      if (!ref.mounted) return;
      final devices = results[0] as List<FiraConnectDevice>;
      final settings = results[1] as FiraConnectSettings;
      state = state.copyWith(
        devices: devices,
        settings: settings,
        started: settings.started || state.started,
        port: settings.port > 0 ? settings.port : state.port,
      );
    } catch (e) {
      debugPrint('Connect refresh failed: $e');
    }
  }

  /// 启动（或重启）局域网服务。
  Future<void> startService() async {
    final core = ref.read(firaCoreProvider);
    final port = await core.connectStart();
    final settings = await core.connectSettings();
    if (!ref.mounted) return;
    state = state.copyWith(
      started: port > 0 || settings.started,
      port: port > 0 ? port : settings.port,
      settings: settings,
    );
    if (port > 0) {
      await refresh();
      if (!ref.mounted) return;
      _idleEmptyPolls = 0;
      _scheduleNextPoll(overrideDelay: activePollInterval);
    }
  }

  /// 停止局域网服务并断开所有连接。
  Future<void> stopService() async {
    _timer?.cancel();
    _timer = null;
    await ref.read(firaCoreProvider).connectStop();
    if (!ref.mounted) return;
    final settings = await ref.read(firaCoreProvider).connectSettings();
    if (!ref.mounted) return;
    state = state.copyWith(
      started: false,
      port: 0,
      settings: settings,
      remoteStates: const {},
      controllers: const [],
      clearIncomingPairing: true,
    );
  }

  /// 主动刷新某台远端设备的状态并写入缓存。
  Future<FiraRemoteState> pingRemote(String deviceId) async {
    final remote = await ref
        .read(firaCoreProvider)
        .connectRemoteState(deviceId);
    if (ref.mounted) {
      final next = Map<String, FiraRemoteState>.from(state.remoteStates);
      next[deviceId] = remote;
      state = state.copyWith(remoteStates: next);
    }
    return remote;
  }

  /// 向远端设备发送遥控命令，并按需立即拉取最新播放状态。
  Future<void> sendControl({
    required String deviceId,
    required String kind,
    int? positionMs,
    double? volume,
    bool refreshState = true,
  }) async {
    await ref
        .read(firaCoreProvider)
        .connectControl(
          deviceId: deviceId,
          kind: kind,
          positionMs: positionMs,
          volume: volume,
        );
    if (refreshState && ref.mounted) {
      await pingRemote(deviceId);
    }
  }

  void clearIncomingPairing([String? peerId]) {
    final current = state.incomingPairing;
    if (current == null) return;
    if (peerId != null && current.peerId != peerId) return;
    state = state.copyWith(clearIncomingPairing: true);
  }
}

/// 全局 Connect 运行时 provider。
final connectRuntimeProvider =
    NotifierProvider<ConnectRuntimeNotifier, ConnectRuntimeState>(
      ConnectRuntimeNotifier.new,
    );

/// Tracks whether the app is hidden/paused so backgrounded services can suspend
/// polling without eagerly instantiating [connectRuntimeProvider].
final appLifecycleBackgroundedProvider =
    NotifierProvider<AppLifecycleBackgroundedNotifier, bool>(
      AppLifecycleBackgroundedNotifier.new,
    );

class AppLifecycleBackgroundedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setBackgrounded(bool value) {
    if (state != value) state = value;
  }
}
