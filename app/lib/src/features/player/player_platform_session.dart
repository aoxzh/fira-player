// Player platform session coordinator:
// - Android MediaSession foreground playback service + Windows SMTC bridge wiring
// - Android 24p Auto Frame-Rate Matching (AFR) detection, trigger & restore
// - Direct Mode (`direct:<kind>:<source_id>:<remote_id>`) live playback progress writeback

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../platform/frame_rate_bridge.dart';
import '../../platform/media_session_bridge.dart';

/// Parsed Direct Mode media reference from `FiraDirectPlaybackSession.itemUid`.
@immutable
class FiraDirectMediaRef {
  const FiraDirectMediaRef({
    required this.kind,
    required this.sourceId,
    required this.remoteId,
  });

  final String kind;
  final int sourceId;
  final String remoteId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraDirectMediaRef &&
          other.kind == kind &&
          other.sourceId == sourceId &&
          other.remoteId == remoteId;

  @override
  int get hashCode => Object.hash(kind, sourceId, remoteId);

  @override
  String toString() =>
      'FiraDirectMediaRef(kind: $kind, sourceId: $sourceId, remoteId: $remoteId)';
}

/// Parses `direct:<kind>:<source_id>:<remote_id>` (or legacy `direct:<source_id>:<remote_id>`)
/// encoded by `FiraDirectPlaybackSession.toPlaybackTarget()`.
FiraDirectMediaRef? parseDirectModeItemUid(String itemUid) {
  final trimmed = itemUid.trim();
  if (!trimmed.startsWith('direct:')) return null;

  final standard = RegExp(r'^direct:([^:]+):(\d+):(.+)$').firstMatch(trimmed);
  if (standard != null) {
    final kind = standard.group(1)!.trim();
    final sourceId = int.tryParse(standard.group(2)!);
    final remoteId = standard.group(3)!.trim();
    if (sourceId != null && sourceId > 0 && remoteId.isNotEmpty) {
      return FiraDirectMediaRef(
        kind: kind,
        sourceId: sourceId,
        remoteId: remoteId,
      );
    }
  }

  final shortMatch = RegExp(r'^direct:(\d+):(.+)$').firstMatch(trimmed);
  if (shortMatch != null) {
    final sourceId = int.tryParse(shortMatch.group(1)!);
    final remoteId = shortMatch.group(2)!.trim();
    if (sourceId != null && sourceId > 0 && remoteId.isNotEmpty) {
      return FiraDirectMediaRef(
        kind: 'direct',
        sourceId: sourceId,
        remoteId: remoteId,
      );
    }
  }

  return null;
}

/// Prefixes of privacy-isolated NSFW playback items that must NEVER be written
/// to main SQLite `watch_progress`, `settings` track prefs, or WebDAV cloud sync.
const List<String> kIsolatedNsfwItemUidPrefixes = <String>[
  'surfsave:',
  'nsfw_offline:',
  'nsfw_online:',
];

/// Returns `true` when [itemUid] belongs to an isolated NSFW playback source.
bool isIsolatedNsfwItemUid(String itemUid) {
  final lower = itemUid.trim().toLowerCase();
  for (final prefix in kIsolatedNsfwItemUidPrefixes) {
    if (lower.startsWith(prefix)) return true;
  }
  return false;
}

/// Returns `true` when playback metadata MUST be redacted from OS media sessions
/// and excluded from external scrobbling (NSFW / Vault / SurfSave targets).
bool isSensitivePlaybackTarget(
  FiraPlaybackTarget target, {
  bool overlayIsNsfw = false,
}) {
  if (overlayIsNsfw) return true;
  final lowerUid = target.itemUid.trim().toLowerCase();
  if (isIsolatedNsfwItemUid(lowerUid)) return true;
  return lowerUid.startsWith('vault:') || lowerUid.startsWith('nsfw:');
}

/// Watched-completion threshold percentage matching Rust `fira-library` (`WATCHED_THRESHOLD_PERCENT = 92`).
const int kPlayerWatchedThresholdPercent = 92;

