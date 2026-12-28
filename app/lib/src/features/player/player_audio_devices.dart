// Desktop audio output device switcher for Fira Player (v0.4.2 WS-4).
// Allows switching between Speakers / HDMI TV / Bluetooth Headphones mid-video
// via libmpv `audio-device-list` and `audio-device` without restarting playback.

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show immutable, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../theme/theme.dart';
import 'player_unified_drawer_copy.dart';

/// Broad hardware category inferred from libmpv device metadata for iconography.
enum FiraAudioDeviceKind {
  auto,
  hdmi,
  bluetooth,
  headphones,
  speakers,
}

/// Immutable representation of a single libmpv audio output device entry
/// parsed from `audio-device-list`.
@immutable
class FiraAudioDevice {
  const FiraAudioDevice({
    required this.name,
    required this.description,
  });

  /// Sentinel device name instructing libmpv to follow the OS default output.
  static const String autoDeviceName = 'auto';

  static const FiraAudioDevice auto = FiraAudioDevice(
    name: autoDeviceName,
    description: 'Autoselect device',
  );

  /// Backend identifier passed to libmpv `audio-device` (e.g. `wasapi/{...}`,
  /// `coreaudio/...`, `pulse/...`, or `auto`).
  final String name;

  /// Human-readable device label from the OS audio backend.
  final String description;

  bool get isAuto => name == autoDeviceName;

  /// Non-empty display label falling back to [name] when [description] is blank.
  String get displayLabel {
    final trimmed = description.trim();
    return trimmed.isNotEmpty ? trimmed : name;
  }

  /// Classifies the device for video-playback output iconography.
  FiraAudioDeviceKind get kind {
    if (isAuto) return FiraAudioDeviceKind.auto;
    final probe = '${name.toLowerCase()} ${description.toLowerCase()}';
    if (probe.contains('bluetooth') ||
        probe.contains('bthhfenum') ||
        probe.contains('airpods') ||
        probe.contains('wh-1000') ||
        probe.contains('wf-1000') ||
        probe.contains('buds') ||
        probe.contains('a2dp')) {
      return FiraAudioDeviceKind.bluetooth;
    }
    if (probe.contains('hdmi') ||
        probe.contains('displayport') ||
        probe.contains('nvidia high definition') ||
        probe.contains('amd high definition') ||
        probe.contains('intel(r) display') ||
        probe.contains('lg tv') ||
        probe.contains('sony tv') ||
        probe.contains('samsung') ||
        probe.contains('apple tv') ||
        probe.contains('e-arc') ||
        probe.contains('earc') ||
        probe.contains('spdif') ||
        probe.contains('optical')) {
      return FiraAudioDeviceKind.hdmi;
    }
    if (probe.contains('headphone') ||
        probe.contains('headset') ||
        probe.contains('earphone') ||
        probe.contains('耳机') ||
        probe.contains('耳機') ||
        probe.contains('ヘッドホン')) {
      return FiraAudioDeviceKind.headphones;
    }
    return FiraAudioDeviceKind.speakers;
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'description': description,
  };

