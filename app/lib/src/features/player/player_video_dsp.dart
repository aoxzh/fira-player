// Video DSP, Geometry, Color EQ Presets, GPU Sharpen, Media3 Capability Policy,
// Zero-Reencode Clip Capture (`stream-record`), and Reusable Quick Controls Widget.
//
// Clean-room MPL-2.0 / LGPL-safe: strictly uses native libmpv VO/player
// properties (`video-rotate`, `video-crop`, `video-pan-x`, `video-pan-y`,
// `sharpen`, `deinterlace`, `stream-record`) and LGPL filters (`hflip`/`vflip`),
// avoiding all GPL-only FFmpeg filters.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import 'player_cinema_drawers.dart';
import 'player_engine_types.dart';
import 'player_pro_controls.dart';
import 'player_unified_drawer_copy.dart';

/// Shared SQLite setting key for persisted Video Picture EQ & GPU sharpen state.
const String kPlayerVideoEqSettingKey = 'player.video_eq';

/// Allowed linear video zoom range (`0.5x`–`3.0x`).
const double kVideoZoomMin = 0.5;
const double kVideoZoomMax = 3.0;

/// Minimum linear zoom above which 1-finger/mouse drag pans the zoomed frame.
const double kVideoPanDragZoomThreshold = 1.01;

/// Allowed native libmpv GPU `sharpen` range (`-1.0` soft .. `0.0` off .. `1.5` sharp).
const double kVideoSharpenMin = -1.0;
const double kVideoSharpenMax = 1.5;

/// Injectable libmpv property setter/getter signatures for pure-Dart unit testing.
typedef MpvPropertySetter = Future<void> Function(String key, String value);
typedef MpvPropertyGetter = Future<String?> Function(String key);

/// Formats a floating-point value for libmpv without emitting `-0.0000`.
String formatMpvFloat(double value, {int fractionDigits = 4}) {
  if (!value.isFinite) return '0';
  final normalized = value.abs() < 0.00005 ? 0.0 : value;
  return normalized == 0.0 ? '0' : normalized.toStringAsFixed(fractionDigits);
}

/// Clamps GPU `sharpen` into libmpv's safe range (`-1.0..1.5`).
double clampVideoSharpen(double value) =>
    value.isFinite ? value.clamp(kVideoSharpenMin, kVideoSharpenMax).toDouble() : 0.0;

/// LGPL-safe libmpv `vf` value for horizontal/vertical mirror flip (`hflip`/`vflip`).
String buildMpvMirrorVf(PlayerVideoTransform transform) {
  if (transform.mirrorHorizontal && transform.mirrorVertical) return 'hflip,vflip';
  if (transform.mirrorHorizontal) return 'hflip';
  if (transform.mirrorVertical) return 'vflip';
  return '';
}

/// Builds native libmpv properties for [PlayerVideoTransform] across both
/// `libmpvTexture` and `pcNativeHdrMpv` (`wid` native GPU surface).
Map<String, String> buildMpvTransformProperties(PlayerVideoTransform transform) =>
    <String, String>{
      'video-rotate': '${transform.rotationDegrees}',
      'vf': buildMpvMirrorVf(transform),
    };

/// Resolves effective Media3 `scaleX`/`scaleY` mirror booleans for a transform.
///
/// Media3 `SurfaceView` natively supports 0°/180° (180° = simultaneous H+V flip)
/// and horizontal/vertical mirror without leaving hardware HDR passthrough.
({bool horizontal, bool vertical}) resolveMedia3EffectiveMirror(
  PlayerVideoTransform transform,
) {
  if (transform.rotationDegrees == 180) {
    return (
      horizontal: !transform.mirrorHorizontal,
      vertical: !transform.mirrorVertical,
    );
  }
  return (horizontal: transform.mirrorHorizontal, vertical: transform.mirrorVertical);
}

/// Custom video crop aspect presets mapped to native libmpv `video-crop`
/// (LGPL-safe VO crop with deterministic centered geometry).
enum FiraVideoCropPreset {
  none,
  ratio16x9,
  ratio21x9,
  ratio235,
  ratio239,
  ratio4x3,
}

extension FiraVideoCropPresetX on FiraVideoCropPreset {
  double? get targetAspectRatio => switch (this) {
    FiraVideoCropPreset.none => null,
    FiraVideoCropPreset.ratio16x9 => 16.0 / 9.0,
    FiraVideoCropPreset.ratio21x9 => 21.0 / 9.0,
    FiraVideoCropPreset.ratio235 => 2.35,
    FiraVideoCropPreset.ratio239 => 2.39,
    FiraVideoCropPreset.ratio4x3 => 4.0 / 3.0,
  };

