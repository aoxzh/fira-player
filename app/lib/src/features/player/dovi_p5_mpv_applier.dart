// SPDX-License-Identifier: MPL-2.0
// Cross-platform Dolby Vision Profile 5 mpv remediation applier.
//
// Coordinates:
// - Android `vo=gpu-next` (`libplacebo`) switch without synchronously stacking
//   the portable GLSL shader before async VO reinitialization completes.
// - Experimental static clean-room `//!HOOK MAIN` IPT-PQ-c2 GLSL fallback
//   shader across Windows / macOS / Linux / iOS / Android `vo=gpu` — explicitly
//   tagged as [DoviP5MitigationTier.experimentalStaticIptPqShader] (no dynamic RPU).
// - Explicit stale `fira_dovi_p5_*` shader cleanup and `gpu-dumb-mode`
//   restoration whenever disabled or playing SDR / HDR10 / HLG / P7 / P8.
// - Structured capability & mitigation tier telemetry via [DoviP5FixOutcome]
//   and [AppDiagnosticLog].

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/app_diagnostic_log.dart';
import 'dovi_p5_fallback_shader.dart';
import 'dovi_p5_prop_rollback.dart' hide DoviP5FixOutcome;
import 'mpv_dovi_build_capability.dart';
import 'player_engine.dart';
import 'player_video_dsp.dart';

export 'mpv_dovi_build_capability.dart' show MpvDoviVerificationLevel;
export 'playback_backend_types.dart' show DoviP5MitigationTier, DoviP5MitigationTierX;

/// Detailed result of Dolby Vision Profile 5 remediation including the active
/// [DoviP5MitigationTier], granular [MpvDoviVerificationLevel], and structured
/// diagnostic metadata so callers never confuse build-time `libdovi` linkage
/// or the experimental static GLSL shader with verified DoVi P5 HDR output.
@immutable
class DoviP5FixOutcome {
  const DoviP5FixOutcome({
    required this.result,
    this.buildCapability,
    this.resolvedProfile,
    this._mitigationTier,
    this._verificationLevel,
    this.voCurrent,
    this.isAndroid,
    this.diagnosticNote,
  });

  static const DoviP5FixOutcome none = DoviP5FixOutcome(
    result: DoviP5FixResult.none,
  );

  final DoviP5FixResult result;
  final MpvDoviBuildCapability? buildCapability;
  final int? resolvedProfile;
  final DoviP5MitigationTier? _mitigationTier;
  final MpvDoviVerificationLevel? _verificationLevel;
  final String? voCurrent;
  final bool? isAndroid;
  final String? diagnosticNote;

  /// Active Dolby Vision Profile 5 mitigation tier produced by this run.
  DoviP5MitigationTier get mitigationTier {
    if (_mitigationTier != null) return _mitigationTier;
    return switch (result) {
      DoviP5FixResult.portableGlslShader =>
        DoviP5MitigationTier.experimentalStaticIptPqShader,
      DoviP5FixResult.libplaceboGpuNext =>
        (buildCapability == null || buildCapability!.hasBuildTimeLibdoviPath)
            ? DoviP5MitigationTier.libplaceboLibdoviReshaping
            : DoviP5MitigationTier.unmitigatedFallback,
      DoviP5FixResult.none || DoviP5FixResult.cleanedUp =>
        DoviP5MitigationTier.unmitigatedFallback,
    };
  }

  /// Granular verification level from the capability manifest.
  MpvDoviVerificationLevel get verificationLevel =>
      _verificationLevel ??
      buildCapability?.verificationLevel ??
      MpvDoviVerificationLevel.unverified;

  /// True when the active mitigation is the experimental static IPT-PQ-C2
  /// shader (no dynamic RPU) or an unverified `gpu-next` fallback without
  /// build-time `libdovi` capability.
  bool get isExperimentalFallback =>
      mitigationTier == DoviP5MitigationTier.experimentalStaticIptPqShader ||
      (result == DoviP5FixResult.libplaceboGpuNext &&
          buildCapability != null &&
          !buildCapability!.hasBuildTimeLibdoviPath);

  /// True when build-time `libplacebo` + `libdovi` symbols and parser exist.
  bool get hasBuildTimeLibdoviPath =>
      buildCapability?.hasBuildTimeLibdoviPath ?? false;

