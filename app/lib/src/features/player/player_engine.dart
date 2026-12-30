// Fira Player 视频播放引擎调优层（libmpv + FFmpeg + libplacebo + libass）。
//
// 负责将硬件解码（d3d11va / mediacodec / videotoolbox / vaapi）、4K HDR / 杜比视界色域映射、
// 渲染性能档位（极致流畅 / 均衡 / 影院画质）、大缓存预读、断线重连、原生 libass 特效字幕
// 与音频直通配置统一下发到底层 libmpv，并按需采集实时硬解/丢帧/码率/章节遥测数据。

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import 'anime4k_shaders.dart';
import 'device_memory_profile.dart';
import 'player_audio_eq.dart';
import 'player_engine_types.dart';
import 'player_pro_controls.dart';

export 'player_audio_eq.dart';
export 'player_engine_mpv.dart';
export 'player_engine_types.dart';

/// 持久化播放引擎配置（全新安装默认硬件解码、Balanced 4K60 防降频档位、自动去隔行与高保真音画规格，支持一键切换 Cinema 影院画质）。
@immutable
class PlayerEngineSettings {
  const PlayerEngineSettings({
    this.hwdecMode = FiraHwdecMode.auto,
    this.renderProfile = FiraRenderProfile.balanced,
    this.hdrToneMapping = FiraHdrToneMapping.bt2446a,
    this.hdrBrightnessPreset = FiraHdrBrightnessPreset.bright,
    this.bufferSizeMb = 128,
    this.enableLibass = true,
    this.audioPassthrough = false,
    this.audioPassthroughMode,
    this.audioChannelMode = FiraAudioChannelMode.auto,
    this.defaultVideoFit = FiraVideoFit.contain,
    this.deinterlaceMode = FiraDeinterlaceMode.auto,
    this.deband = true,
    this.aspectRatio = FiraAspectRatioPreset.auto,
    this.audioLoudnorm = false,
    this.audioPitchCorrection = true,
    this.androidVideoRenderer = FiraAndroidVideoRenderer.auto,
    this.playbackBackendMode = FiraPlaybackBackendMode.auto,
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
    this.audioEq = const FiraAudioEqState(),
    this.backgroundAudioPlayback = false,
    this.autoFrameRateMatching = true,
    this.afrAllowNonSeamless = false,
    this.diskCacheEnabled = false,
    this.diskCacheMaxGb = 2,
    // The static P5 shader is an explicit experimental fallback. Native
    // gpu-next/libplacebo handling or a verified platform decoder must be
    // selected before it is enabled.
    this.enableDoviP5ShaderFallback = false,
    this.autoWindowsHdr = false,
  });

  final FiraHwdecMode hwdecMode;
  final FiraRenderProfile renderProfile;
  final FiraHdrToneMapping hdrToneMapping;
  final FiraHdrBrightnessPreset hdrBrightnessPreset;
  final int bufferSizeMb;
  final bool enableLibass;
  final bool audioPassthrough;
  final FiraAudioPassthroughMode? audioPassthroughMode;
  final FiraAudioChannelMode audioChannelMode;
  final FiraVideoFit defaultVideoFit;
  final FiraDeinterlaceMode deinterlaceMode;
  final bool deband;
  final FiraAspectRatioPreset aspectRatio;
  final bool audioLoudnorm;
  final bool audioPitchCorrection;
  final FiraAndroidVideoRenderer androidVideoRenderer;
  final FiraPlaybackBackendMode playbackBackendMode;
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
  final FiraAudioEqState audioEq;
  final bool backgroundAudioPlayback;
  final bool autoFrameRateMatching;
  final bool afrAllowNonSeamless;

  /// Persisted playback disk cache toggle (`playback.cache_enabled`).
  final bool diskCacheEnabled;

  /// Persisted playback disk cache quota in GB (`playback.cache_max_gb`, 1–10 GB).
  final int diskCacheMaxGb;