  String get shortLabel => switch (this) {
    FiraVideoCropPreset.none => 'Off',
    FiraVideoCropPreset.ratio16x9 => '16:9',
    FiraVideoCropPreset.ratio21x9 => '21:9',
    FiraVideoCropPreset.ratio235 => '2.35:1',
    FiraVideoCropPreset.ratio239 => '2.39:1',
    FiraVideoCropPreset.ratio4x3 => '4:3',
  };

  String localizedLabel(Locale locale) => this == FiraVideoCropPreset.none
      ? _t(locale, 'None', '不裁剪', '不裁剪', 'なし')
      : shortLabel;

  /// Cycles to the next crop preset (for keyboard shortcut cycling).
  FiraVideoCropPreset next() =>
      FiraVideoCropPreset.values[(index + 1) % FiraVideoCropPreset.values.length];

  /// Computes native libmpv `--video-crop` centered pixel geometry (`WxH+X+Y`).
  ///
  /// Returns `''` for [FiraVideoCropPreset.none] or when the source frame already
  /// matches the target ratio. Returns `null` when source dimensions are unknown.
  String? buildMpvVideoCropGeometry({
    required int? videoWidth,
    required int? videoHeight,
  }) {
    if (this == FiraVideoCropPreset.none) return '';
    final targetRatio = targetAspectRatio;
    if (targetRatio == null) return '';
    if (videoWidth == null || videoWidth <= 0 || videoHeight == null || videoHeight <= 0) {
      return null;
    }

    final srcRatio = videoWidth / videoHeight;
    if ((srcRatio - targetRatio).abs() < 0.005) return '';

    int alignEven(int v, int maxVal) {
      final clamped = v.clamp(2, maxVal);
      return (clamped > 2 && clamped.isOdd) ? clamped - 1 : clamped;
    }

    final int cropW;
    final int cropH;
    if (srcRatio > targetRatio) {
      cropH = videoHeight;
      cropW = alignEven((videoHeight * targetRatio).round(), videoWidth);
    } else {
      cropW = videoWidth;
      cropH = alignEven((videoWidth / targetRatio).round(), videoHeight);
    }

    if (cropW == videoWidth && cropH == videoHeight) return '';
    final offsetX = ((videoWidth - cropW) ~/ 2).clamp(0, videoWidth - cropW);
    final offsetY = ((videoHeight - cropH) ~/ 2).clamp(0, videoHeight - cropH);
    return '${cropW}x$cropH+$offsetX+$offsetY';
  }
}

/// 2D video pan offset state (`-1.0..1.0` normalized along X and Y).
///
/// Maps directly to libmpv `video-pan-x`/`video-pan-y` and to Android Media3
/// `setVideoPan(panX, panY)` where translation is clamped to `±(scale - 1) / 2`.
@immutable
class FiraVideoPanState {
  const FiraVideoPanState({double panX = 0.0, double panY = 0.0})
    : panX = panX < minPan ? minPan : (panX > maxPan ? maxPan : panX),
      panY = panY < minPan ? minPan : (panY > maxPan ? maxPan : panY);

  static const double minPan = -1.0;
  static const double maxPan = 1.0;

  /// Default normalized step per `Alt+Arrow` keyboard nudge.
  static const double defaultStep = 0.08;

  final double panX;
  final double panY;

  bool get isCentered => panX.abs() < 0.0005 && panY.abs() < 0.0005;

  /// Returns `true` when 1-finger/mouse drag should pan zoomed video (`zoom > 1.01`).
  static bool canPanAtZoom(double zoom) =>
      zoom.isFinite && zoom > kVideoPanDragZoomThreshold;

  /// Maximum normalized translation fraction on a scaled viewport (`(scale - 1) / 2`).
  static double maxNormalizedPanForZoom(double zoom) {
    if (!zoom.isFinite || zoom <= 1.0) return 0.0;
    return ((zoom - 1.0) / 2.0).clamp(0.0, maxPan).toDouble();
  }

  FiraVideoPanState copyWith({double? panX, double? panY}) => FiraVideoPanState(
    panX: _sanitizePan(panX ?? this.panX),
    panY: _sanitizePan(panY ?? this.panY),
  );

  /// Nudges pan by `(dx, dy)`, optionally clamping to [zoom] overflow bounds.
  FiraVideoPanState stepped({double dx = 0.0, double dy = 0.0, double? zoom}) {
    final next = FiraVideoPanState(
      panX: _sanitizePan(panX + dx),
      panY: _sanitizePan(panY + dy),
    );
    return zoom == null ? next : next.clampedForZoom(zoom);
  }

  /// Keyboard `Alt+Left` / `Alt+Right` / `Alt+Up` / `Alt+Down` / `Alt+0` helpers.
  FiraVideoPanState panLeft({double step = defaultStep, double? zoom}) =>
      stepped(dx: -step.abs(), zoom: zoom);
  FiraVideoPanState panRight({double step = defaultStep, double? zoom}) =>
      stepped(dx: step.abs(), zoom: zoom);
  FiraVideoPanState panUp({double step = defaultStep, double? zoom}) =>
      stepped(dy: -step.abs(), zoom: zoom);
  FiraVideoPanState panDown({double step = defaultStep, double? zoom}) =>
      stepped(dy: step.abs(), zoom: zoom);
  FiraVideoPanState reset() => const FiraVideoPanState();

