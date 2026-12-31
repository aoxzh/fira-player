// Mobile fullscreen OSD status pill (live wall-clock HH:mm + battery %/charging
// + 1-tap orientation lock toggle) and orientation lock helper types.
// Zero hardcoded hex colors; strictly >= 48dp hit targets on mobile/TV.

import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'android_player_device_bridge.dart';

/// Mobile player screen orientation lock mode.
enum PlayerOrientationLock {
  auto,
  landscape,
  portrait;

  /// Cycles `auto -> landscape -> portrait -> auto`.
  PlayerOrientationLock next() => switch (this) {
    PlayerOrientationLock.auto => PlayerOrientationLock.landscape,
    PlayerOrientationLock.landscape => PlayerOrientationLock.portrait,
    PlayerOrientationLock.portrait => PlayerOrientationLock.auto,
  };

  /// Preferred [DeviceOrientation] list for `SystemChrome.setPreferredOrientations`.
  /// Empty list unlocks all system orientations (`auto`).
  List<DeviceOrientation> get preferredOrientations => switch (this) {
    PlayerOrientationLock.auto => const <DeviceOrientation>[],
    PlayerOrientationLock.landscape => const <DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ],
    PlayerOrientationLock.portrait => const <DeviceOrientation>[
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ],
  };

  IconData get icon => switch (this) {
    PlayerOrientationLock.auto => Icons.screen_rotation_rounded,
    PlayerOrientationLock.landscape => Icons.screen_lock_landscape_rounded,
    PlayerOrientationLock.portrait => Icons.screen_lock_portrait_rounded,
  };

  String localizedLabel(Locale locale) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => switch (this) {
        PlayerOrientationLock.auto => '自動旋轉',
        PlayerOrientationLock.landscape => '鎖定橫屏',
        PlayerOrientationLock.portrait => '鎖定豎屏',
      },
      'zh' => switch (this) {
        PlayerOrientationLock.auto => '自动旋转',
        PlayerOrientationLock.landscape => '锁定横屏',
        PlayerOrientationLock.portrait => '锁定竖屏',
      },
      'ja' => switch (this) {
        PlayerOrientationLock.auto => '自動回転',
        PlayerOrientationLock.landscape => '横画面ロック',
        PlayerOrientationLock.portrait => '縦画面ロック',
      },
      _ => switch (this) {
        PlayerOrientationLock.auto => 'Auto Rotate',
        PlayerOrientationLock.landscape => 'Landscape Lock',
        PlayerOrientationLock.portrait => 'Portrait Lock',
      },
    };
  }
}

