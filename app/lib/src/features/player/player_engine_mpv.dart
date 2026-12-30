// 底层 libmpv 引擎桥接工具（安全封装 `NativePlayer.setProperty` / `getProperty` / `command`）。
// 从 player_engine.dart 拆分并由 player_engine.dart 自动 re-export，严守 <=1000 行架构守卫。

import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit/ffi/ffi.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import 'device_memory_profile.dart';
import 'dovi_p5_fallback_shader.dart';
import 'dovi_p5_mpv_applier.dart';
import 'mpv_dovi_build_capability.dart';
import 'player_engine.dart';
import 'player_pro_controls.dart';
import 'player_video_dsp.dart';
import 'subtitle_pgs_probe.dart';
import 'subtitle_style_sheet.dart';

/// 底层 libmpv 引擎桥接工具（安全封装 `NativePlayer.setProperty` / `getProperty` / `command`）。
class MpvEngineConfigurator {
  const MpvEngineConfigurator._();

  static bool get _isWindows => !kIsWeb && Platform.isWindows;
  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  static bool get _isMacOS => !kIsWeb && Platform.isMacOS;
  static bool get _isIOS => !kIsWeb && Platform.isIOS;
  static bool get _isLinux => !kIsWeb && Platform.isLinux;

  /// Initial `PlayerConfiguration.bufferSize` ceiling (MiB).
  /// `media_kit` initializes both `demuxer-max-bytes` and `demuxer-max-back-bytes`
  /// to `bufferSize` before `applySettings` runs, so capping startup at 128 MiB
  /// prevents a transient 512–1024 MiB RAM spike.
  static const int maxInitialPlayerConfigBufferMb = 128;

  /// Minimum free disk space required on the volume hosting `fira_mpv_cache`
  /// before enabling libmpv `cache-on-disk` (2 GiB).
  static const int minDiskCacheFreeBytes = 2 * 1024 * 1024 * 1024;

  static int _probeNonce = 0;

  static PlayerConfiguration createPlayerConfiguration(
    PlayerEngineSettings settings, {
    bool? isAndroidOverride,
    FiraDeviceMemoryTier? memoryTier,
  }) {
    final android = isAndroidOverride ?? _isAndroid;
    final useLibass = settings.enableLibass;
    final effectiveTier =
        memoryTier ?? (android ? FiraDeviceProfileClient.cachedProfile?.memoryTier : null);
    final isConstrained = effectiveTier?.isConstrained ?? false;
    final bufMb = isConstrained
        ? settings.bufferSizeMb.clamp(16, effectiveTier!.recommendedMpvBufferMb)
        : settings.bufferSizeMb.clamp(32, maxInitialPlayerConfigBufferMb);
    return PlayerConfiguration(
      title: 'Fira Player',
      osc: false,
      bufferSize: bufMb * 1024 * 1024,
      libass: useLibass,
      protocolWhitelist: PlayerEngineSettings.defaultProtocolWhitelist,
    );
  }

  static VideoControllerConfiguration createVideoControllerConfiguration(
    PlayerEngineSettings settings, {
    bool? isAndroidOverride,
    int? androidSdkVersionOverride,
  }) {
    final android = isAndroidOverride ?? _isAndroid;
    final androidVo = android
        ? settings.resolveAndroidVo(
            androidSdkVersion: androidSdkVersionOverride,
          )
        : null;
    final hwdec = settings.resolveHwdecValue(
      isWindows: android ? false : _isWindows,
      isAndroid: android,
      isMacOS: android ? false : _isMacOS,
      isIOS: android ? false : _isIOS,
      isLinux: android ? false : _isLinux,
      androidSdkVersion: androidSdkVersionOverride,
    );
    final enableHw =
        settings.hwdecMode != FiraHwdecMode.software ||
        androidVo == 'mediacodec_embed';
    return VideoControllerConfiguration(
      enableHardwareAcceleration: enableHw,
      enableAndroidSurfaceProducer: false,
      hwdec: hwdec,
      vo: androidVo,
      androidAttachSurfaceAfterVideoParameters: android ? false : null,
    );
  }

  /// Queries available free bytes on the filesystem containing [directoryPath].
  /// Returns `null` when unavailable (safe fallback — never throws).
  static Future<int?> queryFreeDiskSpaceBytes(String directoryPath) async {
    if (kIsWeb || directoryPath.trim().isEmpty) return null;
    if (Platform.isWindows) {
      return _queryWindowsFreeDiskSpaceBytes(directoryPath);
    }
    return _queryPosixFreeDiskSpaceBytes(directoryPath);
  }