/// Returns `true` when [positionMs] has reached or exceeded the watched completion threshold.
bool hasCrossedWatchedThreshold({
  required int positionMs,
  required int durationMs,
}) =>
    durationMs > 0 &&
    positionMs > 0 &&
    positionMs * 100 >= durationMs * kPlayerWatchedThresholdPercent;

/// Reports playback progress either to a Direct Mode server (`directReportProgress`)
/// or to the local SQLite library (`saveWatchProgress`), routing to the captured
/// family profile (`profileId ?? target.profileId`) so member progress never
/// overwrites the default profile.
/// Skips persistence completely for isolated NSFW item UIDs.
Future<bool> reportPlaybackProgressToCore({
  required FiraCoreService core,
  required FiraPlaybackTarget target,
  required int positionMs,
  required int durationMs,
  required bool isPaused,
  required bool isStopped,
  int? profileId,
}) async {
  if (isIsolatedNsfwItemUid(target.itemUid)) {
    return false;
  }
  final directRef = parseDirectModeItemUid(target.itemUid);
  if (directRef != null) {
    await core.directReportProgress(
      directRef.sourceId,
      directRef.remoteId,
      positionMs: positionMs,
      durationMs: durationMs,
      isPaused: isPaused,
      isStopped: isStopped,
    );
    return true;
  }
  final effectiveProfileId = profileId ?? target.profileId;
  if (effectiveProfileId != null) {
    await core.saveWatchProgressForProfile(
      profileId: effectiveProfileId,
      itemUid: target.itemUid,
      positionMs: positionMs,
      durationMs: durationMs,
    );
  } else {
    await core.saveWatchProgress(
      itemUid: target.itemUid,
      positionMs: positionMs,
      durationMs: durationMs,
    );
  }
  return false;
}

/// Active Android 24p Auto Frame-Rate Matching (AFR) state for OSD badge & Stats HUD.
@immutable
class FiraAfrStatus {
  const FiraAfrStatus({
    required this.active,
    this.videoFps,
    this.appliedHz,
    this.strategy = 'inactive',
  });

  static const FiraAfrStatus inactive = FiraAfrStatus(active: false);

  final bool active;
  final double? videoFps;
  final double? appliedHz;
  final String strategy;

  static String _formatFps(double value) {
    if ((value - value.roundToDouble()).abs() < 0.01) {
      return value.round().toString();
    }
    if ((value * 1000 - (value * 1000).roundToDouble()).abs() < 0.5 &&
        ((value - 23.976).abs() < 0.01 ||
            (value - 29.97).abs() < 0.01 ||
            (value - 59.94).abs() < 0.01)) {
      return value == 23.976 || (value - 23.976).abs() < 0.01
          ? '23.976'
          : value.toStringAsFixed(2);
    }
    return value.toStringAsFixed(2);
  }

  static String _formatHz(double value) {
    if ((value - value.roundToDouble()).abs() < 0.02) {
      return '${value.round()} Hz';
    }
    return '${value.toStringAsFixed(2)} Hz';
  }

  /// Detailed Stats HUD string (e.g. `23.976 fps → 47.95 Hz` or `24 fps → 24 Hz`).
  String? get hudLabel {
    if (!active || appliedHz == null || appliedHz! <= 0) return null;
    if (videoFps != null && videoFps! > 0) {
      return '${_formatFps(videoFps!)} fps → ${_formatHz(appliedHz!)}';
    }
    return _formatHz(appliedHz!);
  }

