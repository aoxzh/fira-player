// Clean-room MPL-2.0 SyncPlay ("一起看" / Watch Together) WebSocket protocol
// client targeting `fira-node` `/api/syncplay/v1/rooms` & `/api/syncplay/v1/ws/{code}`.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ChangeNotifier, ValueChanged, VoidCallback, immutable;

enum SyncPlayConnectionStatus { disconnected, connecting, connected }

/// Wire event matching `fira-node` `syncplay.rs` JSON protocol.
@immutable
class SyncPlayEvent {
  const SyncPlayEvent({
    required this.type,
    this.positionMs,
    this.playing,
    this.serverTimeMs,
    this.participants,
    this.isHost,
    this.mediaId,
    this.title,
    this.senderId,
  });

  final String type;
  final int? positionMs;
  final bool? playing;
  final int? serverTimeMs;
  final int? participants;
  final bool? isHost;
  final String? mediaId;
  final String? title;
  final String? senderId;

  Map<String, dynamic> toJson() => {
    'type': type,
    if (positionMs != null) 'position_ms': positionMs,
    if (playing != null) 'playing': playing,
    if (serverTimeMs != null) 'server_time_ms': serverTimeMs,
    if (participants != null) 'participants': participants,
    if (isHost != null) 'is_host': isHost,
    if (mediaId != null) 'media_id': mediaId,
    if (title != null) 'title': title,
    if (senderId != null) 'sender_id': senderId,
  };

  factory SyncPlayEvent.fromJson(Map<String, dynamic> json) => SyncPlayEvent(
    type: json['type']?.toString() ?? 'StateSync',
    positionMs: (json['position_ms'] as num?)?.toInt(),
    playing: json['playing'] is bool ? json['playing'] as bool : null,
    serverTimeMs: (json['server_time_ms'] as num?)?.toInt(),
    participants: (json['participant_count'] as num?)?.toInt() ??
        (json['participants'] is num
            ? (json['participants'] as num).toInt()
            : (json['participants'] is List
                  ? (json['participants'] as List).length
                  : null)),
    isHost: json['is_host'] is bool ? json['is_host'] as bool : null,
    mediaId: json['media_id']?.toString(),
    title: json['title']?.toString(),
    senderId: json['sender_id']?.toString(),
  );

  /// Computes drift-compensated target playback position using `server_time_ms`.
  Duration? driftCompensatedPosition({int? localNowMs}) {
    if (positionMs == null) return null;
    final base = positionMs!.clamp(0, 1 << 40);
    if (playing != true || serverTimeMs == null) {
      return Duration(milliseconds: base);
    }
    final now = localNowMs ?? DateTime.now().millisecondsSinceEpoch;
    final deltaMs = (now - serverTimeMs!).clamp(0, 5000);
    return Duration(milliseconds: base + deltaMs);
  }
}

/// Abstract WebSocket + Room HTTP transport for clean offline testing.
abstract class SyncPlayTransport {
  Future<String> createRoom({
    required String serverBaseUrl,
    required String mediaId,
    required String title,
  });

  Future<Stream<String>> connectWebSocket({
    required String serverBaseUrl,
    required String roomCode,
  });

  void sendText(String payload);
  Future<void> close();
}

/// Default `dart:io` HTTP + WebSocket transport targeting `fira-node`.
class DartIoSyncPlayTransport implements SyncPlayTransport {
  WebSocket? _socket;