  static int? _queryWindowsFreeDiskSpaceBytes(String directoryPath) {
    ffi.Pointer<ffi.Uint16>? pathPtr;
    ffi.Pointer<ffi.Uint64>? freeBytesPtr;
    try {
      final kernel32 = ffi.DynamicLibrary.open('kernel32.dll');
      final getDiskFreeSpaceExW = kernel32.lookupFunction<
          ffi.Int32 Function(
            ffi.Pointer<ffi.Uint16>,
            ffi.Pointer<ffi.Uint64>,
            ffi.Pointer<ffi.Uint64>,
            ffi.Pointer<ffi.Uint64>,
          ),
          int Function(
            ffi.Pointer<ffi.Uint16>,
            ffi.Pointer<ffi.Uint64>,
            ffi.Pointer<ffi.Uint64>,
            ffi.Pointer<ffi.Uint64>,
          )>('GetDiskFreeSpaceExW');
      final units = directoryPath.codeUnits;
      pathPtr = calloc<ffi.Uint16>(units.length + 1);
      final pathView = pathPtr.asTypedList(units.length + 1);
      pathView.setRange(0, units.length, units);
      pathView[units.length] = 0;
      freeBytesPtr = calloc<ffi.Uint64>();
      final ok = getDiskFreeSpaceExW(
        pathPtr,
        freeBytesPtr,
        ffi.nullptr,
        ffi.nullptr,
      );
      if (ok == 0) return null;
      final value = freeBytesPtr.value;
      return value >= 0 ? value : null;
    } catch (_) {
      return null;
    } finally {
      if (pathPtr != null) calloc.free(pathPtr);
      if (freeBytesPtr != null) calloc.free(freeBytesPtr);
    }
  }

  static Future<int?> _queryPosixFreeDiskSpaceBytes(String directoryPath) async {
    try {
      final result = await Process.run(
        'df',
        ['-kP', directoryPath],
      ).timeout(const Duration(milliseconds: 500));
      if (result.exitCode != 0) return null;
      final out = result.stdout?.toString() ?? '';
      final lines = out
          .split(RegExp(r'\r?\n'))
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList(growable: false);
      if (lines.length < 2) return null;
      final match = RegExp(
        r'\s(\d+)\s+(\d+)\s+(\d+)\s+\d+%',
      ).firstMatch(lines.last);
      if (match == null) return null;
      final availKiB = int.tryParse(match.group(3)!);
      if (availKiB == null || availKiB < 0) return null;
      return availKiB * 1024;
    } catch (_) {
      return null;
    }
  }

  /// Resolves and validates `fira_mpv_cache` for libmpv disk caching.
  /// Returns `null` if the directory cannot be created/written or has less than
  /// [minFreeBytes] available (where queryable), cleanly falling back to RAM.
  static Future<String?> resolveDemuxerCacheDir({
    Future<Directory> Function()? tempDirProvider,
    Future<int?> Function(String path)? freeSpaceBytesProvider,
    int minFreeBytes = minDiskCacheFreeBytes,
    bool probeWritable = true,
  }) async {
    try {
      final tmp = await (tempDirProvider ?? getTemporaryDirectory)();
      final d = Directory('${tmp.path}${Platform.pathSeparator}fira_mpv_cache');
      final spaceCheckPath = await d.exists() ? d.path : tmp.path;
      final freeBytes = await (freeSpaceBytesProvider ?? queryFreeDiskSpaceBytes)(
        spaceCheckPath,
      );
      if (freeBytes != null && freeBytes < minFreeBytes) {
        return null;
      }
      if (!await d.exists()) {
        await d.create(recursive: true);
      }
      if (probeWritable) {
        final probeFile = File(
          '${d.path}${Platform.pathSeparator}.fira_probe_${pid}_${++_probeNonce}_${DateTime.now().microsecondsSinceEpoch}',
        );
        try {
          await probeFile.writeAsBytes(const <int>[0], flush: true);
        } finally {
          try {
            if (await probeFile.exists()) {
              await probeFile.delete();
            }
          } catch (_) {}
        }
      }
      return d.path;
    } catch (_) {
      return null;
    }
  }