  /// True when runtime RPU parsing, application, and reshaping are verified.
  bool get hasRuntimeVerifiedDoviRpu =>
      buildCapability?.hasRuntimeVerifiedDoviRpu ?? false;

  /// True ONLY when runtime RPU + pixel + HDR output verification are all true.
  bool get hasVerifiedDoviP5Output =>
      buildCapability?.hasVerifiedDoviP5Output ?? false;

  /// Legacy alias narrowed to [hasRuntimeVerifiedDoviRpu].
  bool get hasVerifiedLibdoviRpu =>
      buildCapability?.hasVerifiedLibdoviRpu ?? false;

  String get capabilitySummary =>
      buildCapability?.statusSummary ??
      'unverified build (no capability manifest)';

  /// Honest human-readable tier + verification badge text for UI and logs.
  String get tierStatusLabel {
    switch (mitigationTier) {
      case DoviP5MitigationTier.platformNativeDovi:
        return 'Platform native Dolby Vision';
      case DoviP5MitigationTier.experimentalStaticIptPqShader:
        return 'Experimental static IPT-PQ-C2 shader (no dynamic RPU)';
      case DoviP5MitigationTier.libplaceboLibdoviReshaping:
        if (hasVerifiedDoviP5Output) {
          return 'Verified DoVi P5 HDR output';
        }
        if (hasRuntimeVerifiedDoviRpu) {
          return 'Runtime-verified libdovi RPU (HDR pixel output unverified)';
        }
        if (hasBuildTimeLibdoviPath) {
          return 'Build includes libdovi / gpu-next active (unverified output)';
        }
        return 'gpu-next active (libdovi build/output unverified)';
      case DoviP5MitigationTier.unmitigatedFallback:
        if (result == DoviP5FixResult.libplaceboGpuNext) {
          return 'gpu-next active without verified libdovi (experimental fallback)';
        }
        return 'Experimental compatibility attempt (unverified DoVi P5)';
    }
  }

  /// Structured diagnostic map suitable for JSON reports or telemetry sinks.
  Map<String, Object?> toDiagnosticMap() => <String, Object?>{
    'result': result.name,
    'mitigationTier': mitigationTier.diagnosticTag,
    'verificationLevel': verificationLevel.name,
    'isExperimentalFallback': isExperimentalFallback,
    'resolvedProfile': resolvedProfile,
    'voCurrent': voCurrent,
    'isAndroid': isAndroid,
    'hasBuildTimeLibdoviPath': hasBuildTimeLibdoviPath,
    'hasRuntimeVerifiedDoviRpu': hasRuntimeVerifiedDoviRpu,
    'hasVerifiedDoviP5Output': hasVerifiedDoviP5Output,
    'tierStatusLabel': tierStatusLabel,
    'capabilitySummary': capabilitySummary,
    if (diagnosticNote != null) 'diagnosticNote': diagnosticNote,
  };

  /// Concise single-line structured log message for [AppDiagnosticLog].
  String get diagnosticLogMessage {
    final profileTag = resolvedProfile != null ? 'P$resolvedProfile' : 'unknown';
    final platformTag = isAndroid == null
        ? 'unknown'
        : (isAndroid! ? 'android' : 'non-android');
    final voTag = (voCurrent ?? '').trim().isEmpty ? 'unknown' : voCurrent!.trim();
    final noteSuffix =
        (diagnosticNote != null && diagnosticNote!.trim().isNotEmpty)
        ? ' | note=${diagnosticNote!.trim()}'
        : '';
    return 'DoVi $profileTag [$platformTag vo=$voTag] '
        'tier=${mitigationTier.diagnosticTag} '
        'verification=${verificationLevel.name} '
        'experimental=$isExperimentalFallback '
        'result=${result.name} '
        'status="$tierStatusLabel"$noteSuffix';
  }
}

