// 播放器会话辅助动作（媒体打开、轨道偏好读写、Connect 遥控命令、截图、AI 双语字幕、弹幕/投屏弹窗）。

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_player_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../cast/cast_device_sheet.dart';
import 'bluray_runtime.dart';
import 'danmaku_engine.dart';
import 'disc_menu_interactive_layer.dart';
import 'player_cinema_drawers.dart';
import 'player_danmaku_sheet.dart';
import 'player_engine.dart';
import 'player_features.dart';
import 'player_subtitle_lifecycle.dart';
import 'player_track_selection.dart';
import 'series_skip_preferences.dart';
import 'subtitle_pgs_probe.dart';
import 'subtitle_style_sheet.dart';
import 'subtitle_tools.dart';
import 'video_player_hud.dart';

export 'player_platform_session.dart';

/// 播放器安全停播与销毁引擎适配接口（便于纯 Dart 单元测试直接验证停播/销毁顺序与防竞态守卫）。
abstract class PlayerEngineControl {
  Future<void> setVolume(double volume);
  Future<void> pause();
  Future<void> stop();
  Future<void> dispose();
}

/// 包装真实 `media_kit` [Player] 的引擎控制适配器。
class MediaKitPlayerControl implements PlayerEngineControl {
  const MediaKitPlayerControl(this.player);
  final Player player;

  @override
  Future<void> setVolume(double volume) => player.setVolume(volume);

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> stop() => player.stop();

  @override
  Future<void> dispose() => player.dispose();
}

/// 播放器防泄漏停播与销毁协调器：
/// - 维护 `_isDisposed` 异步竞态守卫（任意 `await` 前后可检查）；
/// - 显式退出（返回键 / Esc / PopScope / 切集）立即 0ms 静音+暂停+停止；
/// - `dispose()` 保证优先安全停播并销毁底层 `libmpv`，任何外围清理抛错均不可阻断销毁。
class PlayerTeardownCoordinator {
  PlayerTeardownCoordinator(this._engine);

  final PlayerEngineControl _engine;
  bool _isDisposed = false;
  bool _disposeScheduled = false;

  bool get isDisposed => _isDisposed;
  bool get isDisposeScheduled => _disposeScheduled;

  /// 立即标记已退出并同步触发静音 → 暂停 → 停止（幂等、绝不抛异常）。
  Future<void> stopImmediately() {
    _isDisposed = true;
    return _silenceAndStop();
  }

  /// 保证停止并销毁底层播放器（幂等、隔离异常）；若提供 [beforeDispose]（如释放
  /// native `mpv_render_context`），严格在 `_engine.dispose()` 前完成（带超时保护）。
  Future<void> shutdownAndDispose({
    List<void Function()> safeCleanups = const [],
    Future<void> Function()? beforeDispose,
    Duration beforeDisposeTimeout = const Duration(seconds: 2),
  }) {
    _isDisposed = true;
    final Future<void> teardown;
    if (!_disposeScheduled) {
      _disposeScheduled = true;
      teardown = _silenceStopAndDispose(
        beforeDispose: beforeDispose,
        beforeDisposeTimeout: beforeDisposeTimeout,
      );
    } else {
      teardown = Future<void>.value();
    }
    for (final cleanup in safeCleanups) {
      try { cleanup(); } catch (_) {}
    }
    return teardown;
  }

  /// 在异步打开/切集等 `await` 完成后调用：若期间已退出则立即再次静音停止，防止竞态复活播放。
  Future<bool> abortIfDisposed() async {
    if (!_isDisposed) return false;
    await _silenceAndStop();
    return true;
  }

  Future<void> _silenceAndStop() async {
    try { await _engine.setVolume(0); } catch (_) {}
    try { await _engine.pause(); } catch (_) {}
    try { await _engine.stop(); } catch (_) {}
  }

  Future<void> _silenceStopAndDispose({
    Future<void> Function()? beforeDispose,
    Duration beforeDisposeTimeout = const Duration(seconds: 2),
  }) async {
    await _silenceAndStop();
    if (beforeDispose != null) {
      try { await beforeDispose().timeout(beforeDisposeTimeout); } catch (_) {}
    }
    try { await _engine.dispose(); } catch (_) {}
  }
}

