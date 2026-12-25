// Configurable Gestures, Seek Precision & Screenshot Capture Preferences (mpvKt 2026 & Kazumi 2.5 parity).
// Persisted at shared SQLite setting key `'player.gesture_prefs'`.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';

/// Shared SQLite setting key for configurable player gestures, seek & screenshot prefs.
const String kPlayerGesturePrefsSettingKey = 'player.gesture_prefs';

/// Allowed double-tap seek steps (seconds).
const List<int> kDoubleTapSeekSteps = [5, 10, 15, 30];

/// Allowed long-press hold boost speed multipliers.
const List<double> kHoldBoostSpeedSteps = [1.5, 2.0, 2.5, 3.0];

/// Allowed swipe volume boost ceilings (%).
const List<int> kSwipeVolumeMaxSteps = [100, 150, 200];

/// Immutable gesture, seek & screenshot preferences persisted in SQLite.
@immutable
class PlayerGesturePrefs {
  const PlayerGesturePrefs({
    this.doubleTapSeekSec = 10,
    this.holdBoostSpeed = 2.0,
    this.preciseSeek = true,
    this.swipeVolumeMax = 150,
    this.screenshotIncludeSubtitles = true,
  });

  final int doubleTapSeekSec;
  final double holdBoostSpeed;
  final bool preciseSeek;
  final int swipeVolumeMax;
  final bool screenshotIncludeSubtitles;

  Duration get doubleTapSeekDuration => Duration(seconds: doubleTapSeekSec);

  /// Live libmpv properties controlled by these preferences.
  Map<String, String> toMpvProperties() => <String, String>{
    'hr-seek': preciseSeek ? 'yes' : 'no',
    'volume-max': (swipeVolumeMax < 200 ? 200 : swipeVolumeMax).toString(),
  };

  /// Applies `hr-seek` (precise vs keyframe seek) live to an active libmpv player.
  static Future<void> applyToPlayer(
    Player player,
    PlayerGesturePrefs prefs,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    for (final entry in prefs.toMpvProperties().entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (_) {}
    }
  }

  PlayerGesturePrefs copyWith({
    int? doubleTapSeekSec,
    double? holdBoostSpeed,
    bool? preciseSeek,
    int? swipeVolumeMax,
    bool? screenshotIncludeSubtitles,
  }) => PlayerGesturePrefs(
    doubleTapSeekSec: (doubleTapSeekSec ?? this.doubleTapSeekSec).clamp(1, 120),
    holdBoostSpeed: (holdBoostSpeed ?? this.holdBoostSpeed).clamp(1.25, 4.0),
    preciseSeek: preciseSeek ?? this.preciseSeek,
    swipeVolumeMax: (swipeVolumeMax ?? this.swipeVolumeMax).clamp(100, 200),
    screenshotIncludeSubtitles:
        screenshotIncludeSubtitles ?? this.screenshotIncludeSubtitles,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'doubleTapSeekSec': doubleTapSeekSec,
    'holdBoostSpeed': holdBoostSpeed,
    'preciseSeek': preciseSeek,
    'swipeVolumeMax': swipeVolumeMax,
    'screenshotIncludeSubtitles': screenshotIncludeSubtitles,
  };

  factory PlayerGesturePrefs.fromJson(Map<String, dynamic> json) {
    final seekSec = json['doubleTapSeekSec'] is num
        ? (json['doubleTapSeekSec'] as num).round().clamp(1, 120)
        : 10;
    final boost = json['holdBoostSpeed'] is num
        ? (json['holdBoostSpeed'] as num).toDouble().clamp(1.25, 4.0)
        : 2.0;
    final precise = json['preciseSeek'] is bool
        ? json['preciseSeek'] as bool
        : true;
    final volMax = json['swipeVolumeMax'] is num
        ? (json['swipeVolumeMax'] as num).round().clamp(100, 200)
        : 150;
    final incSubs = json['screenshotIncludeSubtitles'] is bool
        ? json['screenshotIncludeSubtitles'] as bool
        : true;
    return PlayerGesturePrefs(
      doubleTapSeekSec: seekSec,
      holdBoostSpeed: boost,
      preciseSeek: precise,
      swipeVolumeMax: volMax,
      screenshotIncludeSubtitles: incSubs,
    );
  }

  static Future<PlayerGesturePrefs> load(FiraCoreService core) async {
    try {
      final raw = await core.getSetting(kPlayerGesturePrefsSettingKey);
      if (raw == null || raw.trim().isEmpty) {
        return const PlayerGesturePrefs();
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return PlayerGesturePrefs.fromJson(decoded);
      }
    } catch (_) {}
    return const PlayerGesturePrefs();
  }

  Future<void> save(FiraCoreService core) async {
    try {
      await core.setSetting(
        kPlayerGesturePrefsSettingKey,
        jsonEncode(toJson()),
      );
    } catch (_) {}
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PlayerGesturePrefs &&
          other.doubleTapSeekSec == doubleTapSeekSec &&
          (other.holdBoostSpeed - holdBoostSpeed).abs() < 0.001 &&
          other.preciseSeek == preciseSeek &&
          other.swipeVolumeMax == swipeVolumeMax &&
          other.screenshotIncludeSubtitles == screenshotIncludeSubtitles);

  @override
  int get hashCode => Object.hash(
    doubleTapSeekSec,
    holdBoostSpeed.toStringAsFixed(2),
    preciseSeek,
    swipeVolumeMax,
    screenshotIncludeSubtitles,
  );
}

/// Riverpod notifier managing persisted gesture, seek & screenshot preferences.
class PlayerGesturePrefsNotifier extends Notifier<PlayerGesturePrefs> {
  Future<PlayerGesturePrefs>? _loadFuture;
  bool _loaded = false;

  @override
  PlayerGesturePrefs build() {
    unawaited(ensureLoaded());
    return const PlayerGesturePrefs();
  }

  Future<PlayerGesturePrefs> ensureLoaded() {
    if (_loaded) return Future<PlayerGesturePrefs>.value(state);
    final existing = _loadFuture;
    if (existing != null) return existing;
    final core = ref.read(firaCoreProvider);
    final fut = PlayerGesturePrefs.load(core).then((loaded) {
      _loaded = true;
      if (loaded != state) state = loaded;
      return state;
    });
    _loadFuture = fut;
    return fut;
  }

  Future<void> update(PlayerGesturePrefs next) async {
    _loaded = true;
    state = next;
    await next.save(ref.read(firaCoreProvider));
  }
}

final playerGesturePrefsProvider =
    NotifierProvider<PlayerGesturePrefsNotifier, PlayerGesturePrefs>(
      PlayerGesturePrefsNotifier.new,
    );
