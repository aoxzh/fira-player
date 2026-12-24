// Fira Player 视频播放引擎调优层（libmpv + FFmpeg + libplacebo + libass）。
//
// 负责将硬件解码（d3d11va / mediacodec / videotoolbox / vaapi）、4K HDR / 杜比视界色域映射、
// 渲染性能档位（极致流畅 / 均衡 / 影院画质）、大缓存预读、断线重连、原生 libass 特效字幕
// 与音频直通配置统一下发到底层 libmpv，并按需采集实时硬解/丢帧/码率/章节遥测数据。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show BoxFit;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../bridge/fira_core_service.dart';

/// 硬件解码策略。
enum FiraHwdecMode {
  /// 自动安全硬解（优先 GPU 硬解，驱动/编码不支持时无感回落软解）。
  auto,

  /// GPU 拷贝硬解（d3d11va-copy / mediacodec-copy，兼容复杂滤镜与着色器）。
  gpuCopy,

  /// GPU 直通硬解（d3d11va / mediacodec / videotoolbox / vaapi，4K 60fps 最低延迟）。
  gpuDirect,

  /// 纯 FFmpeg 多线程软件解码（驱动异常排障兜底）。
  software,
}

/// 视频渲染画质与流畅度档位。
enum FiraRenderProfile {
  /// 极致流畅：最低 GPU 开销，优先保障 4K 60fps / 核显 / 低功耗设备零掉帧。
  smooth,

  /// 均衡（推荐）：Spline36 缩放 + Mitchell 下采样 + BT.2446A HDR 映射。
  balanced,

  /// 影院画质：高质量 EWA Lanczos 缩放 + 动态 HDR 峰值计算 + 去色带（适合独显/高配设备）。
  cinema,
}

/// HDR10 / HLG / 杜比视界向 SDR 屏幕的色域与色调映射算法（基于 libmpv / libplacebo）。
enum FiraHdrToneMapping {
  /// ITU-R BT.2446 Method A（默认推荐，色彩最忠实）。
  bt2446a,

  /// Spline 平滑高光滚落（适合 OLED 与高对比影片）。
  spline,

  /// Hable 电影感曲线（保留高光细节）。
  hable,

  /// Reinhard 自然亮度保护。
  reinhard,

  /// Mobius 线性保真映射。
  mobius,

  /// HDR 直出提示（仅开启系统 HDR 时使用）。
  passthrough,
}

/// 视频画面填充模式。
enum FiraVideoFit {
  contain,
  cover,
  fill,
}

extension FiraVideoFitX on FiraVideoFit {
  BoxFit get boxFit => switch (this) {
        FiraVideoFit.contain => BoxFit.contain,
        FiraVideoFit.cover => BoxFit.cover,
        FiraVideoFit.fill => BoxFit.fill,
      };
}

/// 去隔行模式（mpv `--deinterlace`）。
enum FiraDeinterlaceMode {
  no,
  auto,
  yes,
}

/// 画面比例 / 填充预设（mpv `--video-aspect-override` + 填充模式）。
enum FiraAspectRatioPreset {
  auto,
  r16x9,
  r4x3,
  r235x1,
  fill,
}

extension FiraAspectRatioPresetX on FiraAspectRatioPreset {
  String get mpvAspectOverride => switch (this) {
        FiraAspectRatioPreset.auto => '-1',
        FiraAspectRatioPreset.r16x9 => '16:9',
        FiraAspectRatioPreset.r4x3 => '4:3',
        FiraAspectRatioPreset.r235x1 => '2.35:1',
        FiraAspectRatioPreset.fill => '-1',
      };

  BoxFit get boxFitOverride =>
      this == FiraAspectRatioPreset.fill ? BoxFit.fill : BoxFit.contain;
}

/// 安全解析用户自定义 `mpv.conf` 原始 `key=value` 文本（跳过空行、注释 `#` 与非法键名）。
Map<String, String> parseCustomMpvConf(String raw) {
  if (raw.trim().isEmpty) return const {};
  final out = <String, String>{};
  final keyRe = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$');
  for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    final eq = trimmed.indexOf('=');
    if (eq <= 0) continue;
    final key = trimmed.substring(0, eq).trim();
    var value = trimmed.substring(eq + 1).trim();
    final inlineHash = value.indexOf(' #');
    if (inlineHash >= 0) {
      value = value.substring(0, inlineHash).trim();
    }
    if (!keyRe.hasMatch(key)) continue;
    out[key] = value;
  }
  return out;
}