/// 应用 libmpv 引擎配置、持久化字幕样式、DVD/蓝光光盘设备（如有）、打开媒体并挂载首选外挂字幕。
/// 全程检查 [isDisposed] / [isMounted]，若在 `await player.open()` 期间页面退出则立即静音并停播。
Future<bool> openPlayerMediaTarget({
  required Player player,
  required FiraPlaybackTarget target,
  required PlayerEngineSettings engineSettings,
  required bool autoPlay,
  required bool Function() isMounted,
  bool Function()? isDisposed,
  PlayerTeardownCoordinator? teardown,
  Map<String, String>? httpHeaders,
  OpticalDiscLaunchConfig? opticalDisc,
  BlurayMenuSettings? bluraySettings,
  SubtitleStyleConfig? subtitleStyle,
  bool startFromBeginning = false,
  String? appLocale,
  bool deferExternalSubtitleMount = false,
  bool preserveNativeHdrSurfaceProps = false,
  bool preservePcNativeHdrSurfaceProps = false,
  bool preserveAdrenoHdrComputePeak = false,
}) async {
  bool aborted() => (isDisposed?.call() ?? false) || !isMounted();
  if (aborted()) return false;
  try {
    await MpvEngineConfigurator.applySettings(
      player,
      engineSettings,
      appLocale: appLocale,
      subtitleStyle: subtitleStyle,
      preserveNativeHdrSurfaceProps: preserveNativeHdrSurfaceProps,
      preservePcNativeHdrSurfaceProps: preservePcNativeHdrSurfaceProps,
      preserveAdrenoHdrComputePeak: preserveAdrenoHdrComputePeak,
    );
  } catch (_) {}
  if (subtitleStyle != null) {
    try { await subtitleStyle.applyToPlayer(player); } catch (_) {}
  }
  if (aborted()) {
    await teardown?.abortIfDisposed();
    return false;
  }
  if (opticalDisc != null) {
    try {
      await BlurayRuntimeManager.instance.syncWithSettings(
        bluraySettings ?? const BlurayMenuSettings(),
      );
    } catch (_) {}
    await MpvInteractiveDiscNav.configureOpticalDiscDevice(player, opticalDisc);
    unawaited(MpvInteractiveDiscNav.probeLibbluraySupport(player));
    if (aborted()) {
      await teardown?.abortIfDisposed();
      return false;
    }
  }
  try {
    final openUri = (opticalDisc != null && opticalDisc.interactiveMenu)
        ? opticalDisc.mpvUri
        : target.uri;
    final resumeStart = startFromBeginning
        ? Duration.zero
        : ((opticalDisc == null || !opticalDisc.interactiveMenu) &&
                  target.resumePositionMs > 0
              ? Duration(milliseconds: target.resumePositionMs)
              : null);
    await player.open(
      Media(openUri, httpHeaders: httpHeaders, start: resumeStart),
      play: autoPlay,
    );
  } catch (_) {
    return false;
  }
  if (aborted()) {
    if (teardown != null) {
      await teardown.abortIfDisposed();
    } else {
      try { await player.setVolume(0); } catch (_) {}
      try { await player.pause(); } catch (_) {}
      try { await player.stop(); } catch (_) {}
    }
    return false;
  }
  if (subtitleStyle != null) {
    try { await subtitleStyle.applyToPlayer(player); } catch (_) {}
  }
  if (!deferExternalSubtitleMount && target.externalSubtitles.isNotEmpty) {
    final preferred = selectPreferredExternalSubtitle(
      target.externalSubtitles,
      engineSettings,
      appLocale: appLocale,
    );
    if (preferred != null) {
      try {
        await mountSubtitleTrackOnPlayer(
          player: player,
          track: SubtitleTrack.uri(
            preferred.uri,
            title: preferred.title,
            language: preferred.language,
          ),
          subtitleStyle: subtitleStyle,
        );
      } catch (_) {}
    }
  }
  return true;
}