  /// Clamps `(panX, panY)` to the visible overflow margin `±(zoom - 1) / 2`.
  FiraVideoPanState clampedForZoom(double zoom) {
    final limit = maxNormalizedPanForZoom(zoom);
    if (limit <= 0.0) return const FiraVideoPanState();
    return FiraVideoPanState(
      panX: panX.clamp(-limit, limit).toDouble(),
      panY: panY.clamp(-limit, limit).toDouble(),
    );
  }

  /// Applies a 1-finger or mouse pointer drag [delta] in logical viewport pixels
  /// when [canPanAtZoom] is `true`; returns unchanged state otherwise.
  FiraVideoPanState applyViewportDrag({
    required Offset delta,
    required Size viewportSize,
    required double zoom,
  }) {
    if (!canPanAtZoom(zoom)) return this;
    if (viewportSize.width <= 0 || viewportSize.height <= 0) return this;
    return stepped(
      dx: delta.dx / viewportSize.width,
      dy: delta.dy / viewportSize.height,
      zoom: zoom,
    );
  }

  /// Maps to native libmpv `video-pan-x` / `video-pan-y` properties.
  Map<String, String> toMpvProperties() => <String, String>{
    'video-pan-x': formatMpvFloat(panX),
    'video-pan-y': formatMpvFloat(panY),
  };

  /// Computes normalized `(tx, ty)` fractions for Android Media3 `aspectContainer`
  /// clamped to `±(zoom - 1) / 2`.
  ({double tx, double ty}) toMedia3TranslationFraction(double zoom) {
    final clamped = clampedForZoom(zoom);
    return (tx: clamped.panX, ty: clamped.panY);
  }

  static double _sanitizePan(double v) =>
      v.isFinite ? v.clamp(minPan, maxPan).toDouble() : 0.0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FiraVideoPanState &&
          (other.panX - panX).abs() < 0.0001 &&
          (other.panY - panY).abs() < 0.0001);

  @override
  int get hashCode =>
      Object.hash(panX.toStringAsFixed(4), panY.toStringAsFixed(4));
}

/// Curated Color Picture EQ presets (`standard`, `cinema`, `vivid`, `night`, `warm`, `cool`).
enum FiraVideoEqPreset { standard, cinema, vivid, night, warm, cool }

extension FiraVideoEqPresetX on FiraVideoEqPreset {
  FiraVideoEqState get eqState => switch (this) {
    FiraVideoEqPreset.standard => const FiraVideoEqState(),
    FiraVideoEqPreset.cinema => const FiraVideoEqState(
      brightness: -2, contrast: 8, saturation: 4, gamma: -4, hue: 0,
    ),
    FiraVideoEqPreset.vivid => const FiraVideoEqState(
      brightness: 2, contrast: 12, saturation: 18, gamma: 2, hue: 0,
    ),
    FiraVideoEqPreset.night => const FiraVideoEqState(
      brightness: -10, contrast: -6, saturation: -8, gamma: -8, hue: 0,
    ),
    FiraVideoEqPreset.warm => const FiraVideoEqState(
      brightness: 0, contrast: 4, saturation: 6, gamma: 2, hue: -6,
    ),
    FiraVideoEqPreset.cool => const FiraVideoEqState(
      brightness: 0, contrast: 6, saturation: 4, gamma: 0, hue: 6,
    ),
  };

  String localizedLabel(Locale locale) => switch (this) {
    FiraVideoEqPreset.standard => _t(locale, 'Standard', '标准', '標準', '標準'),
    FiraVideoEqPreset.cinema => _t(locale, 'Cinema', '影院', '影院', 'シネマ'),
    FiraVideoEqPreset.vivid => _t(locale, 'Vivid', '鲜艳', '鮮豔', '鮮やか'),
    FiraVideoEqPreset.night => _t(locale, 'Night', '夜间', '夜間', 'ナイト'),
    FiraVideoEqPreset.warm => _t(locale, 'Warm', '暖色', '暖色', '暖色'),
    FiraVideoEqPreset.cool => _t(locale, 'Cool', '冷色', '冷色', '寒色'),
  };
}

/// Returns the matching [FiraVideoEqPreset] for [eq], or `null` if customized.
FiraVideoEqPreset? matchVideoEqPreset(FiraVideoEqState eq) {
  for (final preset in FiraVideoEqPreset.values) {
    if (preset.eqState == eq) return preset;
  }
  return null;
}