  /// 解析并确保磁盘缓冲与着色器缓存目录存在。
  static Future<(String?, String?)> _resolveCacheDirs({
    bool includeDemuxerCache = true,
  }) async {
    final demuxerDir = includeDemuxerCache
        ? await resolveDemuxerCacheDir()
        : null;
    String? shaderDir;
    try {
      final cache = await getApplicationCacheDirectory();
      final s = Directory(
        '${cache.path}${Platform.pathSeparator}fira_mpv_shaders',
      );
      if (!await s.exists()) {
        await s.create(recursive: true);
      }
      shaderDir = s.path;
    } catch (_) {}
    return (demuxerDir, shaderDir);
  }

  /// Keys protected from `applySettings` overwrites when a native HDR surface
  /// is active. Android Tier 2 also protects `hwdec`/`vd-lavc-threads`/
  /// `android-surface-size`; PC (`d3d11`/`macos_edr_gl`/`wayland_cm_egl`) leaves
  /// `hwdec`/`vd-lavc-threads` mutable so hardware decoding and SW fallback work.
  static Set<String> protectedNativeHdrKeys({
    required bool isAndroid,
    bool isQualcommAdreno = false,
  }) => <String>{
    'vo',
    'wid',
    'gpu-api',
    'd3d11-output-csp',
    'target-colorspace-hint',
    'target-contrast',
    'target-prim',
    'target-trc',
    'target-peak',
    'icc-profile',
    'icc-profile-auto',
    'force-window',
    'gpu-dumb-mode',
    if (isQualcommAdreno) 'hdr-compute-peak',
    if (isAndroid) ...const <String>[
      'hwdec',
      'vd-lavc-threads',
      'android-surface-size',
    ],
  };

  /// 将整套 4K/HDR/硬解/缓冲参数下发至运行中的 `Player`（对不支持的属性自动容错忽略）。
  /// 若传入 [subtitleStyle]，则在引擎属性后立即重放用户字幕样式，避免 `sub-font-size`/`sub-ass-override` 被覆盖。
  static Future<void> applySettings(
    Player player,
    PlayerEngineSettings settings, {
    String? appLocale,
    SubtitleStyleConfig? subtitleStyle,
    FiraDeviceMemoryTier? memoryTier,
    bool preserveNativeHdrSurfaceProps = false,
    bool preservePcNativeHdrSurfaceProps = false,
    bool preserveAdrenoHdrComputePeak = false,
    bool? isAndroidOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<(String?, String?)> Function()? resolveCacheDirsOverride,
  }) async {
    final platform = player.platform;
    if (setPropertyOverride == null && platform is! NativePlayer) return;

    final isAndroid = isAndroidOverride ?? _isAndroid;
    final effectiveTier =
        memoryTier ?? (isAndroid ? FiraDeviceProfileClient.cachedProfile?.memoryTier : null);
    final isConstrained = effectiveTier?.isConstrained ?? false;
    final (demuxerCacheDir, gpuShaderCacheDir) = resolveCacheDirsOverride != null
        ? await resolveCacheDirsOverride()
        : (setPropertyOverride != null
              ? (null, null)
              : await _resolveCacheDirs(
                  includeDemuxerCache:
                      settings.diskCacheEnabled && !isConstrained,
                ));
    final props = settings.buildMpvProperties(
      isWindows: isAndroid ? false : _isWindows,
      isAndroid: isAndroid,
      isMacOS: isAndroid ? false : _isMacOS,
      isIOS: isAndroid ? false : _isIOS,
      isLinux: isAndroid ? false : _isLinux,
      demuxerCacheDir: demuxerCacheDir,
      gpuShaderCacheDir: gpuShaderCacheDir,
      appLocale: appLocale,
      memoryTier: effectiveTier,
      processorCount: kIsWeb ? null : Platform.numberOfProcessors,
    );
    final preserveAnyHdr =
        preserveNativeHdrSurfaceProps || preservePcNativeHdrSurfaceProps;
    final protectedKeys = preserveAnyHdr
        ? protectedNativeHdrKeys(
            isAndroid: preserveNativeHdrSurfaceProps && isAndroid,
            isQualcommAdreno: preserveAdrenoHdrComputePeak,
          )
        : const <String>{};
    for (final entry in props.entries) {
      if (preserveAnyHdr && protectedKeys.contains(entry.key)) {
        continue;
      }
      try {
        if (setPropertyOverride != null) {
          await setPropertyOverride(entry.key, entry.value);
        } else if (platform is NativePlayer) {
          await platform.setProperty(entry.key, entry.value);
        }
      } catch (_) {}
    }
    if (subtitleStyle != null && setPropertyOverride == null) {
      await subtitleStyle.applyToPlayer(player, ensureVisible: false);
    }
    if (preserveAnyHdr || setPropertyOverride != null) {
      return;
    }
    if (isAndroid) {
      await applyDolbyVisionProfile5Fix(player, settings: settings);
    } else {
      await applyPortableDoviP5ShaderFallback(player, settings: settings);
    }
  }

