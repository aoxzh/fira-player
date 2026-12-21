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
  });

  final bool started;
  final int port;
  final FiraConnectSettings settings;
  final List<FiraConnectDevice> devices;
  final Map<String, FiraRemoteState> remoteStates;
  final List<String> controllers;
  final ConnectIncomingPairing? incomingPairing;

  ConnectRuntimeState copyWith({
    bool? started,
    int? port,
    FiraConnectSettings? settings,
    List<FiraConnectDevice>? devices,
    Map<String, FiraRemoteState>? remoteStates,
    List<String>? controllers,
    ConnectIncomingPairing? incomingPairing,
    bool clearIncomingPairing = false,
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
    );
  }
}

/// 全局 Connect 运行时控制器。
class ConnectRuntimeNotifier extends Notifier<ConnectRuntimeState> {
  Timer? _timer;
  bool _cycleStarted = false;
  bool _polling = false;

  @override
  ConnectRuntimeState build() {
    ref.onDispose(() => _timer?.cancel());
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
        _timer ??= Timer.periodic(
          const Duration(milliseconds: 900),
          (_) => unawaited(_pollEvents()),
        );
      }
    } catch (e) {
      debugPrint('Connect startup skipped: $e');
    }
  }

  Future<void> _pollEvents() async {
    if (_polling || !ref.mounted) return;
    _polling = true;
    try {
      final events = await ref.read(firaCoreProvider).connectPollEvents();
      for (final event in events) {
        if (!ref.mounted) return;
        _applyEvent(event);
      }
    } catch (_) {
      // Ignore transient polling errors while the core restarts.
    } finally {
      _polling = false;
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
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 900),
        (_) => unawaited(_pollEvents()),
      );
      await refresh();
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
