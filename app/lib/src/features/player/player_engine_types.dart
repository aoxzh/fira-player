// Core enum & configuration type definitions for Fira Player's libmpv engine.

import 'package:flutter/foundation.dart' show immutable, kIsWeb, visibleForTesting;
import 'package:flutter/painting.dart' show BoxFit;
import 'package:flutter/services.dart' show MethodChannel;
import 'dart:io' show Platform;

import '../../l10n/generated/app_localizations.dart';

/// 跨平台播放内核与真 HDR 渲染通道策略。
///
/// - [auto]：智能真 HDR / 杜比视界（推荐）
///   - Android：杜比视界 / HDR10 / HLG 自动切原生 Media3 SurfaceView 硬件直出（调用系统 `video/dolby-vision` 与 10-bit HDR）；
///     日常 ASS 特效字幕 / 蓝光光盘 / Media3 不支持编码自动走 `libmpv`。
///   - PC（Windows / macOS / Linux）：自动挂载原生 `vo=gpu-next` 10-bit HDR 硬件表面（Windows D3D11 / macOS Metal EDR / Linux X11），
///     不支持环境自动平滑回落 `media_kit` 纹理模式。
/// - [nativeHdr]：优先原生真 HDR / 硬件杜比视界直出（Android Media3 / PC `gpu-next` 原生表面）。
/// - [libmpv]：标准 `libmpv` 引擎（ASS 特效字幕 / 着色器 / 蓝光菜单全功能兼容）。
enum FiraPlaybackBackendMode {
  auto,
  nativeHdr,
  libmpv,
}

/// Android 视频渲染后端选择（参考 Kazumi / mpv-android 4K 调优最佳实践）。
enum FiraAndroidVideoRenderer {
  /// 自动：Android 14+ (API >= 34) 使用 `gpu-next` (Vulkan/libplacebo)，更低版本使用 `gpu`。
  auto,

  /// `gpu-next`（libplacebo Vulkan/OpenGL，骁龙旗舰 4K HDR 性能最佳）。
  gpuNext,

  /// `gpu`（经典 OpenGL ES，老旧驱动兼容性更好）。
  gpu,

  /// `mediacodec_embed`（MediaCodec 直出 Surface 零拷贝，极低功耗，不支持软件滤镜/着色器）。
  mediacodecEmbed,
}

/// 硬件解码策略。
enum FiraHwdecMode {
  auto,
  gpuCopy,
  gpuDirect,
  software,
}

/// 视频渲染画质与流畅度档位。
enum FiraRenderProfile {
  smooth,
  balanced,
  cinema,
}

/// HDR10 / HLG / 杜比视界向 SDR 屏幕的色域与色调映射算法（基于 libmpv / libplacebo）。
enum FiraHdrToneMapping {
  bt2446a,
  spline,
  hable,
  reinhard,
  mobius,
  passthrough,
}

/// HDR10 / HLG / 杜比视界向 SDR 屏幕的四档亮暗映射预设（移植自 YaoPlayer / mpv-Yaozhi）。
enum FiraHdrBrightnessPreset {
  natural,
  bright,
  vivid,
  raw,
}

/// 音频源码直通四档模式（移植自 YaoPlayer / mpv-Yaozhi）。
enum FiraAudioPassthroughMode {
  off,
  all,
  dolbyOnly,
  dtsOnly,
}

extension FiraAudioPassthroughModeX on FiraAudioPassthroughMode {
  String get mpvSpdifValue => switch (this) {
        FiraAudioPassthroughMode.off => '',
        FiraAudioPassthroughMode.all => 'ac3,eac3,dts,dts-hd,truehd',
        FiraAudioPassthroughMode.dolbyOnly => 'ac3,eac3,truehd',
        FiraAudioPassthroughMode.dtsOnly => 'dts,dts-hd',
      };
}

/// 音频输出声道策略与视频音轨声道修复（GAP-08 + v0.4.2 WS-4）：
/// 自动 / 5.1→2.0 立体声下混 / 5.1 环绕直出 / 单声道 / 仅左声道 / 仅右声道 / 反转左右声道。
enum FiraAudioChannelMode {
  auto,
  stereoDownmix,
  surround51,
  mono,
  leftOnly,
  rightOnly,
  reverseStereo,
}

/// LGPL-safe libmpv audio channel property & `lavfi` filter specification for a
/// [FiraAudioChannelMode].
@immutable
class FiraMpvChannelModeSpec {
  const FiraMpvChannelModeSpec({
    required this.audioChannels,
    required this.normalizeDownmix,
    this.lavfiFilter,
  });

  /// Value for libmpv `audio-channels` property (`auto-safe`, `stereo`, `5.1`, `mono`).
  final String audioChannels;