  String _normalizeBase(String raw) {
    final trimmed = raw.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  @override
  Future<String> createRoom({
    required String serverBaseUrl,
    required String mediaId,
    required String title,
  }) async {
    final base = _normalizeBase(serverBaseUrl);
    final uri = Uri.parse('$base/api/syncplay/v1/rooms');
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw const FormatException('Server URL must use http:// or https://');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'media_id': mediaId, 'title': title}));
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final body = await utf8.decoder.bind(resp).join();
      if (resp.statusCode >= 400) {
        throw HttpException('HTTP ${resp.statusCode}: $body', uri: uri);
      }
      final decoded = jsonDecode(body);
      final code = decoded is Map ? decoded['room_code']?.toString().trim() : null;
      if (code == null || code.isEmpty) {
        throw const FormatException('Invalid room_code response from server');
      }
      return code.toUpperCase();
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<Stream<String>> connectWebSocket({
    required String serverBaseUrl,
    required String roomCode,
  }) async {
    final base = _normalizeBase(serverBaseUrl);
    final uri = Uri.parse('$base/api/syncplay/v1/ws/$roomCode');
    final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
    final wsUri = uri.replace(scheme: wsScheme);
    _socket = await WebSocket.connect(
      wsUri.toString(),
    ).timeout(const Duration(seconds: 12));
    return _socket!.map((event) => event.toString());
  }

  @override
  void sendText(String payload) {
    _socket?.add(payload);
  }

  @override
  Future<void> close() async {
    final s = _socket;
    _socket = null;
    if (s != null) {
      try {
        await s.close();
      } catch (_) {}
    }
  }
}

/// Manages SyncPlay room lifecycle, heartbeat, remote playback sync, and
/// echo-suppression so incoming remote commands never re-broadcast back.
class SyncPlayController extends ChangeNotifier {
  SyncPlayController({
    SyncPlayTransport? transport,
    this.onRemotePlay,
    this.onRemotePause,
    this.onRemoteSeek,
  }) : _transport = transport ?? DartIoSyncPlayTransport();

  final SyncPlayTransport _transport;
  final VoidCallback? onRemotePlay;
  final VoidCallback? onRemotePause;
  final ValueChanged<Duration>? onRemoteSeek;

  SyncPlayConnectionStatus _status = SyncPlayConnectionStatus.disconnected;
  String _serverUrl = '';
  String? _roomCode;
  int _participants = 0;
  bool _isHost = false;
  String? _error;
  bool _applyingRemote = false;

  StreamSubscription<String>? _wsSub;
  Timer? _heartbeatTimer;
  bool _disposed = false;

  SyncPlayConnectionStatus get status => _status;
  String get serverUrl => _serverUrl;
  String? get roomCode => _roomCode;
  int get participants => _participants;
  bool get isHost => _isHost;
  String? get error => _error;
  bool get isConnected => _status == SyncPlayConnectionStatus.connected;

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  Future<String?> createAndJoinRoom({
    required String serverBaseUrl,
    required String mediaId,
    required String title,
  }) async {
    if (_disposed) return null;
    _serverUrl = serverBaseUrl.trim();
    _error = null;
    _status = SyncPlayConnectionStatus.connecting;
    _safeNotify();
    try {
      final code = await _transport.createRoom(
        serverBaseUrl: _serverUrl,
        mediaId: mediaId,
        title: title,
      );
      if (_disposed) return null;
      _isHost = true;
      await joinRoom(serverBaseUrl: _serverUrl, roomCode: code);
      return _disposed ? null : code;
    } catch (e) {
      if (_disposed) return null;
      _error = '$e';
      _status = SyncPlayConnectionStatus.disconnected;
      _safeNotify();
      return null;
    }
  }

