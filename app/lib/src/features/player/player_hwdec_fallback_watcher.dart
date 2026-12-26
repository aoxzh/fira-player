// Runtime libmpv HW -> SW decode fallback watcher and concise toast builder.
// Observes `hwdec-current` transitions and alerts the user when HW decode was
// requested but libmpv unexpectedly fell back to software decoding (`no`).

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../theme/theme.dart';
import 'player_engine.dart';
import 'video_player_hud.dart';

/// Why the watcher detected a hardware-to-software decode fallback.
enum HwdecFallbackReason {
  /// libmpv was actively using a hardware decoder and dropped to `no` mid-stream.
  runtimeDrop,

  /// User requested hardware decoding, video started decoding, and libmpv fell back to `no`.
  initialFallback,
}

/// Structured notification payload emitted when HW -> SW fallback occurs.
@immutable
class HwdecFallbackEvent {
  const HwdecFallbackEvent({
    required this.reason,
    this.previousDecoder,
  });

  final HwdecFallbackReason reason;
  final String? previousDecoder;
}

/// Stateful transition watcher for libmpv `hwdec-current` property updates.
class HwdecFallbackWatcher {
  HwdecFallbackWatcher({
    required this.requestedMode,
    this.suppressed = false,
  });

  FiraHwdecMode requestedMode;
  bool suppressed;
  String? _lastActiveHwdec;
  bool _notifiedForCurrentDrop = false;

  String? get lastActiveHwdec => _lastActiveHwdec;
  bool get hasNotified => _notifiedForCurrentDrop;

  void updateRequestedMode(FiraHwdecMode mode) {
    if (requestedMode == mode) return;
    requestedMode = mode;
    if (mode == FiraHwdecMode.software) {
      _notifiedForCurrentDrop = false;
    }
  }

  /// Suppresses fallback alerts during intentional SW switches (e.g. Android
  /// Dolby Vision Profile 5 libplacebo fix or user-initiated SW recovery).
  void setSuppressed(bool value) {
    suppressed = value;
  }

  void reset() {
    _lastActiveHwdec = null;
    _notifiedForCurrentDrop = false;
  }

  /// Records a raw `hwdec-current` observation and returns an [HwdecFallbackEvent]
  /// if an unexpected HW -> SW fallback just occurred.
  HwdecFallbackEvent? recordHwdecValue(
    String? rawValue, {
    bool videoReady = false,
  }) {
    final normalized = (rawValue ?? '').trim().toLowerCase();
    if (normalized.isEmpty) return null;

    if (normalized != 'no' && normalized != 'none' && normalized != 'auto') {
      _lastActiveHwdec = rawValue!.trim();
      _notifiedForCurrentDrop = false;
      return null;
    }

    if (requestedMode == FiraHwdecMode.software || suppressed) {
      return null;
    }

    if (normalized == 'no' || normalized == 'none') {
      if (_notifiedForCurrentDrop) return null;
      if (_lastActiveHwdec != null) {
        _notifiedForCurrentDrop = true;
        return HwdecFallbackEvent(
          reason: HwdecFallbackReason.runtimeDrop,
          previousDecoder: _lastActiveHwdec,
        );
      }
      if (videoReady) {
        _notifiedForCurrentDrop = true;
        return const HwdecFallbackEvent(
          reason: HwdecFallbackReason.initialFallback,
        );
      }
    }
    return null;
  }

  /// Attaches a real-time libmpv `hwdec-current` property observer and returns
  /// an idempotent cleanup callback (`unobserveProperty`).
  static Future<Future<void> Function()> observeHwdecCurrent(
    Player player,
    void Function(String rawValue) onChanged,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) {
      return () async {};
    }
    try {
      await platform.observeProperty('hwdec-current', (raw) async {
        onChanged(raw);
      });
      return () async {
        try {
          await platform.unobserveProperty('hwdec-current');
        } catch (_) {}
      };
    } catch (_) {
      return () async {};
    }
  }

  /// Builds a concise, localized non-intrusive toast/banner payload for [event].
  static FiraTransientFeedback buildFallbackToast(
    HwdecFallbackEvent event,
    Locale locale,
  ) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    final label = switch (locale.languageCode) {
      'zh' when isHant => '硬體解碼回落 · 已切換軟體解碼',
      'zh' => '硬件解码回落 · 已切换软件解码',
      'ja' => 'ハードウェアデコード失敗 · SW 再生に切替',
      _ => 'Hardware decode fallback · Switched to SW',
    };
    final subtitle = event.previousDecoder != null &&
            event.previousDecoder!.isNotEmpty
        ? '${event.previousDecoder} → SW'
        : null;
    return FiraTransientFeedback(
      icon: Icons.memory_rounded,
      label: label,
      subtitle: subtitle,
      accentColor: FiraPalette.darkFlameGold,
    );
  }
}