/// Persisted Video Picture EQ + GPU Sharpen bundle (`player.video_eq` JSON).
@immutable
class FiraPersistedVideoEq {
  const FiraPersistedVideoEq({
    this.eq = const FiraVideoEqState(),
    double sharpen = 0.0,
  }) : sharpen = sharpen < kVideoSharpenMin
           ? kVideoSharpenMin
           : (sharpen > kVideoSharpenMax ? kVideoSharpenMax : sharpen);

  final FiraVideoEqState eq;
  final double sharpen;

  FiraVideoEqPreset? get matchedPreset => matchVideoEqPreset(eq);
  bool get isDefault => eq.isDefault && sharpen.abs() < 0.005;

  FiraPersistedVideoEq copyWith({FiraVideoEqState? eq, double? sharpen}) =>
      FiraPersistedVideoEq(
        eq: eq ?? this.eq,
        sharpen: clampVideoSharpen(sharpen ?? this.sharpen),
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    ...eq.toJson(),
    'sharpen': double.parse(sharpen.toStringAsFixed(3)),
    if (matchedPreset != null) 'preset': matchedPreset!.name,
  };

  String toJsonString() => jsonEncode(toJson());

  factory FiraPersistedVideoEq.fromJson(Map<String, dynamic> json) {
    final sharpenRaw = json['sharpen'];
    return FiraPersistedVideoEq(
      eq: FiraVideoEqState.fromJson(json),
      sharpen: sharpenRaw is num ? clampVideoSharpen(sharpenRaw.toDouble()) : 0.0,
    );
  }

  static FiraPersistedVideoEq decodeJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const FiraPersistedVideoEq();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return FiraPersistedVideoEq.fromJson(decoded);
      }
      if (decoded is Map) {
        return FiraPersistedVideoEq.fromJson(
          decoded.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
    } catch (_) {}
    return const FiraPersistedVideoEq();
  }

  static Future<FiraPersistedVideoEq> load(FiraCoreService core) async {
    try {
      return decodeJsonString(await core.getSetting(kPlayerVideoEqSettingKey));
    } catch (_) {
      return const FiraPersistedVideoEq();
    }
  }

  Future<void> save(FiraCoreService core) async {
    try {
      await core.setSetting(kPlayerVideoEqSettingKey, toJsonString());
    } catch (_) {}
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FiraPersistedVideoEq &&
          other.eq == eq &&
          (other.sharpen - sharpen).abs() < 0.001);

  @override
  int get hashCode => Object.hash(eq, sharpen.toStringAsFixed(3));
}

/// Capability metadata reported by Android Media3 `FiraMedia3Controller`.
@immutable
class FiraMedia3DspCapabilities {
  const FiraMedia3DspCapabilities({
    this.supportsMirror = true,
    this.supportsPan = true,
    this.supportsZoom = true,
    this.supportsRotate180 = true,
    this.supportsRotate90Or270 = false,
    this.supportsVideoEq = false,
    this.supportsSharpen = false,
    this.supportsCropPreset = false,
    this.supportsScreenshot = true,
  });

  final bool supportsMirror;
  final bool supportsPan;
  final bool supportsZoom;
  final bool supportsRotate180;
  final bool supportsRotate90Or270;
  final bool supportsVideoEq;
  final bool supportsSharpen;
  final bool supportsCropPreset;
  final bool supportsScreenshot;

  factory FiraMedia3DspCapabilities.fromMap(Map<dynamic, dynamic> raw) =>
      FiraMedia3DspCapabilities(
        supportsMirror: raw['supportsMirror'] != false,
        supportsPan: raw['supportsPan'] != false,
        supportsZoom: raw['supportsZoom'] != false,
        supportsRotate180: raw['supportsRotate180'] != false,
        supportsRotate90Or270: raw['supportsRotate90Or270'] == true,
        supportsVideoEq: raw['supportsVideoEq'] == true,
        supportsSharpen: raw['supportsSharpen'] == true,
        supportsCropPreset: raw['supportsCropPreset'] == true,
        supportsScreenshot: raw['supportsScreenshot'] != false,
      );

  Map<String, bool> toMap() => <String, bool>{
    'supportsMirror': supportsMirror,
    'supportsPan': supportsPan,
    'supportsZoom': supportsZoom,
    'supportsRotate180': supportsRotate180,
    'supportsRotate90Or270': supportsRotate90Or270,
    'supportsVideoEq': supportsVideoEq,
    'supportsSharpen': supportsSharpen,
    'supportsCropPreset': supportsCropPreset,
    'supportsScreenshot': supportsScreenshot,
  };
}

/// Action Flutter should take when a Video DSP feature is requested on Media3.
enum FiraMedia3DspAction { applyNative, fallbackToLibmpv, showHdrPassthroughNotice }

/// Policy evaluation result for Video DSP requests while Android Media3 is active.
@immutable
class FiraMedia3DspPolicyResult {
  const FiraMedia3DspPolicyResult({
    required this.action,
    this.reason,
    this.unsupportedFeatures = const <String>[],
  });