/// 持久化播放引擎配置。
@immutable
class PlayerEngineSettings {
  const PlayerEngineSettings({
    this.hwdecMode = FiraHwdecMode.auto,
    this.renderProfile = FiraRenderProfile.balanced,
    this.hdrToneMapping = FiraHdrToneMapping.bt2446a,
    this.bufferSizeMb = 150,
    this.enableLibass = true,
    this.audioPassthrough = false,
    this.defaultVideoFit = FiraVideoFit.contain,
    this.deinterlaceMode = FiraDeinterlaceMode.no,
    this.deband = false,
    this.aspectRatio = FiraAspectRatioPreset.auto,
    this.audioLoudnorm = false,
    this.customMpvConf = '',
  });

  final FiraHwdecMode hwdecMode;
  final FiraRenderProfile renderProfile;
  final FiraHdrToneMapping hdrToneMapping;
  final int bufferSizeMb;
  final bool enableLibass;
  final bool audioPassthrough;
  final FiraVideoFit defaultVideoFit;
  final FiraDeinterlaceMode deinterlaceMode;
  final bool deband;
  final FiraAspectRatioPreset aspectRatio;
  final bool audioLoudnorm;
  final String customMpvConf;

  static const List<int> bufferOptionsMb = [64, 150, 300];

  PlayerEngineSettings copyWith({
    FiraHwdecMode? hwdecMode,
    FiraRenderProfile? renderProfile,
    FiraHdrToneMapping? hdrToneMapping,
    int? bufferSizeMb,
    bool? enableLibass,
    bool? audioPassthrough,
    FiraVideoFit? defaultVideoFit,
    FiraDeinterlaceMode? deinterlaceMode,
    bool? deband,
    FiraAspectRatioPreset? aspectRatio,
    bool? audioLoudnorm,
    String? customMpvConf,
  }) {
    return PlayerEngineSettings(
      hwdecMode: hwdecMode ?? this.hwdecMode,
      renderProfile: renderProfile ?? this.renderProfile,
      hdrToneMapping: hdrToneMapping ?? this.hdrToneMapping,
      bufferSizeMb: bufferSizeMb ?? this.bufferSizeMb,
      enableLibass: enableLibass ?? this.enableLibass,
      audioPassthrough: audioPassthrough ?? this.audioPassthrough,
      defaultVideoFit: defaultVideoFit ?? this.defaultVideoFit,
      deinterlaceMode: deinterlaceMode ?? this.deinterlaceMode,
      deband: deband ?? this.deband,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      audioLoudnorm: audioLoudnorm ?? this.audioLoudnorm,
      customMpvConf: customMpvConf ?? this.customMpvConf,
    );
  }

  Map<String, dynamic> toJson() => {
        'hwdecMode': hwdecMode.name,
        'renderProfile': renderProfile.name,
        'hdrToneMapping': hdrToneMapping.name,
        'bufferSizeMb': bufferSizeMb,
        'enableLibass': enableLibass,
        'audioPassthrough': audioPassthrough,
        'defaultVideoFit': defaultVideoFit.name,
        'deinterlaceMode': deinterlaceMode.name,
        'deband': deband,
        'aspectRatio': aspectRatio.name,
        'audioLoudnorm': audioLoudnorm,
        'customMpvConf': customMpvConf,
      };

  factory PlayerEngineSettings.fromJson(Map<String, dynamic> json) {
    T parseEnum<T extends Enum>(List<T> values, Object? raw, T fallback) {
      if (raw is String) {
        for (final v in values) {
          if (v.name == raw) return v;
        }
      }
      return fallback;
    }

    final rawBuf = json['bufferSizeMb'];
    final buf = rawBuf is num ? rawBuf.round().clamp(32, 512) : 150;

    return PlayerEngineSettings(
      hwdecMode: parseEnum(
        FiraHwdecMode.values,
        json['hwdecMode'],
        FiraHwdecMode.auto,
      ),
      renderProfile: parseEnum(
        FiraRenderProfile.values,
        json['renderProfile'],
        FiraRenderProfile.balanced,
      ),
      hdrToneMapping: parseEnum(
        FiraHdrToneMapping.values,
        json['hdrToneMapping'],
        FiraHdrToneMapping.bt2446a,
      ),
      bufferSizeMb: buf,
      enableLibass: json['enableLibass'] is bool
          ? json['enableLibass'] as bool
          : true,
      audioPassthrough: json['audioPassthrough'] is bool
          ? json['audioPassthrough'] as bool
          : false,
      defaultVideoFit: parseEnum(
        FiraVideoFit.values,
        json['defaultVideoFit'],
        FiraVideoFit.contain,
      ),
      deinterlaceMode: parseEnum(
        FiraDeinterlaceMode.values,
        json['deinterlaceMode'],
        FiraDeinterlaceMode.no,
      ),
      deband: json['deband'] is bool ? json['deband'] as bool : false,
      aspectRatio: parseEnum(
        FiraAspectRatioPreset.values,
        json['aspectRatio'],
        FiraAspectRatioPreset.auto,
      ),
      audioLoudnorm: json['audioLoudnorm'] is bool
          ? json['audioLoudnorm'] as bool
          : false,
      customMpvConf: json['customMpvConf'] is String
          ? json['customMpvConf'] as String
          : '',
    );
  }