  /// Compact Top Bar pill badge (e.g. `AFR 24Hz` or `AFR 47.95Hz`).
  String? get badgeLabel {
    if (!active || appliedHz == null || appliedHz! <= 0) return null;
    final hz = (appliedHz! - appliedHz!.roundToDouble()).abs() < 0.02
        ? '${appliedHz!.round()}Hz'
        : '${appliedHz!.toStringAsFixed(2)}Hz';
    return 'AFR $hz';
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraAfrStatus &&
          other.active == active &&
          other.videoFps == videoFps &&
          other.appliedHz == appliedHz &&
          other.strategy == strategy;

  @override
  int get hashCode => Object.hash(active, videoFps, appliedHz, strategy);
}

/// Reads the nominal video frame rate from libmpv (`container-fps` preferred over `estimated-vf-fps`).
Future<double?> queryPlayerVideoFps(Player player) async {
  final platform = player.platform;
  if (platform is! NativePlayer) return null;
  for (final prop in const ['container-fps', 'estimated-vf-fps']) {
    try {
      final raw = (await platform.getProperty(prop)).trim();
      final parsed = double.tryParse(raw);
      if (parsed != null && parsed.isFinite && parsed >= 10.0 && parsed <= 240.0) {
        return parsed;
      }
    } catch (_) {}
  }
  return null;
}

/// Coordinates Android MediaSession / Windows SMTC and Android 24p AFR for a single player instance.
class PlayerPlatformSessionController {
  PlayerPlatformSessionController({
    FiraMediaSessionBridge? mediaSessionBridge,
    FiraFrameRateBridge? frameRateBridge,
    DateTime Function()? clock,
    this.positionSyncInterval = const Duration(seconds: 4),
    this.seekJumpThreshold = const Duration(seconds: 2),
  })  : _mediaSession = mediaSessionBridge ?? FiraMediaSessionBridge.instance,
        _frameRate = frameRateBridge ?? FiraFrameRateBridge.instance,
        _clock = clock ?? DateTime.now;

  final FiraMediaSessionBridge _mediaSession;
  final FiraFrameRateBridge _frameRate;
  final DateTime Function() _clock;
  final Duration positionSyncInterval;
  final Duration seekJumpThreshold;

  final ValueNotifier<FiraAfrStatus> afrStatusVN = ValueNotifier<FiraAfrStatus>(
    FiraAfrStatus.inactive,
  );

  StreamSubscription<FiraMediaSessionAction>? _actionSub;
  bool _disposed = false;
  bool _sessionStarted = false;
  bool _sessionSensitive = false;
  bool _afrApplied = false;
  double? _lastAfrFps;
  bool? _lastAfrAllowNonSeamless;

  // Throttling cache for updatePlaybackState
  DateTime? _lastStatePushAt;
  bool? _lastIsPlaying;
  Duration _lastPosition = Duration.zero;
  double _lastSpeed = 1.0;
  bool _lastCanSkipNext = false;
  bool _lastCanSkipPrev = false;
  Duration? _lastDuration;

  // Audio focus ducking state
  double? _preDuckVolume;

  bool get isMediaSessionStarted => _sessionStarted;
  bool get isAfrActive => afrStatusVN.value.active;