/// Internal cross-platform DoVi P5 applier backing [MpvEngineConfigurator].
abstract final class DoviP5MpvApplier {
  static bool get _isWindows => !kIsWeb && Platform.isWindows;
  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  static final Expando<bool> _gpuDumbModeDisabledForDovi = Expando<bool>(
    'fira_gpu_dumb_mode_disabled_for_dovi',
  );
  static final Expando<int> _applyGeneration = Expando<int>(
    'fira_dovi_p5_apply_generation',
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
      } catch (_) {}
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
      } catch (_) {}
    }
    return false;
  }

  static Future<String?> _waitForPropValue(
    Player player,
    String key,
    bool Function(String value) predicate, {
    MpvPropertyGetter? getPropertyOverride,
    Duration timeout = const Duration(milliseconds: 900),
    bool Function()? isCancelled,
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (isCancelled?.call() ?? false) return null;
      final value = await _getProp(
        player,
        key,
        getPropertyOverride: getPropertyOverride,
      );
      if (isCancelled?.call() ?? false) return null;
      if (value != null && predicate(value.trim().toLowerCase())) return value;
      await Future<void>.delayed(const Duration(milliseconds: 75));
    }
    return null;
  }

  static DoviP5MitigationTier _resolveOutcomeTier({
    required DoviP5FixResult result,
    required int? resolvedProfile,
    required String? observedVo,
    required bool isAndroid,
    required MpvDoviBuildCapability? cap,
  }) {
    final voLower = (observedVo ?? '').trim().toLowerCase();
    if (result == DoviP5FixResult.portableGlslShader) {
      return DoviP5MitigationTier.experimentalStaticIptPqShader;
    }
    if (result == DoviP5FixResult.libplaceboGpuNext) {
      if (cap != null && !cap.hasBuildTimeLibdoviPath) {
        return DoviP5MitigationTier.unmitigatedFallback;
      }
      return DoviP5MitigationTier.libplaceboLibdoviReshaping;
    }
    if (resolvedProfile == 5) {
      if (voLower == 'gpu-next') {
        if (isAndroid && (cap == null || !cap.hasBuildTimeLibdoviPath)) {
          return DoviP5MitigationTier.unmitigatedFallback;
        }
        if (cap != null && !cap.hasBuildTimeLibdoviPath) {
          return DoviP5MitigationTier.unmitigatedFallback;
        }
        return DoviP5MitigationTier.libplaceboLibdoviReshaping;
      }
      if (voLower == 'mediacodec_embed') {
        return DoviP5MitigationTier.platformNativeDovi;
      }
    }
    return DoviP5MitigationTier.unmitigatedFallback;
  }

  static String? _buildDiagnosticNote({
    required DoviP5FixResult result,
    required DoviP5MitigationTier tier,
    required bool isAndroid,
    required MpvDoviBuildCapability? cap,
  }) {
    if (result == DoviP5FixResult.portableGlslShader) {
      return isAndroid
          ? 'Android legacy vo=gpu experimental static IPT-PQ-C2 GLSL transform (no dynamic RPU)'
          : 'Non-Android experimental static IPT-PQ-C2 GLSL transform on vo=gpu (no per-frame RPU parsing or dynamic Dolby Vision reshaping)';
    }
    if (result == DoviP5FixResult.libplaceboGpuNext) {
      if (cap == null) {
        return 'vo=gpu-next active with no capability manifest (output unverified)';
      }
      if (!cap.hasBuildTimeLibdoviPath) {
        return 'vo=gpu-next active without build-time libdovi capability (${cap.statusSummary})';
      }
      if (!cap.hasVerifiedDoviP5Output) {
        return 'vo=gpu-next active (${cap.statusSummary})';
      }
      return 'vo=gpu-next active with verified DoVi P5 HDR output';
    }
    if (result == DoviP5FixResult.cleanedUp) {
      return 'Cleaned up stale DoVi P5 experimental shader/property mutations';
    }
    if (tier == DoviP5MitigationTier.libplaceboLibdoviReshaping) {
      return 'vo=gpu-next active; static IPT-PQ-C2 shader not needed (${cap?.statusSummary ?? 'runtime/pixel output unverified'})';
    }
    return null;
  }

  /// Cross-platform post-open Dolby Vision Profile 5 remediation with granular
  /// `libdovi` capability telemetry, active [DoviP5MitigationTier], and
  /// structured diagnostic logging.
  static Future<DoviP5FixOutcome> applyFixDetailed(
    Player player, {
    required PlayerEngineSettings settings,
    bool? isAndroidOverride,
    int? preOpenDolbyVisionProfile,
    bool preferHdr10Output = false,
    MpvDoviBuildCapability? buildCapabilityOverride,
    MpvPropertyGetter? getPropertyOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<void> Function(List<String> args)? commandOverride,
    Directory? shaderCacheDirOverride,
    bool Function()? isCancelled,
    void Function(String message)? diagnosticLogOverride,
  }) async {
    final isAndroid = isAndroidOverride ?? _isAndroid;
    final cap =
        buildCapabilityOverride ??
        (isAndroid ? await MpvDoviCapabilityProbe.query() : null);
    final (result, resolvedProfile, observedVo) = await _applyFixWithProfile(
      player,
      settings: settings,
      isAndroidOverride: isAndroidOverride,
      preOpenDolbyVisionProfile: preOpenDolbyVisionProfile,
      preferHdr10Output: preferHdr10Output,
      getPropertyOverride: getPropertyOverride,
      setPropertyOverride: setPropertyOverride,
      commandOverride: commandOverride,
      shaderCacheDirOverride: shaderCacheDirOverride,
      isCancelled: isCancelled,
    );
    final effectiveProfile = resolvedProfile ?? preOpenDolbyVisionProfile;
    final tier = _resolveOutcomeTier(
      result: result,
      resolvedProfile: effectiveProfile,
      observedVo: observedVo,
      isAndroid: isAndroid,
      cap: cap,
    );
    final note = _buildDiagnosticNote(
      result: result,
      tier: tier,
      isAndroid: isAndroid,
      cap: cap,
    );
    final outcome = DoviP5FixOutcome(
      result: result,
      buildCapability: cap,
      resolvedProfile: effectiveProfile,
      mitigationTier: tier,
      verificationLevel:
          cap?.verificationLevel ?? MpvDoviVerificationLevel.unverified,
      voCurrent: observedVo,
      isAndroid: isAndroid,
      diagnosticNote: note,
    );
    if (result != DoviP5FixResult.none || effectiveProfile == 5) {
      final logLine = outcome.diagnosticLogMessage;
      if (diagnosticLogOverride != null) {
        diagnosticLogOverride(logLine);
      } else {
        unawaited(AppDiagnosticLog.instance.info('DoViP5', logLine));
      }
    }
    return outcome;
  }

  /// Cross-platform post-open Dolby Vision Profile 5 remediation.
  static Future<DoviP5FixResult> applyFix(
    Player player, {
    required PlayerEngineSettings settings,
    bool? isAndroidOverride,
    int? preOpenDolbyVisionProfile,
    bool preferHdr10Output = false,
    MpvPropertyGetter? getPropertyOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<void> Function(List<String> args)? commandOverride,
    Directory? shaderCacheDirOverride,
    bool Function()? isCancelled,
  }) async {
    final (result, _, _) = await _applyFixWithProfile(
      player,
      settings: settings,
      isAndroidOverride: isAndroidOverride,
      preOpenDolbyVisionProfile: preOpenDolbyVisionProfile,
      preferHdr10Output: preferHdr10Output,
      getPropertyOverride: getPropertyOverride,
      setPropertyOverride: setPropertyOverride,
      commandOverride: commandOverride,
      shaderCacheDirOverride: shaderCacheDirOverride,
      isCancelled: isCancelled,
    );
    return result;
  }

  static Future<(DoviP5FixResult, int?, String?)> _applyFixWithProfile(
    Player player, {
    required PlayerEngineSettings settings,
    bool? isAndroidOverride,
    int? preOpenDolbyVisionProfile,
    bool preferHdr10Output = false,
    MpvPropertyGetter? getPropertyOverride,
    MpvPropertySetter? setPropertyOverride,
    Future<void> Function(List<String> args)? commandOverride,
    Directory? shaderCacheDirOverride,
    bool Function()? isCancelled,
  }) async {
    final isAndroid = isAndroidOverride ?? _isAndroid;
    final hasOverrides =
        getPropertyOverride != null ||
        setPropertyOverride != null ||
        commandOverride != null;
    if (!hasOverrides && player.platform is! NativePlayer) {
      return (DoviP5FixResult.none, preOpenDolbyVisionProfile, null);
    }

    final generation = (_applyGeneration[player] ?? 0) + 1;
    _applyGeneration[player] = generation;
    bool cancelled() =>
        (isCancelled?.call() ?? false) || _applyGeneration[player] != generation;

    if (!isAndroid) {
      final liveProfile = int.tryParse(
        await _getProp(
              player,
              'current-tracks/video/dolby-vision-profile',
              getPropertyOverride: getPropertyOverride,
            ) ??
            '',
      );
      if (cancelled()) {
        return (DoviP5FixResult.none, preOpenDolbyVisionProfile, null);
      }
      final voCurrent = await _getProp(
        player,
        'current-vo',
        getPropertyOverride: getPropertyOverride,
      );
      if (cancelled()) {
        return (DoviP5FixResult.none, preOpenDolbyVisionProfile, voCurrent);
      }
      final effective = (liveProfile != null && liveProfile > 0)
          ? liveProfile
          : ((preOpenDolbyVisionProfile != null &&
                    preOpenDolbyVisionProfile > 0)
                ? preOpenDolbyVisionProfile
                : liveProfile);
      final res = await _applyPortableShaderDetailedImpl(
        player,
        settings: settings,
        isAndroidOverride: false,
        dolbyVisionProfileOverride: liveProfile,
        preOpenDolbyVisionProfile: preOpenDolbyVisionProfile,
        voCurrentOverride: voCurrent,
        getPropertyOverride: getPropertyOverride,
        setPropertyOverride: setPropertyOverride,
        commandOverride: commandOverride,
        shaderCacheDirOverride: shaderCacheDirOverride,
        isCancelled: cancelled,
      );
      return (res, effective, voCurrent);
    }

    Future<String?> prop(String name) => _getProp(
      player,
      name,
      getPropertyOverride: getPropertyOverride,
    );
    Future<bool> writeProp(String name, String value) => _setProp(
      player,
      name,
      value,
      setPropertyOverride: setPropertyOverride,
    );

    final liveDvProfile = int.tryParse(
      await prop('current-tracks/video/dolby-vision-profile') ?? '',
    );
    final dvProfile = (liveDvProfile != null && liveDvProfile > 0)
        ? liveDvProfile
        : ((preOpenDolbyVisionProfile != null && preOpenDolbyVisionProfile > 0)
              ? preOpenDolbyVisionProfile
              : liveDvProfile);
    final hwCurrent = await prop('hwdec-current');
    final voCurrent = await prop('current-vo');
    if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
    final customProps = parseCustomMpvConf(settings.customMpvConf);

    Future<void> rollbackAllMutated() async {
      await DoviP5PropRollback.restoreAndClear(
        player,
        customProps: customProps,
        setProp: writeProp,
      );
    }

    if (dvProfile != 5) {
      final restored = await DoviP5PropRollback.restoreAndClear(
        player,
        customProps: customProps,
        setProp: writeProp,
      );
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
      return (
        (cleaned || restored) ? DoviP5FixResult.cleanedUp : DoviP5FixResult.none,
        dvProfile,
        voCurrent,
      );
    }

    final preferGpuOnly =
        settings.androidVideoRenderer == FiraAndroidVideoRenderer.gpu;
    final voLower = (voCurrent ?? '').trim().toLowerCase();

    // Do not infer a renderer from an empty or unfamiliar property. The
    // static shader is only valid for an explicitly known legacy `gpu` VO,
    // while gpu-next and mediacodec_embed have separate native paths.
    if (voLower.isEmpty ||
        (voLower != 'gpu' &&
            voLower != 'gpu-next' &&
            voLower != 'mediacodec_embed')) {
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
      return (
        cleaned ? DoviP5FixResult.cleanedUp : DoviP5FixResult.none,
        dvProfile,
        voCurrent,
      );
    }

    // Never mutate mediacodec_embed / gpu-next when the opt-in static shader
    // fallback is disabled and the user explicitly selected `gpu`.
    if (preferGpuOnly && !settings.enableDoviP5ShaderFallback) {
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
      return (
        cleaned ? DoviP5FixResult.cleanedUp : DoviP5FixResult.none,
        dvProfile,
        voCurrent,
      );
    }

    var requestedGpuNextSwitch = false;
    var portableShaderVoRequested = false;
    var mutatedPropsThisCall = false;
    if (preferGpuOnly &&
        voLower != 'gpu' &&
        settings.enableDoviP5ShaderFallback &&
        !customProps.containsKey('vo')) {
      await DoviP5PropRollback.snapshotAndSet(
        player,
        'gpu-api',
        'vulkan,opengl',
        getProp: prop,
        setProp: writeProp,
      );
      mutatedPropsThisCall = true;
      if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
      portableShaderVoRequested = await DoviP5PropRollback.snapshotAndSet(
        player,
        'vo',
        'gpu',
        fallbackPriorValue: voCurrent,
        getProp: prop,
        setProp: writeProp,
      );
      if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
      if (portableShaderVoRequested && voLower == 'mediacodec_embed') {
        await writeProp('vid', 'auto');
        if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
      }
      if (portableShaderVoRequested) {
        final activeGpu = await _waitForPropValue(
          player,
          'current-vo',
          (value) => value == 'gpu',
          getPropertyOverride: getPropertyOverride,
          isCancelled: cancelled,
        );
        if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
        if (activeGpu == null) {
          await rollbackAllMutated();
          return (DoviP5FixResult.none, dvProfile, voCurrent);
        }
      }
    }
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
        await DoviP5PropRollback.snapshotAndSet(
          player,
          'gpu-api',
          'vulkan,opengl',
          getProp: prop,
          setProp: writeProp,
        );
        mutatedPropsThisCall = true;
        if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
        final voChanged = await DoviP5PropRollback.snapshotAndSet(
          player,
          'vo',
          'gpu-next',
          fallbackPriorValue: voCurrent,
          getProp: prop,
          setProp: writeProp,
        );
        if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
        if (voChanged && voLower == 'mediacodec_embed') {
          await writeProp('vid', 'auto');
          if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
        }
        requestedGpuNextSwitch = voChanged;
      }
      if (preferHdr10Output &&
          !customProps.containsKey('target-colorspace-hint')) {
        await DoviP5PropRollback.snapshotAndSet(
          player,
          'target-colorspace-hint',
          'yes',
          getProp: prop,
          setProp: writeProp,
        );
        mutatedPropsThisCall = true;
        if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
      } else if (settings.hdrToneMapping != FiraHdrToneMapping.passthrough &&
          !customProps.containsKey('target-colorspace-hint')) {
        await DoviP5PropRollback.snapshotAndSet(
          player,
          'target-colorspace-hint',
          'no',
          getProp: prop,
          setProp: writeProp,
        );
        mutatedPropsThisCall = true;
        if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
      }
      if (!customProps.containsKey('hwdec')) {
        await DoviP5PropRollback.snapshotAndSet(
          player,
          'vd-lavc-threads',
          '0',
          getProp: prop,
          setProp: writeProp,
        );
        mutatedPropsThisCall = true;
        if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
        await DoviP5PropRollback.snapshotAndSet(
          player,
          'hwdec',
          'no',
          fallbackPriorValue: hwCurrent,
          getProp: prop,
          setProp: writeProp,
        );
        if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
      }
    }

    // Verify the asynchronous VO reinit before reporting libplacebo success.
    // Wait concurrently for current-vo and (only when hwdec is not pinned by
    // customMpvConf) hwdec-current. Never downgrade an active gpu-next VO to
    // legacy vo=gpu just because hwdec-current timed out or stayed on HW.
    if (requestedGpuNextSwitch ||
        (!portableShaderVoRequested && voLower == 'gpu-next')) {
      final hwPinnedByUser = customProps.containsKey('hwdec');
      final waitResults = await Future.wait<String?>([
        _waitForPropValue(
          player,
          'current-vo',
          (value) => value == 'gpu-next',
          getPropertyOverride: getPropertyOverride,
          isCancelled: cancelled,
        ),
        hwPinnedByUser
            ? prop('hwdec-current')
            : _waitForPropValue(
                player,
                'hwdec-current',
                (value) => value == 'no',
                getPropertyOverride: getPropertyOverride,
                isCancelled: cancelled,
              ),
      ]);
      if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
      final activeVo = waitResults[0];
      final observedHw = waitResults[1];
      if (activeVo != null) {
        final cleaned = await removeStaleShadersAndRestoreGpuDumbMode(
          player,
          settings: settings,
          isAndroid: true,
          voCurrent: 'gpu-next',
          hwCurrent: observedHw ?? hwCurrent,
          customProps: customProps,
          getPropertyOverride: getPropertyOverride,
          setPropertyOverride: setPropertyOverride,
          commandOverride: commandOverride,
        );
        if (hwPinnedByUser ||
            (observedHw != null && observedHw.trim().toLowerCase() == 'no')) {
          return (DoviP5FixResult.libplaceboGpuNext, dvProfile, 'gpu-next');
        }
        return (
          cleaned ? DoviP5FixResult.cleanedUp : DoviP5FixResult.none,
          dvProfile,
          'gpu-next',
        );
      }
      if (!settings.enableDoviP5ShaderFallback || customProps.containsKey('vo')) {
        if (mutatedPropsThisCall) await rollbackAllMutated();
        return (DoviP5FixResult.none, dvProfile, voCurrent);
      }
      // gpu-next failed to become active. Continue with the explicitly
      // opted-in legacy gpu shader path instead of claiming success.
      portableShaderVoRequested = await DoviP5PropRollback.snapshotAndSet(
        player,
        'vo',
        'gpu',
        fallbackPriorValue: voCurrent,
        getProp: prop,
        setProp: writeProp,
      );
      if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
      if (!portableShaderVoRequested) {
        if (mutatedPropsThisCall) await rollbackAllMutated();
        return (DoviP5FixResult.none, dvProfile, voCurrent);
      }
      final activeGpu = await _waitForPropValue(
        player,
        'current-vo',
        (value) => value == 'gpu',
        getPropertyOverride: getPropertyOverride,
        isCancelled: cancelled,
      );
      if (cancelled()) return (DoviP5FixResult.none, dvProfile, voCurrent);
      if (activeGpu == null) {
        await rollbackAllMutated();
        return (DoviP5FixResult.none, dvProfile, voCurrent);
      }
    }

    final needsPortableShader = voLower == 'gpu' || portableShaderVoRequested;
    if (needsPortableShader) {
      if (!settings.enableDoviP5ShaderFallback) {
        final cleaned = await removeStaleShadersAndRestoreGpuDumbMode(
          player,
          settings: settings,
          isAndroid: true,
          voCurrent: 'gpu',
          hwCurrent: hwCurrent,
          customProps: customProps,
          getPropertyOverride: getPropertyOverride,
          setPropertyOverride: setPropertyOverride,
          commandOverride: commandOverride,
        );
        return (
          cleaned ? DoviP5FixResult.cleanedUp : DoviP5FixResult.none,
          dvProfile,
          'gpu',
        );
      }
      var mutatedHwForShader = false;
      if (!customProps.containsKey('hwdec') &&
          (hwCurrent ?? '').trim().toLowerCase() != 'no') {
        await DoviP5PropRollback.snapshotAndSet(
          player,
          'vd-lavc-threads',
          '0',
          getProp: prop,
          setProp: writeProp,
        );
        mutatedPropsThisCall = true;
        mutatedHwForShader = true;
        if (cancelled()) return (DoviP5FixResult.none, dvProfile, 'gpu');
        await DoviP5PropRollback.snapshotAndSet(
          player,
          'hwdec',
          'no',
          fallbackPriorValue: hwCurrent,
          getProp: prop,
          setProp: writeProp,
        );
        if (cancelled()) return (DoviP5FixResult.none, dvProfile, 'gpu');
      }
      final observedGpuHw = await prop('hwdec-current') ?? hwCurrent;
      if (cancelled()) return (DoviP5FixResult.none, dvProfile, 'gpu');
      final shaderRes = await _applyPortableShaderDetailedImpl(
        player,
        settings: settings,
        isAndroidOverride: true,
        dolbyVisionProfileOverride: dvProfile,
        voCurrentOverride: 'gpu',
        hwCurrentOverride: observedGpuHw,
        getPropertyOverride: getPropertyOverride,
        setPropertyOverride: setPropertyOverride,
        commandOverride: commandOverride,
        shaderCacheDirOverride: shaderCacheDirOverride,
        isCancelled: cancelled,
      );
      if (shaderRes != DoviP5FixResult.portableGlslShader &&
          (mutatedPropsThisCall || mutatedHwForShader)) {
        await rollbackAllMutated();
      }
      return (shaderRes, dvProfile, 'gpu');
    }

    return (DoviP5FixResult.none, dvProfile, voCurrent);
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
  }) => DoviP5PropRollback.removeStaleShadersAndRestoreGpuDumbMode(
    player,
    settings: settings,
    isAndroid: isAndroid,
    isWindows: _isWindows,
    voCurrent: voCurrent,
    hwCurrent: hwCurrent,
    customProps: customProps,
    gpuDumbModeDisabledFlag: _gpuDumbModeDisabledForDovi,
    getProp: (k) => _getProp(player, k, getPropertyOverride: getPropertyOverride),
    setProp: (k, v) =>
        _setProp(player, k, v, setPropertyOverride: setPropertyOverride),
    runCmd: (args) => _runCmd(player, args, commandOverride: commandOverride),
  );

  /// Evaluates strict DoVi P5 eligibility and applies or cleans up the
  /// experimental static GLSL fallback shader.
  static Future<DoviP5FixResult> applyPortableShaderDetailed(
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
    bool Function()? isCancelled,
  }) async {
    final hasOverrides =
        getPropertyOverride != null ||
        setPropertyOverride != null ||
        commandOverride != null;
    if (!hasOverrides && player.platform is! NativePlayer) {
      return DoviP5FixResult.none;
    }

    final generation = (_applyGeneration[player] ?? 0) + 1;
    _applyGeneration[player] = generation;
    bool cancelled() =>
        (isCancelled?.call() ?? false) || _applyGeneration[player] != generation;

    return _applyPortableShaderDetailedImpl(
      player,
      settings: settings,
      isAndroidOverride: isAndroidOverride,
      dolbyVisionProfileOverride: dolbyVisionProfileOverride,
      preOpenDolbyVisionProfile: preOpenDolbyVisionProfile,
      voCurrentOverride: voCurrentOverride,
      hwCurrentOverride: hwCurrentOverride,
      getPropertyOverride: getPropertyOverride,
      setPropertyOverride: setPropertyOverride,
      commandOverride: commandOverride,
      shaderCacheDirOverride: shaderCacheDirOverride,
      isCancelled: cancelled,
    );
  }

  static Future<DoviP5FixResult> _applyPortableShaderDetailedImpl(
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

    Future<String?> prop(String name) => _getProp(
      player,
      name,
      getPropertyOverride: getPropertyOverride,
    );

    final isAndroid = isAndroidOverride ?? _isAndroid;
    final customProps = parseCustomMpvConf(settings.customMpvConf);
    final voCurrent = voCurrentOverride ?? await prop('current-vo');
    final hwCurrent = hwCurrentOverride ?? await prop('hwdec-current');
    if (isCancelled()) return DoviP5FixResult.none;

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
    if (!customProps.containsKey('gpu-dumb-mode') &&
        priorGpuDumbMode != 'no') {
      final changed = await _setProp(
        player,
        'gpu-dumb-mode',
        'no',
        setPropertyOverride: setPropertyOverride,
      );
      if (changed) {
        changedGpuDumbMode = true;
        if (shouldRestoreDumbModeOnRollback) {
          _gpuDumbModeDisabledForDovi[player] = true;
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
      if (!await _runCmd(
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
        final sep = _isWindows ? ';' : ':';
        final rewritten = await _setProp(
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
      await _runCmd(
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
      final sep = _isWindows ? ';' : ':';
      attached = await _setProp(
        player,
        'glsl-shaders',
        remaining.join(sep),
        setPropertyOverride: setPropertyOverride,
      );
    } else {
      attached = await _runCmd(
        player,
        ['change-list', 'glsl-shaders', 'append', shaderPath],
        commandOverride: commandOverride,
      );
      if (!attached) {
        final desired = rawExisting == null
            ? <String>[shaderPath]
            : <String>[...
                existingShaders.where(
                  (p) => !DoviP5FallbackShader.isDoviP5ShaderPath(p),
                ),
                shaderPath,
              ];
        final sep = _isWindows ? ';' : ':';
        attached = await _setProp(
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
      await _setProp(
        player,
        'gpu-dumb-mode',
        'yes',
        setPropertyOverride: setPropertyOverride,
      );
      _gpuDumbModeDisabledForDovi[player] = null;
    }
    return DoviP5FixResult.none;
  }
}