/// 恢复单影片/单剧集音轨、字幕轨与音画同步偏移偏好（支持详情页预选轨道 > 在线已下载字幕自动挂载 >
/// 本地侧车/外部字幕 > 单片/单剧记忆 GAP-05 > 语言自动选轨规则），并统一经 [mountSubtitleTrackOnPlayer]
/// 确保 `sub-visibility` 与 [SubtitleStyleConfig] 实时生效。
Future<(double audioDelay, double subDelay)?> restorePlayerTrackPref({
  required FiraCoreService core,
  required Player player,
  required String itemUid,
  required Tracks tracks,
  String? seriesOrItemKey,
  int? initialAudioIndex,
  int? initialSubtitleIndex,
  PlayerEngineSettings? engineSettings,
  String? appLocale,
  List<FiraExternalSubtitle> downloadedSubtitles = const [],
  List<FiraExternalSubtitle> sidecarsAndTargetSubtitles = const [],
  SubtitleStyleConfig? subtitleStyle,
  ValueChanged<SubtitleTrack>? onSubtitleApplied,
  Future<void> Function(String key, String value)? propertySetterOverride,
  bool? pgsDecoderAvailable,
  ValueChanged<SubtitleTrack>? onPgsUnsupported,
}) async {
  final legacyPref = await FiraMediaTrackPreference.load(core, itemUid);
  final seriesMem = await PlayerTrackMemory.load(
    core,
    seriesOrItemKey ?? itemUid,
  );
  final audioDelaySec = (legacyPref != null && legacyPref.audioDelaySec != 0)
      ? legacyPref.audioDelaySec
      : (seriesMem?.audioDelaySec ?? 0.0);
  final subDelaySec = (legacyPref != null && legacyPref.subDelaySec != 0)
      ? legacyPref.subDelaySec
      : (seriesMem?.subDelaySec ?? 0.0);
  if (audioDelaySec != 0 || subDelaySec != 0) {
    await MpvEngineConfigurator.setDelays(
      player,
      audioDelaySec: audioDelaySec,
      subDelaySec: subDelaySec,
    );
  }

  final preselected = resolveInitialTrackSelection(
    tracks: tracks,
    initialAudioIndex: initialAudioIndex,
    initialSubtitleIndex: initialSubtitleIndex,
  );

  // 1. Audio track: preselected > per-item pref > per-series memory (GAP-05) > auto language rule
  AudioTrack? chosenAudio = preselected.audio;
  if (chosenAudio != null) {
    try {
      await player.setAudioTrack(chosenAudio);
    } catch (_) {}
  } else if (legacyPref?.audioId != null) {
    final hit =
        tracks.audio.where((t) => t.id == legacyPref!.audioId).firstOrNull ??
        tracks.audio
            .where(
              (t) =>
                  legacyPref!.audioLang != null &&
                  t.language == legacyPref.audioLang,
            )
            .firstOrNull;
    if (hit != null) {
      chosenAudio = hit;
      try {
        await player.setAudioTrack(hit);
      } catch (_) {}
    }
  } else if (seriesMem != null && seriesMem.hasAudioPref) {
    final hit = matchRememberedAudioTrack(tracks.audio, seriesMem);
    if (hit != null) {
      chosenAudio = hit;
      try {
        await player.setAudioTrack(hit);
      } catch (_) {}
    }
  } else if (engineSettings != null) {
    final autoAudio = selectAutoAudioTrack(
      tracks.audio,
      engineSettings,
      appLocale: appLocale,
    );
    if (autoAudio != null) {
      chosenAudio = autoAudio;
      try {
        await player.setAudioTrack(autoAudio);
      } catch (_) {}
    }
  }

  var cachedPgsSupport = pgsDecoderAvailable;
  Future<void> applySub(SubtitleTrack sub) async {
    try {
      final isPgs = isPgsSubtitleTrack(
        codec: sub.codec,
        filePathOrUri: sub.uri ? sub.id : null,
        title: sub.title,
      );
      if (isPgs && cachedPgsSupport == null) {
        cachedPgsSupport = await MpvEngineConfigurator.probePgsDecoderSupport(
          player,
        );
      }
      final decision = resolveSubtitleRenderDecision(
        hasSelectedSubtitle: sub.id != 'no',
        codec: sub.codec,
        filePathOrUri: sub.uri ? sub.id : null,
        isPgsOverride: isPgs,
        pgsDecoderAvailable: cachedPgsSupport,
        preferFlutterTextOverlay: false,
      );
      if (decision.pgsUnsupportedWarning) {
        onPgsUnsupported?.call(sub);
      }
      final mounted = await mountSubtitleTrackOnPlayer(
        player: player,
        track: sub,
        subtitleStyle: subtitleStyle,
        propertySetterOverride: propertySetterOverride,
        renderDecision: decision,
      );
      onSubtitleApplied?.call(mounted);
    } catch (_) {}
  }

  // 2. Subtitle track:
  //    a) Explicit preselected track from Detail Page (including -1 = Off)
  //    b) Auto-mount cached/downloaded online subtitle or local sidecar (respecting explicit Off)
  //    c) Per-item pref > per-series memory (GAP-05) > auto language rule
  var subtitleHandled = false;
  if (preselected.subtitle != null) {
    await applySub(preselected.subtitle!);
    subtitleHandled = true;
  }

  if (!subtitleHandled &&
      (downloadedSubtitles.isNotEmpty || sidecarsAndTargetSubtitles.isNotEmpty)) {
    final candidate = selectAutoMountSubtitleCandidate(
      downloadedSubtitles: downloadedSubtitles,
      sidecarsAndTargetSubtitles: sidecarsAndTargetSubtitles,
      engineSettings: engineSettings ?? const PlayerEngineSettings(),
      initialSubtitleIndex: initialSubtitleIndex,
      legacyPref: legacyPref,
      seriesMemory: seriesMem,
      appLocale: appLocale,
    );
    if (candidate != null) {
      await applySub(candidate);
      subtitleHandled = true;
    }
  }

  if (!subtitleHandled) {
    if (legacyPref?.subtitleId != null) {
      if (legacyPref!.subtitleId == 'no') {
        await applySub(SubtitleTrack.no());
        subtitleHandled = true;
      } else {
        final hit =
            tracks.subtitle
                .where((t) => t.id == legacyPref.subtitleId)
                .firstOrNull ??
            tracks.subtitle
                .where(
                  (t) =>
                      legacyPref.subtitleLang != null &&
                      t.language == legacyPref.subtitleLang,
                )
                .firstOrNull;
        if (hit != null) {
          await applySub(hit);
          subtitleHandled = true;
        }
      }
    } else if (seriesMem != null && seriesMem.hasSubtitlePref) {
      final hit = matchRememberedSubtitleTrack(tracks.subtitle, seriesMem);
      if (hit != null) {
        await applySub(hit);
        subtitleHandled = true;
      }
    } else if (engineSettings != null) {
      final autoSub = selectAutoSubtitleTrack(
        tracks.subtitle,
        engineSettings,
        activeAudio: chosenAudio,
        appLocale: appLocale,
      );
      if (autoSub != null) {
        await applySub(autoSub);
        subtitleHandled = true;
      }
    }
  }

  // Always re-apply subtitle style after track restoration so mpv's active subtitle
  // renderer picks up the user's calibrated font size/scale/color/position immediately.
  if (!subtitleHandled && subtitleStyle != null) {
    try {
      if (propertySetterOverride != null) {
        for (final e
            in subtitleStyle.toMpvProperties(includeVisibility: true).entries) {
          await propertySetterOverride(e.key, e.value);
        }
      } else {
        await subtitleStyle.applyToPlayer(player, ensureVisible: true);
      }
    } catch (_) {}
  }

  if (legacyPref == null && seriesMem == null) return null;
  return (audioDelaySec, subDelaySec);
}