  /// 解析当前平台对应的 libmpv `--hwdec` 参数值。
  /// Windows 优先零拷贝 `d3d11va,auto-safe`；Android 优先零拷贝 `mediacodec` 并带
  /// `mediacodec-copy,auto-safe` 安全回退链。
  String resolveHwdecValue({
    required bool isWindows,
    required bool isAndroid,
    required bool isMacOS,
    required bool isIOS,
    required bool isLinux,
  }) {
    return switch (hwdecMode) {
      FiraHwdecMode.software => 'no',
      FiraHwdecMode.auto => isWindows
          ? 'd3d11va,auto-safe'
          : isAndroid
          ? 'mediacodec,mediacodec-copy,auto-safe'
          : 'auto-safe',
      FiraHwdecMode.gpuCopy => isWindows
          ? 'd3d11va-copy'
          : isAndroid
          ? 'mediacodec-copy'
          : isMacOS || isIOS
          ? 'videotoolbox-copy'
          : 'auto-copy',
      FiraHwdecMode.gpuDirect => isWindows
          ? 'd3d11va'
          : isAndroid
          ? 'mediacodec'
          : isMacOS || isIOS
          ? 'videotoolbox'
          : isLinux
          ? 'vaapi'
          : 'auto',
    };
  }

  /// 生成下发给 libmpv 的完整性能、A/V 同步、4K 解码、HDR 色域映射与网络缓存属性表。
  Map<String, String> buildMpvProperties({
    required bool isWindows,
    required bool isAndroid,
    required bool isMacOS,
    required bool isIOS,
    required bool isLinux,
  }) {
    final hwdec = resolveHwdecValue(
      isWindows: isWindows,
      isAndroid: isAndroid,
      isMacOS: isMacOS,
      isIOS: isIOS,
      isLinux: isLinux,
    );
    // Android 移动端默认上限 64 MiB 防止高码率片源导致 OOM/频繁 GC 卡顿。
    final effectiveBufferMb = isAndroid
        ? bufferSizeMb.clamp(32, 64)
        : bufferSizeMb;
    final backBytesMb = isAndroid
        ? (effectiveBufferMb ~/ 3).clamp(16, 24)
        : (effectiveBufferMb ~/ 3).clamp(32, 100);
    final useFastScale =
        renderProfile == FiraRenderProfile.smooth ||
        ((isWindows || isAndroid) &&
            renderProfile == FiraRenderProfile.balanced);

    final props = <String, String>{
      // 1. 硬件解码与声画同步管线（覆盖 4K H.264 / HEVC 10bit / AV1 / VP9）
      // 注意：Android 不在此处直接 setProperty('vo', 'gpu')，因为 media_kit_video 需先绑定 --wid
      // 再切换 vo=gpu（由 VideoControllerConfiguration 托管），提前写入 vo=gpu 会在部分设备 SIGSEGV。
      'hwdec': hwdec,
      'hwdec-codecs': 'all',
      if (isAndroid) ...{
        'gpu-context': 'android',
        'opengl-es': 'yes',
      },
      'vd-lavc-threads': '0',
      'vd-lavc-dr': 'yes',
      'vd-lavc-fast':
          (renderProfile == FiraRenderProfile.smooth || isAndroid)
              ? 'yes'
              : 'no',
      'video-sync': 'audio',
      'autosync': '30',
      'initial-audio-sync': 'yes',
      'audio-buffer': '0.2',
      'framedrop': 'vo',

      // 2. 播放列表安全放行（修复 HLS/M3U8/蓝光报 --load-unsafe-playlists）与高码率 4K 缓冲
      'load-unsafe-playlists': 'yes',
      'ytdl': 'no',
      'demuxer-lavf-o':
          'protocol_whitelist=file,http,https,tcp,tls,crypto,data,pipe,rtmp,rtsp,udp,rtp',
      'hls-bitrate': 'max',
      'cache': 'yes',
      'demuxer-max-bytes': isAndroid ? '${effectiveBufferMb * 1024 * 1024}' : '${effectiveBufferMb}MiB',
      'demuxer-max-back-bytes': '${backBytesMb}MiB',
      'demuxer-readahead-secs': isAndroid ? '20' : '30',
      'cache-pause': 'yes',
      'cache-pause-wait': '1',
      'hr-seek': 'yes',
      'hr-seek-framedrop': 'yes',
      'network-timeout': '15',
      'stream-lavf-o':
          'reconnect=1,reconnect_streamed=1,reconnect_delay_max=3',

      // 3. 4K HDR10 / HLG / Dolby Vision 色调映射与广色域管理
      'tone-mapping': switch (hdrToneMapping) {
        FiraHdrToneMapping.bt2446a => 'bt.2446a',
        FiraHdrToneMapping.spline => 'spline',
        FiraHdrToneMapping.hable => 'hable',
        FiraHdrToneMapping.reinhard => 'reinhard',
        FiraHdrToneMapping.mobius => 'mobius',
        FiraHdrToneMapping.passthrough => 'clip',
      },
      'gamut-mapping-mode': 'perceptual',
      'tone-mapping-max-boost': '1.0',
      'hdr-compute-peak':
          renderProfile == FiraRenderProfile.cinema ? 'yes' : 'no',
      'target-colorspace-hint':
          hdrToneMapping == FiraHdrToneMapping.passthrough ? 'yes' : 'no',

      // 4. 缩放、去隔行、去色带与画面比例（Windows ANGLE 默认轻量缩放，关闭帧插值杜绝掉帧）
      'interpolation': 'no',
      'scale': useFastScale
          ? 'bilinear'
          : (renderProfile == FiraRenderProfile.cinema
                ? 'ewa_lanczossharp'
                : 'spline36'),
      'dscale': useFastScale ? 'bilinear' : 'mitchell',
      'cscale': renderProfile == FiraRenderProfile.cinema
          ? 'spline36'
          : 'bilinear',
      'correct-downscaling': useFastScale ? 'no' : 'yes',
      'deinterlace': deinterlaceMode.name,
      'deband': (deband || renderProfile == FiraRenderProfile.cinema)
          ? 'yes'
          : 'no',
      'video-aspect-override': aspectRatio.mpvAspectOverride,

      // 5. 默认关闭重型 GLSL / 音频滤镜链，仅在用户主动开启响度均衡时下发 loudnorm
      'glsl-shaders': '',
      'af': audioLoudnorm ? 'lavfi=[loudnorm]' : '',

      // 6. 字幕（内嵌字体 / ASS 特效 / 自动匹配）与音频直通
      'embeddedfonts': 'yes',
      'sub-ass-override': 'no',
      'sub-auto': 'fuzzy',
      'audio-pitch-correction': 'yes',
      'audio-spdif':
          audioPassthrough ? 'ac3,eac3,dts,dts-hd,truehd' : '',
    };

    if (deband || renderProfile == FiraRenderProfile.cinema) {
      props['deband-iterations'] = '2';
    }
    if (renderProfile == FiraRenderProfile.cinema) {
      props['sigmoid-upscaling'] = 'yes';
    }

    // 7. 用户自定义 mpv.conf 原始键值对（最后合入，允许高阶玩家精准覆盖）
    final customProps = parseCustomMpvConf(customMpvConf);
    if (customProps.isNotEmpty) {
      props.addAll(customProps);
    }

    return props;
  }

