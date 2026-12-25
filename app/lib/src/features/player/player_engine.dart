// Fira Player 视频播放引擎调优层（libmpv + FFmpeg + libplacebo + libass）。
//
// 负责将硬件解码（d3d11va / mediacodec / videotoolbox / vaapi）、4K HDR / 杜比视界色域映射、
// 渲染性能档位（极致流畅 / 均衡 / 影院画质）、大缓存预读、断线重连、原生 libass 特效字幕
// 与音频直通配置统一下发到底层 libmpv，并按需采集实时硬解/丢帧/码率/章节遥测数据。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import 'anime4k_shaders.dart';
import 'player_engine_types.dart';

export 'player_engine_types.dart';

/// 持久化播放引擎配置（全新安装默认最大化硬件解码、GPU 影院级渲染与高保真音画规格）。
@immutable
class PlayerEngineSettings {
  const PlayerEngineSettings({
    this.hwdecMode = FiraHwdecMode.auto,
    this.renderProfile = FiraRenderProfile.cinema,
    this.hdrToneMapping = FiraHdrToneMapping.bt2446a,
    this.hdrBrightnessPreset = FiraHdrBrightnessPreset.bright,
    this.bufferSizeMb = 256,
    this.enableLibass = true,
    this.audioPassthrough = false,
    this.audioPassthroughMode,
    this.defaultVideoFit = FiraVideoFit.contain,
    this.deinterlaceMode = FiraDeinterlaceMode.no,
    this.deband = true,
    this.aspectRatio = FiraAspectRatioPreset.auto,
    this.audioLoudnorm = false,
    this.androidVideoRenderer = FiraAndroidVideoRenderer.auto,
    this.customMpvConf = '',
    this.preferredAudioLanguage = FiraAudioLanguagePref.auto,
    this.preferredSubtitleLanguage = FiraSubtitleLanguagePref.auto,
    this.autoSelectForcedSubtitles = true,
    this.preferSdhSubtitles = false,
    this.autoSkipIntro = false,
    this.rememberSpeed = false,
    this.lastPlaybackSpeed = 1.0,
    this.shaderPreset = FiraShaderPreset.off,
    this.shaderOnlySub4k = true,
    this.audioGainPercent = 100.0,
    this.audioNightModeDrc = false,
    this.audioVoiceBoost = false,
    this.backgroundAudioPlayback = false,
    this.autoFrameRateMatching = true,
    this.afrAllowNonSeamless = false,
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
  final FiraAudioLanguagePref preferredAudioLanguage;
  final FiraSubtitleLanguagePref preferredSubtitleLanguage;
  final bool autoSelectForcedSubtitles;
  final bool preferSdhSubtitles;
  final bool autoSkipIntro;
  final bool rememberSpeed;
  final double lastPlaybackSpeed;
  final FiraShaderPreset shaderPreset;
  final bool shaderOnlySub4k;
  final double audioGainPercent;
  final bool audioNightModeDrc;
  final bool audioVoiceBoost;
  final bool backgroundAudioPlayback;
  final bool autoFrameRateMatching;
  final bool afrAllowNonSeamless;

  /// 生效的音频源码直通模式（兼容旧版 `audioPassthrough` 布尔配置）。
  FiraAudioPassthroughMode get effectiveAudioPassthroughMode =>
      audioPassthroughMode ??
      (audioPassthrough
          ? FiraAudioPassthroughMode.all
          : FiraAudioPassthroughMode.off);

  static const List<int> bufferOptionsMb = [64, 150, 256, 512];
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
    FiraAudioLanguagePref? preferredAudioLanguage,
    FiraSubtitleLanguagePref? preferredSubtitleLanguage,
    bool? autoSelectForcedSubtitles,
    bool? preferSdhSubtitles,
    bool? autoSkipIntro,
    bool? rememberSpeed,
    double? lastPlaybackSpeed,
    FiraShaderPreset? shaderPreset,
    bool? shaderOnlySub4k,
    double? audioGainPercent,
    bool? audioNightModeDrc,
    bool? audioVoiceBoost,
    bool? backgroundAudioPlayback,
    bool? autoFrameRateMatching,
    bool? afrAllowNonSeamless,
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
      preferredAudioLanguage:
          preferredAudioLanguage ?? this.preferredAudioLanguage,
      preferredSubtitleLanguage:
          preferredSubtitleLanguage ?? this.preferredSubtitleLanguage,
      autoSelectForcedSubtitles:
          autoSelectForcedSubtitles ?? this.autoSelectForcedSubtitles,
      preferSdhSubtitles: preferSdhSubtitles ?? this.preferSdhSubtitles,
      autoSkipIntro: autoSkipIntro ?? this.autoSkipIntro,
      rememberSpeed: rememberSpeed ?? this.rememberSpeed,
      lastPlaybackSpeed:
          (lastPlaybackSpeed ?? this.lastPlaybackSpeed).clamp(0.25, 4.0),
      shaderPreset: shaderPreset ?? this.shaderPreset,
      shaderOnlySub4k: shaderOnlySub4k ?? this.shaderOnlySub4k,
      audioGainPercent:
          (audioGainPercent ?? this.audioGainPercent).clamp(100.0, 200.0),
      audioNightModeDrc: audioNightModeDrc ?? this.audioNightModeDrc,
      audioVoiceBoost: audioVoiceBoost ?? this.audioVoiceBoost,
      backgroundAudioPlayback:
          backgroundAudioPlayback ?? this.backgroundAudioPlayback,
      autoFrameRateMatching:
          autoFrameRateMatching ?? this.autoFrameRateMatching,
      afrAllowNonSeamless: afrAllowNonSeamless ?? this.afrAllowNonSeamless,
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
        'preferredAudioLanguage': preferredAudioLanguage.name,
        'preferredSubtitleLanguage': preferredSubtitleLanguage.name,
        'autoSelectForcedSubtitles': autoSelectForcedSubtitles,
        'preferSdhSubtitles': preferSdhSubtitles,
        'autoSkipIntro': autoSkipIntro,
        'rememberSpeed': rememberSpeed,
        'lastPlaybackSpeed': lastPlaybackSpeed,
        'shaderPreset': shaderPreset.name,
        'shaderOnlySub4k': shaderOnlySub4k,
        'audioGainPercent': audioGainPercent,
        'audioNightModeDrc': audioNightModeDrc,
        'audioVoiceBoost': audioVoiceBoost,
        'backgroundAudioPlayback': backgroundAudioPlayback,
        'autoFrameRateMatching': autoFrameRateMatching,
        'afrAllowNonSeamless': afrAllowNonSeamless,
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
    final buf = rawBuf is num ? rawBuf.round().clamp(32, 1024) : 256;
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
        FiraRenderProfile.cinema,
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
      deband: json['deband'] is bool ? json['deband'] as bool : true,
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
      preferredAudioLanguage: parseEnum(
        FiraAudioLanguagePref.values,
        json['preferredAudioLanguage'],
        FiraAudioLanguagePref.auto,
      ),
      preferredSubtitleLanguage: parseEnum(
        FiraSubtitleLanguagePref.values,
        json['preferredSubtitleLanguage'],
        FiraSubtitleLanguagePref.auto,
      ),
      autoSelectForcedSubtitles: json['autoSelectForcedSubtitles'] is bool
          ? json['autoSelectForcedSubtitles'] as bool
          : true,
      preferSdhSubtitles: json['preferSdhSubtitles'] is bool
          ? json['preferSdhSubtitles'] as bool
          : false,
      autoSkipIntro: json['autoSkipIntro'] is bool
          ? json['autoSkipIntro'] as bool
          : false,
      rememberSpeed: json['rememberSpeed'] is bool
          ? json['rememberSpeed'] as bool
          : false,
      lastPlaybackSpeed: (json['lastPlaybackSpeed'] is num)
          ? (json['lastPlaybackSpeed'] as num).toDouble().clamp(0.25, 4.0)
          : 1.0,
      shaderPreset: parseEnum(
        FiraShaderPreset.values,
        json['shaderPreset'],
        FiraShaderPreset.off,
      ),
      shaderOnlySub4k: json['shaderOnlySub4k'] is bool
          ? json['shaderOnlySub4k'] as bool
          : true,
      audioGainPercent: (json['audioGainPercent'] is num)
          ? (json['audioGainPercent'] as num).toDouble().clamp(100.0, 200.0)
          : 100.0,
      audioNightModeDrc: json['audioNightModeDrc'] is bool
          ? json['audioNightModeDrc'] as bool
          : false,
      audioVoiceBoost: json['audioVoiceBoost'] is bool
          ? json['audioVoiceBoost'] as bool
          : false,
      backgroundAudioPlayback: json['backgroundAudioPlayback'] is bool
          ? json['backgroundAudioPlayback'] as bool
          : false,
      autoFrameRateMatching: json['autoFrameRateMatching'] is bool
          ? json['autoFrameRateMatching'] as bool
          : true,
      afrAllowNonSeamless: json['afrAllowNonSeamless'] is bool
          ? json['afrAllowNonSeamless'] as bool
          : false,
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
          : isMacOS || isIOS
          ? 'videotoolbox,videotoolbox-copy,auto-safe'
          : isLinux
          ? 'vaapi,vaapi-copy,nvdec,nvdec-copy,auto-safe'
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
    String? appLocale,
  }) {
    final hwdec = resolveHwdecValue(
      isWindows: isWindows,
      isAndroid: isAndroid,
      isMacOS: isMacOS,
      isIOS: isIOS,
      isLinux: isLinux,
      androidSdkVersion: androidSdkVersion,
    );
    // Android 移动端上限 128 MiB（native 内存），足够流畅缓冲 4K UHD 原盘 remux 且避免内存压力。
    final effectiveBufferMb = isAndroid
        ? bufferSizeMb.clamp(32, 128)
        : bufferSizeMb;
    final backBytesMb = isAndroid
        ? (effectiveBufferMb ~/ 3).clamp(16, 42)
        : (effectiveBufferMb ~/ 3).clamp(32, 170);
    final isCinema = renderProfile == FiraRenderProfile.cinema;
    final isBalanced = renderProfile == FiraRenderProfile.balanced;
    final isSmooth = renderProfile == FiraRenderProfile.smooth;

    final props = <String, String>{
      // 1. 硬件解码与声画同步管线（覆盖 4K/8K H.264 / HEVC 10bit / AV1 / VP9）
      // 注意：Android 不在此处直接 setProperty('vo', ...) 或强制 'opengl-es'，
      // 交由 VideoControllerConfiguration 托管以便 Android 14+ 正常启用 Vulkan gpu-next。
      'hwdec': hwdec,
      'hwdec-codecs': 'all',
      'vd-lavc-threads': '0',
      'vd-lavc-dr': 'yes',
      'vd-lavc-fast': isSmooth ? 'yes' : 'no',
      'video-sync': 'audio',
      'autosync': '30',
      'initial-audio-sync': 'yes',
      'audio-buffer': '0.2',
      'framedrop': 'vo',

      // 2. 播放列表安全放行与高码率 4K UHD Blu-ray Remux 大缓存预读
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
      'demuxer-readahead-secs': isAndroid ? '30' : '60',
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

      // 3. 4K HDR10 / HLG / Dolby Vision 色调映射、动态峰值检测与原生 HDR 直通提示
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
      if (isCinema || isBalanced) 'gamut-mapping-mode': 'perceptual',
      'tone-mapping-max-boost': '1.0',
      'hdr-compute-peak': isCinema ? 'yes' : 'no',
      'target-colorspace-hint':
          (hdrToneMapping == FiraHdrToneMapping.passthrough || isCinema)
              ? 'yes'
              : 'no',

      // 4. GPU 影院级高精缩放、16-bit 浮点帧缓冲、去隔行、去色带与画面比例
      'interpolation': 'no',
      'fbo-format': isCinema ? 'rgba16hf' : 'auto',
      'dither': isSmooth ? 'no' : 'fruit',
      'dither-depth': isSmooth ? 'no' : 'auto',
      'linear-downscaling': isCinema ? 'yes' : 'no',
      'sigmoid-upscaling': isCinema ? 'yes' : 'no',
      'scale': isCinema
          ? 'ewa_lanczossharp'
          : isBalanced
          ? 'spline36'
          : 'bilinear',
      'dscale': isSmooth ? 'bilinear' : 'mitchell',
      'cscale': isCinema
          ? 'ewa_lanczos'
          : isBalanced
          ? 'spline36'
          : 'bilinear',
      'correct-downscaling': isSmooth ? 'no' : 'yes',
      if (isCinema) ...{
        'scale-antiring': '0.7',
        'cscale-antiring': '0.7',
        'dscale-antiring': '0.7',
      },
      'deinterlace': deinterlaceMode.name,
      'deband': deband ? 'yes' : 'no',
      'video-aspect-override': aspectRatio.mpvAspectOverride,

      // 5. 高保真音频重采样、无损声道保留、高倍速音高保护（默认不加载重型第三方 GLSL）
      'glsl-shaders': '',
      'af': audioLoudnorm
          ? 'lavfi=[loudnorm],scaletempo2=max-speed=8'
          : 'scaletempo2=max-speed=8',
      'audio-pitch-correction': 'yes',
      'audio-channels': 'auto-safe',
      'audio-normalize-downmix': 'no',
      'audio-resample-filter-size': '32',
      'audio-resample-cutoff': '0.97',
      'volume-max': '200',
      'audio-spdif': effectiveAudioPassthroughMode.mpvSpdifValue,

      // 6. 高清 HiDPI 字幕渲染（libass）、自动轨选、Android 系统字体回退与高色深截图
      'embeddedfonts': 'yes',
      'sub-ass': enableLibass ? 'yes' : 'no',
      'blend-subtitles': 'no',
      'sub-scale-by-window': 'yes',
      'sub-fix-timing': 'yes',
      if (isAndroid && enableLibass) ...{
        'sub-fonts-dir': '/system/fonts',
        'sub-font': 'Noto Sans CJK SC',
      },
      'sub-ass-override': 'no',
      'sub-auto': 'fuzzy',
      'sub-file-paths': isWindows ? 'subs;subtitles;字幕' : 'subs:subtitles:字幕',
      'slang': preferredSubtitleLanguage.resolveMpvSlang(appLocale: appLocale),
      'alang': preferredAudioLanguage.resolveMpvAlang(appLocale: appLocale),
      if (preferredSubtitleLanguage == FiraSubtitleLanguagePref.off &&
          !autoSelectForcedSubtitles)
        'sid': 'no',
      'subs-with-matching-audio':
          preferredSubtitleLanguage == FiraSubtitleLanguagePref.off
              ? (autoSelectForcedSubtitles ? 'forced' : 'no')
              : (autoSelectForcedSubtitles ? 'forced' : 'yes'),
      'screenshot-high-bit-depth': 'yes',
    };

    if (deband) {
      props['deband-iterations'] = '2';
      props['deband-threshold'] = '48';
      props['deband-range'] = '16';
      props['deband-grain'] = '24';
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
      other.customMpvConf == customMpvConf &&
      other.preferredAudioLanguage == preferredAudioLanguage &&
      other.preferredSubtitleLanguage == preferredSubtitleLanguage &&
      other.autoSelectForcedSubtitles == autoSelectForcedSubtitles &&
      other.preferSdhSubtitles == preferSdhSubtitles &&
      other.autoSkipIntro == autoSkipIntro &&
      other.rememberSpeed == rememberSpeed &&
      other.lastPlaybackSpeed == lastPlaybackSpeed &&
      other.shaderPreset == shaderPreset &&
      other.shaderOnlySub4k == shaderOnlySub4k &&
      other.audioGainPercent == audioGainPercent &&
      other.audioNightModeDrc == audioNightModeDrc &&
      other.audioVoiceBoost == audioVoiceBoost &&
      other.backgroundAudioPlayback == backgroundAudioPlayback &&
      other.autoFrameRateMatching == autoFrameRateMatching &&
      other.afrAllowNonSeamless == afrAllowNonSeamless;

  @override
  int get hashCode => Object.hashAll([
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
        preferredAudioLanguage,
        preferredSubtitleLanguage,
        autoSelectForcedSubtitles,
        preferSdhSubtitles,
        autoSkipIntro,
        rememberSpeed,
        lastPlaybackSpeed,
        shaderPreset,
        shaderOnlySub4k,
        audioGainPercent,
        audioNightModeDrc,
        audioVoiceBoost,
        backgroundAudioPlayback,
        autoFrameRateMatching,
        afrAllowNonSeamless,
      ]);
}

/// 持久化播放引擎配置 Provider（存入 SQLite `setting` 表）。
final playerEngineSettingsProvider =
    NotifierProvider<PlayerEngineSettingsNotifier, PlayerEngineSettings>(
      PlayerEngineSettingsNotifier.new,
    );

class PlayerEngineSettingsNotifier extends Notifier<PlayerEngineSettings> {
  static const String _key = 'player.engine_settings';
  Future<PlayerEngineSettings>? _hydrateFuture;

  @override
  PlayerEngineSettings build() {
    _hydrateFuture ??= _hydrate();
    return const PlayerEngineSettings();
  }

  Future<PlayerEngineSettings> ensureLoaded() => _hydrateFuture ??= _hydrate();

  Future<PlayerEngineSettings> _hydrate() async {
    try {
      final raw = await ref.read(firaCoreProvider).getSetting(_key);
      if (raw == null || raw.trim().isEmpty) return state;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        state = PlayerEngineSettings.fromJson(decoded);
      }
    } catch (_) {}
    return state;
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
    // Honor enableLibass on both Desktop and Android: Predidit/media-kit compiles
    // libass into Android libmpv, and buildMpvProperties pairs it with
    // `sub-fonts-dir=/system/fonts`, `embeddedfonts=yes`, and `sub-font` fallback.
    // Turning enableLibass off cleanly falls back to Flutter SubtitleView.
    final useLibass = settings.enableLibass;
    final bufMb = android ? settings.bufferSizeMb.clamp(32, 128) : settings.bufferSizeMb;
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
    PlayerEngineSettings settings, {
    String? appLocale,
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
      } catch (_) {
        // 个别平台/旧版 libmpv 不支持某属性时静默跳过，绝不影响播放。
      }
    }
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