/// 持久化单影片与单剧集音轨、字幕轨及同步偏移偏好（GAP-05：`track_pref.<seriesOrItemKey>` + 兼容旧 key）。
void persistPlayerTrackPref({
  required FiraCoreService core,
  required String itemUid,
  String? seriesOrItemKey,
  required Track activeTrack,
  required double audioDelaySec,
  required double subDelaySec,
}) {
  final pref = FiraMediaTrackPreference(
    audioId: activeTrack.audio.id,
    audioLang: activeTrack.audio.language,
    subtitleId: activeTrack.subtitle.id,
    subtitleLang: activeTrack.subtitle.language,
    audioDelaySec: audioDelaySec,
    subDelaySec: subDelaySec,
  );
  unawaited(pref.save(core, itemUid));

  final memKey = (seriesOrItemKey ?? '').trim().isNotEmpty
      ? seriesOrItemKey!.trim()
      : itemUid.trim();
  if (memKey.isNotEmpty) {
    final mem = PlayerTrackMemory(
      audioId: activeTrack.audio.id,
      audioLang: activeTrack.audio.language,
      audioTitle: activeTrack.audio.title,
      subtitleId: activeTrack.subtitle.id,
      subtitleLang: activeTrack.subtitle.language,
      subtitleTitle: activeTrack.subtitle.title,
      audioDelaySec: audioDelaySec,
      subDelaySec: subDelaySec,
    );
    unawaited(mem.save(core, memKey));
  }
}