  /// Value for libmpv `audio-normalize-downmix` property (`yes` / `no`).
  final String normalizeDownmix;

  /// Optional LGPL-safe FFmpeg `libavfilter` expression (e.g. `pan=stereo|c0=c0|c1=c0`)
  /// without the `lavfi=[...]` wrapper so callers can combine it with other lavfi filters.
  final String? lavfiFilter;

  /// Ready-to-use libmpv `af` entry (`lavfi=[...]`), or `null` when no filter is required.
  String? get mpvAfEntry => lavfiFilter == null ? null : 'lavfi=[$lavfiFilter]';

  @override
  bool operator ==(Object other) =>
      other is FiraMpvChannelModeSpec &&
      other.audioChannels == audioChannels &&
      other.normalizeDownmix == normalizeDownmix &&
      other.lavfiFilter == lavfiFilter;

  @override
  int get hashCode =>
      Object.hash(audioChannels, normalizeDownmix, lavfiFilter);
}

/// Builds the LGPL-safe libmpv `audio-channels`, `audio-normalize-downmix`, and
/// optional `lavfi` `pan` filter specification for [mode].
FiraMpvChannelModeSpec buildMpvChannelModeSpec(FiraAudioChannelMode mode) =>
    switch (mode) {
      FiraAudioChannelMode.auto => const FiraMpvChannelModeSpec(
        audioChannels: 'auto-safe',
        normalizeDownmix: 'no',
      ),
      FiraAudioChannelMode.stereoDownmix => const FiraMpvChannelModeSpec(
        audioChannels: 'stereo',
        normalizeDownmix: 'yes',
      ),
      FiraAudioChannelMode.surround51 => const FiraMpvChannelModeSpec(
        audioChannels: '5.1',
        normalizeDownmix: 'no',
      ),
      FiraAudioChannelMode.mono => const FiraMpvChannelModeSpec(
        audioChannels: 'mono',
        normalizeDownmix: 'yes',
      ),
      FiraAudioChannelMode.leftOnly => const FiraMpvChannelModeSpec(
        audioChannels: 'stereo',
        normalizeDownmix: 'no',
        lavfiFilter: 'pan=stereo|c0=c0|c1=c0',
      ),
      FiraAudioChannelMode.rightOnly => const FiraMpvChannelModeSpec(
        audioChannels: 'stereo',
        normalizeDownmix: 'no',
        lavfiFilter: 'pan=stereo|c0=c1|c1=c1',
      ),
      FiraAudioChannelMode.reverseStereo => const FiraMpvChannelModeSpec(
        audioChannels: 'stereo',
        normalizeDownmix: 'no',
        lavfiFilter: 'pan=stereo|c0=c1|c1=c0',
      ),
    };

/// Merges a channel-fix `lavfi` filter (if any) into an existing libmpv `af`
/// filter chain, placing channel selection before loudness/DRC filters.
String mergeMpvAudioFilterWithChannelMode(
  String existingAf,
  FiraAudioChannelMode channelMode,
) {
  final spec = buildMpvChannelModeSpec(channelMode);
  final channelLavfi = spec.lavfiFilter;
  if (channelLavfi == null || channelLavfi.isEmpty) {
    return existingAf;
  }
  final trimmed = existingAf.trim();
  if (trimmed.isEmpty) {
    return 'lavfi=[$channelLavfi]';
  }
  const lavfiPrefix = 'lavfi=[';
  final lavfiIdx = trimmed.indexOf(lavfiPrefix);
  if (lavfiIdx >= 0) {
    final insertPos = lavfiIdx + lavfiPrefix.length;
    return '${trimmed.substring(0, insertPos)}$channelLavfi,${trimmed.substring(insertPos)}';
  }
  return 'lavfi=[$channelLavfi],$trimmed';
}

extension FiraAudioChannelModeX on FiraAudioChannelMode {
  FiraMpvChannelModeSpec get mpvChannelModeSpec =>
      buildMpvChannelModeSpec(this);

  String get mpvAudioChannelsValue => mpvChannelModeSpec.audioChannels;

  String get mpvNormalizeDownmixValue => mpvChannelModeSpec.normalizeDownmix;

  String? get mpvLavfiAudioFilter => mpvChannelModeSpec.lavfiFilter;

  String? get mpvAfEntry => mpvChannelModeSpec.mpvAfEntry;