  /// Starts the platform MediaSession / Windows SMTC session and binds all transport callbacks.
  Future<bool> startMediaSession({
    required FiraPlaybackTarget target,
    required bool backgroundAudioEnabled,
    required bool isPlaying,
    required Duration position,
    required Duration duration,
    required double speed,
    required bool canSkipNext,
    required bool canSkipPrev,
    String? artworkPath,
    String? artworkUrl,
    bool isSensitive = false,
    required VoidCallback onPlay,
    required VoidCallback onPause,
    required VoidCallback onTogglePlayPause,
    required ValueChanged<Duration> onSeekTo,
    required ValueChanged<Duration> onSeekRelative,
    required VoidCallback onNext,
    required VoidCallback onPrevious,
    required VoidCallback onStop,
    required double Function() getCurrentVolume,
    required ValueChanged<double> onSetVolume,
  }) async {
    if (_disposed || !_mediaSession.isSupported) return false;
    final sensitive = isSensitive || isSensitivePlaybackTarget(target);
    _sessionSensitive = sensitive;

    await _actionSub?.cancel();
    _actionSub = _mediaSession.actions.listen((action) {
      if (_disposed) return;
      switch (action.type) {
        case FiraMediaSessionActionType.play:
          onPlay();
        case FiraMediaSessionActionType.pause:
        case FiraMediaSessionActionType.audioBecomingNoisy:
          onPause();
        case FiraMediaSessionActionType.togglePlayPause:
          onTogglePlayPause();
        case FiraMediaSessionActionType.seekTo:
          final targetPos = action.position;
          if (targetPos != null) onSeekTo(targetPos);
        case FiraMediaSessionActionType.seekRelative:
          final delta = action.offset;
          if (delta != null) onSeekRelative(delta);
        case FiraMediaSessionActionType.next:
          onNext();
        case FiraMediaSessionActionType.previous:
          onPrevious();
        case FiraMediaSessionActionType.stop:
          onStop();
        case FiraMediaSessionActionType.duckVolume:
          final currentVol = getCurrentVolume();
          _preDuckVolume ??= currentVol;
          final factor = (action.volumeFactor ?? 0.25).clamp(0.0, 1.0);
          onSetVolume((_preDuckVolume! * factor).clamp(0.0, 200.0));
        case FiraMediaSessionActionType.restoreVolume:
          if (_preDuckVolume != null) {
            final restore = _preDuckVolume!;
            _preDuckVolume = null;
            onSetVolume(restore);
          }
      }
    });

    final resolvedArtwork = sensitive
        ? null
        : ((artworkUrl?.trim().isNotEmpty ?? false)
              ? artworkUrl!.trim()
              : artworkPath?.trim());
    final ok = await _mediaSession.startSession(
      title: sensitive ? FiraMediaSessionBridge.redactedTitle : target.title,
      subtitle: sensitive ? '' : target.subtitle,
      duration: duration,
      artworkPath: resolvedArtwork,
      backgroundAudioEnabled: backgroundAudioEnabled,
      isPlaying: isPlaying,
      position: position,
      speed: speed,
      canSkipNext: canSkipNext,
      canSkipPrev: canSkipPrev,
      isSensitive: sensitive,
    );
    _sessionStarted = ok;
    _lastStatePushAt = _clock();
    _lastIsPlaying = isPlaying;
    _lastPosition = position;
    _lastSpeed = speed;
    _lastCanSkipNext = canSkipNext;
    _lastCanSkipPrev = canSkipPrev;
    _lastDuration = duration;
    return ok;
  }

  /// Pushes playback state updates to Android MediaSession / Windows SMTC with smart throttling.
  Future<bool> syncPlaybackState({
    required bool isPlaying,
    required Duration position,
    required double speed,
    required bool canSkipNext,
    required bool canSkipPrev,
    Duration? duration,
    String? artworkUrl,
    bool? backgroundAudioEnabled,
    bool force = false,
    bool isSensitive = false,
  }) async {
    if (_disposed || !_mediaSession.isSupported) return false;
    final sensitive = isSensitive || _sessionSensitive;
    if (isSensitive) _sessionSensitive = true;
    final safeArtwork = sensitive ? null : artworkUrl;
    final now = _clock();
    final stateChanged = _lastIsPlaying != isPlaying ||
        (_lastSpeed - speed).abs() > 0.01 ||
        _lastCanSkipNext != canSkipNext ||
        _lastCanSkipPrev != canSkipPrev ||
        (duration != null && duration != _lastDuration) ||
        (safeArtwork != null && safeArtwork.trim().isNotEmpty) ||
        backgroundAudioEnabled != null;
    final elapsed = _lastStatePushAt == null
        ? positionSyncInterval
        : now.difference(_lastStatePushAt!);
    final expectedAdvance = (_lastIsPlaying == true)
        ? Duration(milliseconds: (elapsed.inMilliseconds * _lastSpeed).round())
        : Duration.zero;
    final drift = (position - (_lastPosition + expectedAdvance)).abs();
    final sought = drift >= seekJumpThreshold;
    final intervalElapsed = elapsed >= positionSyncInterval;

    if (!force && !stateChanged && !sought && !intervalElapsed) {
      return false;
    }

    _lastStatePushAt = now;
    _lastIsPlaying = isPlaying;
    _lastPosition = position;
    _lastSpeed = speed;
    _lastCanSkipNext = canSkipNext;
    _lastCanSkipPrev = canSkipPrev;
    if (duration != null) _lastDuration = duration;

    return _mediaSession.updatePlaybackState(
      isPlaying: isPlaying,
      position: position,
      speed: speed,
      canSkipNext: canSkipNext,
      canSkipPrev: canSkipPrev,
      duration: duration,
      artworkPath: safeArtwork,
      backgroundAudioEnabled: backgroundAudioEnabled,
      isSensitive: sensitive,
    );
  }

