// Modal launcher for the Unified 4-Tab Cinema Player Drawer, extracted from
// player_unified_drawer.dart so every player file stays well below 1000 lines
// and passes explicit skip-marker & audio-EQ callbacks (zero static globals).

import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'anime4k_shaders.dart';
import 'player_audio_devices.dart';
import 'player_cinema_drawers.dart';
import 'player_dual_subtitle_helper.dart';
import 'player_engine.dart';
import 'player_gesture_prefs.dart';
import 'player_osd_hover_region.dart';
import 'player_pro_controls.dart';
import 'player_subtitle_nav.dart';
import 'player_unified_drawer.dart';
import 'player_video_dsp.dart';
import 'series_skip_preferences.dart';
import 'subtitle_style_sheet.dart';
import 'windows_hdr_chrome_sync.dart';

/// Presents the Unified 4-Tab Cinema Player Drawer inside an adaptive Liquid Glass sheet.
Future<void> showPlayerUnifiedDrawer(
  BuildContext context, {
  Player? player,
  Player Function()? getPlayer,
  ValueListenable<int>? playerGenerationListenable,
  Stream<Tracks>? extraTracksStream,
  Stream<Track>? extraActiveTrackStream,
  Stream<Tracks>? Function()? getExtraTracksStream,
  Stream<Track>? Function()? getExtraActiveTrackStream,
  PlayerDrawerTab initialTab = PlayerDrawerTab.playback,
  required double Function() getSpeed,
  required List<double> speedSteps,
  required PlayerAbRepeatState Function() getAbRepeat,
  required PlayerSleepTimerController sleepTimer,
  required SeriesSkipPreference Function() getSeriesSkip,
  VoidCallback? onMarkIntroHere,
  VoidCallback? onMarkOutroHere,
  required double Function() getVideoZoom,
  required FiraVideoFit Function() getVideoFit,
  required FiraShaderPreset Function() getShaderPreset,
  required bool Function() getShaderOnlySub4k,
  required FiraVideoEqState Function() getVideoEq,
  required Tracks Function() getTracks,
  required Track Function() getActiveTrack,
  required List<FiraExternalSubtitle> externalSubtitles,
  List<FiraExternalSubtitle> Function()? getExternalSubtitles,
  required double Function() getAudioDelaySec,
  required double Function() getSubDelaySec,
  required PlayerAudioEnhanceState Function() getAudioEnhance,
  String? Function()? getSecondarySubId,
  FutureOr<void> Function(String?)? onSecondarySubChanged,
  int Function()? getSecondarySubPos,
  double Function()? getSecondarySubDelaySec,
  ValueChanged<int>? onSecondarySubPosChanged,
  ValueChanged<double>? onSecondarySubDelayChanged,
  FiraSecondarySubAssOverride Function()? getSecondarySubAssOverride,
  ValueChanged<FiraSecondarySubAssOverride>? onSecondarySubAssOverrideChanged,
  VoidCallback? onSwitchToLibmpv,
  VoidCallback? onPreviousSubtitleLine,
  VoidCallback? onRepeatSubtitleLine,
  VoidCallback? onNextSubtitleLine,
  FiraSubtitleEncoding Function()? getSubtitleEncoding,
  ValueChanged<FiraSubtitleEncoding>? onSubtitleEncodingChanged,
  List<FiraAudioDevice> Function()? getAudioOutputDevices,
  String Function()? getActiveAudioOutputDevice,
  Future<void> Function(String deviceName)? onSelectAudioOutputDevice,
  Future<void> Function()? onRefreshAudioOutputDevices,
  ValueChanged<FiraVideoEqState>? onVideoEqChanged,
  double Function()? getSharpen,
  ValueChanged<double>? onSharpenChanged,
  FiraVideoCropPreset Function()? getCropPreset,
  ValueChanged<FiraVideoCropPreset>? onCropPresetChanged,
  PlayerVideoTransform Function()? getVideoTransform,
  ValueChanged<PlayerVideoTransform>? onVideoTransformChanged,
  FiraVideoPanState Function()? getVideoPan,
  VoidCallback? onResetPan,
  FiraDeinterlaceMode Function()? getDeinterlaceMode,
  ValueChanged<FiraDeinterlaceMode>? onDeinterlaceModeChanged,
  FiraMedia3DspPolicyResult? Function()? getMedia3DspNotice,
  int Function()? getBookmarkCount,
  VoidCallback? onOpenBookmarks,
  List<FiraMediaEdition> Function()? getEditions,
  ValueChanged<int>? onSelectEdition,
  bool Function()? getIsRecording,
  Future<void> Function()? onToggleRecording,
  bool Function()? getIsMedia3Active,
  bool Function()? getIsNativeHdrMpvActive,
  bool Function()? getIsPcNativeHdrActive,
  bool Function()? getIsAdrenoPcHdrActive,
  Future<T> Function<T>(Future<T> modal)? wrapNestedModal,
  Set<String> Function()? getDeletableSubtitleUris,
  Future<void> Function(FiraExternalSubtitle sub)? onDeleteDownloadedSubtitle,
  VoidCallback? onBrowseRemoteSubtitles,
  String? qualityLabel,
  bool hasRouteSwitcher = false,
  bool hasChapters = false,
  bool hasQueue = false,
  required ValueChanged<double> onSelectSpeed,
  required VoidCallback onSetPointA,
  required VoidCallback onSetPointB,
  required VoidCallback onClearAb,
  required ValueChanged<SeriesSkipPreference> onSeriesSkipChanged,
  required ValueChanged<double> onVideoZoomChanged,
  required ValueChanged<FiraVideoFit> onVideoFitChanged,
  required ValueChanged<FiraShaderPreset> onShaderPresetChanged,
  required ValueChanged<bool> onShaderOnlySub4kChanged,
  required ValueChanged<AudioTrack> onSelectAudioTrack,
  required ValueChanged<double> onAudioDelayChanged,
  required ValueChanged<PlayerAudioEnhanceState> onAudioEnhanceChanged,
  required FutureOr<void> Function(SubtitleTrack) onSelectSubtitleTrack,
  required ValueChanged<double> onSubDelayChanged,
  required VoidCallback onEngineApplied,
  VoidCallback? onOpenQuality,
  VoidCallback? onOpenRoutes,
  VoidCallback? onOpenChapters,
  VoidCallback? onOpenQueue,
  VoidCallback? onOpenAdvancedEngine,
  VoidCallback? onOpenShaderStudio,
  VoidCallback? onSearchOnlineSubtitles,
  VoidCallback? onAiTranslateBilingual,
  VoidCallback? onOpenSubtitleStyleSheet,
}) {
  assert(player != null || getPlayer != null);
  Player currentPlayer() => getPlayer?.call() ?? player!;

  Widget buildDrawerHost(BuildContext sheetCtx) => LivePlayerDrawerStreamHost(
    player: currentPlayer(),
    extraTracksStream: getExtraTracksStream?.call() ?? extraTracksStream,
    extraActiveTrackStream:
        getExtraActiveTrackStream?.call() ?? extraActiveTrackStream,
    builder: (ctx, triggerSheetRefresh) => Consumer(
      builder: (ctx, sheetRef, _) {
        final settings = sheetRef.watch(playerEngineSettingsProvider);
        final subStyle = sheetRef.watch(subtitleStyleConfigProvider);
        final gesturePrefs = sheetRef.watch(playerGesturePrefsProvider);
        final shaderStudioEnabled =
            sheetRef.watch(officialShaderStudioPluginProvider);
        final customShaderChain = sheetRef.watch(customShaderChainProvider);
        void setSheetState(VoidCallback fn) {
          fn();
          triggerSheetRefresh();
        }

        void popAndRun(VoidCallback? fn) {
          if (fn == null) return;
          Navigator.of(sheetCtx).pop();
          fn();
        }

        final drawer = PlayerUnifiedDrawer(
            initialTab: initialTab,
            settings: settings,
            speed: getSpeed(),
            speedSteps: speedSteps,
            abRepeat: getAbRepeat(),
            sleepTimer: sleepTimer,
            seriesSkip: getSeriesSkip(),
            onMarkIntroHere: onMarkIntroHere,
            onMarkOutroHere: onMarkOutroHere,
            videoZoom: getVideoZoom(),
            videoFit: getVideoFit(),
            shaderPreset: getShaderPreset(),
            shaderOnlySub4k: getShaderOnlySub4k(),
            videoEq: getVideoEq(),
            tracks: getTracks(),
            activeTrack: getActiveTrack(),
            externalSubtitles:
                getExternalSubtitles?.call() ?? externalSubtitles,
            audioDelaySec: getAudioDelaySec(),
            subDelaySec: getSubDelaySec(),
            audioEnhance: getAudioEnhance(),
            subtitleStyle: subStyle,
            secondarySubId: getSecondarySubId?.call(),
            onSecondarySubChanged: onSecondarySubChanged == null
                ? null
                : (id) {
                    unawaited(
                      Future<void>.sync(
                        () => onSecondarySubChanged(id),
                      ).whenComplete(() {
                        if (ctx.mounted) setSheetState(() {});
                      }),
                    );
                  },
            secondarySubPos:
                getSecondarySubPos?.call() ??
                DualSubtitleMpvControls.defaultSecondaryPos,
            secondarySubDelaySec: getSecondarySubDelaySec?.call() ?? 0.0,
            onSecondarySubPosChanged: onSecondarySubPosChanged == null
                ? null
                : (pos) {
                    onSecondarySubPosChanged(pos);
                    setSheetState(() {});
                  },
            onSecondarySubDelayChanged: onSecondarySubDelayChanged == null
                ? null
                : (sec) {
                    onSecondarySubDelayChanged(sec);
                    setSheetState(() {});
                  },
            secondarySubAssOverride:
                getSecondarySubAssOverride?.call() ??
                FiraSecondarySubAssOverride.no,
            onSecondarySubAssOverrideChanged:
                onSecondarySubAssOverrideChanged == null
                ? null
                : (m) {
                    onSecondarySubAssOverrideChanged(m);
                    setSheetState(() {});
                  },
            onSwitchToLibmpv: onSwitchToLibmpv == null
                ? null
                : () => popAndRun(onSwitchToLibmpv),
            onPreviousSubtitleLine: onPreviousSubtitleLine,
            onRepeatSubtitleLine: onRepeatSubtitleLine,
            onNextSubtitleLine: onNextSubtitleLine,
            subtitleEncoding:
                getSubtitleEncoding?.call() ?? FiraSubtitleEncoding.auto,
            onSubtitleEncodingChanged: onSubtitleEncodingChanged == null
                ? null
                : (enc) {
                    onSubtitleEncodingChanged(enc);
                    setSheetState(() {});
                  },
            audioOutputDevices: getAudioOutputDevices?.call() ?? const [],
            activeAudioOutputDevice:
                getActiveAudioOutputDevice?.call() ??
                FiraAudioDevice.autoDeviceName,
            onSelectAudioOutputDevice: onSelectAudioOutputDevice == null
                ? null
                : (name) {
                    unawaited(
                      onSelectAudioOutputDevice(name).then((_) {
                        if (ctx.mounted) setSheetState(() {});
                      }),
                    );
                  },
            onRefreshAudioOutputDevices: onRefreshAudioOutputDevices == null
                ? null
                : () {
                    unawaited(
                      onRefreshAudioOutputDevices().then((_) {
                        if (ctx.mounted) setSheetState(() {});
                      }),
                    );
                  },
            onVideoEqChanged: onVideoEqChanged == null
                ? null
                : (eq) {
                    onVideoEqChanged(eq);
                    setSheetState(() {});
                  },
            sharpen: getSharpen?.call() ?? 0.0,
            onSharpenChanged: onSharpenChanged == null
                ? null
                : (v) {
                    onSharpenChanged(v);
                    setSheetState(() {});
                  },
            cropPreset: getCropPreset?.call() ?? FiraVideoCropPreset.none,
            onCropPresetChanged: onCropPresetChanged == null
                ? null
                : (c) {
                    onCropPresetChanged(c);
                    setSheetState(() {});
                  },
            videoTransform:
                getVideoTransform?.call() ?? const PlayerVideoTransform(),
            onVideoTransformChanged: onVideoTransformChanged == null
                ? null
                : (t) {
                    onVideoTransformChanged(t);
                    setSheetState(() {});
                  },
            videoPan: getVideoPan?.call() ?? const FiraVideoPanState(),
            onResetPan: onResetPan == null
                ? null
                : () {
                    onResetPan();
                    setSheetState(() {});
                  },
            deinterlaceMode:
                getDeinterlaceMode?.call() ?? FiraDeinterlaceMode.auto,
            onDeinterlaceModeChanged: onDeinterlaceModeChanged == null
                ? null
                : (m) {
                    onDeinterlaceModeChanged(m);
                    setSheetState(() {});
                  },
            media3DspNotice: getMedia3DspNotice?.call(),
            bookmarkCount: getBookmarkCount?.call() ?? 0,
            onOpenBookmarks: onOpenBookmarks == null
                ? null
                : () => popAndRun(onOpenBookmarks),
            editions: getEditions?.call() ?? const [],
            onSelectEdition: onSelectEdition == null
                ? null
                : (id) {
                    onSelectEdition(id);
                    setSheetState(() {});
                  },
            isRecording: getIsRecording?.call() ?? false,
            onToggleRecording: onToggleRecording == null
                ? null
                : () {
                    unawaited(
                      onToggleRecording().then((_) {
                        if (ctx.mounted) setSheetState(() {});
                      }),
                    );
                  },
            isMedia3Active: getIsMedia3Active?.call() ?? false,
            deletableSubtitleUris:
                getDeletableSubtitleUris?.call() ?? const {},
            onDeleteDownloadedSubtitle: onDeleteDownloadedSubtitle == null
                ? null
                : (sub) async {
                    await onDeleteDownloadedSubtitle(sub);
                    if (ctx.mounted) setSheetState(() {});
                  },
            onBrowseRemoteSubtitles: onBrowseRemoteSubtitles == null
                ? null
                : () => popAndRun(onBrowseRemoteSubtitles),
            onResetSubtitleStyle: () {
              const def = SubtitleStyleConfig();
              unawaited(
                sheetRef.read(subtitleStyleConfigProvider.notifier).reset(),
              );
              if (!(getIsMedia3Active?.call() ?? false)) {
                unawaited(def.applyToPlayer(currentPlayer()));
              }
              setSheetState(() {});
            },
            qualityLabel: qualityLabel,
            hasRouteSwitcher: hasRouteSwitcher,
            hasChapters: hasChapters,
            hasQueue: hasQueue,
            gesturePrefs: gesturePrefs,
            onGesturePrefsChanged: (next) {
              unawaited(
                sheetRef
                    .read(playerGesturePrefsProvider.notifier)
                    .update(next),
              );
              if (!(getIsMedia3Active?.call() ?? false)) {
                unawaited(
                  PlayerGesturePrefs.applyToPlayer(currentPlayer(), next),
                );
              }
              setSheetState(() {});
            },
            onSettingsChanged: (next) {
              unawaited(
                sheetRef
                    .read(playerEngineSettingsProvider.notifier)
                    .update(next),
              );
              if (!(getIsMedia3Active?.call() ?? false)) {
                final activePlayer = currentPlayer();
                final isPcHdr = getIsPcNativeHdrActive?.call() ?? false;
                final isAnyNativeHdr = getIsNativeHdrMpvActive?.call() ?? false;
                unawaited(
                  MpvEngineConfigurator.applySettings(
                    activePlayer,
                    next,
                    subtitleStyle: subStyle,
                    preserveNativeHdrSurfaceProps: isAnyNativeHdr && !isPcHdr,
                    preservePcNativeHdrSurfaceProps: isPcHdr,
                    preserveAdrenoHdrComputePeak:
                        getIsAdrenoPcHdrActive?.call() ?? false,
                  ),
                );
                unawaited(
                  MpvEngineConfigurator.applyAudioOutput(
                    activePlayer,
                    passthroughMode: next.effectiveAudioPassthroughMode,
                    channelMode: next.audioChannelMode,
                    enhance: getAudioEnhance(),
                    loudnorm: next.audioLoudnorm,
                    audioPitchCorrection: next.audioPitchCorrection,
                    audioEq: next.audioEq,
                  ),
                );
              }
              onEngineApplied();
              setSheetState(() {});
            },
            onAudioEqChanged: (nextEq) {
              final nextSettings = settings.copyWith(audioEq: nextEq);
              unawaited(
                sheetRef
                    .read(playerEngineSettingsProvider.notifier)
                    .update(nextSettings),
              );
              if (!(getIsMedia3Active?.call() ?? false)) {
                unawaited(
                  MpvEngineConfigurator.applyAudioOutput(
                    currentPlayer(),
                    passthroughMode:
                        nextSettings.effectiveAudioPassthroughMode,
                    channelMode: nextSettings.audioChannelMode,
                    enhance: getAudioEnhance(),
                    loudnorm: nextSettings.audioLoudnorm,
                    audioPitchCorrection: nextSettings.audioPitchCorrection,
                    audioEq: nextEq,
                  ),
                );
              }
              setSheetState(() {});
            },
            onSelectSpeed: (s) {
              onSelectSpeed(s);
              setSheetState(() {});
            },
            onSetPointA: () {
              onSetPointA();
              setSheetState(() {});
            },
            onSetPointB: () {
              onSetPointB();
              setSheetState(() {});
            },
            onClearAb: () {
              onClearAb();
              setSheetState(() {});
            },
            onSeriesSkipChanged: (pref) {
              onSeriesSkipChanged(pref);
              setSheetState(() {});
            },
            onVideoZoomChanged: (z) {
              onVideoZoomChanged(z);
              setSheetState(() {});
            },
            onVideoFitChanged: (fit) {
              onVideoFitChanged(fit);
              setSheetState(() {});
            },
            onShaderPresetChanged: (preset) {
              onShaderPresetChanged(preset);
              setSheetState(() {});
            },
            onShaderOnlySub4kChanged: (v) {
              onShaderOnlySub4kChanged(v);
              setSheetState(() {});
            },
            onSelectAudioTrack: (t) {
              onSelectAudioTrack(t);
              setSheetState(() {});
            },
            onAudioDelayChanged: (d) {
              onAudioDelayChanged(d);
              setSheetState(() {});
            },
            onAudioEnhanceChanged: (enh) {
              onAudioEnhanceChanged(enh);
              setSheetState(() {});
            },
            onSelectSubtitleTrack: (t) {
              unawaited(
                Future<void>.sync(
                  () => onSelectSubtitleTrack(t),
                ).whenComplete(() {
                  if (ctx.mounted) setSheetState(() {});
                }),
              );
            },
            onSubDelayChanged: (d) {
              onSubDelayChanged(d);
              setSheetState(() {});
            },
            onSubtitleStyleChanged: (cfg) {
              unawaited(
                sheetRef
                    .read(subtitleStyleConfigProvider.notifier)
                    .update(cfg),
              );
              if (!(getIsMedia3Active?.call() ?? false)) {
                unawaited(cfg.applyToPlayer(currentPlayer()));
              }
              setSheetState(() {});
            },
            onOpenQuality:
                onOpenQuality == null ? null : () => popAndRun(onOpenQuality),
            onOpenRoutes:
                onOpenRoutes == null ? null : () => popAndRun(onOpenRoutes),
            onOpenChapters: onOpenChapters == null
                ? null
                : () => popAndRun(onOpenChapters),
            onOpenQueue:
                onOpenQueue == null ? null : () => popAndRun(onOpenQueue),
            onOpenAdvancedEngine: onOpenAdvancedEngine == null
                ? null
                : () => popAndRun(onOpenAdvancedEngine),
            onOpenShaderStudio:
                shaderStudioEnabled && onOpenShaderStudio != null
                ? () => popAndRun(onOpenShaderStudio)
                : null,
            customShaderCount: customShaderChain.shaderPaths.length,
            onSearchOnlineSubtitles: onSearchOnlineSubtitles == null
                ? null
                : () => popAndRun(onSearchOnlineSubtitles),
            onAiTranslateBilingual: onAiTranslateBilingual == null
                ? null
                : () => popAndRun(onAiTranslateBilingual),
            onOpenSubtitleStyleSheet: onOpenSubtitleStyleSheet == null
                ? null
                : () => popAndRun(onOpenSubtitleStyleSheet),
          );
          if (wrapNestedModal != null) {
            return WindowsHdrOverlayScope(
              trackModal: wrapNestedModal,
              child: drawer,
            );
          }
          return drawer;
        },
      ),
    );

  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (sheetCtx) => playerGenerationListenable == null
        ? buildDrawerHost(sheetCtx)
        : ValueListenableBuilder<int>(
            valueListenable: playerGenerationListenable,
            builder: (_, _, _) => buildDrawerHost(sheetCtx),
          ),
  );
}