  /// True when the mode requires PCM channel mixing (disabling compressed
  /// HDMI offload on Android Media3).
  bool get requiresPcmChannelMixing =>
      this != FiraAudioChannelMode.auto &&
      this != FiraAudioChannelMode.surround51;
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

/// Preferred audio language rule for automatic track selection.
enum FiraAudioLanguagePref {
  auto,
  original,
  zh,
  zhHant,
  en,
  ja,
  ko,
  fr,
  de,
  es,
}

extension FiraAudioLanguagePrefX on FiraAudioLanguagePref {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    FiraAudioLanguagePref.auto => l10n.playerLangAutoLocale,
    FiraAudioLanguagePref.original => l10n.playerLangOriginal,
    FiraAudioLanguagePref.zh => '简体中文',
    FiraAudioLanguagePref.zhHant => '繁體中文',
    FiraAudioLanguagePref.en => 'English',
    FiraAudioLanguagePref.ja => '日本語',
    FiraAudioLanguagePref.ko => '한국어',
    FiraAudioLanguagePref.fr => 'Français',
    FiraAudioLanguagePref.de => 'Deutsch',
    FiraAudioLanguagePref.es => 'Español',
  };

  /// Resolves libmpv `--alang` comma-separated preference list.
  /// Empty string tells mpv to keep the container's default/original audio stream.
  String resolveMpvAlang({String? appLocale}) {
    if (this == FiraAudioLanguagePref.original) return '';
    if (this == FiraAudioLanguagePref.auto) {
      final l = (appLocale ?? '').trim().toLowerCase().replaceAll('_', '-');
      if (l.isEmpty) return 'chi,zh,zh-CN,zh-Hans,chs,sc,jpn,ja,eng,en';
      if (l.contains('hant') || l.endsWith('-tw') || l.endsWith('-hk')) {
        return 'zh-TW,zh-HK,zh-Hant,cht,tc,chi,zh,jpn,ja,eng,en';
      }
      if (l.startsWith('zh')) return 'chi,zh,zh-CN,zh-Hans,chs,sc,jpn,ja,eng,en';
      if (l.startsWith('ja')) return 'jpn,ja,eng,en,chi,zh';
      if (l.startsWith('ko')) return 'kor,ko,eng,en,jpn,ja';
      if (l.startsWith('fr')) return 'fra,fre,fr,eng,en';
      if (l.startsWith('de')) return 'deu,ger,de,eng,en';
      if (l.startsWith('es')) return 'spa,es,eng,en';
      return 'eng,en,jpn,ja,chi,zh';
    }
    return switch (this) {
      FiraAudioLanguagePref.zh => 'chi,zh,zh-CN,zh-Hans,chs,sc,zho',
      FiraAudioLanguagePref.zhHant => 'zh-TW,zh-HK,zh-Hant,cht,tc,chi,zh',
      FiraAudioLanguagePref.en => 'eng,en',
      FiraAudioLanguagePref.ja => 'jpn,ja',
      FiraAudioLanguagePref.ko => 'kor,ko',
      FiraAudioLanguagePref.fr => 'fra,fre,fr',
      FiraAudioLanguagePref.de => 'deu,ger,de',
      FiraAudioLanguagePref.es => 'spa,es',
      FiraAudioLanguagePref.auto || FiraAudioLanguagePref.original => '',
    };
  }
}

/// Preferred subtitle language rule for automatic track selection.
enum FiraSubtitleLanguagePref {
  auto,
  off,
  zh,
  zhHant,
  en,
  ja,
  ko,
  fr,
  de,
  es,
}

extension FiraSubtitleLanguagePrefX on FiraSubtitleLanguagePref {
  String localizedLabel(AppLocalizations l10n) => switch (this) {
    FiraSubtitleLanguagePref.auto => l10n.playerLangAutoLocale,
    FiraSubtitleLanguagePref.off => l10n.playerNoSubtitles,
    FiraSubtitleLanguagePref.zh => '简体中文',
    FiraSubtitleLanguagePref.zhHant => '繁體中文',
    FiraSubtitleLanguagePref.en => 'English',
    FiraSubtitleLanguagePref.ja => '日本語',
    FiraSubtitleLanguagePref.ko => '한국어',
    FiraSubtitleLanguagePref.fr => 'Français',
    FiraSubtitleLanguagePref.de => 'Deutsch',
    FiraSubtitleLanguagePref.es => 'Español',
  };