  @override
  bool operator ==(Object other) =>
      other is PlayerEngineSettings &&
      other.hwdecMode == hwdecMode &&
      other.renderProfile == renderProfile &&
      other.hdrToneMapping == hdrToneMapping &&
      other.bufferSizeMb == bufferSizeMb &&
      other.enableLibass == enableLibass &&
      other.audioPassthrough == audioPassthrough &&
      other.defaultVideoFit == defaultVideoFit &&
      other.deinterlaceMode == deinterlaceMode &&
      other.deband == deband &&
      other.aspectRatio == aspectRatio &&
      other.audioLoudnorm == audioLoudnorm &&
      other.customMpvConf == customMpvConf;

  @override
  int get hashCode => Object.hash(
        hwdecMode,
        renderProfile,
        hdrToneMapping,
        bufferSizeMb,
        enableLibass,
        audioPassthrough,
        defaultVideoFit,
        deinterlaceMode,
        deband,
        aspectRatio,
        audioLoudnorm,
        customMpvConf,
      );
}

/// 持久化播放引擎配置 Provider（存入 SQLite `setting` 表）。
final playerEngineSettingsProvider =
    NotifierProvider<PlayerEngineSettingsNotifier, PlayerEngineSettings>(
      PlayerEngineSettingsNotifier.new,
    );

