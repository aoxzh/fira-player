// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Reference-counted Android WifiManager.MulticastLock wrapper for mDNS / SSDP /
// DLNA LAN discovery (`dev.fira.player/lan_discovery`). Gracefully no-ops on
// non-Android platforms or when Wi-Fi / channel support is unavailable.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// MethodChannel implemented by `FiraLanDiscoveryLockPlugin.kt`.
const String kLanDiscoveryLockChannelName = 'dev.fira.player/lan_discovery';

const MethodChannel _defaultChannel = MethodChannel(
  kLanDiscoveryLockChannelName,
);

MethodChannel _channelOverride = _defaultChannel;
bool? _isAndroidOverride;
int _activeHolders = 0;
bool _nativeHeld = false;
Future<void> _serial = Future<void>.value();

bool get _needsLock =>
    _isAndroidOverride ??
    (!kIsWeb &&
        Platform.isAndroid &&
        !Platform.environment.containsKey('FLUTTER_TEST'));

/// Overrides the platform channel and OS check for deterministic unit testing.
@visibleForTesting
void configureLanDiscoveryLockForTesting({
  MethodChannel? channel,
  bool? isAndroid,
}) {
  _channelOverride = channel ?? _defaultChannel;
  _isAndroidOverride = isAndroid;
  _activeHolders = 0;
  _nativeHeld = false;
  _serial = Future<void>.value();
}

/// Current in-process reference count (exposed for unit tests).
@visibleForTesting
int get lanMulticastLockRefCountForTesting => _activeHolders;

/// Acquires the reference-counted Android `MulticastLock` (no-op on other OSes).
Future<bool> acquireLanMulticastLock() {
  if (!_needsLock) return Future<bool>.value(false);
  final completer = Completer<bool>();
  _serial = _serial.then((_) async {
    _activeHolders += 1;
    if (_activeHolders == 1) {
      _nativeHeld = await _invoke('acquire');
    }
    completer.complete(_nativeHeld);
  });
  return completer.future;
}

/// Releases one reference to the Android `MulticastLock`; invokes native
/// `release` only when the final holder exits.
Future<void> releaseLanMulticastLock() {
  if (!_needsLock) return Future<void>.value();
  final completer = Completer<void>();
  _serial = _serial.then((_) async {
    if (_activeHolders <= 0) {
      completer.complete();
      return;
    }
    _activeHolders -= 1;
    if (_activeHolders == 0 && _nativeHeld) {
      _nativeHeld = false;
      await _invoke('release');
    }
    completer.complete();
  });
  return completer.future;
}

/// Runs [action] while holding a reference to the Android `MulticastLock`.
/// Safe to nest or run concurrently; always releases in `finally`.
Future<T> withLanMulticastLock<T>(Future<T> Function() action) async {
  if (!_needsLock) return action();
  await acquireLanMulticastLock();
  try {
    return await action();
  } finally {
    await releaseLanMulticastLock();
  }
}

Future<bool> _invoke(String method) async {
  try {
    return await _channelOverride.invokeMethod<bool>(method) ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException catch (e) {
    debugPrint('lan discovery: multicast lock $method failed: ${e.message}');
    return false;
  } catch (_) {
    return false;
  }
}