/// 解析手机遥控器键盘输入的跳转时间（支持 `HH:MM:SS`、`MM:SS`、`90s`、`12m`）。
Duration? parseRemoteJumpTimestamp(String raw) {
  final s = raw.trim().toLowerCase();
  if (s.isEmpty) return null;
  final colonParts = s.split(':');
  if (colonParts.length == 2 || colonParts.length == 3) {
    final nums = colonParts.map(int.tryParse).toList();
    if (nums.every((n) => n != null && n >= 0)) {
      if (nums.length == 2) {
        return Duration(minutes: nums[0]!, seconds: nums[1]!);
      }
      return Duration(hours: nums[0]!, minutes: nums[1]!, seconds: nums[2]!);
    }
  }
  final unitMatch = RegExp(r'^(\d+)\s*(s|sec|m|min|h|hr)$').firstMatch(s);
  if (unitMatch != null) {
    final value = int.tryParse(unitMatch.group(1)!) ?? 0;
    return switch (unitMatch.group(2)) {
      's' || 'sec' => Duration(seconds: value),
      'm' || 'min' => Duration(minutes: value),
      'h' || 'hr' => Duration(hours: value),
      _ => null,
    };
  }
  return null;
}

/// 执行单条 Fira Connect 局域网遥控指令（兼容旧基础命令及 v0.2.6 手机遥控器全量指令）。
Future<void> applyPlayerConnectCommand({
  required FiraLocalCommand cmd,
  required Player player,
  required VoidCallback onStop,
  required ValueChanged<double> onSetVolume,
  required Future<void> Function(FiraPlaybackTarget target, bool autoPlay)
  onOpenQueueTarget,
  VoidCallback? onNext,
  VoidCallback? onPrevious,
  ValueChanged<Duration>? onSeekRelative,
  VoidCallback? onToggleMute,
  VoidCallback? onToggleFullscreen,
  ValueChanged<double>? onSetSpeed,
  VoidCallback? onCycleAudio,
  VoidCallback? onCycleSubtitle,
  ValueChanged<String>? onDpad,
  ValueChanged<String>? onSendText,
}) async {
  if (cmd.kind.startsWith('text:')) {
    final payload = cmd.kind.substring(5).trim();
    if (payload.isNotEmpty) {
      final jumped = parseRemoteJumpTimestamp(payload);
      if (jumped != null && onSendText == null) {
        await player.seek(jumped);
      } else {
        onSendText?.call(payload);
      }
    }
    return;
  }
  switch (cmd.kind) {
    case 'play':
      await player.play();
    case 'pause':
      await player.pause();
    case 'toggle':
      await player.playOrPause();
    case 'stop':
      onStop();
    case 'next':
      onNext?.call();
    case 'previous':
      onPrevious?.call();
    case 'seek':
      if (cmd.positionMs case final pos?) {
        await player.seek(Duration(milliseconds: pos.clamp(0, 1 << 40)));
      }
    case 'seek_relative':
      final deltaMs = cmd.volume != null
          ? (cmd.volume! * 1000).round()
          : (cmd.positionMs ?? 0);
      final delta = Duration(milliseconds: deltaMs);
      if (onSeekRelative != null) {
        onSeekRelative(delta);
      } else {
        final nextPos = player.state.position + delta;
        await player.seek(nextPos.isNegative ? Duration.zero : nextPos);
      }
    case 'seek_forward':
      final delta = Duration(milliseconds: (cmd.positionMs ?? 10000).abs());
      if (onSeekRelative != null) {
        onSeekRelative(delta);
      } else {
        await player.seek(player.state.position + delta);
      }
    case 'seek_backward':
      final delta = Duration(milliseconds: -(cmd.positionMs ?? 10000).abs());
      if (onSeekRelative != null) {
        onSeekRelative(delta);
      } else {
        final nextPos = player.state.position + delta;
        await player.seek(nextPos.isNegative ? Duration.zero : nextPos);
      }
    case 'volume':
      onSetVolume((cmd.volume ?? 0).clamp(0.0, 1.0) * 100.0);
    case 'toggle_mute':
      onToggleMute?.call();
    case 'toggle_fullscreen':
      onToggleFullscreen?.call();
    case 'set_speed':
      final speed = (cmd.volume ?? 1.0).clamp(0.25, 4.0).toDouble();
      if (onSetSpeed != null) {
        onSetSpeed(speed);
      } else {
        await player.setRate(speed);
      }
    case 'cycle_audio':
      onCycleAudio?.call();
    case 'cycle_subtitle':
      onCycleSubtitle?.call();
    case 'dpad_up':
    case 'dpad_down':
    case 'dpad_left':
    case 'dpad_right':
    case 'dpad_select':
    case 'back':
    case 'menu':
      onDpad?.call(cmd.kind);
    case 'play_queue':
      final next = resolveConnectQueueTarget(cmd);
      if (next != null) await onOpenQueueTarget(next, cmd.play ?? true);
  }
}