  final FiraMedia3DspAction action;
  final String? reason;
  final List<String> unsupportedFeatures;

  bool get canApplyNatively => action == FiraMedia3DspAction.applyNative;
  bool get requiresFallback => action == FiraMedia3DspAction.fallbackToLibmpv;
  bool get shouldShowHdrNotice =>
      action == FiraMedia3DspAction.showHdrPassthroughNotice;

  String localizedNotice(Locale locale) {
    final tag = unsupportedFeatures.isEmpty
        ? (reason ?? 'Video DSP')
        : unsupportedFeatures.join(' / ');
    return _t(
      locale,
      'Native HDR passthrough does not support $tag. Switch to libmpv to apply.',
      '原生 HDR 直出模式暂不支持 $tag，可切换至 libmpv 引擎生效。',
      '原生 HDR 直出模式暫不支援 $tag，可切換至 libmpv 引擎生效。',
      'ネイティブ HDR パススルーでは $tag に対応していません。libmpv に切り替えて適用してください。',
    );
  }
}

/// Evaluates whether Android Media3 can apply the requested Video DSP state
/// natively, should fall back to `libmpvTexture` (`auto`), or show an HDR notice (`nativeHdr`).
FiraMedia3DspPolicyResult evaluateMedia3VideoDspPolicy({
  required FiraPlaybackBackendMode backendMode,
  PlayerVideoTransform transform = const PlayerVideoTransform(),
  FiraVideoEqState videoEq = const FiraVideoEqState(),
  double sharpen = 0.0,
  FiraVideoCropPreset cropPreset = FiraVideoCropPreset.none,
  FiraMedia3DspCapabilities capabilities = const FiraMedia3DspCapabilities(),
}) {
  final unsupported = <String>[];
  final deg = transform.rotationDegrees;
  if ((deg == 90 || deg == 270) && !capabilities.supportsRotate90Or270) {
    unsupported.add('90°/270° Rotate');
  } else if (deg == 180 && !capabilities.supportsRotate180) {
    unsupported.add('180° Rotate');
  }
  if ((transform.mirrorHorizontal || transform.mirrorVertical) &&
      !capabilities.supportsMirror) {
    unsupported.add('Mirror Flip');
  }
  if (!videoEq.isDefault && !capabilities.supportsVideoEq) {
    unsupported.add('Video EQ');
  }
  if (clampVideoSharpen(sharpen).abs() > 0.005 && !capabilities.supportsSharpen) {
    unsupported.add('GPU Sharpen');
  }
  if (cropPreset != FiraVideoCropPreset.none && !capabilities.supportsCropPreset) {
    unsupported.add('Video Crop');
  }

  if (unsupported.isEmpty) {
    return const FiraMedia3DspPolicyResult(action: FiraMedia3DspAction.applyNative);
  }

  final reason = '${unsupported.first} → libmpv';
  return FiraMedia3DspPolicyResult(
    action: backendMode == FiraPlaybackBackendMode.nativeHdr
        ? FiraMedia3DspAction.showHdrPassthroughNotice
        : FiraMedia3DspAction.fallbackToLibmpv,
    reason: reason,
    unsupportedFeatures: List<String>.unmodifiable(unsupported),
  );
}

/// Structured result for Android Media3 `PixelCopy` screenshot capture.
@immutable
class FiraMedia3ScreenshotResult {
  const FiraMedia3ScreenshotResult({this.bytes, this.errorCode, this.errorMessage});

  final Uint8List? bytes;
  final String? errorCode;
  final String? errorMessage;

  bool get isSuccess => bytes != null && bytes!.isNotEmpty;
  bool get isDrmProtected =>
      errorCode == 'DRM_PROTECTED' || errorCode == 'DRM_OR_INVALID_SURFACE';
  bool get isSurfaceNotReady => errorCode == 'SURFACE_NOT_READY';
}

/// Lossless zero-reencode clip capture controller powered by libmpv's built-in
/// LGPL `stream-record` property (VLC Red Record Button parity).
///
/// Saves remuxed clips into `Documents/FiraClips/<title>_<timestamp>.<ext>`.
class MpvStreamRecorder extends ChangeNotifier {
  MpvStreamRecorder({this.documentsDirResolver, this.setPropertyOverride});

  final Future<Directory> Function()? documentsDirResolver;
  final MpvPropertySetter? setPropertyOverride;

  bool _isRecording = false;
  bool _disposed = false;
  String? _activeOutputPath;
  DateTime? _startedAt;

  bool get isRecording => _isRecording;
  bool get isDisposed => _disposed;
  String? get activeOutputPath => _activeOutputPath;
  DateTime? get startedAt => _startedAt;
  Duration get elapsed =>
      _startedAt == null ? Duration.zero : DateTime.now().difference(_startedAt!);