  /// Updates whether leaving the app keeps audio running in the foreground service.
  Future<bool> setBackgroundAudioEnabled(bool enabled) async {
    if (_disposed || !_mediaSession.isSupported) return false;
    return _mediaSession.setBackgroundAudioEnabled(enabled);
  }

  /// Triggers Android 24p Auto Frame-Rate Matching (AFR) when enabled and supported.
  Future<FiraAfrStatus> maybeApplyAfr({
    required double? videoFps,
    required bool enabled,
    required bool allowNonSeamless,
  }) async {
    if (_disposed) return FiraAfrStatus.inactive;
    if (!enabled || !_frameRate.isSupported) {
      if (_afrApplied) {
        await restoreDefaultFrameRate();
      }
      return afrStatusVN.value;
    }
    if (videoFps == null ||
        !videoFps.isFinite ||
        videoFps < 10.0 ||
        videoFps > 240.0) {
      return afrStatusVN.value;
    }
    if (_afrApplied &&
        _lastAfrFps != null &&
        (_lastAfrFps! - videoFps).abs() < 0.01 &&
        _lastAfrAllowNonSeamless == allowNonSeamless) {
      return afrStatusVN.value;
    }

    final result = await _frameRate.matchFrameRate(
      videoFps,
      allowNonSeamless: allowNonSeamless,
    );
    if (_disposed) return FiraAfrStatus.inactive;

    _lastAfrFps = videoFps;
    _lastAfrAllowNonSeamless = allowNonSeamless;
    _afrApplied = result.matched;

    final nextStatus = FiraAfrStatus(
      active: result.matched,
      videoFps: videoFps,
      appliedHz: result.matched ? result.appliedHz : null,
      strategy: result.strategy,
    );
    afrStatusVN.value = nextStatus;
    return nextStatus;
  }

  /// Restores the default high-refresh-rate UI display mode on Android.
  Future<bool> restoreDefaultFrameRate() async {
    _afrApplied = false;
    _lastAfrFps = null;
    _lastAfrAllowNonSeamless = null;
    if (!_disposed) {
      afrStatusVN.value = FiraAfrStatus.inactive;
    }
    if (!_frameRate.isSupported) return false;
    return _frameRate.restoreDefaultFrameRate();
  }

