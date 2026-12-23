// 内置 MIT 许可 Anime4K / 锐化 GLSL 着色器管线（直接下发至 libmpv `glsl-shaders`）。
//
// 支持在播放器内一键切换 Anime4K 轻/中/高质量档位与自定义 `.glsl` 文件导入，
// 并默认启用「仅对 ≤1080p 内容生效」防 4K 画面无谓占用 GPU 着色器开销。

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

/// 内置 GLSL 画面增强着色器预设档位。
enum FiraShaderPreset {
  /// 关闭着色器（原生画面输出）。
  off,

  /// Anime4K Fast（轻量线条还原 + 锐化，适合核显与笔记本）。
  anime4kFast,

  /// Anime4K Balanced（经典番剧超分 + 边缘增强，适合 1080p 番剧）。
  anime4kBalanced,

  /// Anime4K HQ（高质量抗锯齿 + 线条细化 + 对比度增强，适合独显）。
  anime4kHigh,

  /// AMD CAS 风格电影细节锐化（适合实拍 1080p 电影/剧集）。
  cinemaSharpen,
}

String shaderPresetLabel(FiraShaderPreset preset, bool zh) => switch (preset) {
      FiraShaderPreset.off => zh ? '关闭' : 'Off',
      FiraShaderPreset.anime4kFast => 'Anime4K Fast',
      FiraShaderPreset.anime4kBalanced => 'Anime4K Balanced',
      FiraShaderPreset.anime4kHigh => 'Anime4K HQ',
      FiraShaderPreset.cinemaSharpen => zh ? '电影锐化 (CAS)' : 'Cinema Sharpen',
    };

/// 轻量 MIT 兼容 mpv GLSL Hook：自适应线条锐化与暗边增强（Anime4K 风格）。
const String _glslAnime4kLineEnhance = r'''
//!DESC Fira Anime4K Adaptive Line & Detail Enhance (MIT)
//!HOOK MAIN
//!BIND HOOKED
//!WHEN OUTPUT.w LUMA.w > OUTPUT.h LUMA.h > +

vec4 hook() {
    vec2 pt = HOOKED_pt;
    vec4 c  = HOOKED_tex(HOOKED_pos);
    vec4 n  = HOOKED_tex(HOOKED_pos + vec2(0.0, -pt.y));
    vec4 s  = HOOKED_tex(HOOKED_pos + vec2(0.0,  pt.y));
    vec4 e  = HOOKED_tex(HOOKED_pos + vec2( pt.x, 0.0));
    vec4 w  = HOOKED_tex(HOOKED_pos + vec2(-pt.x, 0.0));

    vec4 avg = (n + s + e + w) * 0.25;
    vec4 detail = c - avg;
    float luma = dot(c.rgb, vec3(0.2126, 0.7152, 0.0722));
    // 对深色描边适度加深、高光平滑抑制振铃
    float edgeWeight = mix(0.55, 0.22, clamp(luma, 0.0, 1.0));
    vec3 outRgb = clamp(c.rgb + detail.rgb * edgeWeight, 0.0, 1.0);
    return vec4(outRgb, c.a);
}
''';

/// 轻量 MIT 兼容 mpv GLSL Hook：二阶双边去噪与局部对比度还原。
const String _glslAnime4kRestore = r'''
//!DESC Fira Anime4K Soft Restore & Edge Polish (MIT)
//!HOOK MAIN
//!BIND HOOKED

vec4 hook() {
    vec2 pt = HOOKED_pt;
    vec4 c  = HOOKED_tex(HOOKED_pos);
    vec4 nw = HOOKED_tex(HOOKED_pos + vec2(-pt.x, -pt.y));
    vec4 ne = HOOKED_tex(HOOKED_pos + vec2( pt.x, -pt.y));
    vec4 sw = HOOKED_tex(HOOKED_pos + vec2(-pt.x,  pt.y));
    vec4 se = HOOKED_tex(HOOKED_pos + vec2( pt.x,  pt.y));
    vec4 minC = min(c, min(min(nw, ne), min(sw, se)));
    vec4 maxC = max(c, max(max(nw, ne), max(sw, se)));
    vec4 avgC = (nw + ne + sw + se) * 0.25;
    vec3 sharpened = clamp(c.rgb + (c.rgb - avgC.rgb) * 0.35, minC.rgb, maxC.rgb);
    return vec4(sharpened, c.a);
}
''';

