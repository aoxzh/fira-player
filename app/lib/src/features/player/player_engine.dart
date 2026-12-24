// Fira Player 视频播放引擎调优层（libmpv + FFmpeg + libplacebo + libass）。
//
// 负责将硬件解码（d3d11va / mediacodec / videotoolbox / vaapi）、4K HDR / 杜比视界色域映射、
// 渲染性能档位（极致流畅 / 均衡 / 影院画质）、大缓存预读、断线重连、原生 libass 特效字幕
// 与音频直通配置统一下发到底层 libmpv，并按需采集实时硬解/丢帧/码率/章节遥测数据。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import 'player_engine_types.dart';

export 'player_engine_types.dart';

/// 轻量级平台环境探测（缓存 Android SDK 版本以同步选择 `gpu-next` vs `gpu` 渲染后端）。
class FiraPlatformEnv {
  const FiraPlatformEnv._();

  static const MethodChannel _channel = MethodChannel('dev.fira.player/platform');
  static int _androidSdkVersion = 34;
  static bool _initialized = false;

  /// Android API Level（初始化前默认 34，初始化后返回真实 `Build.VERSION.SDK_INT`）。
  static int get androidSdkVersion => _androidSdkVersion;

  static Future<void> init() async {
    if (_initialized || kIsWeb || !Platform.isAndroid) return;
    _initialized = true;
    try {
      final sdk = await _channel.invokeMethod<int>('getAndroidSdkVersion');
      if (sdk != null && sdk > 0) {
        _androidSdkVersion = sdk;
      }
    } catch (_) {}
  }