  /// GAP-08: Builds live libmpv properties for advanced audio output settings
  /// (passthrough, 5.1->stereo downmix, center dialogue boost, night DRC, loudnorm, 5-band EQ).
  static Map<String, String> buildAudioOutputProperties({
    required FiraAudioPassthroughMode passthroughMode,
    required FiraAudioChannelMode channelMode,
    required PlayerAudioEnhanceState enhance,
    required bool loudnorm,
    bool audioPitchCorrection = true,
    FiraAudioEqState audioEq = const FiraAudioEqState(),
  }) => {
    'audio-spdif': passthroughMode.mpvSpdifValue,
    'audio-channels': channelMode.mpvAudioChannelsValue,
    'audio-normalize-downmix': channelMode.mpvNormalizeDownmixValue,
    'audio-pitch-correction': audioPitchCorrection ? 'yes' : 'no',
    'volume-max': '200',
    'af': MpvProControls.composeMpvAudioFilter(
      enhance,
      includeLoudnorm: loudnorm,
      channelMode: channelMode,
      audioPitchCorrection: audioPitchCorrection,
      passthroughMode: passthroughMode,
      audioEq: audioEq,
    ),
  };

  /// GAP-08: Applies advanced audio output properties live to libmpv.
  static Future<void> applyAudioOutput(
    Player player, {
    required FiraAudioPassthroughMode passthroughMode,
    required FiraAudioChannelMode channelMode,
    required PlayerAudioEnhanceState enhance,
    required bool loudnorm,
    bool audioPitchCorrection = true,
    FiraAudioEqState audioEq = const FiraAudioEqState(),
  }) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      final props = buildAudioOutputProperties(
        passthroughMode: passthroughMode,
        channelMode: channelMode,
        enhance: enhance,
        loudnorm: loudnorm,
        audioPitchCorrection: audioPitchCorrection,
        audioEq: audioEq,
      );
      for (final entry in props.entries) {
        try {
          await platform.setProperty(entry.key, entry.value);
        } catch (_) {}
      }
    }
    try {
      await player.setVolume(enhance.clampedGain);
    } catch (_) {}
  }

  /// Sets real-time libmpv `video-zoom` from a linear zoom scale (`0.5`–`3.0`, where `1.0` = `0`).
  static Future<void> setVideoZoom(
    Player player,
    double scale, {
    MpvPropertySetter? setPropertyOverride,
  }) async {
    final clamped = scale.clamp(kVideoZoomMin, kVideoZoomMax).toDouble();
    final log2Zoom = math.log(clamped) / math.ln2;
    await _setMpvProperty(
      player,
      'video-zoom',
      formatMpvFloat(log2Zoom),
      setPropertyOverride: setPropertyOverride,
    );
  }

  /// Applies native libmpv rotation (`video-rotate=0|90|180|270`) and LGPL-safe
  /// horizontal/vertical mirror flip (`vf=hflip`/`vflip`) across BOTH
  /// `libmpvTexture` and `pcNativeHdrMpv` (`wid` native GPU surface).
  static Future<void> applyVideoTransform(
    Player player,
    PlayerVideoTransform transform, {
    MpvPropertySetter? setPropertyOverride,
  }) async {
    final props = buildMpvTransformProperties(transform);
    for (final entry in props.entries) {
      await _setMpvProperty(
        player,
        entry.key,
        entry.value,
        setPropertyOverride: setPropertyOverride,
      );
    }
  }

  /// Sets real-time libmpv 2D pan (`video-pan-x` / `video-pan-y`, `-1.0..1.0`).
  static Future<void> setVideoPan(
    Player player,
    FiraVideoPanState pan, {
    MpvPropertySetter? setPropertyOverride,
  }) async {
    for (final entry in pan.toMpvProperties().entries) {
      await _setMpvProperty(
        player,
        entry.key,
        entry.value,
        setPropertyOverride: setPropertyOverride,
      );
    }
  }

  /// Applies native LGPL-safe libmpv VO `video-crop` for [preset].
  ///
  /// When [videoWidth]/[videoHeight] are omitted, queries `player.state` and
  /// libmpv `video-params/w` + `video-params/h` automatically.
  static Future<String?> setVideoCrop(
    Player player,
    FiraVideoCropPreset preset, {
    int? videoWidth,
    int? videoHeight,
    MpvPropertySetter? setPropertyOverride,
    MpvPropertyGetter? getPropertyOverride,
  }) async {
    if (preset == FiraVideoCropPreset.none) {
      await _setMpvProperty(
        player,
        'video-crop',
        '',
        setPropertyOverride: setPropertyOverride,
      );
      return '';
    }

    int? w = videoWidth ?? player.state.width;
    int? h = videoHeight ?? player.state.height;
    if (w == null || w <= 0 || h == null || h <= 0) {
      w ??= int.tryParse(
        (await _getMpvProperty(
              player,
              'video-params/w',
              getPropertyOverride: getPropertyOverride,
            )) ??
            '',
      );
      h ??= int.tryParse(
        (await _getMpvProperty(
              player,
              'video-params/h',
              getPropertyOverride: getPropertyOverride,
            )) ??
            '',
      );
    }

    final geom = preset.buildMpvVideoCropGeometry(
      videoWidth: w,
      videoHeight: h,
    );
    if (geom == null) return null;
    await _setMpvProperty(
      player,
      'video-crop',
      geom,
      setPropertyOverride: setPropertyOverride,
    );
    return geom;
  }

  /// Applies native GPU sharpen (`sharpen`, `-1.0..1.5`, default `0.0`).
  static Future<void> setVideoSharpen(
    Player player,
    double sharpen, {
    MpvPropertySetter? setPropertyOverride,
  }) async {
    final clamped = clampVideoSharpen(sharpen);
    await _setMpvProperty(
      player,
      'sharpen',
      formatMpvFloat(clamped, fractionDigits: 3),
      setPropertyOverride: setPropertyOverride,
    );
  }

  /// Applies live native libmpv deinterlace mode (`no` / `auto` / `yes`).
  static Future<void> setDeinterlaceMode(
    Player player,
    FiraDeinterlaceMode mode, {
    MpvPropertySetter? setPropertyOverride,
  }) async {
    await _setMpvProperty(
      player,
      'deinterlace',
      mode.name,
      setPropertyOverride: setPropertyOverride,
    );
  }

  /// Sets libmpv built-in LGPL `stream-record` path (`''` stops recording).
  static Future<bool> setStreamRecordPath(
    Player player,
    String outputPath, {
    MpvPropertySetter? setPropertyOverride,
  }) => _setMpvProperty(
    player,
    'stream-record',
    outputPath,
    setPropertyOverride: setPropertyOverride,
  );

  /// Applies real-time libmpv Video Picture EQ (`brightness`/`contrast`/`saturation`/`gamma`/`hue`).
  static Future<void> applyVideoEq(
    Player player,
    FiraVideoEqState eq, {
    MpvPropertySetter? setPropertyOverride,
  }) async {
    for (final entry in eq.toMpvProperties().entries) {
      await _setMpvProperty(
        player,
        entry.key,
        entry.value,
        setPropertyOverride: setPropertyOverride,
      );
    }
  }

  /// Convenience one-shot sync for replaying all Video DSP controls onto libmpv
  /// (useful after media open or kernel switch from Media3 to `libmpvTexture`).
  static Future<void> applyVideoDspSnapshot(
    Player player, {
    PlayerVideoTransform? transform,
    double? zoom,
    FiraVideoPanState? pan,
    FiraVideoCropPreset? cropPreset,
    FiraVideoEqState? videoEq,
    double? sharpen,
    FiraDeinterlaceMode? deinterlaceMode,
    int? videoWidth,
    int? videoHeight,
    MpvPropertySetter? setPropertyOverride,
    MpvPropertyGetter? getPropertyOverride,
  }) async {
    if (transform != null) {
      await applyVideoTransform(
        player,
        transform,
        setPropertyOverride: setPropertyOverride,
      );
    }
    if (zoom != null) {
      await setVideoZoom(
        player,
        zoom,
        setPropertyOverride: setPropertyOverride,
      );
    }
    if (pan != null) {
      await setVideoPan(
        player,
        pan,
        setPropertyOverride: setPropertyOverride,
      );
    }
    if (cropPreset != null) {
      await setVideoCrop(
        player,
        cropPreset,
        videoWidth: videoWidth,
        videoHeight: videoHeight,
        setPropertyOverride: setPropertyOverride,
        getPropertyOverride: getPropertyOverride,
      );
    }
    if (videoEq != null) {
      await applyVideoEq(
        player,
        videoEq,
        setPropertyOverride: setPropertyOverride,
      );
    }
    if (sharpen != null) {
      await setVideoSharpen(
        player,
        sharpen,
        setPropertyOverride: setPropertyOverride,
      );
    }
    if (deinterlaceMode != null) {
      await setDeinterlaceMode(
        player,
        deinterlaceMode,
        setPropertyOverride: setPropertyOverride,
      );
    }
  }

  static Future<bool> _setMpvProperty(
    Player player,
    String key,
    String value, {
    MpvPropertySetter? setPropertyOverride,
  }) async {
    if (setPropertyOverride != null) {
      try {
        await setPropertyOverride(key, value);
        return true;
      } catch (_) {
        return false;
      }
    }
    final platform = player.platform;
    if (platform is! NativePlayer) return false;
    try {
      await platform.setProperty(key, value);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _getMpvProperty(
    Player player,
    String key, {
    MpvPropertyGetter? getPropertyOverride,
  }) async {
    if (getPropertyOverride != null) {
      try {
        final v = await getPropertyOverride(key);
        return (v == null || v.trim().isEmpty) ? null : v.trim();
      } catch (_) {
        return null;
      }
    }
    final platform = player.platform;
    if (platform is! NativePlayer) return null;
    try {
      final v = await platform.getProperty(key);
      return v.trim().isEmpty ? null : v.trim();
    } catch (_) {
      return null;
    }
  }

  /// 调整音画同步 / 字幕同步偏移（单位秒）。
  static Future<void> setDelays(
    Player player, {
    double? audioDelaySec,
    double? subDelaySec,
  }) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    if (audioDelaySec != null) {
      try {
        await platform.setProperty(
          'audio-delay',
          audioDelaySec.toStringAsFixed(3),
        );
      } catch (_) {}
    }
    if (subDelaySec != null) {
      try {
        await platform.setProperty(
          'sub-delay',
          subDelaySec.toStringAsFixed(3),
        );
      } catch (_) {}
    }
  }

  /// 逐帧步进（`.` 下一帧 / `,` 上一帧）。
  static Future<void> stepFrame(Player player, {bool forward = true}) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.command([forward ? 'frame-step' : 'frame-back-step']);
    } catch (_) {}
  }

  /// 采集实时 libmpv 解码状态（硬件解码器、真实帧率、丢帧数、码率、缓冲速度、HDR 峰值）。
  static Future<FiraLivePlaybackTelemetry> queryTelemetry(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) {
      return const FiraLivePlaybackTelemetry();
    }

    Future<String?> prop(String name) async {
      try {
        final v = await platform.getProperty(name);
        return v.trim().isEmpty ? null : v.trim();
      } catch (_) {
        return null;
      }
    }

    final values = await Future.wait<String?>([
      prop('hwdec-current'),
      prop('current-vo'),
      prop('video-codec'),
      prop('estimated-vf-fps'),
      prop('frame-drop-count'),
      prop('decoder-frame-drop-count'),
      prop('video-bitrate'),
      prop('cache-speed'),
      prop('demuxer-cache-duration'),
      prop('video-params/colormatrix'),
      prop('video-params/sig-peak'),
      prop('audio-codec-name'),
      prop('video-params/w'),
      prop('video-params/h'),
      prop('video-params/primaries'),
      prop('video-params/gamma'),
      prop('audio-codec'),
      prop('audio-params/channel-count'),
      prop('current-tracks/video/dolby-vision-profile'),
      prop('current-tracks/video/codec-desc'),
      prop('video-out-params/gamma'),
    ]);

    final voDrop = int.tryParse(values[4] ?? '') ?? 0;
    final decDrop = int.tryParse(values[5] ?? '') ?? 0;

    return FiraLivePlaybackTelemetry(
      hwdecCurrent: values[0],
      voCurrent: values[1],
      videoCodec: values[2],
      videoCodecDesc: values[19],
      actualFps: double.tryParse(values[3] ?? ''),
      droppedFrames: voDrop + decDrop,
      videoBitrateBps: double.tryParse(values[6] ?? ''),
      cacheSpeedBps: double.tryParse(values[7] ?? ''),
      cacheDurationSec: double.tryParse(values[8] ?? ''),
      colorMatrix: values[9],
      hdrPeak: double.tryParse(values[10] ?? ''),
      audioCodec: values[11],
      videoWidth: int.tryParse(values[12] ?? ''),
      videoHeight: int.tryParse(values[13] ?? ''),
      videoPrimaries: values[14],
      videoGamma: values[15],
      videoOutGamma: values[20],
      audioCodecDesc: values[16],
      audioChannels: int.tryParse(values[17] ?? ''),
      dolbyVisionProfile: int.tryParse(values[18] ?? ''),
    );
  }

  /// Determines whether an Android playback session requires the Dolby Vision
  /// Profile 5 (IPTPQc2, no HDR10 fallback layer) color-space workaround.
  ///
  /// FFmpeg's standalone `hevc_mediacodec` decoder (`mediacodec` / `mediacodec-copy`)
  /// does not parse HEVC NAL 62 Dolby Vision RPU units or attach
  /// `AV_FRAME_DATA_DOVI_METADATA` side data to decoded frames, and legacy `vo=gpu`
  /// cannot reshape IPTPQc2 — causing the entire frame to render purple/green.
  /// Switching to `vo=gpu-next` (`libplacebo`) + multi-threaded FFmpeg software
  /// HEVC decode (`hwdec=no`) preserves `AV_FRAME_DATA_DOVI_METADATA` so
  /// `libplacebo` reshapes IPTPQc2 into accurate BT.2020/BT.709 colors.
  static bool needsAndroidDolbyVisionProfile5Fix({
    required bool isAndroid,
    required int? dolbyVisionProfile,
    required String? hwdecCurrent,
    required String? voCurrent,
    String customMpvConf = '',
  }) {
    if (!isAndroid || dolbyVisionProfile != 5) return false;
    final customProps = parseCustomMpvConf(customMpvConf);
    if (customProps.containsKey('hwdec') && customProps.containsKey('vo')) {
      return false;
    }
    final hw = (hwdecCurrent ?? '').trim().toLowerCase();
    final vo = (voCurrent ?? '').trim().toLowerCase();
    final hwNeedsFix =
        !customProps.containsKey('hwdec') && (hw.isEmpty || hw != 'no');
    final voNeedsFix =
        !customProps.containsKey('vo') && vo.isNotEmpty && vo != 'gpu-next';
    return hwNeedsFix || voNeedsFix;
  }

  /// Inspects live libmpv properties on Android and, if the current track is
  /// Dolby Vision Profile 5 (IPTPQc2), automatically switches to `vo=gpu-next`
  /// + multi-threaded software HEVC decode (`hwdec=no`) to eliminate the
  /// purple/green MediaCodec color corruption. When `vo=gpu` is active or
  /// `gpu-next` is unavailable, falls back to the portable clean-room GLSL
  /// shader ([DoviP5FallbackShader]) if enabled.
  ///
  /// Cross-platform post-open Dolby Vision Profile 5 remediation with build-level
  /// `libdovi` capability telemetry.
  static Future<DoviP5FixOutcome> applyDolbyVisionProfile5FixDetailed(
    Player player, {
    required PlayerEngineSettings settings,
    bool? isAndroidOverride,
    int? preOpenDolbyVisionProfile,
    bool preferHdr10Output = false,
    MpvDoviBuildCapability? buildCapabilityOverride,
    MpvPropertyGetter? getPropertyOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<void> Function(List<String> args)? commandOverride,
    Directory? shaderCacheDirOverride,
    bool Function()? isCancelled,
  }) => DoviP5MpvApplier.applyFixDetailed(
    player,
    settings: settings,
    isAndroidOverride: isAndroidOverride,
    preOpenDolbyVisionProfile: preOpenDolbyVisionProfile,
    preferHdr10Output: preferHdr10Output,
    buildCapabilityOverride: buildCapabilityOverride,
    getPropertyOverride: getPropertyOverride,
    setPropertyOverride: setPropertyOverride,
    commandOverride: commandOverride,
    shaderCacheDirOverride: shaderCacheDirOverride,
    isCancelled: isCancelled,
  );

  /// Cross-platform post-open Dolby Vision Profile 5 remediation.
  static Future<DoviP5FixResult> applyDolbyVisionProfile5Fix(
    Player player, {
    required PlayerEngineSettings settings,
    bool? isAndroidOverride,
    int? preOpenDolbyVisionProfile,
    bool preferHdr10Output = false,
    MpvPropertyGetter? getPropertyOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<void> Function(List<String> args)? commandOverride,
    Directory? shaderCacheDirOverride,
  }) => DoviP5MpvApplier.applyFix(
    player,
    settings: settings,
    isAndroidOverride: isAndroidOverride,
    preOpenDolbyVisionProfile: preOpenDolbyVisionProfile,
    preferHdr10Output: preferHdr10Output,
    getPropertyOverride: getPropertyOverride,
    setPropertyOverride: setPropertyOverride,
    commandOverride: commandOverride,
    shaderCacheDirOverride: shaderCacheDirOverride,
  );

  /// Returns `true` when either the `gpu-next` fix or the portable GLSL shader
  /// fallback was newly applied on Android during this call.
  static Future<bool> applyAndroidDolbyVisionProfile5Fix(
    Player player, {
    required PlayerEngineSettings settings,
    bool? isAndroidOverride,
    MpvPropertyGetter? getPropertyOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<void> Function(List<String> args)? commandOverride,
    Directory? shaderCacheDirOverride,
  }) async {
    final isAndroid = isAndroidOverride ?? _isAndroid;
    if (!isAndroid) return false;
    final res = await DoviP5MpvApplier.applyFix(
      player,
      settings: settings,
      isAndroidOverride: true,
      getPropertyOverride: getPropertyOverride,
      setPropertyOverride: setPropertyOverride,
      commandOverride: commandOverride,
      shaderCacheDirOverride: shaderCacheDirOverride,
    );
    return res == DoviP5FixResult.libplaceboGpuNext ||
        res == DoviP5FixResult.portableGlslShader;
  }

  /// Evaluates strict DoVi Profile 5 guardrails and attaches (or cleans up)
  /// the portable clean-room `//!HOOK MAIN` IPT-PQ-c2 -> BT.709 GLSL shader.
  static Future<bool> applyPortableDoviP5ShaderFallback(
    Player player, {
    required PlayerEngineSettings settings,
    bool? isAndroidOverride,
    int? dolbyVisionProfileOverride,
    String? voCurrentOverride,
    MpvPropertyGetter? getPropertyOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<void> Function(List<String> args)? commandOverride,
    Directory? shaderCacheDirOverride,
  }) async {
    final res = await DoviP5MpvApplier.applyPortableShaderDetailed(
      player,
      settings: settings,
      isAndroidOverride: isAndroidOverride,
      dolbyVisionProfileOverride: dolbyVisionProfileOverride,
      voCurrentOverride: voCurrentOverride,
      getPropertyOverride: getPropertyOverride,
      setPropertyOverride: setPropertyOverride,
      commandOverride: commandOverride,
      shaderCacheDirOverride: shaderCacheDirOverride,
    );
    return res == DoviP5FixResult.portableGlslShader;
  }

  /// Probes `libmpv`'s runtime `decoder-list` property to determine whether
  /// Blu-ray HDMV PGS bitmap subtitle decoding (`pgssub`) is available.
  ///
  /// Returns `null` when the property cannot be read (e.g. non-NativePlayer).
  static Future<bool?> probePgsDecoderSupport(
    Player player, {
    MpvPropertyGetter? getPropertyOverride,
  }) async {
    final raw = await _getMpvProperty(
      player,
      'decoder-list',
      getPropertyOverride: getPropertyOverride,
    );
    if (raw == null || raw.isEmpty) return null;
    return hasPgsDecoderInList(raw);
  }

  /// 从 libmpv 读取当前媒体的内封章节列表。
  static Future<List<FiraPlayerChapter>> queryChapters(Player player) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return const [];
    try {
      final raw = await platform.getProperty('chapter-list');
      if (raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final out = <FiraPlayerChapter>[];
      for (int i = 0; i < decoded.length; i++) {
        final item = decoded[i];
        if (item is! Map) continue;
        final timeSec = item['time'];
        if (timeSec is! num) continue;
        final rawTitle = item['title']?.toString().trim();
        out.add(
          FiraPlayerChapter(
            index: i,
            title: (rawTitle != null && rawTitle.isNotEmpty)
                ? rawTitle
                : 'Chapter ${i + 1}',
            start: Duration(
              milliseconds: (timeSec * 1000).round().clamp(0, 1 << 40),
            ),
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}
