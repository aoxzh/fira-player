// SPDX-License-Identifier: MPL-2.0
// Experimental static IPT-PQ-C2 GLSL fallback shader application helpers split
// out of `dovi_p5_mpv_applier.dart` to stay well under the 1000-line guard.

part of 'dovi_p5_mpv_applier.dart';

Future<DoviP5FixResult> _applyPortableShaderDetailedImplPart(
  Player player, {
  required PlayerEngineSettings settings,
  bool? isAndroidOverride,
  int? dolbyVisionProfileOverride,
  int? preOpenDolbyVisionProfile,
  String? voCurrentOverride,
  String? hwCurrentOverride,
  MpvPropertyGetter? getPropertyOverride,
  MpvPropertySetter? setPropertyOverride,
  Future<void> Function(List<String> args)? commandOverride,
  Directory? shaderCacheDirOverride,
  required bool Function() isCancelled,
}) async {
  final hasOverrides =
      getPropertyOverride != null ||
      setPropertyOverride != null ||
      commandOverride != null;
  if (!hasOverrides && player.platform is! NativePlayer) {
    return DoviP5FixResult.none;
  }

  Future<String?> prop(String name) => DoviP5MpvApplier._getProp(
    player,
    name,
    getPropertyOverride: getPropertyOverride,
  );

  final isAndroid = isAndroidOverride ?? DoviP5MpvApplier._isAndroid;
  final customProps = parseCustomMpvConf(settings.customMpvConf);
  final voCurrent = voCurrentOverride ?? await prop('current-vo');
  final hwCurrent = hwCurrentOverride ?? await prop('hwdec-current');
  if (isCancelled()) return DoviP5FixResult.none;

  if (!settings.enableDoviP5ShaderFallback) {
    final cleaned =
        await DoviP5MpvApplier.removeStaleShadersAndRestoreGpuDumbMode(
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

  final liveProfile =
      dolbyVisionProfileOverride ??
      int.tryParse(
        await prop('current-tracks/video/dolby-vision-profile') ?? '',
      );
  final dvProfile = (liveProfile != null && liveProfile > 0)
      ? liveProfile
      : ((preOpenDolbyVisionProfile != null && preOpenDolbyVisionProfile > 0)
            ? preOpenDolbyVisionProfile
            : liveProfile);
  if (dvProfile == 7 || dvProfile == 8) {
    final cleaned =
        await DoviP5MpvApplier.removeStaleShadersAndRestoreGpuDumbMode(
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
  final colorMatrix = await prop('video-params/colormatrix');
  final videoPrimaries = await prop('video-params/primaries');
  final videoGamma = await prop('video-params/gamma');
  final pixelFormat = await prop('video-params/pixelformat');
  if (isCancelled()) return DoviP5FixResult.none;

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
    final cleaned =
        await DoviP5MpvApplier.removeStaleShadersAndRestoreGpuDumbMode(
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
  final gammaLower = (videoGamma ?? '').trim().toLowerCase();
  final primariesLower = (videoPrimaries ?? '').trim().toLowerCase();
  final containerIsPq =
      gammaLower == 'pq' ||
      gammaLower.contains('smpte2084') ||
      gammaLower == 'st2084';
  final containerIsBt2020 = primariesLower.contains('2020');
  final shaderPath = await DoviP5FallbackShader.materializeShaderFile(
    options: DoviP5ShaderOptions(
      targetPeakNits: peakNits,
      inputMatrix: eligibility.assumedInputMatrix,
      containerIsPq: containerIsPq,
      containerIsBt2020: containerIsBt2020,
    ),
    cacheDir: shaderCacheDirOverride,
  );
  if (isCancelled() || shaderPath == null || shaderPath.isEmpty) {
    return DoviP5FixResult.none;
  }

  final voLower = (voCurrent ?? '').trim().toLowerCase();
  final priorGpuDumbMode = customProps.containsKey('gpu-dumb-mode')
      ? null
      : (await prop('gpu-dumb-mode'))?.trim().toLowerCase();
  if (isCancelled()) return DoviP5FixResult.none;

  var changedGpuDumbMode = false;
  final shouldRestoreDumbModeOnRollback =
      priorGpuDumbMode == 'yes' ||
      (priorGpuDumbMode == null &&
          isAndroid &&
          voLower == 'gpu' &&
          settings.hwdecMode == FiraHwdecMode.software);
  if (!customProps.containsKey('gpu-dumb-mode') && priorGpuDumbMode != 'no') {
    final changed = await DoviP5MpvApplier._setProp(
      player,
      'gpu-dumb-mode',
      'no',
      setPropertyOverride: setPropertyOverride,
    );
    if (changed) {
      changedGpuDumbMode = true;
      if (shouldRestoreDumbModeOnRollback) {
        DoviP5MpvApplier._gpuDumbModeDisabledForDovi[player] = true;
      }
    }
  }

  final rawExisting = await prop('glsl-shaders');
  if (isCancelled()) return DoviP5FixResult.none;
  final existingShaders = DoviP5FallbackShader.parseMpvShaderList(rawExisting);
  final tracked = DoviP5FallbackShader.activeShaderPathFor(player);
  final targetNorm = DoviP5FallbackShader.normalizeShaderPath(shaderPath);

  // When libmpv cannot report `glsl-shaders`, the tracked path is the only
  // reliable state available. Treat it as attached to make retries no-ops.
  if (rawExisting == null &&
      tracked != null &&
      DoviP5FallbackShader.normalizeShaderPath(tracked) == targetNorm) {
    return DoviP5FixResult.none;
  }

  final hasTargetShader = existingShaders.any(
    (p) => DoviP5FallbackShader.normalizeShaderPath(p) == targetNorm,
  );
  final staleDoviShaders = <String>[];
  final staleDoviNorms = <String>{};
  for (final shader in existingShaders) {
    if (!DoviP5FallbackShader.isDoviP5ShaderPath(shader)) continue;
    final normalized = DoviP5FallbackShader.normalizeShaderPath(shader);
    if (normalized == targetNorm) continue;
    if (staleDoviNorms.add(normalized)) staleDoviShaders.add(shader);
  }
  if (tracked != null &&
      DoviP5FallbackShader.normalizeShaderPath(tracked) != targetNorm &&
      staleDoviNorms.add(DoviP5FallbackShader.normalizeShaderPath(tracked))) {
    staleDoviShaders.add(tracked);
  }

  var staleRemovalFailed = false;
  for (final stale in staleDoviShaders) {
    if (!await DoviP5MpvApplier._runCmd(
      player,
      ['change-list', 'glsl-shaders', 'remove', stale],
      commandOverride: commandOverride,
    )) {
      staleRemovalFailed = true;
    }
  }

  if (hasTargetShader) {
    if (staleRemovalFailed && rawExisting != null) {
      final desired = existingShaders
          .where((p) => !DoviP5FallbackShader.isDoviP5ShaderPath(p))
          .toList(growable: true)
        ..add(shaderPath);
      final sep = DoviP5MpvApplier._isWindows ? ';' : ':';
      final rewritten = await DoviP5MpvApplier._setProp(
        player,
        'glsl-shaders',
        desired.join(sep),
        setPropertyOverride: setPropertyOverride,
      );
      if (!rewritten) return DoviP5FixResult.none;
    }
    DoviP5FallbackShader.setActiveShaderPathFor(player, shaderPath);
    return DoviP5FixResult.none;
  }

  if (rawExisting == null && staleDoviShaders.isEmpty) {
    await DoviP5MpvApplier._runCmd(
      player,
      ['change-list', 'glsl-shaders', 'remove', shaderPath],
      commandOverride: commandOverride,
    );
  }

  var attached = false;
  if (rawExisting != null && staleRemovalFailed) {
    final remaining = existingShaders
        .where((p) => !DoviP5FallbackShader.isDoviP5ShaderPath(p))
        .toList(growable: true)
      ..add(shaderPath);
    final sep = DoviP5MpvApplier._isWindows ? ';' : ':';
    attached = await DoviP5MpvApplier._setProp(
      player,
      'glsl-shaders',
      remaining.join(sep),
      setPropertyOverride: setPropertyOverride,
    );
  } else {
    attached = await DoviP5MpvApplier._runCmd(
      player,
      ['change-list', 'glsl-shaders', 'append', shaderPath],
      commandOverride: commandOverride,
    );
    if (!attached) {
      final desired = rawExisting == null
          ? <String>[shaderPath]
          : <String>[
              ...existingShaders.where(
                (p) => !DoviP5FallbackShader.isDoviP5ShaderPath(p),
              ),
              shaderPath,
            ];
      final sep = DoviP5MpvApplier._isWindows ? ';' : ':';
      attached = await DoviP5MpvApplier._setProp(
        player,
        'glsl-shaders',
        desired.join(sep),
        setPropertyOverride: setPropertyOverride,
      );
    }
  }
  if (attached) {
    DoviP5FallbackShader.setActiveShaderPathFor(player, shaderPath);
    return DoviP5FixResult.portableGlslShader;
  }
  if (changedGpuDumbMode &&
      shouldRestoreDumbModeOnRollback &&
      !customProps.containsKey('gpu-dumb-mode')) {
    await DoviP5MpvApplier._setProp(
      player,
      'gpu-dumb-mode',
      'yes',
      setPropertyOverride: setPropertyOverride,
    );
    DoviP5MpvApplier._gpuDumbModeDisabledForDovi[player] = null;
  }
  return DoviP5FixResult.none;
}
