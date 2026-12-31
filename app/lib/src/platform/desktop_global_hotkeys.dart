// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Desktop system-wide global hotkeys host using Zero-FRB RPC keys via
// `FiraCoreService.getSetting` / `setSetting` (Windows / macOS / Linux only).

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../bridge/fira_core_service.dart';
import '../features/player/desktop_platform_bridge.dart';
import 'desktop_mini_mode_controller.dart';
import 'media_session_bridge.dart';

/// Zero-FRB query key returning the active global hotkey bindings as JSON.
const String kHotkeysGetQuery = '__fira_query__:hotkeys:get';

/// Zero-FRB query key draining fired hotkey actions as a JSON string array.
const String kHotkeysPollQuery = '__fira_query__:hotkeys:poll';

/// Zero-FRB command key setting custom global hotkey bindings as JSON.
const String kHotkeysSetCmd = '__fira_cmd__:hotkeys:set';

/// Zero-FRB command key resetting global hotkeys to platform defaults.
const String kHotkeysResetCmd = '__fira_cmd__:hotkeys:reset';

/// Default desktop polling cadence matching `fira-bridge` bounded queue.
const Duration kHotkeysPollInterval = Duration(milliseconds: 120);

/// Toggle actions deduplicated if repeated within the same drained poll batch.
const Set<String> _kDeduplicatedBatchActions = {
  'play_pause',
  'toggle_mute',
  'toggle_window',
  'toggle_mini_mode',
};

/// Single action -> key combination binding (`{"action":"...","spec":"..."}`).
@immutable
class HotkeyBinding {
  const HotkeyBinding({required this.action, required this.spec});

  final String action;
  final String spec;

  Map<String, String> toJson() => {'action': action, 'spec': spec};

  static HotkeyBinding? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final action = raw['action']?.toString().trim() ?? '';
    final spec = raw['spec']?.toString().trim() ?? '';
    if (action.isEmpty || spec.isEmpty) return null;
    return HotkeyBinding(action: action, spec: spec);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is HotkeyBinding && other.action == action && other.spec == spec;

  @override
  int get hashCode => Object.hash(action, spec);
}

/// Returns `true` for desktop OSes supported by `fira-bridge` global hotkeys.
bool isGlobalHotkeysSupportedPlatform(TargetPlatform platform) =>
    platform == TargetPlatform.windows ||
    platform == TargetPlatform.macOS ||
    platform == TargetPlatform.linux;

/// Decodes JSON returned by [kHotkeysGetQuery] cleanly (empty list on errors).
List<HotkeyBinding> parseHotkeyBindings(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [
      for (final entry in decoded) ?HotkeyBinding.fromJson(entry),
    ];
  } catch (_) {
    return const [];
  }
}

/// Decodes and per-batch deduplicates toggle actions returned by [kHotkeysPollQuery].
List<String> parsePolledHotkeyActions(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <String>[];
    final seenToggles = <String>{};
    for (final item in decoded) {
      final action = item?.toString().trim() ?? '';
      if (action.isEmpty) continue;
      if (_kDeduplicatedBatchActions.contains(action) &&
          !seenToggles.add(action)) {
        continue;
      }
      out.add(action);
    }
    return out;
  } catch (_) {
    return const [];
  }
}

void _defaultToggleMainWindow() {
  try {
    final window = WindowManager.instance.getCurrent();
    if (window == null) return;
    if (window.isVisible && !window.isMinimized) {
      window.hide();
    } else {
      if (window.isMinimized) window.restore();
      if (!window.isVisible) window.show();
      window.focus();
    }
  } catch (e) {
    debugPrint('global hotkey toggle_window failed: $e');
  }
}