  void _safeNotifyListeners() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  static String resolveContainerExtension(String? containerOrUri) {
    final lower = (containerOrUri ?? '').trim().toLowerCase();
    if (lower.endsWith('.mp4') ||
        lower.endsWith('.m4v') ||
        lower.endsWith('.mov') ||
        lower == 'mp4' ||
        lower == 'mov') {
      return 'mp4';
    }
    if (lower.endsWith('.ts') ||
        lower.endsWith('.m2ts') ||
        lower.endsWith('.mts') ||
        lower == 'mpegts' ||
        lower == 'ts') {
      return 'ts';
    }
    if (lower.endsWith('.webm') || lower == 'webm') return 'webm';
    return 'mkv';
  }

  static String buildClipFilename({
    required String title,
    String? container,
    DateTime? now,
  }) {
    final safe = title.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_').trim();
    final stem = safe.isEmpty ? 'fira_clip' : safe;
    final stamp =
        (now ?? DateTime.now()).toIso8601String().replaceAll(':', '-').split('.').first;
    return '${stem}_$stamp.${resolveContainerExtension(container)}';
  }

  static Future<Directory> resolveClipsDirectory({
    Future<Directory> Function()? documentsDirResolver,
  }) async {
    final docs = await (documentsDirResolver ?? getApplicationDocumentsDirectory)();
    final dir = Directory('${docs.path}${Platform.pathSeparator}FiraClips');
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  Future<bool> _writeStreamRecordProperty(Player? player, String value) async {
    final override = setPropertyOverride;
    if (override != null) {
      await override('stream-record', value);
      return true;
    }
    final platform = player?.platform;
    if (platform is! NativePlayer) return false;
    await platform.setProperty('stream-record', value);
    return true;
  }

  /// Starts zero-reencode clip capture via libmpv `stream-record`.
  Future<String?> start(
    Player? player, {
    required String title,
    String? container,
    DateTime? now,
  }) async {
    if (_disposed) return null;
    if (_isRecording && _activeOutputPath != null) return _activeOutputPath;
    try {
      final dir = await resolveClipsDirectory(documentsDirResolver: documentsDirResolver);
      if (_disposed) return null;
      final name = buildClipFilename(title: title, container: container, now: now);
      final outputPath = '${dir.path}${Platform.pathSeparator}$name';
      if (!await _writeStreamRecordProperty(player, outputPath)) return null;
      if (_disposed) {
        try {
          await _writeStreamRecordProperty(player, '');
        } catch (_) {}
        return null;
      }
      _isRecording = true;
      _activeOutputPath = outputPath;
      _startedAt = now ?? DateTime.now();
      _safeNotifyListeners();
      return outputPath;
    } catch (_) {
      return null;
    }
  }

  /// Stops active `stream-record` capture cleanly (`stream-record=""`).
  Future<String?> stop(Player? player) async {
    if (!_isRecording) return null;
    final savedPath = _activeOutputPath;
    _isRecording = false;
    _activeOutputPath = null;
    _startedAt = null;
    try {
      await _writeStreamRecordProperty(player, '');
    } catch (_) {}
    _safeNotifyListeners();
    return savedPath;
  }

  /// One-tap toggle helper for the VLC-style Record button.
  Future<({bool started, String? path})> toggle(
    Player? player, {
    required String title,
    String? container,
    DateTime? now,
  }) async {
    if (_isRecording) return (started: false, path: await stop(player));
    final path = await start(player, title: title, container: container, now: now);
    return (started: path != null, path: path);
  }
}

/// Reusable Video DSP Quick Controls block ready to drop into `VideoDrawerTab`
/// without bloating `player_unified_drawer_tabs.dart` over 1000 lines.
class VideoDspQuickControlsSection extends StatelessWidget {
  const VideoDspQuickControlsSection({
    super.key,
    required this.videoEq,
    required this.onVideoEqChanged,
    this.sharpen = 0.0,
    this.onSharpenChanged,
    this.cropPreset = FiraVideoCropPreset.none,
    this.onCropPresetChanged,
    this.transform = const PlayerVideoTransform(),
    this.onTransformChanged,
    this.pan = const FiraVideoPanState(),
    this.videoZoom = 1.0,
    this.onResetPan,
    this.deinterlaceMode = FiraDeinterlaceMode.auto,
    this.onDeinterlaceModeChanged,
    this.media3Notice,
    this.onSwitchToLibmpv,
  });