  /// Resolves libmpv `--slang` comma-separated preference list.
  String resolveMpvSlang({String? appLocale}) {
    if (this == FiraSubtitleLanguagePref.off) return '';
    if (this == FiraSubtitleLanguagePref.auto) {
      final l = (appLocale ?? '').trim().toLowerCase().replaceAll('_', '-');
      if (l.isEmpty) return 'chi,zh,zh-CN,zh-Hans,chs,sc,eng,en';
      if (l.contains('hant') || l.endsWith('-tw') || l.endsWith('-hk')) {
        return 'zh-TW,zh-HK,zh-Hant,cht,tc,chi,zh,eng,en';
      }
      if (l.startsWith('zh')) return 'chi,zh,zh-CN,zh-Hans,chs,sc,eng,en';
      if (l.startsWith('ja')) return 'jpn,ja,eng,en';
      if (l.startsWith('ko')) return 'kor,ko,eng,en';
      if (l.startsWith('fr')) return 'fra,fre,fr,eng,en';
      if (l.startsWith('de')) return 'deu,ger,de,eng,en';
      if (l.startsWith('es')) return 'spa,es,eng,en';
      return 'eng,en,chi,zh';
    }
    return switch (this) {
      FiraSubtitleLanguagePref.zh => 'chi,zh,zh-CN,zh-Hans,chs,sc,zho',
      FiraSubtitleLanguagePref.zhHant => 'zh-TW,zh-HK,zh-Hant,cht,tc,chi,zh',
      FiraSubtitleLanguagePref.en => 'eng,en',
      FiraSubtitleLanguagePref.ja => 'jpn,ja',
      FiraSubtitleLanguagePref.ko => 'kor,ko',
      FiraSubtitleLanguagePref.fr => 'fra,fre,fr',
      FiraSubtitleLanguagePref.de => 'deu,ger,de',
      FiraSubtitleLanguagePref.es => 'spa,es',
      FiraSubtitleLanguagePref.auto || FiraSubtitleLanguagePref.off => '',
    };
  }
}

/// Real-time libmpv video picture equalizer state (`-100` to `+100`).
@immutable
class FiraVideoEqState {
  const FiraVideoEqState({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.gamma = 0,
    this.hue = 0,
  });

  final int brightness;
  final int contrast;
  final int saturation;
  final int gamma;
  final int hue;

  bool get isDefault =>
      brightness == 0 &&
      contrast == 0 &&
      saturation == 0 &&
      gamma == 0 &&
      hue == 0;

  FiraVideoEqState copyWith({
    int? brightness,
    int? contrast,
    int? saturation,
    int? gamma,
    int? hue,
  }) => FiraVideoEqState(
    brightness: (brightness ?? this.brightness).clamp(-100, 100),
    contrast: (contrast ?? this.contrast).clamp(-100, 100),
    saturation: (saturation ?? this.saturation).clamp(-100, 100),
    gamma: (gamma ?? this.gamma).clamp(-100, 100),
    hue: (hue ?? this.hue).clamp(-100, 100),
  );

  Map<String, String> toMpvProperties() => {
    'brightness': brightness.clamp(-100, 100).toString(),
    'contrast': contrast.clamp(-100, 100).toString(),
    'saturation': saturation.clamp(-100, 100).toString(),
    'gamma': gamma.clamp(-100, 100).toString(),
    'hue': hue.clamp(-100, 100).toString(),
  };

  Map<String, dynamic> toJson() => {
    'brightness': brightness,
    'contrast': contrast,
    'saturation': saturation,
    'gamma': gamma,
    'hue': hue,
  };

  factory FiraVideoEqState.fromJson(Map<String, dynamic> json) =>
      FiraVideoEqState(
        brightness: ((json['brightness'] as num?)?.round() ?? 0).clamp(-100, 100),
        contrast: ((json['contrast'] as num?)?.round() ?? 0).clamp(-100, 100),
        saturation: ((json['saturation'] as num?)?.round() ?? 0).clamp(-100, 100),
        gamma: ((json['gamma'] as num?)?.round() ?? 0).clamp(-100, 100),
        hue: ((json['hue'] as num?)?.round() ?? 0).clamp(-100, 100),
      );

  @override
  bool operator ==(Object other) =>
      other is FiraVideoEqState &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.gamma == gamma &&
      other.hue == hue;

  @override
  int get hashCode =>
      Object.hash(brightness, contrast, saturation, gamma, hue);
}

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

/// 实时 libmpv 解码与性能遥测快照（支撑 Stats HUD、起播格式标签与底栏实时规格条）。
@immutable
class FiraLivePlaybackTelemetry {
  const FiraLivePlaybackTelemetry({
    this.hwdecCurrent,
    this.voCurrent,
    this.videoCodec,
    this.videoCodecDesc,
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
    this.videoOutGamma,
    this.hdrPeak,
    this.dolbyVisionProfile,
    this.playbackKernel,
    this.isNativeHdrOutput = false,
  });

  final String? hwdecCurrent;
  final String? voCurrent;
  final String? videoCodec;
  final String? videoCodecDesc;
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
  final String? videoOutGamma;
  final double? hdrPeak;
  final int? dolbyVisionProfile;
  final String? playbackKernel;
  final bool isNativeHdrOutput;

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
