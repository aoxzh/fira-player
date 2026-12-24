// Core enum & configuration type definitions for Fira Player's libmpv engine.

import 'package:flutter/painting.dart' show BoxFit;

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