  final FiraVideoEqState videoEq;
  final ValueChanged<FiraVideoEqState> onVideoEqChanged;
  final double sharpen;
  final ValueChanged<double>? onSharpenChanged;
  final FiraVideoCropPreset cropPreset;
  final ValueChanged<FiraVideoCropPreset>? onCropPresetChanged;
  final PlayerVideoTransform transform;
  final ValueChanged<PlayerVideoTransform>? onTransformChanged;
  final FiraVideoPanState pan;
  final double videoZoom;
  final VoidCallback? onResetPan;
  final FiraDeinterlaceMode deinterlaceMode;
  final ValueChanged<FiraDeinterlaceMode>? onDeinterlaceModeChanged;
  final FiraMedia3DspPolicyResult? media3Notice;
  final VoidCallback? onSwitchToLibmpv;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final matchedPreset = matchVideoEqPreset(videoEq);
    final clampedSharpen = clampVideoSharpen(sharpen);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (media3Notice != null && media3Notice!.shouldShowHdrNotice) ...[
          Container(
            key: const Key('dsp_media3_hdr_notice'),
            width: double.infinity,
            padding: const EdgeInsets.all(FiraSpacing.sm + 2),
            decoration: BoxDecoration(
              color: colors.surfaceVariant.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(FiraRadius.card),
              border: Border.all(color: colors.flameGold.withValues(alpha: 0.5)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.hdr_on_rounded, size: 16, color: colors.flameGold),
                    const SizedBox(width: FiraSpacing.xs + 2),
                    Expanded(
                      child: Text(
                        media3Notice!.localizedNotice(locale),
                        style: TextStyle(fontSize: 12, color: colors.onSurface),
                      ),
                    ),
                  ],
                ),
                if (onSwitchToLibmpv != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      key: const Key('dsp_media3_switch_libmpv_btn'),
                      onPressed: onSwitchToLibmpv,
                      icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                      label: Text(_t(locale, 'Switch to libmpv', '切换至 libmpv', '切換至 libmpv', 'libmpv に切替')),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
        ],

        DrawerSectionTitle(
          _t(locale, 'Color EQ Presets', '画面色彩预设', '畫面色彩預設', '画質プリセット'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlayerTrackBadgePill(
                label: matchedPreset?.localizedLabel(locale) ??
                    _t(locale, 'Custom', '自定义', '自訂', 'カスタム'),
                tone: videoEq.isDefault
                    ? PlayerTrackBadgeTone.neutral
                    : PlayerTrackBadgeTone.gold,
              ),
              if (!videoEq.isDefault) ...[
                const SizedBox(width: FiraSpacing.xs),
                TextButton(
                  key: const Key('dsp_eq_reset_btn'),
                  onPressed: () => onVideoEqChanged(const FiraVideoEqState()),
                  child: Text(_resetLabel(locale)),
                ),
              ],
            ],
          ),
        ),
        Wrap(
          spacing: FiraSpacing.xs,
          runSpacing: FiraSpacing.xs,
          children: [
            for (final preset in FiraVideoEqPreset.values)
              ChoiceChip(
                key: Key('dsp_eq_preset_${preset.name}'),
                label: Text(preset.localizedLabel(locale)),
                selected: matchedPreset == preset,
                onSelected: (_) => onVideoEqChanged(preset.eqState),
              ),
          ],
        ),

        if (onSharpenChanged != null) ...[
          const SizedBox(height: FiraSpacing.md),
          DrawerSectionTitle(
            _t(locale, 'GPU Sharpen', 'GPU 锐化', 'GPU 銳化', 'GPU シャープネス'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PlayerTrackBadgePill(
                  label: clampedSharpen > 0.005
                      ? '+${clampedSharpen.toStringAsFixed(2)}'
                      : (clampedSharpen < -0.005 ? clampedSharpen.toStringAsFixed(2) : '0.00'),
                  tone: clampedSharpen.abs() > 0.005
                      ? PlayerTrackBadgeTone.cyan
                      : PlayerTrackBadgeTone.neutral,
                ),
                if (clampedSharpen.abs() > 0.005) ...[
                  const SizedBox(width: FiraSpacing.xs),
                  TextButton(
                    key: const Key('dsp_sharpen_reset_btn'),
                    onPressed: () => onSharpenChanged!(0.0),
                    child: Text(_resetLabel(locale)),
                  ),
                ],
              ],
            ),
          ),
          Row(
            children: [
              const Text('-1.0', style: TextStyle(fontSize: 11.5)),
              Expanded(
                child: FiraSlider(
                  sliderKey: const Key('dsp_sharpen_slider'),
                  value: clampedSharpen,
                  min: kVideoSharpenMin,
                  max: kVideoSharpenMax,
                  divisions: 50,
                  label: clampedSharpen.toStringAsFixed(2),
                  onChanged: (v) => onSharpenChanged!((v * 20).round() / 20.0),
                ),
              ),
              const Text('+1.5', style: TextStyle(fontSize: 11.5)),
            ],
          ),
        ],