  Future<bool> joinRoom({
    required String serverBaseUrl,
    required String roomCode,
  }) async {
    if (_disposed) return false;
    final cleanCode = roomCode.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9]{4,12}$').hasMatch(cleanCode)) {
      _error = 'Invalid room code';
      _safeNotify();
      return false;
    }

    await leaveRoom(silent: true);
    if (_disposed) return false;
    _serverUrl = serverBaseUrl.trim();
    _roomCode = cleanCode;
    _error = null;
    _status = SyncPlayConnectionStatus.connecting;
    _safeNotify();

    try {
      final stream = await _transport.connectWebSocket(
        serverBaseUrl: _serverUrl,
        roomCode: cleanCode,
      );
      if (_disposed) {
        await _transport.close();
        return false;
      }
      _status = SyncPlayConnectionStatus.connected;
      _participants = _participants > 0 ? _participants : 1;
      _safeNotify();

      _wsSub = stream.listen(
        _handleIncomingMessage,
        onError: (Object err) {
          _stopHeartbeat();
          if (_disposed) return;
          _error = '$err';
          _status = SyncPlayConnectionStatus.disconnected;
          _safeNotify();
        },
        onDone: () {
          _stopHeartbeat();
          if (_disposed) return;
          if (_status == SyncPlayConnectionStatus.connected) {
            _status = SyncPlayConnectionStatus.disconnected;
            _safeNotify();
          }
        },
      );

      _sendEvent(const SyncPlayEvent(type: 'Join'));
      _stopHeartbeat();
      _heartbeatTimer = Timer.periodic(
        const Duration(seconds: 15),
        (_) {
          if (_disposed || !isConnected) {
            _stopHeartbeat();
            return;
          }
          _sendEvent(const SyncPlayEvent(type: 'Heartbeat'));
        },
      );
      return true;
    } catch (e) {
      if (_disposed) return false;
      _error = '$e';
      _status = SyncPlayConnectionStatus.disconnected;
      _roomCode = null;
      _safeNotify();
      return false;
    }
  }

  void sendPlay(Duration position) {
    if (!isConnected || _applyingRemote) return;
    _sendEvent(
      SyncPlayEvent(
        type: 'Play',
        positionMs: position.inMilliseconds,
        playing: true,
        serverTimeMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void sendPause(Duration position) {
    if (!isConnected || _applyingRemote) return;
    _sendEvent(
      SyncPlayEvent(
        type: 'Pause',
        positionMs: position.inMilliseconds,
        playing: false,
        serverTimeMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void sendSeek(Duration position, {bool? playing}) {
    if (!isConnected || _applyingRemote) return;
    _sendEvent(
      SyncPlayEvent(
        type: 'Seek',
        positionMs: position.inMilliseconds,
        playing: playing,
        serverTimeMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void _sendEvent(SyncPlayEvent ev) {
    try {
      _transport.sendText(jsonEncode(ev.toJson()));
    } catch (_) {}
  }

  void _handleIncomingMessage(String raw) {
    if (_disposed) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final ev = SyncPlayEvent.fromJson(decoded.cast<String, dynamic>());
      if (ev.participants != null) _participants = ev.participants!;
      if (ev.isHost != null) _isHost = ev.isHost!;

      _applyingRemote = true;
      try {
        switch (ev.type) {
          case 'Play':
            final pos = ev.driftCompensatedPosition();
            if (pos != null) onRemoteSeek?.call(pos);
            onRemotePlay?.call();
          case 'Pause':
            final pos = ev.driftCompensatedPosition();
            if (pos != null) onRemoteSeek?.call(pos);
            onRemotePause?.call();
          case 'Seek':
            final pos = ev.driftCompensatedPosition();
            if (pos != null) onRemoteSeek?.call(pos);
          case 'StateSync':
            final pos = ev.driftCompensatedPosition();
            if (pos != null) onRemoteSeek?.call(pos);
            if (ev.playing == true) {
              onRemotePlay?.call();
            } else if (ev.playing == false) {
              onRemotePause?.call();
            }
          default:
            break;
        }
      } finally {
        _applyingRemote = false;
      }
      _safeNotify();
    } catch (_) {}
  }

  Future<void> leaveRoom({bool silent = false}) async {
    _stopHeartbeat();
    if (isConnected) _sendEvent(const SyncPlayEvent(type: 'Leave'));
    final sub = _wsSub;
    _wsSub = null;
    _status = SyncPlayConnectionStatus.disconnected;
    _roomCode = null;
    _participants = 0;
    _isHost = false;
    if (!silent) _safeNotify();
    await sub?.cancel();
    await _transport.close();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(leaveRoom(silent: true));
    super.dispose();
  }
}