class PlayerEngineSettingsNotifier extends Notifier<PlayerEngineSettings> {
  static const String _key = 'player.engine_settings';
  bool _loaded = false;

  @override
  PlayerEngineSettings build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return const PlayerEngineSettings();
  }

  Future<void> _hydrate() async {
    try {
      final raw = await ref.read(firaCoreProvider).getSetting(_key);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        state = PlayerEngineSettings.fromJson(decoded);
      }
    } catch (_) {}
  }

  Future<void> update(PlayerEngineSettings next) async {
    state = next;
    try {
      await ref
          .read(firaCoreProvider)
          .setSetting(_key, jsonEncode(next.toJson()));
    } catch (_) {}
  }
}

/// 实时 libmpv 解码与性能遥测快照（仅在打开 HUD 时 1Hz 采集，平时零开销）。
@immutable
class FiraLivePlaybackTelemetry {
  const FiraLivePlaybackTelemetry({
    this.hwdecCurrent,
    this.voCurrent,
    this.videoCodec,
    this.audioCodec,
    this.videoWidth,
    this.videoHeight,
    this.actualFps,
    this.droppedFrames = 0,
    this.videoBitrateBps,
    this.cacheSpeedBps,
    this.cacheDurationSec,
    this.colorMatrix,
    this.hdrPeak,
  });

  final String? hwdecCurrent;
  final String? voCurrent;
  final String? videoCodec;
  final String? audioCodec;
  final int? videoWidth;
  final int? videoHeight;
  final double? actualFps;
  final int droppedFrames;
  final double? videoBitrateBps;
  final double? cacheSpeedBps;
  final double? cacheDurationSec;
  final String? colorMatrix;
  final double? hdrPeak;

  bool get isHardwareDecoding =>
      hwdecCurrent != null &&
      hwdecCurrent!.isNotEmpty &&
      hwdecCurrent != 'no';
}

/// 媒体内封章节条目（由 libmpv `chapter-list` 解析）。
@immutable
class FiraPlayerChapter {
  const FiraPlayerChapter({
    required this.index,
    required this.title,
    required this.start,
  });

  final int index;
  final String title;
  final Duration start;
}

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
    // 桌面端启用原生 libass 渲染完整 ASS/SSA 特效与 MKV 内嵌字体；
    // Android 若未提供字体资产则保持稳定渲染，并将内存缓冲上限锁定 64 MiB 防止 GC 卡顿。
    final useLibass = settings.enableLibass && !android;
    final bufMb = android ? settings.bufferSizeMb.clamp(32, 64) : settings.bufferSizeMb;
    return PlayerConfiguration(
      title: 'Fira Player',
      bufferSize: bufMb * 1024 * 1024,
      libass: useLibass,
    );
  }

  static VideoControllerConfiguration createVideoControllerConfiguration(
    PlayerEngineSettings settings, {
    bool? isAndroidOverride,
  }) {
    final android = isAndroidOverride ?? _isAndroid;
    final hwdec = settings.resolveHwdecValue(
      isWindows: android ? false : _isWindows,
      isAndroid: android,
      isMacOS: android ? false : _isMacOS,
      isIOS: android ? false : _isIOS,
      isLinux: android ? false : _isLinux,
    );
    return VideoControllerConfiguration(
      enableHardwareAcceleration: settings.hwdecMode != FiraHwdecMode.software,
      hwdec: hwdec,
      vo: android ? 'gpu' : null,
      androidAttachSurfaceAfterVideoParameters: android ? false : null,
    );
  }

  /// 将整套 4K/HDR/硬解/缓冲参数下发至运行中的 `Player`（对不支持的属性自动容错忽略）。
  static Future<void> applySettings(
    Player player,
    PlayerEngineSettings settings,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;

    final props = settings.buildMpvProperties(
      isWindows: _isWindows,
      isAndroid: _isAndroid,
      isMacOS: _isMacOS,
      isIOS: _isIOS,
      isLinux: _isLinux,
    );
    for (final entry in props.entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (_) {
        // 个别平台/旧版 libmpv 不支持某属性时静默跳过，绝不影响播放。
      }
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
    ]);

    final voDrop = int.tryParse(values[4] ?? '') ?? 0;
    final decDrop = int.tryParse(values[5] ?? '') ?? 0;

    return FiraLivePlaybackTelemetry(
      hwdecCurrent: values[0],
      voCurrent: values[1],
      videoCodec: values[2],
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
    );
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
            start: Duration(milliseconds: (timeSec * 1000).round().clamp(0, 1 << 40)),
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}
