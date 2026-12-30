// Runtime image cache budget and lifecycle eviction helpers.
// Uses official PaintingBinding.instance.imageCache APIs to keep decoded
// raster memory bounded on desktop and mobile and release caches on background
// or OS memory-pressure notifications.

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/painting.dart' show ImageCache, PaintingBinding;

class FiraMemoryBudget {
  const FiraMemoryBudget._();

  /// Desktop decoded image cache cap: 180 entries / 44 MiB.
  static const int desktopImageCacheMaxEntries = 180;
  static const int desktopImageCacheMaxBytes = 44 << 20;

  /// Mobile decoded image cache cap: 120 entries / 32 MiB.
  static const int mobileImageCacheMaxEntries = 120;
  static const int mobileImageCacheMaxBytes = 32 << 20;

  static bool get _isDesktop {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  /// Applies bounded limits to Flutter's global decoded [ImageCache].
  static void configureImageCache({
    ImageCache? cache,
    bool? isDesktopOverride,
  }) {
    final target = cache ?? PaintingBinding.instance.imageCache;
    final desktop = isDesktopOverride ?? _isDesktop;
    target.maximumSize = desktop
        ? desktopImageCacheMaxEntries
        : mobileImageCacheMaxEntries;
    target.maximumSizeBytes = desktop
        ? desktopImageCacheMaxBytes
        : mobileImageCacheMaxBytes;
  }

  /// Releases idle decoded poster/backdrop bitmaps when entering video playback
  /// so poster-wall rasters do not remain pinned in RAM during 4K HDR playback.
  static void trimForVideoPlayback({ImageCache? cache}) {
    if (cache != null) {
      cache.clear();
      cache.clearLiveImages();
      return;
    }
    try {
      final target = PaintingBinding.instance.imageCache;
      target.clear();
      target.clearLiveImages();
    } catch (_) {
      // Safe no-op if Flutter binding is not initialized in pure-Dart tests.
    }
  }

  /// Releases cached decoded bitmaps when the app is hidden or paused.
  static void trimImageCacheOnBackground({ImageCache? cache}) {
    final target = cache ?? PaintingBinding.instance.imageCache;
    target.clear();
    target.clearLiveImages();
  }

  /// Releases cached decoded bitmaps on OS memory-pressure signals.
  static void handleMemoryPressure({ImageCache? cache}) {
    final target = cache ?? PaintingBinding.instance.imageCache;
    target.clear();
    target.clearLiveImages();
  }
}