  /// Whether to opt into the experimental static Dolby Vision Profile 5
  /// IPT-PQ-c2 -> BT.709 GLSL fallback shader on an explicitly known `vo=gpu`
  /// renderer. It does not apply frame-level Dolby Vision RPU reshaping.
  final bool enableDoviP5ShaderFallback;

  /// Opt-in Windows automatic per-monitor HDR activation during HDR playback,
  /// restoring the original display HDR state on teardown / backend switch.
  final bool autoWindowsHdr;

  /// Shared setting keys synchronized with `StorageCacheCard`.
  static const String playbackCacheEnabledSettingKey = 'playback.cache_enabled';
  static const String playbackCacheMaxGbSettingKey = 'playback.cache_max_gb';

  /// 生效的音频源码直通模式（兼容旧版 `audioPassthrough` 布尔配置）。
  FiraAudioPassthroughMode get effectiveAudioPassthroughMode =>
      audioPassthroughMode ??
      (audioPassthrough
          ? FiraAudioPassthroughMode.all
          : FiraAudioPassthroughMode.off);

  static const List<int> bufferOptionsMb = [64, 128, 256, 512];

  /// Bounded libmpv `cache-on-disk` demuxer ceilings (prevents 2+ GB RAM
  /// fallback when temp disk fills and limits append-only cache bloat on C:).
  static const int maxDiskCacheForwardMb = 384;
  static const int maxDiskCacheBackMb = 128;
  static const int maxAndroidDiskCacheForwardMb = 256;
  static const int maxAndroidDiskCacheBackMb = 64;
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
    FiraAudioChannelMode? audioChannelMode,
    FiraVideoFit? defaultVideoFit,
    FiraDeinterlaceMode? deinterlaceMode,
    bool? deband,
    FiraAspectRatioPreset? aspectRatio,
    bool? audioLoudnorm,
    bool? audioPitchCorrection,
    FiraAndroidVideoRenderer? androidVideoRenderer,
    FiraPlaybackBackendMode? playbackBackendMode,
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
    FiraAudioEqState? audioEq,
    bool? backgroundAudioPlayback,
    bool? autoFrameRateMatching,
    bool? afrAllowNonSeamless,
    bool? diskCacheEnabled,
    int? diskCacheMaxGb,
    bool? enableDoviP5ShaderFallback,
    bool? autoWindowsHdr,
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
      audioChannelMode: audioChannelMode ?? this.audioChannelMode,
      defaultVideoFit: defaultVideoFit ?? this.defaultVideoFit,
      deinterlaceMode: deinterlaceMode ?? this.deinterlaceMode,
      deband: deband ?? this.deband,
      aspectRatio: aspectRatio ?? this.aspectRatio,
      audioLoudnorm: audioLoudnorm ?? this.audioLoudnorm,
      audioPitchCorrection: audioPitchCorrection ?? this.audioPitchCorrection,
      androidVideoRenderer: androidVideoRenderer ?? this.androidVideoRenderer,
      playbackBackendMode: playbackBackendMode ?? this.playbackBackendMode,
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
          (lastPlaybackSpeed ?? this.lastPlaybackSpeed).clamp(0.2, 4.0),
      shaderPreset: shaderPreset ?? this.shaderPreset,
      shaderOnlySub4k: shaderOnlySub4k ?? this.shaderOnlySub4k,
      audioGainPercent:
          (audioGainPercent ?? this.audioGainPercent).clamp(100.0, 200.0),
      audioNightModeDrc: audioNightModeDrc ?? this.audioNightModeDrc,
      audioVoiceBoost: audioVoiceBoost ?? this.audioVoiceBoost,
      audioEq: audioEq ?? this.audioEq,
      backgroundAudioPlayback:
          backgroundAudioPlayback ?? this.backgroundAudioPlayback,
      autoFrameRateMatching:
          autoFrameRateMatching ?? this.autoFrameRateMatching,
      afrAllowNonSeamless: afrAllowNonSeamless ?? this.afrAllowNonSeamless,
      diskCacheEnabled: diskCacheEnabled ?? this.diskCacheEnabled,
      diskCacheMaxGb: (diskCacheMaxGb ?? this.diskCacheMaxGb).clamp(1, 10),
      enableDoviP5ShaderFallback:
          enableDoviP5ShaderFallback ?? this.enableDoviP5ShaderFallback,
      autoWindowsHdr: autoWindowsHdr ?? this.autoWindowsHdr,
    );
  }

  /// Applies raw persisted values from `playback.cache_enabled` and `playback.cache_max_gb`.
  ///
  /// Defaults when unset match `PlaybackCacheConfig` and `AndroidMedia3Engine`
  /// (`diskCacheEnabled = true`, `diskCacheMaxGb = 2`), and treats `'false'`,
  /// `'0'`, `'no'`, and `'off'` as disabled.
  PlayerEngineSettings withPlaybackDiskCachePrefs({
    String? enabledRaw,
    String? maxGbRaw,
  }) {
    final normalizedEnabled = enabledRaw?.trim().toLowerCase();
    final nextEnabled = (normalizedEnabled == null || normalizedEnabled.isEmpty)
        ? true
        : normalizedEnabled != 'false' &&
              normalizedEnabled != '0' &&
              normalizedEnabled != 'no' &&
              normalizedEnabled != 'off';
    final parsedGb = int.tryParse(maxGbRaw?.trim() ?? '');
    final nextMaxGb = parsedGb != null ? parsedGb.clamp(1, 10) : 2;
    if (nextEnabled == diskCacheEnabled && nextMaxGb == diskCacheMaxGb) {
      return this;
    }
    return copyWith(
      diskCacheEnabled: nextEnabled,
      diskCacheMaxGb: nextMaxGb,
    );
  }

  /// Loads `playback.cache_enabled` and `playback.cache_max_gb` from [core] and
  /// returns an updated copy without mutating unrelated engine preferences.
  static Future<PlayerEngineSettings> resolveWithDiskCacheSettings(
    FiraCoreService core,
    PlayerEngineSettings base,
  ) async {
    try {
      final enabledRaw = await core.getSetting(playbackCacheEnabledSettingKey);
      final maxGbRaw = await core.getSetting(playbackCacheMaxGbSettingKey);
      return base.withPlaybackDiskCachePrefs(
        enabledRaw: enabledRaw,
        maxGbRaw: maxGbRaw,
      );
    } catch (_) {
      return base;
    }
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
        'audioChannelMode': audioChannelMode.name,
        'defaultVideoFit': defaultVideoFit.name,
        'deinterlaceMode': deinterlaceMode.name,
        'deband': deband,
        'aspectRatio': aspectRatio.name,
        'audioLoudnorm': audioLoudnorm,
        'audioPitchCorrection': audioPitchCorrection,
        'androidVideoRenderer': androidVideoRenderer.name,
        'playbackBackendMode': playbackBackendMode.name,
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
        'audioEq': audioEq.toJson(),
        'backgroundAudioPlayback': backgroundAudioPlayback,
        'autoFrameRateMatching': autoFrameRateMatching,
        'afrAllowNonSeamless': afrAllowNonSeamless,
        'diskCacheEnabled': diskCacheEnabled,
        'diskCacheMaxGb': diskCacheMaxGb,
        'enableDoviP5ShaderFallback': enableDoviP5ShaderFallback,
        'autoWindowsHdr': autoWindowsHdr,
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
    final buf = rawBuf is num ? rawBuf.round().clamp(32, 1024) : 128;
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
      audioChannelMode: parseEnum(
        FiraAudioChannelMode.values,
        json['audioChannelMode'],
        FiraAudioChannelMode.auto,
      ),
      defaultVideoFit: parseEnum(
        FiraVideoFit.values,
        json['defaultVideoFit'],
        FiraVideoFit.contain,
      ),
      deinterlaceMode: parseEnum(
        FiraDeinterlaceMode.values,
        json['deinterlaceMode'],
        FiraDeinterlaceMode.auto,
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
      audioPitchCorrection: json['audioPitchCorrection'] is bool
          ? json['audioPitchCorrection'] as bool
          : true,
      androidVideoRenderer: parseEnum(
        FiraAndroidVideoRenderer.values,
        json['androidVideoRenderer'],
        FiraAndroidVideoRenderer.auto,
      ),
      playbackBackendMode: parseEnum(
        FiraPlaybackBackendMode.values,
        json['playbackBackendMode'],
        FiraPlaybackBackendMode.auto,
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
          ? (json['lastPlaybackSpeed'] as num).toDouble().clamp(0.2, 4.0)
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
      audioEq: FiraAudioEqState.fromJson(json['audioEq']),
      backgroundAudioPlayback: json['backgroundAudioPlayback'] is bool
          ? json['backgroundAudioPlayback'] as bool
          : false,
      autoFrameRateMatching: json['autoFrameRateMatching'] is bool
          ? json['autoFrameRateMatching'] as bool
          : true,
      afrAllowNonSeamless: json['afrAllowNonSeamless'] is bool
          ? json['afrAllowNonSeamless'] as bool
          : false,
      diskCacheEnabled: json['diskCacheEnabled'] is bool
          ? json['diskCacheEnabled'] as bool
          : false,
      diskCacheMaxGb: json['diskCacheMaxGb'] is num
          ? (json['diskCacheMaxGb'] as num).round().clamp(1, 10)
          : 2,
      enableDoviP5ShaderFallback: json['enableDoviP5ShaderFallback'] is bool
          ? json['enableDoviP5ShaderFallback'] as bool
          : false,
      autoWindowsHdr: json['autoWindowsHdr'] is bool
          ? json['autoWindowsHdr'] as bool
          : false,
    );
  }

  /// 解析 Android 平台使用的 libmpv `--vo` 渲染后端。
  /// Android 10+ (API >= 29) 自动启用 `gpu-next`（libplacebo Vulkan/OpenGL，支持 HDR10 与杜比视界 Profile 5 IPTPQc2 重塑），老设备回落 `gpu`。
  String resolveAndroidVo({int? androidSdkVersion}) {
    final sdk = androidSdkVersion ?? FiraPlatformEnv.androidSdkVersion;
    return switch (androidVideoRenderer) {
      FiraAndroidVideoRenderer.auto => sdk >= 29 ? 'gpu-next' : 'gpu',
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

  /// Resolves a bounded FFmpeg software-decode thread count (`vd-lavc-threads`)
  /// so 4K 10-bit software fallback cannot spawn 16+ frame threads and blow up
  /// DPB RAM usage on high-core CPUs.
  static int resolveVdLavcThreads({
    required bool isAndroid,
    required bool isConstrained,
    int? processorCount,
  }) {
    final cap = isConstrained ? 4 : (isAndroid ? 6 : 8);
    if (processorCount == null || processorCount <= 0) return cap;
    return processorCount.clamp(2, cap);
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
    double subtitleLuminance = 1.0,
    FiraDeviceMemoryTier? memoryTier,
    int? processorCount,
  }) {
    final hwdec = resolveHwdecValue(
      isWindows: isWindows,
      isAndroid: isAndroid,
      isMacOS: isMacOS,
      isIOS: isIOS,
      isLinux: isLinux,
      androidSdkVersion: androidSdkVersion,
    );
    final androidVo = isAndroid
        ? resolveAndroidVo(androidSdkVersion: androidSdkVersion)
        : null;
    final isConstrained = memoryTier?.isConstrained ?? false;
    // Android 移动端上限 128 MiB（native 内存），低内存 TV 按档位收紧至 24–32 MiB 防 OOM LMK。
    final effectiveBufferMb = isConstrained
        ? bufferSizeMb.clamp(16, memoryTier!.recommendedMpvBufferMb)
        : (isAndroid ? bufferSizeMb.clamp(32, 128) : bufferSizeMb);
    final backBytesMb = isConstrained
        ? (effectiveBufferMb ~/ 3).clamp(
            6,
            memoryTier!.recommendedMpvBackBufferMb,
          )
        : (isAndroid
              ? (effectiveBufferMb ~/ 3).clamp(16, 42)
              : (effectiveBufferMb ~/ 3).clamp(24, 128));
    final useDiskCache =
        diskCacheEnabled &&
        !isConstrained &&
        demuxerCacheDir != null &&
        demuxerCacheDir.isNotEmpty;
    final clampedDiskGb = diskCacheMaxGb.clamp(1, 10);
    final diskTotalMb = clampedDiskGb * 1024;
    final rawDiskForwardMb = (diskTotalMb * 7) ~/ 10;
    final rawDiskBackMb = diskTotalMb - rawDiskForwardMb;
    final diskForwardMb = math.min(
      rawDiskForwardMb,
      isAndroid ? maxAndroidDiskCacheForwardMb : maxDiskCacheForwardMb,
    );
    final diskBackMb = math.min(
      rawDiskBackMb,
      isAndroid ? maxAndroidDiskCacheBackMb : maxDiskCacheBackMb,
    );
    final enableWindowsD3d11ZeroCopy =
        isWindows &&
        (hwdecMode == FiraHwdecMode.auto ||
            hwdecMode == FiraHwdecMode.gpuDirect);
    final lavcThreads = resolveVdLavcThreads(
      isAndroid: isAndroid,
      isConstrained: isConstrained,
      processorCount: processorCount,
    );
    final safeSubLum = subtitleLuminance.isFinite
        ? subtitleLuminance.clamp(0.5, 1.0)
        : 1.0;
    final subLumChannel =
        (safeSubLum * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
    final isCinema = !isConstrained && renderProfile == FiraRenderProfile.cinema;
    final isBalanced =
        !isConstrained && renderProfile == FiraRenderProfile.balanced;
    final isSmooth = isConstrained || renderProfile == FiraRenderProfile.smooth;
    final enableGpuDumbMode =
        isAndroid &&
        hwdecMode == FiraHwdecMode.software &&
        androidVo == 'gpu';

    final props = <String, String>{
      // 1. 硬件解码与声画同步管线（覆盖 4K/8K H.264 / HEVC 10bit / AV1 / VP9）
      // 注意：Android 不在此处直接 setProperty('vo', ...) 或强制 'opengl-es'，
      // 交由 VideoControllerConfiguration 托管以便 Android 14+ 正常启用 Vulkan gpu-next。
      'hwdec': hwdec,
      'hwdec-codecs': 'all',
      if (enableWindowsD3d11ZeroCopy) 'd3d11va-zero-copy': 'yes',
      if (enableGpuDumbMode) 'gpu-dumb-mode': 'yes',
      'vd-lavc-threads': '$lavcThreads',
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
      'cache-on-disk': useDiskCache ? 'yes' : 'no',
      'demuxer-max-bytes': useDiskCache
          ? '${diskForwardMb}MiB'
          : (isAndroid
                ? '${effectiveBufferMb * 1024 * 1024}'
                : '${effectiveBufferMb}MiB'),
      'demuxer-max-back-bytes': useDiskCache
          ? '${diskBackMb}MiB'
          : '${backBytesMb}MiB',
      'demuxer-readahead-secs': useDiskCache
          ? '60'
          : (isConstrained
                ? '${memoryTier!.recommendedMpvReadaheadSecs}'
                : '30'),
      'cache-pause': 'yes',
      'cache-pause-wait': '1',
      'hr-seek': 'yes',
      'hr-seek-framedrop': 'yes',
      'network-timeout': '15',
      'stream-lavf-o':
          'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,'
          'reconnect_on_http_error=[4xx,5xx],reconnect_delay_max=3,'
          'http_persistent=1',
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
      // Only enable target-colorspace-hint=yes for explicit HDR passthrough (native
      // 10-bit surfaces set it in pc_native_hdr_surface.dart); keep 'no' on 8-bit
      // vo=libmpv Flutter textures to prevent D3D11/libplacebo black frames with
      // HDR/DV + 1080p PGS overlays.
      'target-colorspace-hint':
          hdrToneMapping == FiraHdrToneMapping.passthrough ? 'yes' : 'no',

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
      'af': MpvProControls.composeMpvAudioFilter(
        PlayerAudioEnhanceState(
          gainPercent: audioGainPercent,
          nightModeDrc: audioNightModeDrc,
          voiceBoost: audioVoiceBoost,
        ),
        includeLoudnorm: audioLoudnorm,
        channelMode: audioChannelMode,
        audioPitchCorrection: audioPitchCorrection,
        passthroughMode: effectiveAudioPassthroughMode,
        audioEq: audioEq,
      ),
      'audio-pitch-correction': audioPitchCorrection ? 'yes' : 'no',
      'audio-channels': audioChannelMode.mpvAudioChannelsValue,
      'audio-normalize-downmix': audioChannelMode.mpvNormalizeDownmixValue,
      'audio-resample-filter-size': '32',
      'audio-resample-cutoff': '0.97',
      'volume-max': '200',
      'audio-spdif': effectiveAudioPassthroughMode.mpvSpdifValue,

      // 6. 高清 HiDPI 字幕渲染（libass）、自动轨选、Android 系统字体回退与高色深截图
      'embeddedfonts': 'yes',
      'sub-ass': enableLibass ? 'yes' : 'no',
      'sub-visibility': 'yes',
      'secondary-sub-visibility': 'yes',
      'blend-subtitles': 'no',
      'sub-font-size': '38',
      'sub-scale': '1.00',
      'sub-scale-by-window': 'yes',
      'sub-ass-scale-with-window': 'no',
      'sub-scale-signs': 'no',
      'sub-use-margins': 'yes',
      'sub-fix-timing': 'yes',
      if (safeSubLum < 0.999)
        'sub-color': '#$subLumChannel$subLumChannel$subLumChannel',
      if (isAndroid && enableLibass) ...{
        'sub-fonts-dir': '/system/fonts',
        'sub-font': 'Noto Sans CJK SC',
      },
      'sub-ass-override': 'no',
      'sub-codepage': 'auto',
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
      other.audioChannelMode == audioChannelMode &&
      other.defaultVideoFit == defaultVideoFit &&
      other.deinterlaceMode == deinterlaceMode &&
      other.deband == deband &&
      other.aspectRatio == aspectRatio &&
      other.audioLoudnorm == audioLoudnorm &&
      other.audioPitchCorrection == audioPitchCorrection &&
      other.androidVideoRenderer == androidVideoRenderer &&
      other.playbackBackendMode == playbackBackendMode &&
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
      other.audioEq == audioEq &&
      other.backgroundAudioPlayback == backgroundAudioPlayback &&
      other.autoFrameRateMatching == autoFrameRateMatching &&
      other.afrAllowNonSeamless == afrAllowNonSeamless &&
      other.diskCacheEnabled == diskCacheEnabled &&
      other.diskCacheMaxGb == diskCacheMaxGb &&
      other.enableDoviP5ShaderFallback == enableDoviP5ShaderFallback &&
      other.autoWindowsHdr == autoWindowsHdr;

  @override
  int get hashCode => Object.hashAll([
        hwdecMode,
        renderProfile,
        hdrToneMapping,
        hdrBrightnessPreset,
        bufferSizeMb,
        enableLibass,
        effectiveAudioPassthroughMode,
        audioChannelMode,
        defaultVideoFit,
        deinterlaceMode,
        deband,
        aspectRatio,
        audioLoudnorm,
        audioPitchCorrection,
        androidVideoRenderer,
        playbackBackendMode,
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
        audioEq,
        backgroundAudioPlayback,
        autoFrameRateMatching,
        afrAllowNonSeamless,
        diskCacheEnabled,
        diskCacheMaxGb,
        enableDoviP5ShaderFallback,
        autoWindowsHdr,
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
      final core = ref.read(firaCoreProvider);
      final raw = await core.getSetting(_key);
      var next = state;
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          next = PlayerEngineSettings.fromJson(decoded);
        }
      }
      next = await PlayerEngineSettings.resolveWithDiskCacheSettings(core, next);
      state = next;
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