/// 截取当前播放画面（可选含/不含 libass 特效字幕，Kazumi 2.5.0 对标）并保存到本地截图目录。
Future<FiraTransientFeedback?> capturePlayerScreenshotFeedback({
  required Player player,
  required String title,
  bool? zh,
  Locale? locale,
  bool includeSubtitles = true,
  Future<Uint8List?> Function()? captureBytesOverride,
}) async {
  final effectiveLocale =
      locale ?? (zh == true ? const Locale('zh') : const Locale('en'));
  final isHant =
      effectiveLocale.scriptCode == 'Hant' ||
      effectiveLocale.countryCode == 'TW' ||
      effectiveLocale.countryCode == 'HK';
  final (String savedLabel, String failedLabel, String subTag) =
      switch (effectiveLocale.languageCode) {
        'zh' when isHant => (
          '截圖已儲存',
          '截圖失敗',
          includeSubtitles ? '含字幕' : '純畫面',
        ),
        'zh' => ('截图已保存', '截图失败', includeSubtitles ? '含字幕' : '纯画面'),
        'ja' => (
          'スクリーンショットを保存',
          'スクリーンショット失敗',
          includeSubtitles ? '字幕あり' : '字幕なし',
        ),
        _ => (
          'Screenshot Saved',
          'Screenshot Failed',
          includeSubtitles ? 'With Subtitles' : 'Clean Frame',
        ),
      };

  try {
    final bytes = captureBytesOverride != null
        ? await captureBytesOverride()
        : await player.screenshot(
            format: 'image/png',
            includeLibassSubtitles: includeSubtitles,
          );
    if (bytes == null || bytes.isEmpty) return null;
    final saved = await savePlayerScreenshotBytes(bytes, title: title);
    final fileName = saved?.split(RegExp(r'[/\\]')).last;
    return FiraTransientFeedback(
      icon: saved != null
          ? Icons.photo_camera_rounded
          : Icons.error_outline_rounded,
      label: saved != null ? savedLabel : failedLabel,
      subtitle: saved != null ? '${fileName ?? 'PNG'} · $subTag' : null,
      accentColor: saved != null
          ? FiraPalette.darkCinemaCyan
          : FiraPalette.darkAccent,
    );
  } catch (_) {
    return null;
  }
}

/// 单次播放会话观影记录（Scrobble）防重复守卫（SYN-05）。
/// 当播放进度首次跨过 >= 85% 阈值时触发一次非阻塞 `scrobbleItemPlayback(action: 'stop')`。
class PlayerScrobbleSessionGuard {
  PlayerScrobbleSessionGuard({this.threshold = 0.85});

  final double threshold;
  bool _triggered = false;
  bool _inFlight = false;

  bool get hasTriggered => _triggered;

  bool shouldTrigger({
    required int itemId,
    required Duration position,
    required Duration duration,
  }) {
    if (_triggered || _inFlight || itemId <= 0) return false;
    final durMs = duration.inMilliseconds;
    if (durMs <= 0) return false;
    final ratio = position.inMilliseconds / durMs;
    return ratio >= threshold;
  }

  /// 检查并在越过阈值时至多执行一次尽力而为（best-effort）观影上报，绝不抛异常。
  Future<List<FiraScrobbleReport>> maybeScrobble({
    required FiraCoreService core,
    required int itemId,
    required Duration position,
    required Duration duration,
  }) async {
    if (!shouldTrigger(itemId: itemId, position: position, duration: duration)) {
      return const [];
    }
    _inFlight = true;
    _triggered = true;
    try {
      final durMs = duration.inMilliseconds;
      final progressPercent = ((position.inMilliseconds / durMs) * 100.0)
          .clamp(0.0, 100.0)
          .toDouble();
      return await core.scrobbleItemPlayback(
        itemId: itemId,
        action: 'stop',
        progressPercent: progressPercent,
      );
    } catch (_) {
      return const [];
    } finally {
      _inFlight = false;
    }
  }
}

