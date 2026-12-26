// Lazy, idempotent initialization for MediaKit / libmpv and Blu-ray BD-J env.
// Defers mapping libmpv-2.dll (~42 MB on Windows) and scanning BD-J runtime
// directories until playback or live libmpv thumbnail extraction is actually
// requested.

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:media_kit/media_kit.dart';

import 'bluray_runtime.dart';

bool _mediaKitInitialized = false;
String? _resolvedLibmpvOverride;

String? Function() _bootstrapHook =
    () => BlurayRuntimeManager.instance.bootstrapBeforeMediaKit();
void Function({String? libmpv}) _ensureInitHook =
    ({String? libmpv}) => MediaKit.ensureInitialized(libmpv: libmpv);

/// Whether [ensureMediaKitInitialized] has completed in this process.
bool get isMediaKitInitialized => _mediaKitInitialized;

/// Optional drop-in `libmpv` override path discovered during bootstrap.
String? get resolvedLibmpvOverridePath => _resolvedLibmpvOverride;

/// Bootstraps the Blu-ray environment variables (`JAVA_HOME`, `LIBBLURAY_CP`,
/// cache roots) and initializes `MediaKit` once, right before first libmpv use.
///
/// Safe to call repeatedly from any player or thumbnail entry point.
String? ensureMediaKitInitialized() {
  if (_mediaKitInitialized) {
    return _resolvedLibmpvOverride;
  }
  final overridePath = _bootstrapHook();
  _resolvedLibmpvOverride = overridePath;
  _ensureInitHook(libmpv: overridePath);
  _mediaKitInitialized = true;
  return _resolvedLibmpvOverride;
}

@visibleForTesting
void resetMediaKitInitForTest({
  String? Function()? bootstrapper,
  void Function({String? libmpv})? initializer,
}) {
  _mediaKitInitialized = false;
  _resolvedLibmpvOverride = null;
  _bootstrapHook =
      bootstrapper ??
      () => BlurayRuntimeManager.instance.bootstrapBeforeMediaKit();
  _ensureInitHook =
      initializer ??
      ({String? libmpv}) => MediaKit.ensureInitialized(libmpv: libmpv);
}