/// Formats a [DateTime] into 24-hour `HH:mm` wall-clock text for fullscreen mobile HUD.
String formatMobileHudClock(DateTime time) {
  final hh = time.hour.toString().padLeft(2, '0');
  final mm = time.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

/// Picks the Material battery icon corresponding to [status].
IconData batteryStatusIcon(AndroidBatteryStatus status) {
  if (status.charging) return Icons.battery_charging_full_rounded;
  if (status.level >= 90) return Icons.battery_full_rounded;
  if (status.level >= 70) return Icons.battery_5_bar_rounded;
  if (status.level >= 45) return Icons.battery_4_bar_rounded;
  if (status.level >= 25) return Icons.battery_2_bar_rounded;
  if (status.level > 15) return Icons.battery_1_bar_rounded;
  return Icons.battery_alert_rounded;
}

/// Fullscreen mobile top-bar Liquid Glass pill displaying live wall-clock (`HH:mm`),
/// optional battery level/charging indicator, and 1-tap orientation lock button.
class OsdMobileSystemStatusPill extends StatefulWidget {
  const OsdMobileSystemStatusPill({
    super.key,
    required this.orientationLock,
    this.onToggleOrientationLock,
    this.batteryStatus,
    this.batteryStatusListenable,
    this.clock,
    this.compact = false,
  });

  final PlayerOrientationLock orientationLock;
  final VoidCallback? onToggleOrientationLock;
  final AndroidBatteryStatus? batteryStatus;
  final ValueListenable<AndroidBatteryStatus?>? batteryStatusListenable;
  final DateTime Function()? clock;
  final bool compact;

  @override
  State<OsdMobileSystemStatusPill> createState() =>
      _OsdMobileSystemStatusPillState();
}

class _OsdMobileSystemStatusPillState extends State<OsdMobileSystemStatusPill> {
  Timer? _clockTimer;
  late String _clockText;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _clockText = formatMobileHudClock(_now());
    _clockTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted) return;
      final next = formatMobileHudClock(_now());
      if (next != _clockText) {
        setState(() => _clockText = next);
      }
    });
  }

  @override
  void didUpdateWidget(covariant OsdMobileSystemStatusPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clock != widget.clock) {
      _clockText = formatMobileHudClock(_now());
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  Widget _buildContent(BuildContext context, AndroidBatteryStatus? battery) {
    final locale = Localizations.localeOf(context);
    final isLockedOrientation =
        widget.orientationLock != PlayerOrientationLock.auto;
    final batteryColor = battery == null
        ? Colors.white70
        : (battery.charging
            ? FiraPalette.darkCinemaCyan
            : (battery.level <= 15
                ? FiraPalette.darkFlameGold
                : Colors.white.withValues(alpha: 0.88)));

    return FiraGlassSurface(
      key: const Key('osd_mobile_status_pill'),
      tier: FiraGlassTier.pill,
      enableDesktopBlur: true,
      showSpecularRim: true,
      showShadow: false,
      tintColor: FiraPalette.darkSurfaceElevated,
      opacity: FiraGlassTokens.osdOpacity,
      padding: EdgeInsets.only(
        left: FiraSpacing.md,
        right: widget.onToggleOrientationLock != null ? 2 : FiraSpacing.md,
        top: 2,
        bottom: 2,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _clockText,
            key: const Key('osd_mobile_clock_text'),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.92),
              fontSize: widget.compact ? 11.5 : 12.5,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (battery != null) ...[
            const SizedBox(width: FiraSpacing.sm),
            Icon(
              batteryStatusIcon(battery),
              key: const Key('osd_mobile_battery_icon'),
              size: widget.compact ? 15 : 16,
              color: batteryColor,
            ),
            const SizedBox(width: 2),
            Text(
              '${battery.level}%',
              key: const Key('osd_mobile_battery_text'),
              style: TextStyle(
                color: batteryColor,
                fontSize: widget.compact ? 11 : 12,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
          if (widget.onToggleOrientationLock != null) ...[
            const SizedBox(width: 2),
            IconButton(
              key: const Key('osd_orientation_lock_btn'),
              tooltip: widget.orientationLock.localizedLabel(locale),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              padding: EdgeInsets.zero,
              onPressed: widget.onToggleOrientationLock,
              icon: Icon(
                widget.orientationLock.icon,
                size: 19,
                color: isLockedOrientation
                    ? FiraPalette.darkAccent
                    : Colors.white,
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = widget.batteryStatusListenable;
    if (listenable != null) {
      return ValueListenableBuilder<AndroidBatteryStatus?>(
        valueListenable: listenable,
        builder: (ctx, battery, _) =>
            _buildContent(ctx, battery ?? widget.batteryStatus),
      );
    }
    return _buildContent(context, widget.batteryStatus);
  }
}

/// Desktop bottom-bar mute button + inline volume slider.
class OsdDesktopVolumeRow extends StatelessWidget {
  const OsdDesktopVolumeRow({
    super.key,
    required this.volume,
    this.volumeListenable,
    required this.onToggleMute,
    this.onVolumeChanged,
  });

  final double volume;
  final ValueListenable<double>? volumeListenable;
  final VoidCallback onToggleMute;
  final ValueChanged<double>? onVolumeChanged;

  Widget _buildRow(BuildContext context, double vol) {
    final icon = vol <= 0
        ? Icons.volume_off_rounded
        : (vol < 50 ? Icons.volume_down_rounded : Icons.volume_up_rounded);
    final iconColor = vol > 100.5 ? FiraPalette.darkFlameGold : Colors.white;
    return RepaintBoundary(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            constraints: const BoxConstraints(
              minWidth: FiraSizes.touchTargetMin,
              minHeight: FiraSizes.touchTargetMin,
            ),
            onPressed: onToggleMute,
            icon: Icon(icon, color: iconColor),
          ),
          if (onVolumeChanged != null)
            SizedBox(
              width: 84,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                ),
                child: FiraSlider(
                  sliderKey: const Key('osd_desktop_volume_slider'),
                  value: vol.clamp(0.0, 100.0),
                  min: 0,
                  max: 100,
                  activeColor: iconColor,
                  inactiveColor: Colors.white24,
                  onChanged: onVolumeChanged,
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final listenable = volumeListenable;
    if (listenable != null) {
      return ValueListenableBuilder<double>(
        valueListenable: listenable,
        builder: (ctx, vol, _) => _buildRow(ctx, vol),
      );
    }
    return _buildRow(context, volume);
  }
}
