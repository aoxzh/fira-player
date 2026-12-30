import 'dart:async';
import 'dart:io';

import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/player/dovi_p5_fallback_shader.dart';
import 'package:fira_player/src/features/player/dovi_p5_mpv_applier.dart';
import 'package:fira_player/src/features/player/mpv_dovi_build_capability.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  group('DoviP5FallbackShader eligibility guardrails', () {
    test('accepts 10-bit Dolby Vision Profile 5 only on explicit vo=gpu', () {
      final res = DoviP5FallbackShader.evaluateEligibility(
        enabled: true,
        dolbyVisionProfile: 5,
        voCurrent: 'gpu',
        colorMatrix: 'dolbyvision',
        videoPrimaries: 'bt.2020',
        videoGamma: 'pq',
        pixelFormat: 'yuv420p10le',
      );
      expect(res.shouldApply, isTrue);
      expect(res.reason, DoviP5EligibilityReason.eligible);
      expect(res.isExperimentalFallback, isTrue);
      expect(
        res.mitigationTier,
        DoviP5MitigationTier.experimentalStaticIptPqShader,
      );
      expect(res.hasDynamicRpuReshaping, isFalse);
      expect(res.diagnosticDescription, contains('no dynamic RPU'));
      expect(res.assumedInputMatrix, DoviP5InputMatrix.bt2020);

      // The static shader is an opt-in experiment and cannot be selected from
      // an arbitrary or missing renderer capability.
      for (final vo in ['libmpv', 'opengl', '']) {
        final res = DoviP5FallbackShader.evaluateEligibility(
          enabled: true,
          dolbyVisionProfile: 5,
          voCurrent: vo,
          colorMatrix: 'dolbyvision',
          videoPrimaries: 'bt.2020',
          videoGamma: 'pq',
          pixelFormat: 'yuv420p10le',
        );
        expect(
          res.shouldApply,
          isFalse,
          reason: 'Unknown renderer must not select fallback for vo=$vo',
        );
        expect(res.reason, DoviP5EligibilityReason.unknownRendererCapability);
      }

      final matrixOnly = DoviP5FallbackShader.evaluateEligibility(
        enabled: true,
        dolbyVisionProfile: null,
        voCurrent: 'gpu',
        colorMatrix: 'dolbyvision',
        pixelFormat: 'p010',
      );
      expect(matrixOnly.shouldApply, isFalse);
      expect(matrixOnly.reason, DoviP5EligibilityReason.notDolbyVisionProfile5);

      // A Profile 5 stream with a bt709 tag selects the bt709 inverse matrix.
      final bt709Tag = DoviP5FallbackShader.evaluateEligibility(
        enabled: true,
        dolbyVisionProfile: 5,
        voCurrent: 'gpu',
        colorMatrix: 'bt.709',
        pixelFormat: 'p010',
      );
      expect(bt709Tag.shouldApply, isTrue);
      expect(bt709Tag.assumedInputMatrix, DoviP5InputMatrix.bt709);
    });

    test('strictly excludes HDR10, HLG, Profile 7, Profile 8, and 8-bit sources', () {
      // Plain HDR10 (PQ + BT.2020, no DoVi profile 5)
      final hdr10 = DoviP5FallbackShader.evaluateEligibility(
        enabled: true,
        dolbyVisionProfile: null,
        voCurrent: 'gpu',
        colorMatrix: 'bt.2020-ncl',
        videoPrimaries: 'bt.2020',
        videoGamma: 'pq',
        pixelFormat: 'p010',
      );
      expect(hdr10.shouldApply, isFalse);
      expect(hdr10.reason, DoviP5EligibilityReason.excludedHdr10);

      // HLG (must be excluded even if profile metadata were malformed as 5)
      final hlg = DoviP5FallbackShader.evaluateEligibility(
        enabled: true,
        dolbyVisionProfile: 5,
        voCurrent: 'gpu',
        colorMatrix: 'bt.2020-ncl',
        videoPrimaries: 'bt.2020',
        videoGamma: 'hlg',
        pixelFormat: 'yuv420p10le',
      );
      expect(hlg.shouldApply, isFalse);
      expect(hlg.reason, DoviP5EligibilityReason.excludedHlg);

      // Dolby Vision Profile 7 (dual-layer Blu-ray FEL/MEL with HDR10 base)
      final p7 = DoviP5FallbackShader.evaluateEligibility(
        enabled: true,
        dolbyVisionProfile: 7,
        voCurrent: 'gpu',
        colorMatrix: 'bt.2020-ncl',
        videoGamma: 'pq',
        pixelFormat: 'p010',
      );
      expect(p7.shouldApply, isFalse);
      expect(p7.reason, DoviP5EligibilityReason.excludedProfile7);

      // Dolby Vision Profile 8 (HDR10 / HLG backward-compatible base layer)
      final p8 = DoviP5FallbackShader.evaluateEligibility(
        enabled: true,
        dolbyVisionProfile: 8,
        voCurrent: 'gpu',
        colorMatrix: 'bt.2020-ncl',
        videoGamma: 'pq',
        pixelFormat: 'p010',
      );
      expect(p8.shouldApply, isFalse);
      expect(p8.reason, DoviP5EligibilityReason.excludedProfile8);

      // 8-bit sources (yuv420p / nv12 / explicit bitDepth=8)
      for (final fmt in ['yuv420p', 'nv12', 'rgba']) {
        final eightBit = DoviP5FallbackShader.evaluateEligibility(
          enabled: true,
          dolbyVisionProfile: 5,
          voCurrent: 'gpu',
          pixelFormat: fmt,
        );
        expect(eightBit.shouldApply, isFalse, reason: 'Must reject 8-bit $fmt');
        expect(eightBit.reason, DoviP5EligibilityReason.excluded8BitSource);
      }

      // Standard 10-bit SDR BT.709
      final sdr10 = DoviP5FallbackShader.evaluateEligibility(
        enabled: true,
        dolbyVisionProfile: null,
        voCurrent: 'gpu',
        colorMatrix: 'bt.709',
        videoPrimaries: 'bt.709',
        videoGamma: 'bt.1886',
        pixelFormat: 'yuv420p10le',
      );
      expect(sdr10.shouldApply, isFalse);
      expect(sdr10.reason, DoviP5EligibilityReason.notDolbyVisionProfile5);
    });

    test('skips when disabled or when native renderers handle DoVi', () {
      expect(
        DoviP5FallbackShader.evaluateEligibility(
          enabled: false,
          dolbyVisionProfile: 5,
          voCurrent: 'gpu',
          pixelFormat: 'p010',
        ).reason,
        DoviP5EligibilityReason.disabledBySetting,
      );

      final gpuNextElig = DoviP5FallbackShader.evaluateEligibility(
        enabled: true,
        dolbyVisionProfile: 5,
        voCurrent: 'gpu-next',
        pixelFormat: 'p010',
      );
      expect(gpuNextElig.reason, DoviP5EligibilityReason.nativeLibplaceboSupported);
      expect(
        gpuNextElig.mitigationTier,
        DoviP5MitigationTier.libplaceboLibdoviReshaping,
      );
      expect(gpuNextElig.hasDynamicRpuReshaping, isTrue);

      final mediaCodecElig = DoviP5FallbackShader.evaluateEligibility(
        enabled: true,
        dolbyVisionProfile: 5,
        voCurrent: 'mediacodec_embed',
        pixelFormat: 'p010',
      );
      expect(
        mediaCodecElig.reason,
        DoviP5EligibilityReason.nativeMediaCodecSurface,
      );
      expect(
        mediaCodecElig.mitigationTier,
        DoviP5MitigationTier.platformNativeDovi,
      );

      expect(
        DoviP5FallbackShader.evaluateEligibility(
          enabled: true,
          dolbyVisionProfile: 5,
          voCurrent: null,
          pixelFormat: 'p010',
        ).reason,
        DoviP5EligibilityReason.unknownRendererCapability,
      );
    });
  });

  group('DoviP5FallbackShader GLSL generation and mpv fallback integration', () {
    test('generates clean-room MPL-2.0 //!HOOK MAIN IPT-PQ-c2 -> LMS -> BT.2020 -> BT.709 GLSL', () {
      final glsl2020 = DoviP5FallbackShader.generateGlsl(
        options: const DoviP5ShaderOptions(
          targetPeakNits: 203.0,
          inputMatrix: DoviP5InputMatrix.bt2020,
        ),
      );
      expect(glsl2020, contains('SPDX-License-Identifier: MPL-2.0'));
      expect(glsl2020, contains('//!HOOK MAIN'));
      expect(glsl2020, contains('//!BIND HOOKED'));
      expect(glsl2020, contains('vec4 hook()'));
      expect(glsl2020, contains('0.2627, 0.6780, 0.0593')); // BT.2020 luma
      expect(glsl2020, contains('0.097569')); // IPT -> LMS
      expect(glsl2020, contains('0.1593017578125')); // ST.2084 m1
      expect(glsl2020, contains('3.43661')); // LMS -> BT.2020
      expect(glsl2020, contains('1.660491')); // BT.2020 -> BT.709
      expect(glsl2020, contains('fira_tonemap_hdr_to_sdr'));
      expect(glsl2020, contains('fira_bt709_oetf'));

      final glsl709 = DoviP5FallbackShader.generateGlsl(
        options: const DoviP5ShaderOptions(
          targetPeakNits: 150.0,
          inputMatrix: DoviP5InputMatrix.bt709,
        ),
      );
      expect(glsl709, contains('0.2126, 0.7152, 0.0722'));
      expect(glsl709, isNot(equals(glsl2020)));
    });

    test('materializes deterministic GLSL file to cache directory', () async {
      final tmp = await Directory.systemTemp.createTemp('fira_dovi_test_');
      try {
        final path1 = await DoviP5FallbackShader.materializeShaderFile(
          cacheDir: tmp,
        );
        expect(path1, isNotNull);
        final file = File(path1!);
        expect(file.existsSync(), isTrue);
        final content = file.readAsStringSync();
        expect(content, contains('//!HOOK MAIN'));

        // Second call returns same path with identical content.
        final path2 = await DoviP5FallbackShader.materializeShaderFile(
          cacheDir: tmp,
        );
        expect(path2, path1);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('MpvEngineConfigurator uses the experimental shader only on vo=gpu', () async {
      final tmp = await Directory.systemTemp.createTemp('fira_mpv_dovi_');
      final fakePlayer = _DummyPlayer();
      try {
        // 1. Android with vo=gpu + DoVi P5 -> applies hwdec=no, explicitly sets
        //    gpu-dumb-mode=no (so vo=gpu executes GLSL shaders), and appends shader.
        final setProps = <String, String>{};
        final commands = <List<String>>[];
        final attachedShaders = <String>[];
        final appliedGpu =
            await MpvEngineConfigurator.applyAndroidDolbyVisionProfile5Fix(
              fakePlayer,
              settings: const PlayerEngineSettings(
                androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
                enableDoviP5ShaderFallback: true,
              ),
              isAndroidOverride: true,
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '5',
                'hwdec-current' => 'mediacodec',
                'current-vo' => 'gpu',
                'video-params/colormatrix' => 'dolbyvision',
                'video-params/pixelformat' => 'yuv420p10le',
                'glsl-shaders' => attachedShaders.join(';'),
                _ => null,
              },
              setPropertyOverride: (k, v) async => setProps[k] = v,
              commandOverride: (args) async {
                commands.add(args);
                if (args.length == 4 && args[2] == 'append') {
                  attachedShaders.add(args[3]);
                } else if (args.length == 4 && args[2] == 'remove') {
                  attachedShaders.remove(args[3]);
                }
              },
              shaderCacheDirOverride: tmp,
            );

        expect(appliedGpu, isTrue);
        expect(setProps['hwdec'], 'no');
        expect(setProps['gpu-dumb-mode'], 'no');
        expect(attachedShaders, hasLength(1));
        expect(commands.last.sublist(0, 3), ['change-list', 'glsl-shaders', 'append']);
        expect(File(attachedShaders.single).existsSync(), isTrue);

        // 1b. Repeated call is strictly idempotent (zero duplicate append stacking).
        final commandsBeforeRepeat = commands.length;
        final repeated =
            await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
              fakePlayer,
              settings: const PlayerEngineSettings(
                androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
                enableDoviP5ShaderFallback: true,
              ),
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '5',
                'current-vo' => 'gpu',
                'video-params/colormatrix' => 'dolbyvision',
                'video-params/pixelformat' => 'yuv420p10le',
                'glsl-shaders' => attachedShaders.join(';'),
                _ => null,
              },
              setPropertyOverride: (k, v) async => setProps[k] = v,
              commandOverride: (args) async {
                commands.add(args);
                if (args.length == 4 && args[2] == 'append') {
                  attachedShaders.add(args[3]);
                }
              },
              shaderCacheDirOverride: tmp,
            );
        expect(repeated, isFalse);
        expect(commands.length, commandsBeforeRepeat);
        expect(attachedShaders, hasLength(1));

        // 1c. When `glsl-shaders` property is unreadable (null), removes before
        //     appending so repeated invocations never stack duplicates.
        final unknownPlayer = _DummyPlayer();
        final unknownListCommands = <List<String>>[];
        final appliedUnknown =
            await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
              unknownPlayer,
              settings: const PlayerEngineSettings(
                enableDoviP5ShaderFallback: true,
              ),
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '5',
                'current-vo' => 'gpu',
                'video-params/pixelformat' => 'p010',
                _ => null,
              },
              setPropertyOverride: (k, v) async => setProps[k] = v,
              commandOverride: (args) async => unknownListCommands.add(args),
              shaderCacheDirOverride: tmp,
            );
        expect(appliedUnknown, isTrue);
        expect(unknownListCommands, hasLength(2));
        expect(unknownListCommands[0].sublist(0, 3), ['change-list', 'glsl-shaders', 'remove']);
        expect(unknownListCommands[1].sublist(0, 3), ['change-list', 'glsl-shaders', 'append']);

        final unknownCommandsBeforeRepeat = unknownListCommands.length;
        final repeatedUnknown =
            await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
              unknownPlayer,
              settings: const PlayerEngineSettings(
                enableDoviP5ShaderFallback: true,
              ),
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '5',
                'current-vo' => 'gpu',
                'video-params/pixelformat' => 'p010',
                _ => null,
              },
              commandOverride: (args) async => unknownListCommands.add(args),
              shaderCacheDirOverride: tmp,
            );
        expect(repeatedUnknown, isFalse);
        expect(unknownListCommands.length, unknownCommandsBeforeRepeat);

        // 1d. Respects explicit user `gpu-dumb-mode` override in customMpvConf.
        final customSetProps = <String, String>{};
        await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
          fakePlayer,
          settings: const PlayerEngineSettings(
            enableDoviP5ShaderFallback: true,
            customMpvConf: 'gpu-dumb-mode=yes',
          ),
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'gpu',
            'video-params/pixelformat' => 'p010',
            _ => null,
          },
          setPropertyOverride: (k, v) async => customSetProps[k] = v,
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
        );
        expect(customSetProps.containsKey('gpu-dumb-mode'), isFalse);

        // 2. When vo=gpu-next becomes active on a player that previously had
        //    the portable shader attached, the stale shader is removed and NOT re-attached.
        final gpuNextCleanupCommands = <List<String>>[];
        final appliedNextOnExisting =
            await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
              fakePlayer,
              settings: const PlayerEngineSettings(
                enableDoviP5ShaderFallback: true,
              ),
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '5',
                'current-vo' => 'gpu-next',
                'video-params/pixelformat' => 'p010',
                _ => null,
              },
              commandOverride: (args) async => gpuNextCleanupCommands.add(args),
              shaderCacheDirOverride: tmp,
            );
        expect(appliedNextOnExisting, isFalse);
        expect(
          gpuNextCleanupCommands.every(
            (c) => c.length == 4 && c[2] == 'remove',
          ),
          isTrue,
        );

        // 2b. On a fresh player with vo=gpu-next, zero shader commands are issued.
        final freshPlayer = _DummyPlayer();
        final gpuNextCommands = <List<String>>[];
        final appliedNext =
            await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
              freshPlayer,
              settings: const PlayerEngineSettings(
                enableDoviP5ShaderFallback: true,
              ),
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '5',
                'current-vo' => 'gpu-next',
                'video-params/pixelformat' => 'p010',
                _ => null,
              },
              commandOverride: (args) async => gpuNextCommands.add(args),
              shaderCacheDirOverride: tmp,
            );
        expect(appliedNext, isFalse);
        expect(gpuNextCommands, isEmpty);

        // 3. When toggle is disabled on a fresh player, fallback shader is NOT attached.
        final disabledApplied =
            await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
              freshPlayer,
              settings: const PlayerEngineSettings(
                enableDoviP5ShaderFallback: false,
              ),
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '5',
                'current-vo' => 'gpu',
                'video-params/pixelformat' => 'p010',
                _ => null,
              },
              commandOverride: (args) async => gpuNextCommands.add(args),
              shaderCacheDirOverride: tmp,
            );
        expect(disabledApplied, isFalse);
        expect(gpuNextCommands, isEmpty);

        // A missing renderer capability must not select the static fallback,
        // even when the opt-in setting is enabled.
        final unknownRendererPlayer = _DummyPlayer();
        final unknownRendererCommands = <List<String>>[];
        final unknownRendererApplied =
            await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
              unknownRendererPlayer,
              settings: const PlayerEngineSettings(
                enableDoviP5ShaderFallback: true,
              ),
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '5',
                'video-params/pixelformat' => 'p010',
                _ => null,
              },
              commandOverride: (args) async => unknownRendererCommands.add(args),
              shaderCacheDirOverride: tmp,
            );
        expect(unknownRendererApplied, isFalse);
        expect(unknownRendererCommands, isEmpty);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('PlayerEngineSettings persists enableDoviP5ShaderFallback cleanly', () {
      const defaults = PlayerEngineSettings();
      expect(defaults.enableDoviP5ShaderFallback, isFalse);

      final disabled = defaults.copyWith(enableDoviP5ShaderFallback: false);
      expect(
        PlayerEngineSettings.fromJson(disabled.toJson()).enableDoviP5ShaderFallback,
        isFalse,
      );
      expect(
        PlayerEngineSettings.fromJson(const {}).enableDoviP5ShaderFallback,
        isFalse,
      );
    });

    test('desktop post-open DoVi P5 evaluation attaches portable shader and cleans up on disable or SDR switch', () async {
      final tmp = await Directory.systemTemp.createTemp('fira_dovi_lifecycle_');
      final fakePlayer = _DummyPlayer();
      try {
        final attached = <String>[];
        final setProps = <String, String>{};
        Future<void> handleCmd(List<String> args) async {
          if (args.length == 4 && args[2] == 'append') {
            attached.add(args[3]);
          } else if (args.length == 4 && args[2] == 'remove') {
            attached.remove(args[3]);
          } else if (args.length == 4 && args[2] == 'set') {
            attached
              ..clear()
              ..addAll(DoviP5FallbackShader.parseMpvShaderList(args[3]));
          } else if (args.length == 4 && args[2] == 'clr') {
            attached.clear();
          }
        }

        // 1. Desktop (non-Android) post-open DoVi P5 on vo=gpu -> attaches portable shader.
        final desktopRes = await MpvEngineConfigurator.applyDolbyVisionProfile5Fix(
          fakePlayer,
          settings: const PlayerEngineSettings(enableDoviP5ShaderFallback: true),
          isAndroidOverride: false,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'gpu',
            'video-params/colormatrix' => 'dolbyvision',
            'video-params/pixelformat' => 'yuv420p10le',
            'glsl-shaders' => attached.join(';'),
            _ => null,
          },
          setPropertyOverride: (k, v) async => setProps[k] = v,
          commandOverride: handleCmd,
          shaderCacheDirOverride: tmp,
        );
        expect(desktopRes, DoviP5FixResult.portableGlslShader);
        expect(attached, hasLength(1));
        expect(DoviP5FallbackShader.isDoviP5ShaderPath(attached.single), isTrue);

        // 2. Switching to an SDR stream explicitly removes the stale DoVi P5 shader
        //    while leaving unrelated user shaders intact.
        attached.add('/shaders/Anime4K_Restore_CNN_S.glsl');
        final sdrCleanupRes =
            await MpvEngineConfigurator.applyDolbyVisionProfile5Fix(
              fakePlayer,
              settings: const PlayerEngineSettings(
                enableDoviP5ShaderFallback: true,
              ),
              isAndroidOverride: false,
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '',
                'current-vo' => 'gpu',
                'video-params/colormatrix' => 'bt.709',
                'video-params/pixelformat' => 'yuv420p',
                'glsl-shaders' => attached.join(';'),
                _ => null,
              },
              setPropertyOverride: (k, v) async => setProps[k] = v,
              commandOverride: handleCmd,
              shaderCacheDirOverride: tmp,
            );
        expect(sdrCleanupRes, DoviP5FixResult.cleanedUp);
        expect(attached, ['/shaders/Anime4K_Restore_CNN_S.glsl']);
        expect(setProps['gpu-dumb-mode'], isNot('yes'));

        // 3. Android SW vo=gpu: attach shader -> sets gpu-dumb-mode=no;
        //    then disabling toggle removes shader AND restores gpu-dumb-mode=yes.
        attached.clear();
        setProps.clear();
        final androidAttach =
            await MpvEngineConfigurator.applyDolbyVisionProfile5Fix(
              fakePlayer,
              settings: const PlayerEngineSettings(
                androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
                hwdecMode: FiraHwdecMode.software,
                enableDoviP5ShaderFallback: true,
              ),
              isAndroidOverride: true,
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '5',
                'hwdec-current' => 'no',
                'current-vo' => 'gpu',
                'video-params/colormatrix' => 'dolbyvision',
                'video-params/pixelformat' => 'p010',
                'glsl-shaders' => attached.join(';'),
                _ => null,
              },
              setPropertyOverride: (k, v) async => setProps[k] = v,
              commandOverride: handleCmd,
              shaderCacheDirOverride: tmp,
            );
        expect(androidAttach, DoviP5FixResult.portableGlslShader);
        expect(setProps['gpu-dumb-mode'], 'no');
        expect(attached, hasLength(1));

        setProps.clear();
        final androidDisable =
            await MpvEngineConfigurator.applyDolbyVisionProfile5Fix(
              fakePlayer,
              settings: const PlayerEngineSettings(
                androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
                hwdecMode: FiraHwdecMode.software,
                enableDoviP5ShaderFallback: false,
              ),
              isAndroidOverride: true,
              getPropertyOverride: (key) async => switch (key) {
                'current-tracks/video/dolby-vision-profile' => '5',
                'hwdec-current' => 'no',
                'current-vo' => 'gpu',
                'glsl-shaders' => attached.join(';'),
                _ => null,
              },
              setPropertyOverride: (k, v) async => setProps[k] = v,
              commandOverride: handleCmd,
              shaderCacheDirOverride: tmp,
            );
        expect(androidDisable, DoviP5FixResult.cleanedUp);
        expect(attached, isEmpty);
        expect(setProps['gpu-dumb-mode'], 'yes');
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('switching to vo=gpu-next never synchronously stacks portable DoVi P5 shader in the same call', () async {
      final tmp = await Directory.systemTemp.createTemp('fira_dovi_gpunext_');
      final fakePlayer = _DummyPlayer();
      try {
        final setProps = <String, String>{};
        final commands = <List<String>>[];
        // Simulate a completed async VO reinit. The applier must observe both
        // current-vo=gpu-next and hwdec-current=no before reporting success.
        final res = await MpvEngineConfigurator.applyDolbyVisionProfile5Fix(
          fakePlayer,
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.auto,
            enableDoviP5ShaderFallback: true,
          ),
          isAndroidOverride: true,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'hwdec-current' => 'no',
            'current-vo' => 'gpu-next',
            'video-params/colormatrix' => 'dolbyvision',
            'video-params/pixelformat' => 'p010',
            'glsl-shaders' => '',
            _ => null,
          },
          setPropertyOverride: (k, v) async => setProps[k] = v,
          commandOverride: (args) async => commands.add(args),
          shaderCacheDirOverride: tmp,
        );

        expect(res, DoviP5FixResult.libplaceboGpuNext);
        expect(
          commands.any((c) => c.length >= 3 && c[2] == 'append'),
          isFalse,
          reason: 'Must not stack portable GLSL shader right after requesting vo=gpu-next',
        );
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('FiraShaderManager preserves active DoVi P5 shader across preset/off/custom shader changes', () async {
      final fakePlayer = _DummyPlayer();
      const doviPath = '/tmp/fira_dovi_shaders/fira_dovi_p5_bt2020_203nits.glsl';
      DoviP5FallbackShader.setActiveShaderPathFor(fakePlayer, doviPath);
      final currentShaders = <String>[doviPath];
      final commands = <List<String>>[];

      Future<void> exec(List<String> args) async {
        commands.add(args);
        if (args.length == 4 && args[2] == 'set') {
          currentShaders
            ..clear()
            ..addAll(DoviP5FallbackShader.parseMpvShaderList(args[3]));
        } else if (args.length == 4 && args[2] == 'clr') {
          currentShaders.clear();
        }
      }

      // Applying custom shader places preserved DoVi P5 shader FIRST.
      await FiraShaderManager.applyCustomShaderChain(
        fakePlayer,
        shaderPaths: const ['/shaders/Anime4K_Restore_CNN_M.glsl'],
        onlySub4k: false,
        getPropertyOverride: (_) async => currentShaders.join(';'),
        commandOverride: exec,
      );
      expect(currentShaders, [
        doviPath,
        '/shaders/Anime4K_Restore_CNN_M.glsl',
      ]);

      // Turning user shader preset OFF preserves DoVi P5 shader (never issues clr).
      await FiraShaderManager.applyToPlayer(
        fakePlayer,
        preset: FiraShaderPreset.off,
        getPropertyOverride: (_) async => currentShaders.join(';'),
        commandOverride: exec,
      );
      expect(currentShaders, [doviPath]);
      expect(commands.last[2], 'set');

      // 4K bypass of custom shader chain still preserves DoVi P5 shader.
      await FiraShaderManager.applyCustomShaderChain(
        fakePlayer,
        shaderPaths: const ['/shaders/Anime4K_Restore_CNN_M.glsl'],
        onlySub4k: true,
        videoWidth: 3840,
        videoHeight: 2160,
        getPropertyOverride: (_) async => currentShaders.join(';'),
        commandOverride: exec,
      );
      expect(currentShaders, [doviPath]);
    });

    test('guards pow(0.0, y), fixes diffuse-white exposure, re-encodes PQ containers, and tightens shader path matching', () async {
      final glsl = DoviP5FallbackShader.generateGlsl();
      expect(glsl, contains('if (x <= 0.0)'));
      expect(glsl, contains('if (num <= 0.0)'));
      expect(glsl, contains('pow(max(x, 1e-6), 1.0 / m2)'));
      expect(glsl, contains('pow(max(num / den, 1e-6), 1.0 / m1)'));
      expect(glsl, contains('float exposureBias = 5.2;'));
      expect(glsl, contains('fira_hable_curve(luma * exposureBias)'));
      expect(glsl, isNot(contains('fira_pq_oetf_vec3(')));

      final glslPq = DoviP5FallbackShader.generateGlsl(
        options: const DoviP5ShaderOptions(
          containerIsPq: true,
          containerIsBt2020: true,
        ),
      );
      expect(glslPq, contains('//!HOOK MAIN'));
      expect(glslPq, contains('fira_pq_oetf_vec3('));
      expect(glslPq, contains('0.627404 * outLinear.r'));
      expect(glslPq, contains('fira_bt709_oetf'));

      // Path normalization & strict generated filename matching.
      expect(
        DoviP5FallbackShader.isDoviP5ShaderPath(
          '/tmp/fira_dovi_p5_ipt_bt709_v1.glsl',
        ),
        isTrue,
      );
      expect(
        DoviP5FallbackShader.isDoviP5ShaderPath(
          '/tmp/fira_dovi_p5_bt2020_203nits.glsl',
        ),
        isTrue,
      );
      expect(
        DoviP5FallbackShader.isDoviP5ShaderPath(
          '/tmp/fira_dovi_p5_bt2020_203nits_sat1_1000_pq_c2020.glsl',
        ),
        isTrue,
      );
      expect(
        DoviP5FallbackShader.isDoviP5ShaderPath(
          '/user/shaders/fira_dovi_p5_custom.glsl',
        ),
        isFalse,
      );
      if (Platform.isWindows) {
        expect(
          DoviP5FallbackShader.normalizeShaderPath(r'C:\Shaders\Foo.GLSL'),
          'c:/shaders/foo.glsl',
        );
      } else {
        expect(
          DoviP5FallbackShader.normalizeShaderPath('/Shaders/Foo.GLSL'),
          '/Shaders/Foo.GLSL',
        );
      }

      // saturationScale and PQ container tags produce distinct materialized filenames.
      final tmp = await Directory.systemTemp.createTemp('fira_dovi_sat_');
      try {
        final basePath = await DoviP5FallbackShader.materializeShaderFile(
          cacheDir: tmp,
        );
        final satPath = await DoviP5FallbackShader.materializeShaderFile(
          options: const DoviP5ShaderOptions(saturationScale: 1.1),
          cacheDir: tmp,
        );
        final pqPath = await DoviP5FallbackShader.materializeShaderFile(
          options: const DoviP5ShaderOptions(
            containerIsPq: true,
            containerIsBt2020: true,
          ),
          cacheDir: tmp,
        );
        expect(basePath, isNotNull);
        expect(satPath, isNotNull);
        expect(pqPath, isNotNull);
        expect(satPath, isNot(equals(basePath)));
        expect(satPath, contains('_sat1_1000'));
        expect(pqPath, contains('_pq_c2020'));
        expect(DoviP5FallbackShader.isDoviP5ShaderPath(satPath!), isTrue);
        expect(DoviP5FallbackShader.isDoviP5ShaderPath(pqPath!), isTrue);
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('applier gates VO switches, protects active gpu-next, rolls back gpu-dumb-mode safely, and honors cancellation', () async {
      final tmp = await Directory.systemTemp.createTemp('fira_dovi_applier_');
      try {
        // 1. preferGpuOnly with fallback disabled must NOT mutate mediacodec_embed / gpu-next.
        final disabledSets = <String, String>{};
        final disabledRes = await DoviP5MpvApplier.applyFix(
          _DummyPlayer(),
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
            enableDoviP5ShaderFallback: false,
          ),
          isAndroidOverride: true,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'mediacodec_embed',
            'hwdec-current' => 'mediacodec',
            'glsl-shaders' => '',
            _ => null,
          },
          setPropertyOverride: (k, v) async => disabledSets[k] = v,
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
        );
        expect(disabledRes, DoviP5FixResult.none);
        expect(disabledSets.containsKey('vo'), isFalse);
        expect(disabledSets.containsKey('vid'), isFalse);
        expect(disabledSets.containsKey('gpu-api'), isFalse);

        // 2. Active gpu-next must NOT be downgraded when hwdec-current stays on HW (timeout).
        final timeoutSets = <String, String>{};
        final timeoutCmds = <List<String>>[];
        final stale = '/tmp/fira_dovi_shaders/fira_dovi_p5_bt2020_203nits.glsl';
        final timeoutRes = await DoviP5MpvApplier.applyFix(
          _DummyPlayer(),
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.auto,
            enableDoviP5ShaderFallback: true,
          ),
          isAndroidOverride: true,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'gpu-next',
            'hwdec-current' => 'mediacodec',
            'glsl-shaders' => stale,
            _ => null,
          },
          setPropertyOverride: (k, v) async => timeoutSets[k] = v,
          commandOverride: (args) async => timeoutCmds.add(args),
          shaderCacheDirOverride: tmp,
        );
        expect(timeoutRes, DoviP5FixResult.cleanedUp);
        expect(timeoutSets['vo'], isNot('gpu'));
        expect(
          timeoutCmds.any((c) => c.length == 4 && c[2] == 'remove' && c[3] == stale),
          isTrue,
        );
        expect(
          timeoutCmds.any((c) => c.length == 4 && c[2] == 'append'),
          isFalse,
        );

        // 3. Active gpu-next with customMpvConf pinning hwdec returns libplaceboGpuNext immediately without downgrade.
        final pinnedSets = <String, String>{};
        final pinnedRes = await DoviP5MpvApplier.applyFix(
          _DummyPlayer(),
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.auto,
            enableDoviP5ShaderFallback: true,
            customMpvConf: 'hwdec=mediacodec',
          ),
          isAndroidOverride: true,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'gpu-next',
            'hwdec-current' => 'mediacodec',
            'glsl-shaders' => '',
            _ => null,
          },
          setPropertyOverride: (k, v) async => pinnedSets[k] = v,
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
        );
        expect(pinnedRes, DoviP5FixResult.libplaceboGpuNext);
        expect(pinnedSets.containsKey('vo'), isFalse);

        // 4. gpu-dumb-mode rollback never sets 'yes' on desktop or Android HW vo=gpu when prior != 'yes',
        //    but DOES restore 'yes' when prior gpu-dumb-mode was 'yes'.
        Future<List<String>> runFailedAttach({
          required bool isAndroid,
          required FiraHwdecMode hwdecMode,
          required String? priorDumbMode,
        }) async {
          final writes = <String>[];
          await DoviP5MpvApplier.applyPortableShaderDetailed(
            _DummyPlayer(),
            settings: PlayerEngineSettings(
              enableDoviP5ShaderFallback: true,
              hwdecMode: hwdecMode,
            ),
            isAndroidOverride: isAndroid,
            getPropertyOverride: (key) async => switch (key) {
              'current-tracks/video/dolby-vision-profile' => '5',
              'current-vo' => 'gpu',
              'hwdec-current' => isAndroid ? 'mediacodec' : 'd3d11va',
              'video-params/pixelformat' => 'p010',
              'gpu-dumb-mode' => priorDumbMode,
              'glsl-shaders' => '',
              _ => null,
            },
            setPropertyOverride: (k, v) async {
              if (k == 'gpu-dumb-mode') writes.add(v);
              if (k == 'glsl-shaders') throw StateError('attach failed');
            },
            commandOverride: (_) async => throw StateError('append failed'),
            shaderCacheDirOverride: tmp,
          );
          return writes;
        }

        expect(
          await runFailedAttach(
            isAndroid: false,
            hwdecMode: FiraHwdecMode.auto,
            priorDumbMode: 'no',
          ),
          isEmpty,
        );
        expect(
          await runFailedAttach(
            isAndroid: false,
            hwdecMode: FiraHwdecMode.auto,
            priorDumbMode: null,
          ),
          ['no'],
        );
        expect(
          await runFailedAttach(
            isAndroid: true,
            hwdecMode: FiraHwdecMode.auto,
            priorDumbMode: null,
          ),
          ['no'],
        );
        expect(
          await runFailedAttach(
            isAndroid: false,
            hwdecMode: FiraHwdecMode.auto,
            priorDumbMode: 'yes',
          ),
          ['no', 'yes'],
        );

        // 5. Android vo=gpu passes observed hwdec-current (not hardcoded 'no'),
        //    so HW-pinned failure does NOT trigger Android SW dumb-mode restore.
        final hwPinDumbWrites = <String>[];
        final hwPinRes = await DoviP5MpvApplier.applyFix(
          _DummyPlayer(),
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.gpu,
            enableDoviP5ShaderFallback: true,
            customMpvConf: 'hwdec=mediacodec',
          ),
          isAndroidOverride: true,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'gpu',
            'hwdec-current' => 'mediacodec',
            'video-params/pixelformat' => 'p010',
            'glsl-shaders' => '',
            _ => null,
          },
          setPropertyOverride: (k, v) async {
            if (k == 'gpu-dumb-mode') hwPinDumbWrites.add(v);
            if (k == 'glsl-shaders') throw StateError('attach failed');
          },
          commandOverride: (_) async => throw StateError('append failed'),
          shaderCacheDirOverride: tmp,
        );
        expect(hwPinRes, DoviP5FixResult.none);
        expect(hwPinDumbWrites, ['no']);

        // 6. isCancelled stops applyFix before any mutation.
        final cancelledWrites = <String, String>{};
        final cancelledRes = await DoviP5MpvApplier.applyFix(
          _DummyPlayer(),
          settings: const PlayerEngineSettings(
            enableDoviP5ShaderFallback: true,
          ),
          isAndroidOverride: true,
          isCancelled: () => true,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'gpu',
            'hwdec-current' => 'mediacodec',
            _ => null,
          },
          setPropertyOverride: (k, v) async => cancelledWrites[k] = v,
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
        );
        expect(cancelledRes, DoviP5FixResult.none);
        expect(cancelledWrites, isEmpty);

        // 7. Overlapping applyFix on the same player supersedes the earlier call.
        final sharedPlayer = _DummyPlayer();
        final gate = Completer<String?>();
        final firstWrites = <String, String>{};
        final firstFuture = DoviP5MpvApplier.applyFix(
          sharedPlayer,
          settings: const PlayerEngineSettings(
            enableDoviP5ShaderFallback: true,
          ),
          isAndroidOverride: true,
          getPropertyOverride: (key) =>
              key == 'current-tracks/video/dolby-vision-profile'
                  ? gate.future
                  : Future.value('gpu'),
          setPropertyOverride: (k, v) async => firstWrites[k] = v,
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
        );
        final secondRes = await DoviP5MpvApplier.applyFix(
          sharedPlayer,
          settings: const PlayerEngineSettings(
            enableDoviP5ShaderFallback: false,
          ),
          isAndroidOverride: true,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'mediacodec_embed',
            'glsl-shaders' => '',
            _ => null,
          },
          setPropertyOverride: (_, _) async {},
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
        );
        gate.complete('5');
        final firstRes = await firstFuture;
        expect(secondRes, DoviP5FixResult.none);
        expect(firstRes, DoviP5FixResult.none);
        expect(firstWrites, isEmpty);

        // 8. Failed vo=gpu-next switch with shader fallback disabled rolls back mutated props
        final rollbackPlayer = _DummyPlayer();
        final rollbackProps = <String, String>{
          'current-tracks/video/dolby-vision-profile': '5',
          'current-vo': 'mediacodec_embed',
          'vo': 'mediacodec_embed',
          'gpu-api': 'opengl',
          'hwdec-current': 'mediacodec',
          'hwdec': 'mediacodec,mediacodec-copy',
          'vd-lavc-threads': '4',
          'target-colorspace-hint': 'auto',
          'glsl-shaders': '',
        };
        final rollbackLog = <String>[];
        final failedOutcome = await DoviP5MpvApplier.applyFixDetailed(
          rollbackPlayer,
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.auto,
            enableDoviP5ShaderFallback: false,
          ),
          isAndroidOverride: true,
          getPropertyOverride: (k) async => rollbackProps[k],
          setPropertyOverride: (k, v) async {
            rollbackLog.add('$k=$v');
            rollbackProps[k] = v;
          },
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
        );
        expect(failedOutcome.result, DoviP5FixResult.none);
        expect(failedOutcome.resolvedProfile, 5);
        expect(rollbackProps['vo'], 'mediacodec_embed');
        expect(rollbackProps['gpu-api'], 'opengl');
        expect(rollbackProps['hwdec'], 'mediacodec,mediacodec-copy');
        expect(rollbackProps['vd-lavc-threads'], '4');
        expect(rollbackProps['target-colorspace-hint'], 'auto');
        expect(rollbackLog, contains('vo=gpu-next'));
        expect(rollbackLog.last, 'vo=mediacodec_embed');

        // 9. Successful P5 gpu-next switch restores prior VO/hwdec when transitioning to non-P5
        final editionPlayer = _DummyPlayer();
        final editionProps = <String, String>{
          'current-tracks/video/dolby-vision-profile': '5',
          'current-vo': 'mediacodec_embed',
          'vo': 'mediacodec_embed',
          'gpu-api': 'opengl',
          'hwdec-current': 'mediacodec',
          'hwdec': 'mediacodec',
          'vd-lavc-threads': '4',
          'target-colorspace-hint': 'auto',
          'glsl-shaders': '',
        };
        final p5Active = await DoviP5MpvApplier.applyFixDetailed(
          editionPlayer,
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.auto,
          ),
          isAndroidOverride: true,
          getPropertyOverride: (k) async => editionProps[k],
          setPropertyOverride: (k, v) async {
            editionProps[k] = v;
            if (k == 'vo') editionProps['current-vo'] = v;
            if (k == 'hwdec') editionProps['hwdec-current'] = v;
          },
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
        );
        expect(p5Active.result, DoviP5FixResult.libplaceboGpuNext);
        expect(p5Active.resolvedProfile, 5);
        expect(editionProps['vo'], 'gpu-next');
        expect(editionProps['hwdec'], 'no');

        // Now switch edition to DV Profile 8 -> restores prior vo/gpu-api/hwdec
        editionProps['current-tracks/video/dolby-vision-profile'] = '8';
        final nonP5Res = await DoviP5MpvApplier.applyFixDetailed(
          editionPlayer,
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.auto,
          ),
          isAndroidOverride: true,
          getPropertyOverride: (k) async => editionProps[k],
          setPropertyOverride: (k, v) async => editionProps[k] = v,
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
        );
        expect(nonP5Res.result, DoviP5FixResult.cleanedUp);
        expect(nonP5Res.resolvedProfile, 8);
        expect(editionProps['vo'], 'mediacodec_embed');
        expect(editionProps['gpu-api'], 'opengl');
        expect(editionProps['hwdec'], 'mediacodec');
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('DoviP5MpvApplier exposes explicit experimental static shader tier, verification level & structured diagnostic logs', () async {
      final tmp = await Directory.systemTemp.createTemp('fira_dovi_tiers_');
      try {
        final logs = <String>[];
        final attached = <String>[];

        // 1. Non-Android P5 on vo=gpu -> explicitly marked experimentalStaticIptPqShader (no dynamic RPU)
        final nonAndroidOutcome = await DoviP5MpvApplier.applyFixDetailed(
          _DummyPlayer(),
          settings: const PlayerEngineSettings(enableDoviP5ShaderFallback: true),
          isAndroidOverride: false,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'gpu',
            'video-params/colormatrix' => 'dolbyvision',
            'video-params/pixelformat' => 'yuv420p10le',
            'glsl-shaders' => attached.join(';'),
            _ => null,
          },
          setPropertyOverride: (_, _) async {},
          commandOverride: (args) async {
            if (args.length == 4 && args[2] == 'append') {
              attached.add(args[3]);
            }
          },
          shaderCacheDirOverride: tmp,
          diagnosticLogOverride: logs.add,
        );
        expect(nonAndroidOutcome.result, DoviP5FixResult.portableGlslShader);
        expect(
          nonAndroidOutcome.mitigationTier,
          DoviP5MitigationTier.experimentalStaticIptPqShader,
        );
        expect(nonAndroidOutcome.isExperimentalFallback, isTrue);
        expect(nonAndroidOutcome.hasVerifiedDoviP5Output, isFalse);
        expect(
          nonAndroidOutcome.tierStatusLabel,
          'Experimental static IPT-PQ-C2 shader (no dynamic RPU)',
        );
        expect(nonAndroidOutcome.voCurrent, 'gpu');
        expect(nonAndroidOutcome.isAndroid, isFalse);
        expect(
          nonAndroidOutcome.toDiagnosticMap()['mitigationTier'],
          'experimental_static_ipt_pq_shader',
        );
        expect(nonAndroidOutcome.toDiagnosticMap()['isExperimentalFallback'], isTrue);
        expect(logs, hasLength(1));
        expect(logs.single, contains('tier=experimental_static_ipt_pq_shader'));
        expect(logs.single, contains('experimental=true'));
        expect(logs.single, contains('no dynamic RPU'));

        // 2. Android P5 on vo=gpu-next with build-time-only libdovi manifest -> NOT verified output
        logs.clear();
        const buildOnlyCap = MpvDoviBuildCapability(
          schema: 'fira.dovi-capability.v2',
          verificationScope: 'build_time_only',
          manifestPresent: true,
          libplaceboDoviEnabled: true,
          libplaceboLibdoviEnabled: true,
          libdoviVersion: '3.5.0',
          buildSupportsDovi: true,
          buildHasLibdoviSymbols: true,
          rpuParserAvailable: true,
        );
        final androidBuildOnly = await DoviP5MpvApplier.applyFixDetailed(
          _DummyPlayer(),
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.auto,
          ),
          isAndroidOverride: true,
          buildCapabilityOverride: buildOnlyCap,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'gpu-next',
            'hwdec-current' => 'no',
            'glsl-shaders' => '',
            _ => null,
          },
          setPropertyOverride: (_, _) async {},
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
          diagnosticLogOverride: logs.add,
        );
        expect(androidBuildOnly.result, DoviP5FixResult.libplaceboGpuNext);
        expect(
          androidBuildOnly.mitigationTier,
          DoviP5MitigationTier.libplaceboLibdoviReshaping,
        );
        expect(
          androidBuildOnly.verificationLevel,
          MpvDoviVerificationLevel.buildTimeLibdoviAvailable,
        );
        expect(androidBuildOnly.isExperimentalFallback, isFalse);
        expect(androidBuildOnly.hasBuildTimeLibdoviPath, isTrue);
        expect(androidBuildOnly.hasRuntimeVerifiedDoviRpu, isFalse);
        expect(androidBuildOnly.hasVerifiedDoviP5Output, isFalse);
        expect(
          androidBuildOnly.tierStatusLabel,
          'Build includes libdovi / gpu-next active (unverified output)',
        );
        expect(logs.single, contains('tier=libplacebo_libdovi_reshaping'));
        expect(logs.single, contains('verification=buildTimeLibdoviAvailable'));

        // 3. Android P5 on vo=gpu-next WITHOUT libdovi build capability -> marked experimental fallback
        const missingLibdoviCap = MpvDoviBuildCapability(
          schema: 'fira.dovi-capability.v2',
          manifestPresent: true,
          buildSupportsDovi: true,
          buildHasLibdoviSymbols: false,
          rpuParserAvailable: false,
        );
        final androidMissingLibdovi = await DoviP5MpvApplier.applyFixDetailed(
          _DummyPlayer(),
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.auto,
          ),
          isAndroidOverride: true,
          buildCapabilityOverride: missingLibdoviCap,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'gpu-next',
            'hwdec-current' => 'no',
            'glsl-shaders' => '',
            _ => null,
          },
          setPropertyOverride: (_, _) async {},
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
          diagnosticLogOverride: (_) {},
        );
        expect(androidMissingLibdovi.result, DoviP5FixResult.libplaceboGpuNext);
        expect(
          androidMissingLibdovi.mitigationTier,
          DoviP5MitigationTier.unmitigatedFallback,
        );
        expect(androidMissingLibdovi.isExperimentalFallback, isTrue);
        expect(androidMissingLibdovi.hasVerifiedDoviP5Output, isFalse);

        // 4. Android P5 on vo=gpu-next with FULL runtime + pixel + HDR verification -> Verified DoVi P5 HDR output
        final verifiedCap = buildOnlyCap.copyWith(
          rpuRuntimeParsed: true,
          rpuApplied: true,
          reshapingVerified: true,
          pixelOutputVerified: true,
          hdrOutputVerified: true,
        );
        final androidVerified = await DoviP5MpvApplier.applyFixDetailed(
          _DummyPlayer(),
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.auto,
          ),
          isAndroidOverride: true,
          buildCapabilityOverride: verifiedCap,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'current-vo' => 'gpu-next',
            'hwdec-current' => 'no',
            'glsl-shaders' => '',
            _ => null,
          },
          setPropertyOverride: (_, _) async {},
          commandOverride: (_) async {},
          shaderCacheDirOverride: tmp,
          diagnosticLogOverride: (_) {},
        );
        expect(androidVerified.hasVerifiedDoviP5Output, isTrue);
        expect(
          androidVerified.verificationLevel,
          MpvDoviVerificationLevel.verifiedDoviP5Output,
        );
        expect(androidVerified.tierStatusLabel, 'Verified DoVi P5 HDR output');
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });
}

class _DummyPlayer implements Player {
  @override
  PlatformPlayer? get platform => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
