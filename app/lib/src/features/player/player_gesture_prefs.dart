// Configurable Gestures, Seek Precision, Mouse Wheel/Click & Screenshot Capture
// Preferences (mpvKt 2026 & Kazumi 2.5 parity).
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

/// Action triggered by scrolling the mouse wheel vertically over the video player.
enum FiraMouseWheelAction {
  volume,
  seek,
  zoom,
  speed;

  static FiraMouseWheelAction fromKey(String? raw) {
    return switch (raw?.trim().toLowerCase()) {
      'seek' => FiraMouseWheelAction.seek,
      'zoom' => FiraMouseWheelAction.zoom,
      'speed' => FiraMouseWheelAction.speed,
      _ => FiraMouseWheelAction.volume,
    };
  }
}

/// Action triggered by middle-clicking the mouse over the video player.
enum FiraMouseMiddleClickAction {
  playPause,
  fullscreen,
  mute,
  screenshot,
  none;

  static FiraMouseMiddleClickAction fromKey(String? raw) {
    return switch (raw?.trim().toLowerCase()) {
      'fullscreen' => FiraMouseMiddleClickAction.fullscreen,
      'mute' => FiraMouseMiddleClickAction.mute,
      'screenshot' => FiraMouseMiddleClickAction.screenshot,
      'none' => FiraMouseMiddleClickAction.none,
      _ => FiraMouseMiddleClickAction.playPause,
    };
  }
}

/// Immutable gesture, seek, mouse-binding & screenshot preferences persisted in SQLite.
@immutable
class PlayerGesturePrefs {
  const PlayerGesturePrefs({
    this.doubleTapSeekSec = 10,
    this.holdBoostSpeed = 2.0,
    this.preciseSeek = true,
    this.swipeVolumeMax = 150,
    this.screenshotIncludeSubtitles = true,
    this.mouseWheelAction = FiraMouseWheelAction.volume,
    this.invertMouseWheel = false,
    this.ctrlWheelZoom = true,
    this.mouseMiddleClickAction = FiraMouseMiddleClickAction.playPause,
  });

  final int doubleTapSeekSec;
  final double holdBoostSpeed;
  final bool preciseSeek;
  final int swipeVolumeMax;
  final bool screenshotIncludeSubtitles;
  final FiraMouseWheelAction mouseWheelAction;
  final bool invertMouseWheel;
  final bool ctrlWheelZoom;
  final FiraMouseMiddleClickAction mouseMiddleClickAction;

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
    FiraMouseWheelAction? mouseWheelAction,
    bool? invertMouseWheel,
    bool? ctrlWheelZoom,
    FiraMouseMiddleClickAction? mouseMiddleClickAction,
  }) => PlayerGesturePrefs(
    doubleTapSeekSec: (doubleTapSeekSec ?? this.doubleTapSeekSec).clamp(1, 120),
    holdBoostSpeed: (holdBoostSpeed ?? this.holdBoostSpeed).clamp(1.25, 4.0),
    preciseSeek: preciseSeek ?? this.preciseSeek,
    swipeVolumeMax: (swipeVolumeMax ?? this.swipeVolumeMax).clamp(100, 200),
    screenshotIncludeSubtitles:
        screenshotIncludeSubtitles ?? this.screenshotIncludeSubtitles,
    mouseWheelAction: mouseWheelAction ?? this.mouseWheelAction,
    invertMouseWheel: invertMouseWheel ?? this.invertMouseWheel,
    ctrlWheelZoom: ctrlWheelZoom ?? this.ctrlWheelZoom,
    mouseMiddleClickAction:
        mouseMiddleClickAction ?? this.mouseMiddleClickAction,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'doubleTapSeekSec': doubleTapSeekSec,
    'holdBoostSpeed': holdBoostSpeed,
    'preciseSeek': preciseSeek,
    'swipeVolumeMax': swipeVolumeMax,
    'screenshotIncludeSubtitles': screenshotIncludeSubtitles,
    if (mouseWheelAction != FiraMouseWheelAction.volume)
      'mouseWheelAction': mouseWheelAction.name,
    if (invertMouseWheel) 'invertMouseWheel': invertMouseWheel,
    if (!ctrlWheelZoom) 'ctrlWheelZoom': ctrlWheelZoom,
    if (mouseMiddleClickAction != FiraMouseMiddleClickAction.playPause)
      'mouseMiddleClickAction': mouseMiddleClickAction.name,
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
    final wheelAction = FiraMouseWheelAction.fromKey(
      json['mouseWheelAction'] as String?,
    );
    final invertWheel = json['invertMouseWheel'] is bool
        ? json['invertMouseWheel'] as bool
        : false;
    final ctrlZoom = json['ctrlWheelZoom'] is bool
        ? json['ctrlWheelZoom'] as bool
        : true;
    final middleClick = FiraMouseMiddleClickAction.fromKey(
      json['mouseMiddleClickAction'] as String?,
    );
    return PlayerGesturePrefs(
      doubleTapSeekSec: seekSec,
      holdBoostSpeed: boost,
      preciseSeek: precise,
      swipeVolumeMax: volMax,
      screenshotIncludeSubtitles: incSubs,
      mouseWheelAction: wheelAction,
      invertMouseWheel: invertWheel,
      ctrlWheelZoom: ctrlZoom,
      mouseMiddleClickAction: middleClick,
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
          other.screenshotIncludeSubtitles == screenshotIncludeSubtitles &&
          other.mouseWheelAction == mouseWheelAction &&
          other.invertMouseWheel == invertMouseWheel &&
          other.ctrlWheelZoom == ctrlWheelZoom &&
          other.mouseMiddleClickAction == mouseMiddleClickAction);

  @override
  int get hashCode => Object.hash(
    doubleTapSeekSec,
    holdBoostSpeed.toStringAsFixed(2),
    preciseSeek,
    swipeVolumeMax,
    screenshotIncludeSubtitles,
    mouseWheelAction,
    invertMouseWheel,
    ctrlWheelZoom,
    mouseMiddleClickAction,
  );
}

/// Riverpod notifier managing persisted gesture, seek, mouse-binding & screenshot preferences.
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
