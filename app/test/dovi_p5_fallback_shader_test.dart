import 'dart:io';

import 'package:fira_player/src/features/player/anime4k_shaders.dart';
import 'package:fira_player/src/features/player/dovi_p5_fallback_shader.dart';
import 'package:fira_player/src/features/player/player_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

void main() {
  group('DoviP5FallbackShader eligibility guardrails', () {
    test('accepts 10-bit Dolby Vision Profile 5 on vo=gpu and ANGLE/libmpv', () {
      for (final vo in ['gpu', 'libmpv', 'opengl', '']) {
        final res = DoviP5FallbackShader.evaluateEligibility(
          enabled: true,
          dolbyVisionProfile: 5,
          voCurrent: vo,
          colorMatrix: 'dolbyvision',
          videoPrimaries: 'bt.2020',
          videoGamma: 'pq',
          pixelFormat: 'yuv420p10le',
        );
        expect(res.shouldApply, isTrue, reason: 'Expected eligible for vo=$vo');
        expect(res.reason, DoviP5EligibilityReason.eligible);
        expect(res.assumedInputMatrix, DoviP5InputMatrix.bt2020);
      }

      // Explicit ipt-pq-c2 matrix with bt709 tag selects bt709 inverse matrix.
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

    test('skips when disabled or when gpu-next / mediacodec_embed handles DoVi natively', () {
      expect(
        DoviP5FallbackShader.evaluateEligibility(
          enabled: false,
          dolbyVisionProfile: 5,
          voCurrent: 'gpu',
          pixelFormat: 'p010',
        ).reason,
        DoviP5EligibilityReason.disabledBySetting,
      );

      expect(
        DoviP5FallbackShader.evaluateEligibility(
          enabled: true,
          dolbyVisionProfile: 5,
          voCurrent: 'gpu-next',
          pixelFormat: 'p010',
        ).reason,
        DoviP5EligibilityReason.nativeLibplaceboSupported,
      );

      expect(
        DoviP5FallbackShader.evaluateEligibility(
          enabled: true,
          dolbyVisionProfile: 5,
          voCurrent: 'mediacodec_embed',
          pixelFormat: 'p010',
        ).reason,
        DoviP5EligibilityReason.nativeMediaCodecSurface,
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

    test('MpvEngineConfigurator falls back to portable shader on vo=gpu and skips on gpu-next/HDR10', () async {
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
        final unknownListCommands = <List<String>>[];
        final appliedUnknown =
            await MpvEngineConfigurator.applyPortableDoviP5ShaderFallback(
              fakePlayer,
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
      } finally {
        await tmp.delete(recursive: true);
      }
    });

    test('PlayerEngineSettings persists enableDoviP5ShaderFallback cleanly', () {
      const defaults = PlayerEngineSettings();
      expect(defaults.enableDoviP5ShaderFallback, isTrue);

      final disabled = defaults.copyWith(enableDoviP5ShaderFallback: false);
      expect(
        PlayerEngineSettings.fromJson(disabled.toJson()).enableDoviP5ShaderFallback,
        isFalse,
      );
      expect(
        PlayerEngineSettings.fromJson(const {}).enableDoviP5ShaderFallback,
        isTrue,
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
        // Simulate async VO reinit: current-vo STILL returns 'gpu' throughout this call.
        final res = await MpvEngineConfigurator.applyDolbyVisionProfile5Fix(
          fakePlayer,
          settings: const PlayerEngineSettings(
            androidVideoRenderer: FiraAndroidVideoRenderer.auto,
            enableDoviP5ShaderFallback: true,
          ),
          isAndroidOverride: true,
          getPropertyOverride: (key) async => switch (key) {
            'current-tracks/video/dolby-vision-profile' => '5',
            'hwdec-current' => 'mediacodec-copy',
            'current-vo' => 'gpu',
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
        expect(setProps['vo'], 'gpu-next');
        expect(setProps['hwdec'], 'no');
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
  });
}

class _DummyPlayer implements Player {
  @override
  PlatformPlayer? get platform => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