  /// Stops platform MediaSession / SMTC and restores display refresh rate.
  Future<void> dispose({bool handoffToNextPlayer = false}) async {
    if (_disposed) return;
    _disposed = true;
    final sub = _actionSub;
    _actionSub = null;
    if (sub != null) {
      try {
        await sub.cancel();
      } catch (_) {}
    }
    if (!handoffToNextPlayer) {
      if (_mediaSession.isSupported) {
        try {
          await _mediaSession.stopSession();
        } catch (_) {}
      }
      if (_frameRate.isSupported) {
        try {
          await _frameRate.restoreDefaultFrameRate();
        } catch (_) {}
      }
    }
    _sessionStarted = false;
    _afrApplied = false;
    afrStatusVN.dispose();
  }
}

/// Determines whether interactive Blu-ray/DVD menu mode should automatically
/// exit and restore normal OSD/playback controls.
///
/// BD-J menus (Java Xlets) and user-pinned menus stay in interactive mode until
/// explicitly exited. Standard HDMV Blu-ray and DVD menus auto-exit cleanly once
/// `disc-menu-active` reports `false` and the feature title duration is >= 35 min.
bool shouldAutoExitDiscMenu({
  required bool discMenuActive,
  required bool isBdj,
  required bool discMenuPinned,
  required Duration duration,
}) {
  if (discMenuActive) return false;
  if (isBdj || discMenuPinned) return false;
  return duration >= const Duration(minutes: 35);
}

/// Resolves the best matching libmpv [SubtitleTrack] after switching live from
/// Media3 (whose track IDs are `"s_N"`) to libmpv (numeric IDs `"1"`, `"2"`, ...).
/// Preserves explicit [SubtitleTrack.no()] when subtitles were disabled before switch.
SubtitleTrack? matchSubtitleTrackAfterKernelSwitch(
  List<SubtitleTrack> candidates,
  SubtitleTrack requested,
) {
  if (requested.id == 'no') return SubtitleTrack.no();
  final real = candidates
      .where((t) => t.id != 'auto' && t.id != 'no')
      .toList();
  if (real.isEmpty) return null;

  bool isAss(SubtitleTrack t) {
    final s = '${t.codec ?? ''} ${t.title ?? ''}'.toLowerCase();
    return s.contains('ass') || s.contains('ssa');
  }

  final reqTitle = (requested.title ?? '').trim().toLowerCase();
  final reqLang = (requested.language ?? '').trim().toLowerCase();
  final wantAss = isAss(requested);

  SubtitleTrack? best;
  var bestScore = -1;
  for (final cand in real) {
    var score = 0;
    final candTitle = (cand.title ?? '').trim().toLowerCase();
    final candLang = (cand.language ?? '').trim().toLowerCase();
    if (wantAss && isAss(cand)) score += 40;
    if (reqTitle.isNotEmpty && candTitle == reqTitle) {
      score += 50;
    } else if (reqTitle.isNotEmpty &&
        candTitle.isNotEmpty &&
        (candTitle.contains(reqTitle) || reqTitle.contains(candTitle))) {
      score += 25;
    }
    if (reqLang.isNotEmpty && candLang == reqLang) {
      score += 30;
    } else if (reqLang.isNotEmpty &&
        candLang.isNotEmpty &&
        (candLang.startsWith(reqLang) || reqLang.startsWith(candLang))) {
      score += 15;
    }
    if (score > bestScore) {
      bestScore = score;
      best = cand;
    }
  }
  if (bestScore > 0) return best;
  if (wantAss) {
    return real.where(isAss).firstOrNull ?? real.first;
  }
  return real.first;
}

/// Resolves the best matching libmpv [AudioTrack] after switching live from
/// Media3 (IDs `"a_N"`) to libmpv (numeric IDs `"1"`, `"2"`, ...).
AudioTrack? matchAudioTrackAfterKernelSwitch(
  List<AudioTrack> candidates,
  AudioTrack requested,
) {
  if (requested.id.isEmpty || requested.id == 'auto' || requested.id == 'no') {
    return null;
  }
  final real = candidates
      .where((t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no')
      .toList();
  if (real.isEmpty) return null;

  final reqTitle = (requested.title ?? '').trim().toLowerCase();
  final reqLang = (requested.language ?? '').trim().toLowerCase();
  final reqCh = requested.channelscount;

  AudioTrack? best;
  var bestScore = -1;
  for (final cand in real) {
    var score = 0;
    final candTitle = (cand.title ?? '').trim().toLowerCase();
    final candLang = (cand.language ?? '').trim().toLowerCase();
    if (reqTitle.isNotEmpty && candTitle == reqTitle) {
      score += 50;
    } else if (reqTitle.isNotEmpty &&
        candTitle.isNotEmpty &&
        (candTitle.contains(reqTitle) || reqTitle.contains(candTitle))) {
      score += 25;
    }
    if (reqLang.isNotEmpty && candLang == reqLang) {
      score += 35;
    } else if (reqLang.isNotEmpty &&
        candLang.isNotEmpty &&
        (candLang.startsWith(reqLang) || reqLang.startsWith(candLang))) {
      score += 15;
    }
    if (reqCh != null && cand.channelscount == reqCh) {
      score += 10;
    }
    if (score > bestScore) {
      bestScore = score;
      best = cand;
    }
  }
  if (bestScore > 0) return best;
  // Fall back to matching 0-based numeric track index if Media3 used "a_<idx>".
  final idxMatch = RegExp(r'^a_(\d+)$').firstMatch(requested.id);
  if (idxMatch != null) {
    final idx = int.tryParse(idxMatch.group(1)!);
    if (idx != null && idx >= 0 && idx < real.length) {
      return real[idx];
    }
  }
  return null;
}