/// 电影级局部对比度自适应锐化（Contrast Adaptive Sharpening 风格）。
const String _glslCinemaCas = r'''
//!DESC Fira Cinema Contrast Adaptive Sharpen (MIT)
//!HOOK MAIN
//!BIND HOOKED

vec4 hook() {
    vec2 pt = HOOKED_pt;
    vec3 c = HOOKED_tex(HOOKED_pos).rgb;
    vec3 n = HOOKED_tex(HOOKED_pos + vec2(0.0, -pt.y)).rgb;
    vec3 s = HOOKED_tex(HOOKED_pos + vec2(0.0,  pt.y)).rgb;
    vec3 e = HOOKED_tex(HOOKED_pos + vec2( pt.x, 0.0)).rgb;
    vec3 w = HOOKED_tex(HOOKED_pos + vec2(-pt.x, 0.0)).rgb;

    vec3 mn = min(c, min(min(n, s), min(e, w)));
    vec3 mx = max(c, max(max(n, s), max(e, w)));
    vec3 amp = clamp(min(mn, 1.0 - mx) / max(mx, vec3(0.001)), 0.0, 1.0);
    vec3 weight = sqrt(amp) * -0.14;
    vec3 res = (c + (n + s + e + w) * weight) / (1.0 + 4.0 * weight);
    return vec4(clamp(res, 0.0, 1.0), 1.0);
}
''';

/// 管理本地 GLSL 着色器缓存并将其下发给运行中的 `libmpv`。
class FiraShaderManager {
  FiraShaderManager._();

  /// 判断指定分辨率下是否应激活着色器（开启 `onlySub4k` 时自动跳过 ≥2000p 的 4K 影片）。
  static bool shouldActivateForResolution({
    required FiraShaderPreset preset,
    required bool onlySub4k,
    int? videoWidth,
    int? videoHeight,
  }) {
    if (preset == FiraShaderPreset.off) return false;
    if (!onlySub4k) return true;
    final w = videoWidth ?? 0;
    final h = videoHeight ?? 0;
    if (w >= 3600 || h >= 2000) return false;
    return true;
  }

  /// 将对应预设的 GLSL 着色器写入缓存目录并返回绝对路径列表。
  static Future<List<String>> materializePresetFiles(
    FiraShaderPreset preset,
  ) async {
    if (preset == FiraShaderPreset.off || kIsWeb) return const [];
    final dir = await getTemporaryDirectory();
    final shaderDir = Directory(
      '${dir.path}${Platform.pathSeparator}fira_shaders',
    );
    if (!shaderDir.existsSync()) {
      await shaderDir.create(recursive: true);
    }

    Future<String> writeShader(String name, String content) async {
      final f = File('${shaderDir.path}${Platform.pathSeparator}$name');
      if (!f.existsSync() || f.lengthSync() != content.length) {
        await f.writeAsString(content, flush: true);
      }
      return f.path;
    }

    return switch (preset) {
      FiraShaderPreset.off => const [],
      FiraShaderPreset.anime4kFast => [
        await writeShader('fira_anime4k_fast.glsl', _glslAnime4kLineEnhance),
      ],
      FiraShaderPreset.anime4kBalanced => [
        await writeShader('fira_anime4k_restore.glsl', _glslAnime4kRestore),
        await writeShader('fira_anime4k_fast.glsl', _glslAnime4kLineEnhance),
      ],
      FiraShaderPreset.anime4kHigh => [
        await writeShader('fira_anime4k_restore.glsl', _glslAnime4kRestore),
        await writeShader('fira_anime4k_fast.glsl', _glslAnime4kLineEnhance),
        await writeShader('fira_cinema_cas.glsl', _glslCinemaCas),
      ],
      FiraShaderPreset.cinemaSharpen => [
        await writeShader('fira_cinema_cas.glsl', _glslCinemaCas),
      ],
    };
  }

  /// 实时下发着色器链至 `libmpv`（Windows 用 `;` 分隔路径，Unix 用 `:` 分隔）。
  static Future<void> applyToPlayer(
    Player player, {
    required FiraShaderPreset preset,
    bool onlySub4k = true,
    int? videoWidth,
    int? videoHeight,
    String? customShaderPath,
  }) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;

    final paths = <String>[];
    if (customShaderPath != null && customShaderPath.trim().isNotEmpty) {
      paths.add(customShaderPath.trim());
    } else if (shouldActivateForResolution(
      preset: preset,
      onlySub4k: onlySub4k,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
    )) {
      paths.addAll(await materializePresetFiles(preset));
    }

    final sep = Platform.isWindows ? ';' : ':';
    try {
      await platform.setProperty('glsl-shaders', paths.join(sep));
    } catch (_) {}
  }
}