/// 弹出 AI 双语字幕翻译对话框并挂载生成的双语字幕（支持 Rust ASS/SRT/VTT 与 SQLite 缓存，ENR-06）。
Future<FiraTransientFeedback?> runAiBilingualSubtitleAction({
  required BuildContext context,
  required Player player,
  FiraCoreService? core,
  List<FiraExternalSubtitle> externalSubtitles = const [],
  Duration focusPosition = Duration.zero,
}) async {
  final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final outcome = await promptAiBilingualSubtitleTranslateDetailed(
      context,
      core: core,
      externalSubtitles: externalSubtitles,
      focusPosition: focusPosition,
    );
    if (outcome == null) return null;
    await mountSubtitleTrackOnPlayer(
      player: player,
      track: SubtitleTrack.uri(
        outcome.outputPath,
        title: zh ? 'AI 双语字幕' : 'AI Bilingual',
      ),
    );
    final cacheTag = outcome.fromCache
        ? (zh ? '（命中缓存）' : ' (Cached)')
        : '';
    return FiraTransientFeedback(
      icon: Icons.check_circle_rounded,
      label: zh ? '双语字幕已挂载$cacheTag' : 'Bilingual Subtitles Loaded$cacheTag',
      accentColor: FiraPalette.darkFlameGold,
    );
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text('$e')));
    return null;
  }
}

/// 弹出弹幕加载与配置面板（支持 Rust 哈希自动匹配 + 手动搜索，ENR-07）。
Future<void> showPlayerDanmakuModal(
  BuildContext context, {
  required String title,
  required int loadedCount,
  required DanmakuConfig config,
  required ValueChanged<DanmakuConfig> onConfigChanged,
  required ValueChanged<List<DanmakuItem>> onItemsLoaded,
  FiraCoreService? core,
  int itemId = 0,
}) {
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (_) => Material(
      type: MaterialType.transparency,
      child: PlayerDanmakuSheet(
        initialQuery: title,
        loadedCount: loadedCount,
        config: config,
        onConfigChanged: onConfigChanged,
        onItemsLoaded: onItemsLoaded,
        core: core,
        itemId: itemId,
      ),
    ),
  );
}

/// 弹出投屏设备选择面板（支持已入库条目及直接 URL / 未入库本地文件）。
Future<void> openPlayerCastSheet(
  BuildContext context, {
  required int itemId,
  required int positionMs,
  String? directUri,
  String? directTitle,
  Map<String, String>? directHeaders,
  ValueChanged<int>? onResumeLocally,
}) async {
  final hasDirect = directUri != null && directUri.trim().isNotEmpty;
  if (itemId <= 0 && !hasDirect) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).castFailed)),
    );
    return;
  }
  await showCastDeviceSheet(
    context,
    itemId: itemId,
    positionMs: positionMs,
    directUri: directUri,
    directTitle: directTitle,
    directHeaders: directHeaders,
    onResumeLocally: onResumeLocally,
  );
}

/// 根据线路剧集列表构造播放队列，便于在全屏播放器内无缝切线路/切集。
FiraPlaybackQueue buildPlayerRouteQueue({
  required List<PlayerRouteEpisode> episodes,
  required String baseUid,
  required int currentIndex,
}) => FiraPlaybackQueue(
  items: [
    for (var i = 0; i < episodes.length; i++)
      FiraMediaItem(
        id: i + 1,
        uid: '$baseUid:$i',
        kind: 'episode',
        episodeNo: i + 1,
        title: episodes[i].name,
        durationMs: 0,
        positionMs: 0,
        isWatched: false,
        isFavorite: false,
        childCount: 0,
      ),
  ],
  currentIndex: currentIndex,
);

/// 根据播放进度增减构建瞬时提示气泡（快进/快退/音量/倍速）。
FiraTransientFeedback buildSeekFeedback(Duration delta, Duration clamped) =>
    FiraTransientFeedback(
      icon: delta.isNegative ? Icons.replay_10_rounded : Icons.forward_10_rounded,
      label: delta.isNegative ? '${delta.inSeconds}s' : '+${delta.inSeconds}s',
      subtitle: formatPlayerDuration(clamped),
      accentColor: FiraPalette.darkAccent,
    );

FiraTransientFeedback buildVolumeFeedback(double next) =>
    FiraTransientFeedback(
      icon: next <= 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      label: '${next.round()}%',
      progress: (next / 100.0).clamp(0.0, 1.0),
      accentColor: FiraPalette.darkCinemaCyan,
    );