  /// 测试辅助：覆盖 Android SDK 版本缓存。
  @visibleForTesting
  static void setAndroidSdkVersionForTest(int sdk) {
    _androidSdkVersion = sdk;
  }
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
    this.hdrBrightnessPreset = FiraHdrBrightnessPreset.bright,
    this.bufferSizeMb = 150,
    this.enableLibass = true,
    this.audioPassthrough = false,
    this.audioPassthroughMode,
    this.defaultVideoFit = FiraVideoFit.contain,
    this.deinterlaceMode = FiraDeinterlaceMode.no,
    this.deband = false,
    this.aspectRatio = FiraAspectRatioPreset.auto,
    this.audioLoudnorm = false,
    this.androidVideoRenderer = FiraAndroidVideoRenderer.auto,
    this.customMpvConf = '',
  });

  final FiraHwdecMode hwdecMode;
  final FiraRenderProfile renderProfile;
  final FiraHdrToneMapping hdrToneMapping;
  final FiraHdrBrightnessPreset hdrBrightnessPreset;
  final int bufferSizeMb;
  final bool enableLibass;
  final bool audioPassthrough;
  final FiraAudioPassthroughMode? audioPassthroughMode;
  final FiraVideoFit defaultVideoFit;
  final FiraDeinterlaceMode deinterlaceMode;
  final bool deband;
  final FiraAspectRatioPreset aspectRatio;
  final bool audioLoudnorm;
  final FiraAndroidVideoRenderer androidVideoRenderer;
  final String customMpvConf;

  /// 生效的音频源码直通模式（兼容旧版 `audioPassthrough` 布尔配置）。
  FiraAudioPassthroughMode get effectiveAudioPassthroughMode =>
      audioPassthroughMode ??
      (audioPassthrough
          ? FiraAudioPassthroughMode.all
          : FiraAudioPassthroughMode.off);

  static const List<int> bufferOptionsMb = [64, 150, 300];
  static const List<String> defaultProtocolWhitelist = [
    'file',
    'http',
    'https',
    'tcp',
    'tls',
    'crypto',
    'data',
    'pipe',
    'rtmp',
    'rtsp',
    'udp',
    'rtp',
  ];

  PlayerEngineSettings copyWith({
    FiraHwdecMode? hwdecMode,
    FiraRenderProfile? renderProfile,
    FiraHdrToneMapping? hdrToneMapping,
    FiraHdrBrightnessPreset? hdrBrightnessPreset,
    int? bufferSizeMb,
    bool? enableLibass,
    bool? audioPassthrough,
    FiraAudioPassthroughMode? audioPassthroughMode,
    FiraVideoFit? defaultVideoFit,
    FiraDeinterlaceMode? deinterlaceMode,
    bool? deband,
    FiraAspectRatioPreset? aspectRatio,
    bool? audioLoudnorm,
    FiraAndroidVideoRenderer? androidVideoRenderer,
    String? customMpvConf,
  }) {
    final nextMode =
        audioPassthroughMode ??
        (audioPassthrough != null
            ? (audioPassthrough
                  ? FiraAudioPassthroughMode.all
                  : FiraAudioPassthroughMode.off)
            : this.audioPassthroughMode);
    final nextBool =
        audioPassthrough ??
        (audioPassthroughMode != null
            ? audioPassthroughMode != FiraAudioPassthroughMode.off
            : this.audioPassthrough);
    return PlayerEngineSettings(
      hwdecMode: hwdecMode ?? this.hwdecMode,
      renderProfile: renderProfile ?? this.renderProfile,
      hdrToneMapping: hdrToneMapping ?? this.hdrToneMapping,
      hdrBrightnessPreset: hdrBrightnessPreset ?? this.hdrBrightnessPreset,
      bufferSizeMb: bufferSizeMb ?? this.bufferSizeMb,
      enableLibass: enableLibass ?? this.enableLibass,
      audioPassthrough: nextBool,
      audioPassthroughMode: nextMode,
      defaultVideoFit: defaultVideoFit ?? this.defaultVideoFit,
      deinterlaceMode: deinterlaceMode ?? this.deinterlaceMode,
      deband: deband ?? this.deband,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      audioLoudnorm: audioLoudnorm ?? this.audioLoudnorm,
      androidVideoRenderer: androidVideoRenderer ?? this.androidVideoRenderer,
      customMpvConf: customMpvConf ?? this.customMpvConf,
    );
  }

  Map<String, dynamic> toJson() => {
        'hwdecMode': hwdecMode.name,
        'renderProfile': renderProfile.name,
        'hdrToneMapping': hdrToneMapping.name,
        'hdrBrightnessPreset': hdrBrightnessPreset.name,
        'bufferSizeMb': bufferSizeMb,
        'enableLibass': enableLibass,
        'audioPassthrough': effectiveAudioPassthroughMode != FiraAudioPassthroughMode.off,
        'audioPassthroughMode': effectiveAudioPassthroughMode.name,
        'defaultVideoFit': defaultVideoFit.name,
        'deinterlaceMode': deinterlaceMode.name,
        'deband': deband,
        'aspectRatio': aspectRatio.name,
        'audioLoudnorm': audioLoudnorm,
        'androidVideoRenderer': androidVideoRenderer.name,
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
    final legacyPassthrough = json['audioPassthrough'] is bool
        ? json['audioPassthrough'] as bool
        : false;
    final parsedPassthroughMode = json['audioPassthroughMode'] is String
        ? parseEnum(
            FiraAudioPassthroughMode.values,
            json['audioPassthroughMode'],
            legacyPassthrough
                ? FiraAudioPassthroughMode.all
                : FiraAudioPassthroughMode.off,
          )
        : null;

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
      hdrBrightnessPreset: parseEnum(
        FiraHdrBrightnessPreset.values,
        json['hdrBrightnessPreset'],
        FiraHdrBrightnessPreset.bright,
      ),
      bufferSizeMb: buf,
      enableLibass: json['enableLibass'] is bool
          ? json['enableLibass'] as bool
          : true,
      audioPassthrough: parsedPassthroughMode != null
          ? parsedPassthroughMode != FiraAudioPassthroughMode.off
          : legacyPassthrough,
      audioPassthroughMode: parsedPassthroughMode,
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
      androidVideoRenderer: parseEnum(
        FiraAndroidVideoRenderer.values,
        json['androidVideoRenderer'],
        FiraAndroidVideoRenderer.auto,
      ),
      customMpvConf: json['customMpvConf'] is String
          ? json['customMpvConf'] as String
          : '',
    );
  }

  /// 解析 Android 平台使用的 libmpv `--vo` 渲染后端。
  /// Android 14+ (API >= 34) 自动启用 `gpu-next`（libplacebo Vulkan），老设备回落 `gpu`。
  String resolveAndroidVo({int? androidSdkVersion}) {
    final sdk = androidSdkVersion ?? FiraPlatformEnv.androidSdkVersion;
    return switch (androidVideoRenderer) {
      FiraAndroidVideoRenderer.auto => sdk >= 34 ? 'gpu-next' : 'gpu',
      FiraAndroidVideoRenderer.gpuNext => 'gpu-next',
      FiraAndroidVideoRenderer.gpu => 'gpu',
      FiraAndroidVideoRenderer.mediacodecEmbed => 'mediacodec_embed',
    };
  }

  /// 解析当前平台对应的 libmpv `--hwdec` 参数值。
  /// Windows 优先零拷贝 `d3d11va,d3d11va-copy,auto-safe`；Android 优先零拷贝 `mediacodec` 并带
  /// `mediacodec-copy,auto-safe` 安全回退链（`mediacodec_embed` 强制直出 `mediacodec`）。
  String resolveHwdecValue({
    required bool isWindows,
    required bool isAndroid,
    required bool isMacOS,
    required bool isIOS,
    required bool isLinux,
    int? androidSdkVersion,
  }) {
    if (isAndroid &&
        resolveAndroidVo(androidSdkVersion: androidSdkVersion) ==
            'mediacodec_embed') {
      return 'mediacodec';
    }
    return switch (hwdecMode) {
      FiraHwdecMode.software => 'no',
      FiraHwdecMode.auto => isWindows
          ? 'd3d11va,d3d11va-copy,auto-safe'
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
    int? androidSdkVersion,
    String? demuxerCacheDir,
    String? gpuShaderCacheDir,
  }) {
    final hwdec = resolveHwdecValue(
      isWindows: isWindows,
      isAndroid: isAndroid,
      isMacOS: isMacOS,
      isIOS: isIOS,
      isLinux: isLinux,
      androidSdkVersion: androidSdkVersion,
    );
    // Android 移动端默认上限 64 MiB 防止高码率片源导致 OOM/频繁 GC 卡顿。
    final effectiveBufferMb = isAndroid
        ? bufferSizeMb.clamp(32, 64)
        : bufferSizeMb;
    final backBytesMb = isAndroid
        ? (effectiveBufferMb ~/ 3).clamp(16, 24)
        : (effectiveBufferMb ~/ 3).clamp(32, 100);
    final isCinema = renderProfile == FiraRenderProfile.cinema;
    final useFastScale = !isCinema;

    final props = <String, String>{
      // 1. 硬件解码与声画同步管线（覆盖 4K H.264 / HEVC 10bit / AV1 / VP9）
      // 注意：Android 不在此处直接 setProperty('vo', ...) 或强制 'opengl-es'，
      // 交由 VideoControllerConfiguration 托管以便 Android 14+ 正常启用 Vulkan gpu-next。
      'hwdec': hwdec,
      'hwdec-codecs': 'all',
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

      // 2. 播放列表安全放行与高码率 4K 缓冲
      // 注意：demuxer-lavf-o 列表值必须用 [...] 括起，否则 mpv 会按逗号拆分并报错
      // "Expected '=' and a value."！
      'load-unsafe-playlists': 'yes',
      'ytdl': 'no',
      'demuxer-lavf-o':
          'seg_max_retry=5,strict=experimental,allowed_extensions=ALL,'
          'protocol_whitelist=[${defaultProtocolWhitelist.join(',')}]',
      'hls-bitrate': 'max',
      'cache': 'yes',
      'demuxer-max-bytes': isAndroid
          ? '${effectiveBufferMb * 1024 * 1024}'
          : '${effectiveBufferMb}MiB',
      'demuxer-max-back-bytes': '${backBytesMb}MiB',
      'demuxer-readahead-secs': isAndroid ? '20' : '30',
      'cache-pause': 'yes',
      'cache-pause-wait': '1',
      'hr-seek': 'yes',
      'hr-seek-framedrop': 'yes',
      'network-timeout': '15',
      'stream-lavf-o':
          'reconnect=1,reconnect_streamed=1,reconnect_delay_max=3',
      if (demuxerCacheDir != null && demuxerCacheDir.isNotEmpty)
        'demuxer-cache-dir': demuxerCacheDir,
      if (gpuShaderCacheDir != null && gpuShaderCacheDir.isNotEmpty)
        'gpu-shader-cache-dir': gpuShaderCacheDir,

      // 3. 4K HDR10 / HLG / Dolby Vision 色调映射与 YaoPlayer 四档 SDR 亮度预设
      'tone-mapping': hdrBrightnessPreset == FiraHdrBrightnessPreset.raw
          ? 'clip'
          : switch (hdrToneMapping) {
              FiraHdrToneMapping.bt2446a => 'bt.2446a',
              FiraHdrToneMapping.spline => 'spline',
              FiraHdrToneMapping.hable => 'hable',
              FiraHdrToneMapping.reinhard => 'reinhard',
              FiraHdrToneMapping.mobius => 'mobius',
              FiraHdrToneMapping.passthrough => 'clip',
            },
      if (hdrToneMapping != FiraHdrToneMapping.passthrough)
        'target-peak': switch (hdrBrightnessPreset) {
          FiraHdrBrightnessPreset.natural => 'auto',
          FiraHdrBrightnessPreset.bright => '203',
          FiraHdrBrightnessPreset.vivid => '150',
          FiraHdrBrightnessPreset.raw => 'auto',
        },
      if (isCinema) 'gamut-mapping-mode': 'perceptual',
      'tone-mapping-max-boost': '1.0',
      'hdr-compute-peak': isCinema ? 'yes' : 'no',
      'target-colorspace-hint':
          hdrToneMapping == FiraHdrToneMapping.passthrough ? 'yes' : 'no',

      // 4. 缩放、去隔行、去色带与画面比例（默认关闭高开销后处理确保 Windows D3D11 / 骁龙 4K60 满帧）
      'interpolation': 'no',
      'dither': isCinema ? 'fruit' : 'no',
      'linear-downscaling': 'no',
      'sigmoid-upscaling': isCinema ? 'yes' : 'no',
      'scale': useFastScale ? 'bilinear' : 'ewa_lanczossharp',
      'dscale': useFastScale ? 'bilinear' : 'mitchell',
      'cscale': isCinema ? 'spline36' : 'bilinear',
      'correct-downscaling': useFastScale ? 'no' : 'yes',
      'deinterlace': deinterlaceMode.name,
      'deband': (deband || isCinema) ? 'yes' : 'no',
      'video-aspect-override': aspectRatio.mpvAspectOverride,

      // 5. 默认关闭重型 GLSL，仅在开启响度均衡时附加 loudnorm，并启用高倍速清晰音高保护
      'glsl-shaders': '',
      'af': audioLoudnorm
          ? 'lavfi=[loudnorm],scaletempo2=max-speed=8'
          : 'scaletempo2=max-speed=8',

      // 6. 字幕/音轨智能中英偏好（移植自 mpv-Yaozhi）与四档音频直通
      'embeddedfonts': 'yes',
      'sub-ass-override': 'no',
      'sub-auto': 'fuzzy',
      'sub-file-paths': isWindows ? 'subs;subtitles;字幕' : 'subs:subtitles:字幕',
      'slang': 'chi,zh,zh-CN,zh-Hans,chs,sc,eng,en',
      'alang': 'chi,zh,zh-CN,zh-Hans,chs,sc,jpn,ja,eng,en',
      'screenshot-high-bit-depth': 'yes',
      'audio-pitch-correction': 'yes',
      'audio-spdif': effectiveAudioPassthroughMode.mpvSpdifValue,
    };

    if (deband || isCinema) {
      props['deband-iterations'] = '2';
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
      other.hdrBrightnessPreset == hdrBrightnessPreset &&
      other.bufferSizeMb == bufferSizeMb &&
      other.enableLibass == enableLibass &&
      other.effectiveAudioPassthroughMode == effectiveAudioPassthroughMode &&
      other.defaultVideoFit == defaultVideoFit &&
      other.deinterlaceMode == deinterlaceMode &&
      other.deband == deband &&
      other.aspectRatio == aspectRatio &&
      other.audioLoudnorm == audioLoudnorm &&
      other.androidVideoRenderer == androidVideoRenderer &&
      other.customMpvConf == customMpvConf;

  @override
  int get hashCode => Object.hash(
        hwdecMode,
        renderProfile,
        hdrToneMapping,
        hdrBrightnessPreset,
        bufferSizeMb,
        enableLibass,
        effectiveAudioPassthroughMode,
        defaultVideoFit,
        deinterlaceMode,
        deband,
        aspectRatio,
        audioLoudnorm,
        androidVideoRenderer,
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

/// 实时 libmpv 解码与性能遥测快照（支撑 Stats HUD、起播格式标签与底栏实时规格条）。
@immutable
class FiraLivePlaybackTelemetry {
  const FiraLivePlaybackTelemetry({
    this.hwdecCurrent,
    this.voCurrent,
    this.videoCodec,
    this.audioCodec,
    this.audioCodecDesc,
    this.audioChannels,
    this.videoWidth,
    this.videoHeight,
    this.actualFps,
    this.droppedFrames = 0,
    this.videoBitrateBps,
    this.cacheSpeedBps,
    this.cacheDurationSec,
    this.colorMatrix,
    this.videoPrimaries,
    this.videoGamma,
    this.hdrPeak,
  });

  final String? hwdecCurrent;
  final String? voCurrent;
  final String? videoCodec;
  final String? audioCodec;
  final String? audioCodecDesc;
  final int? audioChannels;
  final int? videoWidth;
  final int? videoHeight;
  final double? actualFps;
  final int droppedFrames;
  final double? videoBitrateBps;
  final double? cacheSpeedBps;
  final double? cacheDurationSec;
  final String? colorMatrix;
  final String? videoPrimaries;
  final String? videoGamma;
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

  /// 解析并确保磁盘缓冲与着色器缓存目录存在（修复 media_kit 默认 Linux 路径在 Windows/Android 失效导致重编着色器与卡顿的问题）。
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
  static Future<void> applySettings(
    Player player,
    PlayerEngineSettings settings,
  ) async {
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
      prop('video-params/primaries'),
      prop('video-params/gamma'),
      prop('audio-codec'),
      prop('audio-params/channel-count'),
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
      videoPrimaries: values[14],
      videoGamma: values[15],
      audioCodecDesc: values[16],
      audioChannels: int.tryParse(values[17] ?? ''),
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