        if (onCropPresetChanged != null) ...[
          const SizedBox(height: FiraSpacing.sm),
          DrawerSectionTitle(
            _t(locale, 'Video Crop', '画面裁剪', '畫面裁剪', 'クロップ'),
            trailing: cropPreset != FiraVideoCropPreset.none
                ? PlayerTrackBadgePill(
                    label: cropPreset.shortLabel,
                    tone: PlayerTrackBadgeTone.accent,
                  )
                : null,
          ),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final preset in FiraVideoCropPreset.values)
                ChoiceChip(
                  key: Key('dsp_crop_${preset.name}'),
                  label: Text(preset.localizedLabel(locale)),
                  selected: cropPreset == preset,
                  onSelected: (_) => onCropPresetChanged!(preset),
                ),
            ],
          ),
        ],

        if (onTransformChanged != null || onResetPan != null) ...[
          const SizedBox(height: FiraSpacing.md),
          DrawerSectionTitle(
            _t(locale, 'Rotate & Flip', '旋转与镜像', '旋轉與鏡像', '回転・反転'),
            trailing: !transform.isIdentity || !pan.isCentered
                ? PlayerTrackBadgePill(
                    label: _geometrySummary(transform, pan),
                    tone: PlayerTrackBadgeTone.accent,
                  )
                : null,
          ),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              if (onTransformChanged != null) ...[
                OutlinedButton.icon(
                  key: const Key('dsp_rotate_btn'),
                  onPressed: () => onTransformChanged!(transform.rotateNext()),
                  icon: const Icon(Icons.rotate_right_rounded, size: 16),
                  label: Text('${transform.rotationDegrees}°'),
                ),
                FilterChip(
                  key: const Key('dsp_flip_h_btn'),
                  avatar: const Icon(Icons.flip_rounded, size: 16),
                  label: Text(_t(locale, 'Flip H', '水平镜像', '水平鏡像', '左右反転')),
                  selected: transform.mirrorHorizontal,
                  onSelected: (_) =>
                      onTransformChanged!(transform.toggleMirrorHorizontal()),
                ),
                FilterChip(
                  key: const Key('dsp_flip_v_btn'),
                  avatar: const Icon(Icons.swap_vert_rounded, size: 16),
                  label: Text(_t(locale, 'Flip V', '垂直翻转', '垂直翻轉', '上下反転')),
                  selected: transform.mirrorVertical,
                  onSelected: (_) =>
                      onTransformChanged!(transform.toggleMirrorVertical()),
                ),
                if (!transform.isIdentity)
                  TextButton(
                    key: const Key('dsp_transform_reset_btn'),
                    onPressed: () => onTransformChanged!(transform.reset()),
                    child: Text(_resetLabel(locale)),
                  ),
              ],
              if (onResetPan != null &&
                  (!pan.isCentered || FiraVideoPanState.canPanAtZoom(videoZoom)))
                OutlinedButton.icon(
                  key: const Key('dsp_pan_reset_btn'),
                  onPressed: pan.isCentered ? null : onResetPan,
                  icon: const Icon(Icons.center_focus_strong_rounded, size: 16),
                  label: Text(_t(locale, 'Reset Pan', '重置平移', '重設平移', 'パンをリセット')),
                ),
            ],
          ),
        ],

        if (onDeinterlaceModeChanged != null) ...[
          const SizedBox(height: FiraSpacing.md),
          DrawerSectionTitle(
            _t(locale, 'Deinterlace', '去隔行扫描', '去隔行掃描', 'インターレース解除'),
          ),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final mode in FiraDeinterlaceMode.values)
                ChoiceChip(
                  key: Key('dsp_deinterlace_${mode.name}'),
                  label: Text(_deinterlaceQuickLabel(mode, locale)),
                  selected: deinterlaceMode == mode,
                  onSelected: (_) => onDeinterlaceModeChanged!(mode),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

String _geometrySummary(PlayerVideoTransform t, FiraVideoPanState pan) => [
  if (t.rotationDegrees != 0) '${t.rotationDegrees}°',
  if (t.mirrorHorizontal) 'H',
  if (t.mirrorVertical) 'V',
  if (!pan.isCentered) 'Pan',
].join(' · ');

String _deinterlaceQuickLabel(FiraDeinterlaceMode mode, Locale locale) => switch (mode) {
  FiraDeinterlaceMode.no => _t(locale, 'Off', '关闭', '關閉', 'オフ'),
  FiraDeinterlaceMode.auto => _t(locale, 'Auto', '自动', '自動', '自動'),
  FiraDeinterlaceMode.yes => _t(locale, 'On', '开启', '開啟', 'オン'),
};

String _resetLabel(Locale locale) => _t(locale, 'Reset', '重置', '重設', 'リセット');

String _t(Locale locale, String en, String zhHans, String zhHant, String ja) {
  final isHant =
      locale.scriptCode == 'Hant' ||
      locale.countryCode == 'TW' ||
      locale.countryCode == 'HK';
  return switch (locale.languageCode) {
    'zh' when isHant => zhHant,
    'zh' => zhHans,
    'ja' => ja,
    _ => en,
  };
}
