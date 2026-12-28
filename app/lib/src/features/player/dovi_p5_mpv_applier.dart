// SPDX-License-Identifier: MPL-2.0
// Cross-platform Dolby Vision Profile 5 mpv remediation applier.
//
// Coordinates:
// - Android `vo=gpu-next` (`libplacebo`) switch without synchronously stacking
//   the portable GLSL shader before async VO reinitialization completes.
// - Portable clean-room `//!HOOK MAIN` IPT-PQ-c2 GLSL fallback shader across
//   Windows / macOS / Linux / iOS / Android `vo=gpu`.
// - Explicit stale `fira_dovi_p5_*` shader cleanup and `gpu-dumb-mode`
//   restoration whenever disabled or playing SDR / HDR10 / HLG / P7 / P8.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'dovi_p5_fallback_shader.dart';
import 'player_engine.dart';
import 'player_video_dsp.dart';

/// Internal cross-platform DoVi P5 applier backing [MpvEngineConfigurator].
abstract final class DoviP5MpvApplier {
  static bool get _isWindows => !kIsWeb && Platform.isWindows;
  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  static final Expando<bool> _gpuDumbModeDisabledForDovi = Expando<bool>(
    'fira_gpu_dumb_mode_disabled_for_dovi',
  );

  static Future<String?> _getProp(
    Player player,
    String key, {
    MpvPropertyGetter? getPropertyOverride,
  }) async {
    if (getPropertyOverride != null) {
      try {
        return (await getPropertyOverride(key))?.trim();
      } catch (_) {
        return null;
      }
    }
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        final v = await platform.getProperty(key);
        return v.trim();
      } catch (_) {}
    }
    return null;
  }

  static Future<bool> _setProp(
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
    if (platform is NativePlayer) {
      try {
        await platform.setProperty(key, value);
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  static Future<bool> _runCmd(
    Player player,
    List<String> args, {
    Future<void> Function(List<String> args)? commandOverride,
  }) async {
    if (commandOverride != null) {
      try {
        await commandOverride(args);
        return true;
      } catch (_) {
        return false;
      }
    }
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.command(args);
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  /// Cross-platform post-open Dolby Vision Profile 5 remediation.
  static Future<DoviP5FixResult> applyFix(
    Player player, {
    required PlayerEngineSettings settings,
    bool? isAndroidOverride,
    MpvPropertyGetter? getPropertyOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<void> Function(List<String> args)? commandOverride,
    Directory? shaderCacheDirOverride,
  }) async {
    final isAndroid = isAndroidOverride ?? _isAndroid;
    final hasOverrides =
        getPropertyOverride != null ||
        setPropertyOverride != null ||
        commandOverride != null;
    if (!hasOverrides && player.platform is! NativePlayer) {
      return DoviP5FixResult.none;
    }

    if (!isAndroid) {
      return applyPortableShaderDetailed(
        player,
        settings: settings,
        isAndroidOverride: false,
        getPropertyOverride: getPropertyOverride,
        setPropertyOverride: setPropertyOverride,
        commandOverride: commandOverride,
        shaderCacheDirOverride: shaderCacheDirOverride,
      );
    }

    Future<String?> prop(String name) => _getProp(
      player,
      name,
      getPropertyOverride: getPropertyOverride,
    );

    final dvProfile = int.tryParse(
      await prop('current-tracks/video/dolby-vision-profile') ?? '',
    );
    final hwCurrent = await prop('hwdec-current');
    final voCurrent = await prop('current-vo');
    final customProps = parseCustomMpvConf(settings.customMpvConf);

    if (dvProfile != 5) {
      final cleaned = await removeStaleShadersAndRestoreGpuDumbMode(
        player,
        settings: settings,
        isAndroid: true,
        voCurrent: voCurrent,
        hwCurrent: hwCurrent,
        customProps: customProps,
        getPropertyOverride: getPropertyOverride,
        setPropertyOverride: setPropertyOverride,
        commandOverride: commandOverride,
      );
      return cleaned ? DoviP5FixResult.cleanedUp : DoviP5FixResult.none;
    }

    final preferGpuOnly =
        settings.androidVideoRenderer == FiraAndroidVideoRenderer.gpu;
    final voLower = (voCurrent ?? '').trim().toLowerCase();

    var appliedLibplaceboFix = false;
    var requestedGpuNextSwitch = false;
    if (!preferGpuOnly &&
        MpvEngineConfigurator.needsAndroidDolbyVisionProfile5Fix(
          isAndroid: true,
          dolbyVisionProfile: dvProfile,
          hwdecCurrent: hwCurrent,
          voCurrent: voCurrent,
          customMpvConf: settings.customMpvConf,
        )) {
      if (!customProps.containsKey('vo') &&
          voLower.isNotEmpty &&
          voLower != 'gpu-next') {
        await _setProp(
          player,
          'gpu-api',
          'vulkan,opengl',
          setPropertyOverride: setPropertyOverride,
        );
        await _setProp(
          player,
          'vo',
          'gpu-next',
          setPropertyOverride: setPropertyOverride,
        );
        if (voLower == 'mediacodec_embed') {
          await _setProp(
            player,
            'vid',
            'auto',
            setPropertyOverride: setPropertyOverride,
          );
        }
        requestedGpuNextSwitch = true;
        appliedLibplaceboFix = true;
      }
      if (settings.hdrToneMapping != FiraHdrToneMapping.passthrough &&
          !customProps.containsKey('target-colorspace-hint')) {
        await _setProp(
          player,
          'target-colorspace-hint',
          'no',
          setPropertyOverride: setPropertyOverride,
        );
      }
      if (!customProps.containsKey('hwdec')) {
        await _setProp(
          player,
          'vd-lavc-threads',
          '0',
          setPropertyOverride: setPropertyOverride,
        );
        await _setProp(
          player,
          'hwdec',
          'no',
          setPropertyOverride: setPropertyOverride,
        );
        appliedLibplaceboFix = true;
      }
    }

    // Never synchronously read `current-vo` after switching `vo=gpu-next`:
    // VO reinit is asynchronous in libmpv and would otherwise stack the
    // portable IPT-PQ-c2 shader on top of `gpu-next`.
    if (requestedGpuNextSwitch || (!preferGpuOnly && voLower == 'gpu-next')) {
      final cleaned = await removeStaleShadersAndRestoreGpuDumbMode(
        player,
        settings: settings,
        isAndroid: true,
        voCurrent: 'gpu-next',
        hwCurrent: hwCurrent,
        customProps: customProps,
        getPropertyOverride: getPropertyOverride,
        setPropertyOverride: setPropertyOverride,
        commandOverride: commandOverride,
      );
      if (appliedLibplaceboFix) return DoviP5FixResult.libplaceboGpuNext;
      return cleaned ? DoviP5FixResult.cleanedUp : DoviP5FixResult.none;
    }

    final needsPortableShader =
        preferGpuOnly || (voLower.isNotEmpty && voLower != 'gpu-next');
    if (needsPortableShader) {
      if (!customProps.containsKey('hwdec') &&
          (hwCurrent ?? '').trim().toLowerCase() != 'no') {
        await _setProp(
          player,
          'vd-lavc-threads',
          '0',
          setPropertyOverride: setPropertyOverride,
        );
        await _setProp(
          player,
          'hwdec',
          'no',
          setPropertyOverride: setPropertyOverride,
        );
      }
      final shaderRes = await applyPortableShaderDetailed(
        player,
        settings: settings,
        isAndroidOverride: true,
        dolbyVisionProfileOverride: dvProfile,
        voCurrentOverride: voCurrent,
        hwCurrentOverride: 'no',
        getPropertyOverride: getPropertyOverride,
        setPropertyOverride: setPropertyOverride,
        commandOverride: commandOverride,
        shaderCacheDirOverride: shaderCacheDirOverride,
      );
      if (shaderRes != DoviP5FixResult.none) return shaderRes;
      if (!settings.enableDoviP5ShaderFallback &&
          voLower == 'gpu' &&
          !customProps.containsKey('gpu-dumb-mode')) {
        await _setProp(
          player,
          'gpu-dumb-mode',
          'yes',
          setPropertyOverride: setPropertyOverride,
        );
      }
    }

    return appliedLibplaceboFix
        ? DoviP5FixResult.libplaceboGpuNext
        : DoviP5FixResult.none;
  }

  /// Removes stale `fira_dovi_p5_*` shaders and restores `gpu-dumb-mode=yes`
  /// on Android SW `vo=gpu` when appropriate.
  static Future<bool> removeStaleShadersAndRestoreGpuDumbMode(
    Player player, {
    required PlayerEngineSettings settings,
    required bool isAndroid,
    required String? voCurrent,
    required String? hwCurrent,
    required Map<String, String> customProps,
    MpvPropertyGetter? getPropertyOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<void> Function(List<String> args)? commandOverride,
  }) async {
    final rawExisting = await _getProp(
      player,
      'glsl-shaders',
      getPropertyOverride: getPropertyOverride,
    );
    final existingShaders = DoviP5FallbackShader.parseMpvShaderList(rawExisting);
    final stale = existingShaders
        .where(DoviP5FallbackShader.isDoviP5ShaderPath)
        .toList();
    final tracked = DoviP5FallbackShader.activeShaderPathFor(player);
    if (stale.isEmpty && tracked != null && rawExisting == null) {
      stale.add(tracked);
    }

    var removedAny = false;
    for (final s in stale) {
      if (await _runCmd(
        player,
        ['change-list', 'glsl-shaders', 'remove', s],
        commandOverride: commandOverride,
      )) {
        removedAny = true;
      }
    }
    if (!removedAny && stale.isNotEmpty) {
      final remaining = existingShaders
          .where((p) => !DoviP5FallbackShader.isDoviP5ShaderPath(p))
          .toList(growable: false);
      final sep = _isWindows ? ';' : ':';
      removedAny = await _setProp(
        player,
        'glsl-shaders',
        remaining.join(sep),
        setPropertyOverride: setPropertyOverride,
      );
    }
    DoviP5FallbackShader.setActiveShaderPathFor(player, null);

    final wasDisabledByUs = _gpuDumbModeDisabledForDovi[player] == true;
    _gpuDumbModeDisabledForDovi[player] = null;
    if ((removedAny || wasDisabledByUs) &&
        !customProps.containsKey('gpu-dumb-mode')) {
      final voLower = (voCurrent ?? '').trim().toLowerCase();
      final hwLower = (hwCurrent ?? '').trim().toLowerCase();
      final shouldRestoreDumbMode =
          isAndroid &&
          (voLower == 'gpu' ||
              (voLower.isEmpty &&
                  settings.androidVideoRenderer ==
                      FiraAndroidVideoRenderer.gpu)) &&
          (settings.hwdecMode == FiraHwdecMode.software || hwLower == 'no');
      if (shouldRestoreDumbMode) {
        await _setProp(
          player,
          'gpu-dumb-mode',
          'yes',
          setPropertyOverride: setPropertyOverride,
        );
      }
    }
    return removedAny;
  }

  /// Evaluates strict DoVi P5 eligibility and applies or cleans up the portable
  /// GLSL fallback shader.
  static Future<DoviP5FixResult> applyPortableShaderDetailed(
    Player player, {
    required PlayerEngineSettings settings,
    bool? isAndroidOverride,
    int? dolbyVisionProfileOverride,
    String? voCurrentOverride,
    String? hwCurrentOverride,
    MpvPropertyGetter? getPropertyOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<void> Function(List<String> args)? commandOverride,
    Directory? shaderCacheDirOverride,
  }) async {
    final hasOverrides =
        getPropertyOverride != null ||
        setPropertyOverride != null ||
        commandOverride != null;
    if (!hasOverrides && player.platform is! NativePlayer) {
      return DoviP5FixResult.none;
    }

    Future<String?> prop(String name) => _getProp(
      player,
      name,
      getPropertyOverride: getPropertyOverride,
    );

    final isAndroid = isAndroidOverride ?? _isAndroid;
    final customProps = parseCustomMpvConf(settings.customMpvConf);
    final voCurrent = voCurrentOverride ?? await prop('current-vo');
    final hwCurrent = hwCurrentOverride ?? await prop('hwdec-current');

    if (!settings.enableDoviP5ShaderFallback) {
      final cleaned = await removeStaleShadersAndRestoreGpuDumbMode(
        player,
        settings: settings,
        isAndroid: isAndroid,
        voCurrent: voCurrent,
        hwCurrent: hwCurrent,
        customProps: customProps,
        getPropertyOverride: getPropertyOverride,
        setPropertyOverride: setPropertyOverride,
        commandOverride: commandOverride,
      );
      return cleaned ? DoviP5FixResult.cleanedUp : DoviP5FixResult.none;
    }

    final dvProfile =
        dolbyVisionProfileOverride ??
        int.tryParse(
          await prop('current-tracks/video/dolby-vision-profile') ?? '',
        );
    final colorMatrix = await prop('video-params/colormatrix');
    final videoPrimaries = await prop('video-params/primaries');
    final videoGamma = await prop('video-params/gamma');
    final pixelFormat = await prop('video-params/pixelformat');

    final eligibility = DoviP5FallbackShader.evaluateEligibility(
      enabled: settings.enableDoviP5ShaderFallback,
      dolbyVisionProfile: dvProfile,
      voCurrent: voCurrent,
      colorMatrix: colorMatrix,
      videoPrimaries: videoPrimaries,
      videoGamma: videoGamma,
      pixelFormat: pixelFormat,
    );
    if (!eligibility.shouldApply) {
      final cleaned = await removeStaleShadersAndRestoreGpuDumbMode(
        player,
        settings: settings,
        isAndroid: isAndroid,
        voCurrent: voCurrent,
        hwCurrent: hwCurrent,
        customProps: customProps,
        getPropertyOverride: getPropertyOverride,
        setPropertyOverride: setPropertyOverride,
        commandOverride: commandOverride,
      );
      return cleaned ? DoviP5FixResult.cleanedUp : DoviP5FixResult.none;
    }

    final peakNits = switch (settings.hdrBrightnessPreset) {
      FiraHdrBrightnessPreset.vivid => 150.0,
      FiraHdrBrightnessPreset.bright => 203.0,
      FiraHdrBrightnessPreset.natural => 250.0,
      FiraHdrBrightnessPreset.raw => 203.0,
    };
    final shaderPath = await DoviP5FallbackShader.materializeShaderFile(
      options: DoviP5ShaderOptions(
        targetPeakNits: peakNits,
        inputMatrix: eligibility.assumedInputMatrix,
      ),
      cacheDir: shaderCacheDirOverride,
    );
    if (shaderPath == null || shaderPath.isEmpty) return DoviP5FixResult.none;

    if (!customProps.containsKey('gpu-dumb-mode')) {
      await _setProp(
        player,
        'gpu-dumb-mode',
        'no',
        setPropertyOverride: setPropertyOverride,
      );
      _gpuDumbModeDisabledForDovi[player] = true;
    }

    final rawExisting = await prop('glsl-shaders');
    final existingShaders = DoviP5FallbackShader.parseMpvShaderList(rawExisting);
    final targetNorm = DoviP5FallbackShader.normalizeShaderPath(shaderPath);
    if (existingShaders.any(
      (p) => DoviP5FallbackShader.normalizeShaderPath(p) == targetNorm,
    )) {
      DoviP5FallbackShader.setActiveShaderPathFor(player, shaderPath);
      return DoviP5FixResult.none;
    }

    final staleDoviShaders = existingShaders
        .where(DoviP5FallbackShader.isDoviP5ShaderPath)
        .toList(growable: false);
    for (final stale in staleDoviShaders) {
      await _runCmd(
        player,
        ['change-list', 'glsl-shaders', 'remove', stale],
        commandOverride: commandOverride,
      );
    }
    if (rawExisting == null) {
      await _runCmd(
        player,
        ['change-list', 'glsl-shaders', 'remove', shaderPath],
        commandOverride: commandOverride,
      );
    }

    final attached =
        await _runCmd(
          player,
          ['change-list', 'glsl-shaders', 'append', shaderPath],
          commandOverride: commandOverride,
        ) ||
        await _setProp(
          player,
          'glsl-shaders',
          shaderPath,
          setPropertyOverride: setPropertyOverride,
        );
    if (attached) {
      DoviP5FallbackShader.setActiveShaderPathFor(player, shaderPath);
      return DoviP5FixResult.portableGlslShader;
    }
    return DoviP5FixResult.none;
  }
}