/// Dispatches a single fired global hotkey [action] into live playback bridges
/// or window controls without touching `video_player_page.dart`.
bool dispatchGlobalHotkeyAction(
  String action, {
  FiraMediaSessionBridge? mediaBridge,
  DesktopPlatformBridge? desktopBridge,
  VoidCallback? onToggleWindow,
  VoidCallback? onToggleMiniMode,
  TargetPlatform? platformOverride,
}) {
  final platform = platformOverride ?? defaultTargetPlatform;
  final media = mediaBridge ?? FiraMediaSessionBridge.instance;
  final desktop = desktopBridge ?? DesktopPlatformBridge.instance;
  switch (action) {
    case 'play_pause':
    case 'seek_forward':
    case 'seek_backward':
    case 'next_episode':
    case 'previous':
    case 'toggle_mute':
      if (platform == TargetPlatform.windows || media.isSessionActive) {
        return media.dispatchLocalAction(action);
      }
      if (platform == TargetPlatform.macOS ||
          platform == TargetPlatform.linux ||
          desktop.isMediaSessionActive) {
        return desktop.dispatchMediaAction(action);
      }
      return false;
    case 'toggle_window':
      (onToggleWindow ?? _defaultToggleMainWindow)();
      return true;
    case 'toggle_mini_mode':
      if (onToggleMiniMode == null) return false;
      onToggleMiniMode();
      return true;
    default:
      return false;
  }
}

/// Polls fired hotkey actions from Rust Zero-FRB RPCs and updates bindings.
class DesktopGlobalHotkeysController {
  DesktopGlobalHotkeysController({
    required this.getSetting,
    required this.setSetting,
    this.pollInterval = kHotkeysPollInterval,
    this.onDispatch,
  });

  final Future<String?> Function(String key) getSetting;
  final Future<void> Function(String key, String value) setSetting;
  final Duration pollInterval;
  final ValueChanged<String>? onDispatch;

  Timer? _timer;
  bool _pollInFlight = false;
  bool _disposed = false;

  bool get isRunning => _timer != null;

  void start() {
    if (_disposed || _timer != null) return;
    _timer = Timer.periodic(pollInterval, (_) {
      unawaited(pollOnce());
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<List<HotkeyBinding>> getBindings() async {
    try {
      return parseHotkeyBindings(await getSetting(kHotkeysGetQuery));
    } catch (_) {
      return const [];
    }
  }

  Future<bool> setBindings(List<HotkeyBinding> bindings) async {
    try {
      final encoded = jsonEncode([for (final b in bindings) b.toJson()]);
      await setSetting(kHotkeysSetCmd, encoded);
      return true;
    } catch (e) {
      debugPrint('global hotkeys set failed: $e');
      return false;
    }
  }

  Future<bool> resetBindings() async {
    try {
      await setSetting(kHotkeysResetCmd, '');
      return true;
    } catch (e) {
      debugPrint('global hotkeys reset failed: $e');
      return false;
    }
  }

  /// Drains pending actions once with re-entrancy protection.
  Future<List<String>> pollOnce() async {
    if (_disposed || _pollInFlight) return const [];
    _pollInFlight = true;
    try {
      final raw = await getSetting(kHotkeysPollQuery);
      if (_disposed) return const [];
      final actions = parsePolledHotkeyActions(raw);
      for (final action in actions) {
        if (_disposed) break;
        if (onDispatch != null) {
          onDispatch!(action);
        } else {
          dispatchGlobalHotkeyAction(action);
        }
      }
      return actions;
    } catch (_) {
      return const [];
    } finally {
      _pollInFlight = false;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    stop();
  }
}

final desktopGlobalHotkeysControllerProvider =
    Provider<DesktopGlobalHotkeysController>((ref) {
      final core = ref.read(firaCoreProvider);
      final controller = DesktopGlobalHotkeysController(
        getSetting: core.getSetting,
        setSetting: core.setSetting,
        onDispatch: (action) => dispatchGlobalHotkeyAction(
          action,
          onToggleMiniMode: () =>
              unawaited(ref.read(desktopMiniModeProvider.notifier).toggle()),
        ),
      );
      ref.onDispose(controller.dispose);
      return controller;
    });

/// Root desktop listener mounted in `FiraApp`. Automatically no-ops on web,
/// mobile platforms, and inside `flutter test` runs.
final desktopGlobalHotkeysProvider = Provider<void>((ref) {
  if (kIsWeb ||
      Platform.environment.containsKey('FLUTTER_TEST') ||
      !isGlobalHotkeysSupportedPlatform(defaultTargetPlatform)) {
    return;
  }
  ref.watch(desktopGlobalHotkeysControllerProvider).start();
});
