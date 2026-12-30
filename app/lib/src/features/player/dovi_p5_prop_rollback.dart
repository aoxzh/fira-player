// SPDX-License-Identifier: MPL-2.0
// Outcome model, per-Player property snapshot/rollback, and stale shader
// cleanup helpers supporting `DoviP5MpvApplier`.

import 'package:flutter/foundation.dart' show immutable;
import 'package:media_kit/media_kit.dart';

import 'dovi_p5_fallback_shader.dart';
import 'mpv_dovi_build_capability.dart';
import 'player_engine.dart';

/// Detailed result of Dolby Vision Profile 5 remediation including build-level
/// `libdovi` RPU verification telemetry from the capability manifest.
@immutable
class DoviP5FixOutcome {
  const DoviP5FixOutcome({
    required this.result,
    this.buildCapability,
    this.resolvedProfile,
  });

  static const DoviP5FixOutcome none = DoviP5FixOutcome(
    result: DoviP5FixResult.none,
  );

  final DoviP5FixResult result;
  final MpvDoviBuildCapability? buildCapability;
  final int? resolvedProfile;

  bool get hasVerifiedLibdoviRpu =>
      buildCapability?.hasVerifiedLibdoviRpu ?? false;

  String get capabilitySummary =>
      buildCapability?.statusSummary ?? 'unverified build (no capability manifest)';
}

/// Captures the pre-mutation values of mpv properties modified by DoVi P5
/// remediation for a single [Player] instance.
class DoviP5MutatedPropsSnapshot {
  final Map<String, String> priorValues = <String, String>{};

  bool get isEmpty => priorValues.isEmpty;
}

/// Manages per-[Player] snapshots and ordered rollback/restore for DoVi P5 fixes.
abstract final class DoviP5PropRollback {
  static final Expando<DoviP5MutatedPropsSnapshot> _snapshots =
      Expando<DoviP5MutatedPropsSnapshot>('fira_dovi_p5_mutated_props');

  static const List<String> _restoreOrder = <String>[
    'gpu-api',
    'target-colorspace-hint',
    'vd-lavc-threads',
    'hwdec',
    'vo',
  ];

  /// Records [key]'s pre-mutation value once per [Player] before mutating it.
  static Future<void> snapshotBeforeMutate(
    Player player,
    String key, {
    String? fallbackValue,
    required Future<String?> Function(String name) getProp,
  }) async {
    final snap = _snapshots[player] ??= DoviP5MutatedPropsSnapshot();
    if (snap.priorValues.containsKey(key)) return;
    final current = (await getProp(key))?.trim();
    final effective = (current != null && current.isNotEmpty)
        ? current
        : fallbackValue?.trim();
    if (effective != null && effective.isNotEmpty) {
      snap.priorValues[key] = effective;
    }
  }

  /// Records [key]'s value before mutating and then writes [nextValue].
  static Future<bool> snapshotAndSet(
    Player player,
    String key,
    String nextValue, {
    String? fallbackPriorValue,
    required Future<String?> Function(String name) getProp,
    required Future<bool> Function(String name, String value) setProp,
  }) async {
    await snapshotBeforeMutate(
      player,
      key,
      fallbackValue: fallbackPriorValue,
      getProp: getProp,
    );
    return setProp(key, nextValue);
  }

  /// Restores any previously snapshotted keys (skipping keys pinned in
  /// [customProps]) in safe order (`gpu-api`/`hwdec` before `vo`) and clears
  /// the snapshot. Returns `true` if at least one property was restored.
  static Future<bool> restoreAndClear(
    Player player, {
    required Map<String, String> customProps,
    required Future<bool> Function(String name, String value) setProp,
    Set<String>? onlyKeys,
  }) async {
    final snap = _snapshots[player];
    if (snap == null || snap.isEmpty) {
      _snapshots[player] = null;
      return false;
    }
    var restoredAny = false;
    final keysToRestore = <String>[
      for (final k in _restoreOrder)
        if (snap.priorValues.containsKey(k) &&
            (onlyKeys == null || onlyKeys.contains(k)))
          k,
      for (final k in snap.priorValues.keys)
        if (!_restoreOrder.contains(k) &&
            (onlyKeys == null || onlyKeys.contains(k)))
          k,
    ];
    for (final key in keysToRestore) {
      final prior = snap.priorValues.remove(key);
      if (prior == null || customProps.containsKey(key)) continue;
      if (await setProp(key, prior)) {
        restoredAny = true;
      }
    }
    if (snap.isEmpty) {
      _snapshots[player] = null;
    }
    return restoredAny;
  }

  /// Removes stale `fira_dovi_p5_*` shaders and restores `gpu-dumb-mode=yes`
  /// on Android SW `vo=gpu` when appropriate.
  static Future<bool> removeStaleShadersAndRestoreGpuDumbMode(
    Player player, {
    required PlayerEngineSettings settings,
    required bool isAndroid,
    required bool isWindows,
    required String? voCurrent,
    required String? hwCurrent,
    required Map<String, String> customProps,
    required Expando<bool> gpuDumbModeDisabledFlag,
    required Future<String?> Function(String name) getProp,
    required Future<bool> Function(String name, String value) setProp,
    required Future<bool> Function(List<String> args) runCmd,
  }) async {
    final rawExisting = await getProp('glsl-shaders');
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
      if (await runCmd(['change-list', 'glsl-shaders', 'remove', s])) {
        removedAny = true;
      }
    }
    if (!removedAny && stale.isNotEmpty && rawExisting != null) {
      final remaining = existingShaders
          .where((p) => !DoviP5FallbackShader.isDoviP5ShaderPath(p))
          .toList(growable: false);
      final sep = isWindows ? ';' : ':';
      removedAny = await setProp('glsl-shaders', remaining.join(sep));
    }
    DoviP5FallbackShader.setActiveShaderPathFor(player, null);

    final wasDisabledByUs = gpuDumbModeDisabledFlag[player] == true;
    gpuDumbModeDisabledFlag[player] = null;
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
        await setProp('gpu-dumb-mode', 'yes');
      }
    }
    return removedAny;
  }

  /// Clears stored snapshot state without writing back to mpv.
  static void clear(Player player) {
    _snapshots[player] = null;
  }

  /// Convenience test/diagnostics check for whether [player] has an active snapshot.
  static bool hasSnapshot(Player player) =>
      _snapshots[player]?.isEmpty == false;
}