FiraTransientFeedback buildFullscreenFeedback(
  bool isFullScreen, {
  required bool zh,
}) => FiraTransientFeedback(
  icon: isFullScreen ? Icons.fullscreen_rounded : Icons.fullscreen_exit_rounded,
  label: isFullScreen
      ? (zh ? '已进入全屏' : 'Fullscreen')
      : (zh ? '已退出全屏' : 'Windowed'),
  accentColor: FiraPalette.darkCinemaCyan,
);

/// 将持久化跳过区间（Rust `getIntroSegmentsForItem`）与章节识别区间合并（持久化优先）。
List<FiraSkipSegment> mergeIntroSegments({
  required List<FiraIntroSegment> persisted,
  required List<FiraPlayerChapter> chapters,
  required Duration totalDuration,
}) {
  final out = <FiraSkipSegment>[];
  final coveredKinds = <FiraSkipSegmentKind>{};
  for (final s in persisted) {
    if (s.endMs <= s.startMs) continue;
    final kind = (s.kind == 'outro' || s.kind == 'preview')
        ? FiraSkipSegmentKind.outro
        : FiraSkipSegmentKind.intro;
    coveredKinds.add(kind);
    out.add(
      FiraSkipSegment(
        kind: kind,
        title: kind == FiraSkipSegmentKind.intro ? 'OP' : 'ED',
        start: Duration(milliseconds: s.startMs),
        end: Duration(milliseconds: s.endMs),
      ),
    );
  }
  for (final ch in detectChapterSkipSegments(chapters, totalDuration)) {
    if (!coveredKinds.contains(ch.kind)) out.add(ch);
  }
  return out;
}

/// 加载并合并当前影片的持久化片头/片尾跳过区间（ENR-08）。
Future<List<FiraSkipSegment>> loadMergedIntroSegments({
  required FiraCoreService core,
  required int itemId,
  required List<FiraPlayerChapter> chapters,
  required Duration totalDuration,
}) async {
  List<FiraIntroSegment> persisted = const [];
  if (itemId > 0) {
    try {
      persisted = await core.getIntroSegmentsForItem(itemId);
    } catch (_) {}
  }
  return mergeIntroSegments(
    persisted: persisted,
    chapters: chapters,
    totalDuration: totalDuration,
  );
}

/// 持久化手动标记的片头区间并传播至同剧集同季单集（ENR-08）。
Future<void> persistManualIntroSegment({
  required FiraCoreService core,
  required int itemId,
  required FiraSkipSegment segment,
}) async {
  if (itemId <= 0) return;
  final kind = segment.kind == FiraSkipSegmentKind.outro ? 'outro' : 'intro';
  final startMs = segment.start.inMilliseconds;
  final endMs = segment.end.inMilliseconds;
  try {
    await core.saveManualIntroSegment(
      itemId: itemId,
      kind: kind,
      startMs: startMs,
      endMs: endMs,
    );
  } catch (_) {}
  try {
    await core.applySeasonIntroSegment(
      itemId: itemId,
      kind: kind,
      startMs: startMs,
      endMs: endMs,
    );
  } catch (_) {}
}

/// 创建基于 Rust `getTrickplayFrameForItem` 的实时进度条缩略图加载器。
TrickplayFrameLoader createLiveTrickplayLoader({
  required FiraCoreService core,
  required int itemId,
}) => (Duration position) async {
  if (itemId <= 0) return null;
  try {
    final frame = await core.getTrickplayFrameForItem(
      itemId,
      position.inMilliseconds,
    );
    if (frame == null) return null;
    return TrickplayPreviewFrame(
      position: Duration(milliseconds: frame.timestampMs),
      imageBytes: frame.jpegBytes,
      imageUrl: frame.imageUrl,
      spriteX: frame.x,
      spriteY: frame.y,
      spriteW: frame.w,
      spriteH: frame.h,
    );
  } catch (_) {
    return null;
  }
};

FiraTransientFeedback buildSpeedFeedback(double nextSpeed) =>
    FiraTransientFeedback(
      icon: Icons.speed_rounded,
      label: '$nextSpeed×',
      accentColor: FiraPalette.darkFlameGold,
    );

FiraTransientFeedback buildPlayPauseFeedback(bool willPlay) =>
    FiraTransientFeedback(
      icon: willPlay ? Icons.play_arrow_rounded : Icons.pause_rounded,
      label: willPlay ? 'Play' : 'Pause',
      accentColor: FiraPalette.darkAccent,
    );