  factory FiraAudioDevice.fromJson(Map<String, dynamic> json) {
    final rawName = (json['name']?.toString() ?? '').trim();
    final rawDesc = (json['description']?.toString() ?? '').trim();
    return FiraAudioDevice(
      name: rawName,
      description: rawDesc.isNotEmpty ? rawDesc : rawName,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is FiraAudioDevice &&
      other.name == name &&
      other.description == description;

  @override
  int get hashCode => Object.hash(name, description);

  @override
  String toString() =>
      'FiraAudioDevice(name: $name, description: $description)';
}

/// Snapshot returned by [MpvAudioDeviceController.queryDevices].
@immutable
class FiraAudioDeviceSnapshot {
  const FiraAudioDeviceSnapshot({
    this.devices = const [],
    this.activeDeviceName = FiraAudioDevice.autoDeviceName,
  });

  final List<FiraAudioDevice> devices;
  final String activeDeviceName;

  FiraAudioDevice? get activeDevice {
    for (final device in devices) {
      if (device.name == activeDeviceName) return device;
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    if (other is! FiraAudioDeviceSnapshot) return false;
    if (other.activeDeviceName != activeDeviceName) return false;
    if (other.devices.length != devices.length) return false;
    for (var i = 0; i < devices.length; i++) {
      if (other.devices[i] != devices[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(activeDeviceName, Object.hashAll(devices));
}

/// Parses libmpv `audio-device-list` from either a raw JSON string or a decoded
/// `List` into a deduplicated, immutable list of [FiraAudioDevice] entries.
List<FiraAudioDevice> parseMpvAudioDeviceList(dynamic raw) {
  if (raw == null) return const [];
  dynamic decoded = raw;
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return const [];
    }
  }
  if (decoded is! List) return const [];

  final seen = <String>{};
  final devices = <FiraAudioDevice>[];
  for (final item in decoded) {
    FiraAudioDevice? parsed;
    if (item is FiraAudioDevice) {
      final cleanName = item.name.trim();
      if (cleanName.isNotEmpty) {
        final cleanDesc = item.description.trim();
        parsed = FiraAudioDevice(
          name: cleanName,
          description: cleanDesc.isNotEmpty ? cleanDesc : cleanName,
        );
      }
    } else if (item is Map) {
      final cleanName = (item['name']?.toString() ?? '').trim();
      if (cleanName.isNotEmpty) {
        final cleanDesc = (item['description']?.toString() ?? '').trim();
        parsed = FiraAudioDevice(
          name: cleanName,
          description: cleanDesc.isNotEmpty ? cleanDesc : cleanName,
        );
      }
    }
    if (parsed != null && seen.add(parsed.name)) {
      devices.add(parsed);
    }
  }
  return List<FiraAudioDevice>.unmodifiable(devices);
}

/// Live libmpv desktop audio output device query & switching controller.
abstract final class MpvAudioDeviceController {
  /// Returns `true` on desktop targets (Windows / macOS / Linux) where
  /// libmpv exposes multi-device audio output routing.
  static bool isDesktopSupported({bool? isDesktopOverride}) {
    if (isDesktopOverride != null) return isDesktopOverride;
    return !kIsWeb &&
        (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
  }

  /// Sanitizes a target `audio-device` name before passing to libmpv.
  /// Returns `null` if the name contains control characters.
  static String? sanitizeDeviceName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return FiraAudioDevice.autoDeviceName;
    if (trimmed.contains('\r') ||
        trimmed.contains('\n') ||
        trimmed.contains('\u0000')) {
      return null;
    }
    return trimmed;
  }

  /// Queries `audio-device-list` and current `audio-device` using an injectable
  /// property reader (unit-testable without a native libmpv runtime).
  static Future<FiraAudioDeviceSnapshot> queryDevicesFromReader(
    Future<String?> Function(String property) getProperty,
  ) async {
    String? rawList;
    String? rawActive;
    try {
      rawList = await getProperty('audio-device-list');
    } catch (_) {}
    try {
      rawActive = await getProperty('audio-device');
    } catch (_) {}

    final devices = parseMpvAudioDeviceList(rawList);
    final activeTrimmed = (rawActive ?? '').trim();
    final activeName = activeTrimmed.isNotEmpty
        ? activeTrimmed
        : FiraAudioDevice.autoDeviceName;
    return FiraAudioDeviceSnapshot(
      devices: devices,
      activeDeviceName: activeName,
    );
  }

  /// Sets libmpv `audio-device` using an injectable property writer.
  static Future<bool> setAudioDeviceWithWriter(
    String name,
    Future<void> Function(String property, String value) setProperty,
  ) async {
    final sanitized = sanitizeDeviceName(name);
    if (sanitized == null) return false;
    try {
      await setProperty('audio-device', sanitized);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Reads available audio output devices and the active device from [player].
  static Future<FiraAudioDeviceSnapshot> queryDevices(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) {
      return const FiraAudioDeviceSnapshot();
    }
    return queryDevicesFromReader(platform.getProperty);
  }

  /// Switches the active libmpv audio output device live without restarting
  /// playback. Returns `true` when the property update succeeds.
  static Future<bool> setAudioDevice(Player player, String name) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return false;
    return setAudioDeviceWithWriter(name, platform.setProperty);
  }
}

/// Reusable desktop Audio Output Device section for [AudioDrawerTab].
class AudioOutputDeviceSection extends StatelessWidget {
  const AudioOutputDeviceSection({
    super.key,
    required this.devices,
    required this.activeDeviceName,
    required this.onSelectDevice,
    this.onRefreshDevices,
    this.isLoading = false,
  });

  final List<FiraAudioDevice> devices;
  final String activeDeviceName;
  final ValueChanged<String> onSelectDevice;
  final VoidCallback? onRefreshDevices;
  final bool isLoading;

  static ({
    String sectionTitle,
    String autoLabel,
    String refreshTooltip,
    String emptyLabel,
  }) _copyFor(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => (
        sectionTitle: '音訊輸出裝置',
        autoLabel: '系統預設 (自動)',
        refreshTooltip: '重新整理裝置列表',
        emptyLabel: '暫無可選音訊輸出裝置',
      ),
      'zh' => (
        sectionTitle: '音频输出设备',
        autoLabel: '系统默认 (自动)',
        refreshTooltip: '刷新设备列表',
        emptyLabel: '暂无可选音频输出设备',
      ),
      'ja' => (
        sectionTitle: '音声出力デバイス',
        autoLabel: 'システム既定 (自動)',
        refreshTooltip: 'デバイス一覧を更新',
        emptyLabel: '利用可能な出力デバイスがありません',
      ),
      _ => (
        sectionTitle: 'Audio Output Device',
        autoLabel: 'System Default (Auto)',
        refreshTooltip: 'Refresh audio devices',
        emptyLabel: 'No audio output devices reported',
      ),
    };
  }

  static IconData _iconFor(FiraAudioDeviceKind kind) => switch (kind) {
    FiraAudioDeviceKind.auto => Icons.settings_input_component_rounded,
    FiraAudioDeviceKind.hdmi => Icons.tv_rounded,
    FiraAudioDeviceKind.bluetooth => Icons.bluetooth_audio_rounded,
    FiraAudioDeviceKind.headphones => Icons.headphones_rounded,
    FiraAudioDeviceKind.speakers => Icons.speaker_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final copy = _copyFor(context);
    final colors = context.firaColors;
    final effectiveActive = activeDeviceName.trim().isEmpty
        ? FiraAudioDevice.autoDeviceName
        : activeDeviceName.trim();

    return Column(
      key: const Key('drawer_audio_device_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DrawerSectionTitle(
          copy.sectionTitle,
          trailing: onRefreshDevices == null
              ? null
              : IconButton(
                  key: const Key('drawer_audio_device_refresh'),
                  tooltip: copy.refreshTooltip,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  onPressed: isLoading ? null : onRefreshDevices,
                  icon: isLoading
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.accent,
                          ),
                        )
                      : Icon(
                          Icons.refresh_rounded,
                          size: 18,
                          color: colors.onSurfaceVariant,
                        ),
                ),
        ),
        if (devices.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: FiraSpacing.md),
            child: Text(
              copy.emptyLabel,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
            ),
          )
        else
          Column(
            key: const Key('drawer_audio_device_list'),
            children: [
              for (final device in devices)
                _AudioDeviceOptionTile(
                  key: Key('drawer_audio_device_${device.name}'),
                  device: device,
                  label: device.isAuto ? copy.autoLabel : device.displayLabel,
                  icon: _iconFor(device.kind),
                  selected: effectiveActive == device.name,
                  onTap: () => onSelectDevice(device.name),
                ),
            ],
          ),
        const SizedBox(height: FiraSpacing.md),
      ],
    );
  }
}

class _AudioDeviceOptionTile extends StatelessWidget {
  const _AudioDeviceOptionTile({
    super.key,
    required this.device,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final FiraAudioDevice device;
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
      child: Material(
        color: selected
            ? colors.accent.withValues(alpha: 0.14)
            : colors.surfaceVariant.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        child: InkWell(
          borderRadius: BorderRadius.circular(FiraRadius.control),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.sm + 4,
              vertical: FiraSpacing.sm,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(FiraRadius.control),
              border: Border.all(
                color: selected
                    ? colors.accent.withValues(alpha: 0.65)
                    : colors.surfaceVariant.withValues(alpha: 0.6),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: selected ? colors.accent : colors.onSurfaceVariant,
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? colors.onSurface : colors.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.xs),
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  size: 18,
                  color: selected ? colors.accent : colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
