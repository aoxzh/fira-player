// 底层 libmpv 引擎桥接工具（安全封装 `NativePlayer.setProperty` / `getProperty` / `command`）。
// 从 player_engine.dart 拆分并由 player_engine.dart 自动 re-export，严守 <=1000 行架构守卫。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import 'player_engine.dart';
import 'player_pro_controls.dart';
import 'subtitle_style_sheet.dart';

/// 底层 libmpv 引擎桥接工具（安全封装 `NativePlayer.setProperty` / `getProperty` / `command`）。
class MpvEngineConfigurator {
  const MpvEngineConfigurator._();

  static bool get _isWindows => !kIsWeb && Platform.isWindows;
  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  static bool get _isMacOS => !kIsWeb && Platform.isMacOS;
  static bool get _isIOS => !kIsWeb && Platform.isIOS;
  static bool get _isLinux => !kIsWeb && Platform.isLinux;

  static PlayerConfiguration createPlayerConfiguration(
    PlayerEngineSettings settings, {
    bool? isAndroidOverride,
  }) {
    final android = isAndroidOverride ?? _isAndroid;
    final useLibass = settings.enableLibass;
    final bufMb =
        android ? settings.bufferSizeMb.clamp(32, 128) : settings.bufferSizeMb;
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

  /// 解析并确保磁盘缓冲与着色器缓存目录存在。
  static Future<(String?, String?)> _resolveCacheDirs() async {
    String? demuxerDir;
    String? shaderDir;
    try {
      final tmp = await getTemporaryDirectory();
      final d = Directory('${tmp.path}${Platform.pathSeparator}fira_mpv_cache');
      if (!await d.exists()) {
        await d.create(recursive: true);
      }
      demuxerDir = d.path;
    } catch (_) {}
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

  /// 将整套 4K/HDR/硬解/缓冲参数下发至运行中的 `Player`（对不支持的属性自动容错忽略）。
  /// 若传入 [subtitleStyle]，则在引擎属性后立即重放用户字幕样式，避免 `sub-font-size`/`sub-ass-override` 被覆盖。
  static Future<void> applySettings(
    Player player,
    PlayerEngineSettings settings, {
    String? appLocale,
    SubtitleStyleConfig? subtitleStyle,
  }) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;

    final (demuxerCacheDir, gpuShaderCacheDir) = await _resolveCacheDirs();
    final props = settings.buildMpvProperties(
      isWindows: _isWindows,
      isAndroid: _isAndroid,
      isMacOS: _isMacOS,
      isIOS: _isIOS,
      isLinux: _isLinux,
      demuxerCacheDir: demuxerCacheDir,
      gpuShaderCacheDir: gpuShaderCacheDir,
      appLocale: appLocale,
    );
    for (final entry in props.entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (_) {}
    }
    if (subtitleStyle != null) {
      await subtitleStyle.applyToPlayer(player, ensureVisible: false);
    }
    if (_isAndroid) {
      await applyAndroidDolbyVisionProfile5Fix(player, settings: settings);
    }
  }

  /// GAP-08: Builds live libmpv properties for advanced audio output settings
  /// (passthrough, 5.1->stereo downmix, center dialogue boost, night DRC, loudnorm).
  static Map<String, String> buildAudioOutputProperties({
    required FiraAudioPassthroughMode passthroughMode,
    required FiraAudioChannelMode channelMode,
    required PlayerAudioEnhanceState enhance,
    required bool loudnorm,
  }) => {
    'audio-spdif': passthroughMode.mpvSpdifValue,
    'audio-channels': channelMode.mpvAudioChannelsValue,
    'audio-normalize-downmix': channelMode.mpvNormalizeDownmixValue,
    'volume-max': '200',
    'af': MpvProControls.composeMpvAudioFilter(
      enhance,
      includeLoudnorm: loudnorm,
    ),
  };

  /// GAP-08: Applies advanced audio output properties live to libmpv.
  static Future<void> applyAudioOutput(
    Player player, {
    required FiraAudioPassthroughMode passthroughMode,
    required FiraAudioChannelMode channelMode,
    required PlayerAudioEnhanceState enhance,
    required bool loudnorm,
  }) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      final props = buildAudioOutputProperties(
        passthroughMode: passthroughMode,
        channelMode: channelMode,
        enhance: enhance,
        loudnorm: loudnorm,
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
  static Future<void> setVideoZoom(Player player, double scale) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    final clamped = scale.clamp(0.5, 3.0);
    final log2Zoom = math.log(clamped) / math.ln2;
    try {
      await platform.setProperty('video-zoom', log2Zoom.toStringAsFixed(4));
    } catch (_) {}
  }

  /// Applies real-time libmpv Video Picture EQ (`brightness`/`contrast`/`saturation`/`gamma`/`hue`).
  static Future<void> applyVideoEq(Player player, FiraVideoEqState eq) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    for (final entry in eq.toMpvProperties().entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (_) {}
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
  /// purple/green MediaCodec color corruption.
  ///
  /// Returns `true` when the fix was newly applied during this call.
  static Future<bool> applyAndroidDolbyVisionProfile5Fix(
    Player player, {
    required PlayerEngineSettings settings,
    bool? isAndroidOverride,
  }) async {
    final isAndroid = isAndroidOverride ?? _isAndroid;
    if (!isAndroid) return false;
    final platform = player.platform;
    if (platform is! NativePlayer) return false;

    Future<String?> prop(String name) async {
      try {
        final v = await platform.getProperty(name);
        return v.trim().isEmpty ? null : v.trim();
      } catch (_) {
        return null;
      }
    }

    final dvProfile = int.tryParse(
      await prop('current-tracks/video/dolby-vision-profile') ?? '',
    );
    if (dvProfile != 5) return false;

    final hwCurrent = await prop('hwdec-current');
    final voCurrent = await prop('current-vo');
    if (!needsAndroidDolbyVisionProfile5Fix(
      isAndroid: true,
      dolbyVisionProfile: dvProfile,
      hwdecCurrent: hwCurrent,
      voCurrent: voCurrent,
      customMpvConf: settings.customMpvConf,
    )) {
      return false;
    }

    final customProps = parseCustomMpvConf(settings.customMpvConf);
    if (!customProps.containsKey('vo') &&
        voCurrent != null &&
        voCurrent.isNotEmpty &&
        voCurrent.toLowerCase() != 'gpu-next') {
      try {
        await platform.setProperty('gpu-api', 'vulkan,opengl');
      } catch (_) {}
      try {
        await platform.setProperty('vo', 'gpu-next');
      } catch (_) {}
      if (voCurrent.toLowerCase() == 'mediacodec_embed') {
        try {
          await platform.setProperty('vid', 'auto');
        } catch (_) {}
      }
    }
    if (settings.hdrToneMapping != FiraHdrToneMapping.passthrough &&
        !customProps.containsKey('target-colorspace-hint')) {
      try {
        await platform.setProperty('target-colorspace-hint', 'no');
      } catch (_) {}
    }
    if (!customProps.containsKey('hwdec')) {
      try {
        await platform.setProperty('vd-lavc-threads', '0');
      } catch (_) {}
      try {
        await platform.setProperty('hwdec', 'no');
      } catch (_) {}
    }
    return true;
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
