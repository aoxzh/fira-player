// 播放器高阶功能引擎：剧集连播队列、OP/ED 智能识别跳过、单影片音字幕记忆、截图与 A-B 复读。

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import 'bluray_menu_overlay.dart';
import 'player_engine.dart';

/// 剧集/片单连播队列（支持上一集/下一集与片尾自动倒计时连播）。
@immutable
class FiraPlaybackQueue {
  const FiraPlaybackQueue({
    required this.items,
    required this.currentIndex,
  });

  final List<FiraMediaItem> items;
  final int currentIndex;

  bool get hasPrevious => currentIndex > 0 && currentIndex < items.length;
  bool get hasNext => currentIndex >= 0 && currentIndex + 1 < items.length;

  FiraMediaItem? get previousItem => hasPrevious ? items[currentIndex - 1] : null;
  FiraMediaItem? get nextItem => hasNext ? items[currentIndex + 1] : null;

  FiraPlaybackQueue withIndex(int nextIndex) => FiraPlaybackQueue(
    items: items,
    currentIndex: nextIndex.clamp(0, items.isEmpty ? 0 : items.length - 1),
  );
}

/// 章节识别出的片头（Intro/OP）或片尾（Outro/ED）区间。
enum FiraSkipSegmentKind { intro, outro }

@immutable
class FiraSkipSegment {
  const FiraSkipSegment({
    required this.kind,
    required this.title,
    required this.start,
    required this.end,
  });

  final FiraSkipSegmentKind kind;
  final String title;
  final Duration start;
  final Duration end;

  bool contains(Duration position) => position >= start && position < end;
}

final RegExp _introChapterPattern = RegExp(
  r'(^|\b)(op|op\s*\d+|opening|intro|theme\s*song|recap|title\s*sequence)(\b|$)|片头|片頭|オープニング|主題歌',
  caseSensitive: false,
);

final RegExp _outroChapterPattern = RegExp(
  r'(^|\b)(ed|ed\s*\d+|ending|outro|credits|end\s*credits|preview|next\s*episode)(\b|$)|片尾|エンディング|下集预告|次回予告',
  caseSensitive: false,
);

/// 从 `libmpv` 章节列表中自动识别片头（OP/Intro）与片尾（ED/Outro）跳过区间。
List<FiraSkipSegment> detectChapterSkipSegments(
  List<FiraPlayerChapter> chapters,
  Duration totalDuration,
) {
  if (chapters.isEmpty) return const [];
  final out = <FiraSkipSegment>[];
  for (int i = 0; i < chapters.length; i++) {
    final ch = chapters[i];
    final nextStart = (i + 1 < chapters.length)
        ? chapters[i + 1].start
        : (totalDuration > ch.start
            ? totalDuration
            : ch.start + const Duration(seconds: 90));
    final length = nextStart - ch.start;
    if (length < const Duration(seconds: 15) ||
        length > const Duration(minutes: 6)) {
      continue;
    }

    if (_introChapterPattern.hasMatch(ch.title)) {
      out.add(
        FiraSkipSegment(
          kind: FiraSkipSegmentKind.intro,
          title: ch.title,
          start: ch.start,
          end: nextStart,
        ),
      );
    } else if (_outroChapterPattern.hasMatch(ch.title)) {
      out.add(
        FiraSkipSegment(
          kind: FiraSkipSegmentKind.outro,
          title: ch.title,
          start: ch.start,
          end: nextStart,
        ),
      );
    }
  }
  return out;
}

/// 单影片/剧集的音轨、字幕与时间偏移偏好记忆。
@immutable
class FiraMediaTrackPreference {
  const FiraMediaTrackPreference({
    this.audioId,
    this.audioLang,
    this.subtitleId,
    this.subtitleLang,
    this.audioDelaySec = 0.0,
    this.subDelaySec = 0.0,
  });

  final String? audioId;
  final String? audioLang;
  final String? subtitleId;
  final String? subtitleLang;
  final double audioDelaySec;
  final double subDelaySec;

  Map<String, dynamic> toJson() => {
    'audioId': audioId,
    'audioLang': audioLang,
    'subtitleId': subtitleId,
    'subtitleLang': subtitleLang,
    'audioDelaySec': audioDelaySec,
    'subDelaySec': subDelaySec,
  };

  factory FiraMediaTrackPreference.fromJson(Map<String, dynamic> json) {
    return FiraMediaTrackPreference(
      audioId: json['audioId']?.toString(),
      audioLang: json['audioLang']?.toString(),
      subtitleId: json['subtitleId']?.toString(),
      subtitleLang: json['subtitleLang']?.toString(),
      audioDelaySec: (json['audioDelaySec'] is num)
          ? (json['audioDelaySec'] as num).toDouble()
          : 0.0,
      subDelaySec: (json['subDelaySec'] is num)
          ? (json['subDelaySec'] as num).toDouble()
          : 0.0,
    );
  }

  static String settingKeyForUid(String itemUid) => 'player.track_pref.$itemUid';

  static Future<FiraMediaTrackPreference?> load(
    FiraCoreService core,
    String itemUid,
  ) async {
    if (itemUid.trim().isEmpty) return null;
    try {
      final raw = await core.getSetting(settingKeyForUid(itemUid));
      if (raw == null || raw.trim().isEmpty) return null;
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        return FiraMediaTrackPreference.fromJson(map);
      }
    } catch (_) {}
    return null;
  }

  Future<void> save(FiraCoreService core, String itemUid) async {
    if (itemUid.trim().isEmpty) return;
    try {
      await core.setSetting(settingKeyForUid(itemUid), jsonEncode(toJson()));
    } catch (_) {}
  }

  /// 将记录的音轨/字幕轨道应用到当前播放实例（优先按 ID，回退按语言）。
  Future<void> applyTracksToPlayer(Player player, Tracks tracks) async {
    if (audioId != null) {
      final hit =
          tracks.audio.where((t) => t.id == audioId).firstOrNull ??
          tracks.audio
              .where((t) => audioLang != null && t.language == audioLang)
              .firstOrNull;
      if (hit != null) await player.setAudioTrack(hit);
    }
    if (subtitleId == 'no') {
      await player.setSubtitleTrack(SubtitleTrack.no());
    } else if (subtitleId != null) {
      final hit =
          tracks.subtitle.where((t) => t.id == subtitleId).firstOrNull ??
          tracks.subtitle
              .where((t) => subtitleLang != null && t.language == subtitleLang)
              .firstOrNull;
      if (hit != null) await player.setSubtitleTrack(hit);
    }
  }
}

/// 将播放器截图 PNG 写入用户本地截图目录并返回文件路径。
Future<String?> savePlayerScreenshotBytes(
  Uint8List pngBytes, {
  required String title,
}) async {
  try {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}FiraScreenshots');
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    final safeTitle = title
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .trim();
    final stem = safeTitle.isEmpty ? 'fira_shot' : safeTitle;
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    final file = File('${dir.path}${Platform.pathSeparator}${stem}_$stamp.png');
    await file.writeAsBytes(pngBytes, flush: true);
    return file.path;
  } catch (_) {
    return null;
  }
}

/// Fira Connect 局域网遥控状态上报助手。
Future<void> reportPlayerConnectState({
  required FiraCoreService core,
  required FiraPlaybackTarget target,
  required bool playing,
  required Duration position,
  required Duration duration,
  required double volume,
  FiraPlaybackQueue? queue,
}) async {
  final durMs =
      duration.inMilliseconds > 0 ? duration.inMilliseconds : target.durationMs;
  try {
    await core.connectReportState(
      FiraConnectPlaybackReport(
        state: playing ? 'playing' : 'paused',
        uid: target.itemUid,
        title: target.title,
        subtitle: target.subtitle,
        container: target.container,
        positionMs: position.inMilliseconds,
        durationMs: durMs,
        volume: (volume / 100.0).clamp(0.0, 1.0),
        queueIndex: queue?.currentIndex ?? 0,
        queueLen: queue?.items.length ?? 1,
        queue: [
          FiraMediaRef(
            uid: target.itemUid,
            title: target.title,
            subtitle: target.subtitle,
            container: target.container,
            durationMs: durMs,
          ),
        ],
      ),
    );
  } catch (_) {}
}

/// 上报播放器已退出（idle）。
Future<void> reportPlayerConnectIdle(FiraCoreService core) async {
  try {
    await core.connectReportState(
      const FiraConnectPlaybackReport(
        state: 'idle',
        uid: '',
        title: '',
        container: '',
        positionMs: 0,
        durationMs: 0,
        volume: 1,
        queueIndex: 0,
        queueLen: 0,
      ),
    );
  } catch (_) {}
}

/// 从 Fira Connect `play_queue` 指令提取目标播放项。
FiraPlaybackTarget? resolveConnectQueueTarget(FiraLocalCommand cmd) {
  if (cmd.targets.isEmpty) return null;
  final index = (cmd.start ?? 0).clamp(0, cmd.targets.length - 1);
  final raw = cmd.targets[index];
  return FiraPlaybackTarget(
    itemId: raw.itemId,
    itemUid: raw.itemUid,
    title: raw.title,
    subtitle: raw.subtitle,
    uri: raw.uri,
    viaProxy: raw.viaProxy,
    container: raw.container,
    sizeBytes: raw.sizeBytes,
    resumePositionMs: cmd.positionMs ?? raw.resumePositionMs,
    durationMs: raw.durationMs,
    externalSubtitles: raw.externalSubtitles,
  );
}

/// 统一处理桌面端键盘快捷键（含 DVD/蓝光交互菜单导航 `Ctrl+M` / `Ctrl+Shift+M` / 方向键），返回 [KeyEventResult]。
KeyEventResult dispatchPlayerKeyShortcut(
  KeyEvent event, {
  required bool locked,
  required VoidCallback onToggleStatsHud,
  required VoidCallback onToggleLock,
  required VoidCallback onExit,
  required VoidCallback onRevealLockHint,
  required VoidCallback onPlayOrPause,
  required ValueChanged<Duration> onSeekRelative,
  required ValueChanged<double> onVolumeDelta,
  required VoidCallback onToggleMute,
  required VoidCallback onToggleDanmaku,
  required VoidCallback onSkipActiveSegment,
  required VoidCallback onNextEpisode,
  required VoidCallback onPreviousEpisode,
  required VoidCallback onCaptureScreenshot,
  required ValueChanged<int> onStepSpeed,
  required ValueChanged<bool> onStepFrame,
  VoidCallback? onPreviousChannel,
  VoidCallback? onNextChannel,
  VoidCallback? onToggleFullscreen,
  bool discMenuInteractiveMode = false,
  VoidCallback? onOpenDiscTopMenu,
  VoidCallback? onOpenDiscPopupMenu,
  ValueChanged<BlurayDiscNavCommand>? onDiscNavKey,
  VoidCallback? onResetSpeed,
  ValueChanged<double>? onSubDelayDelta,
  VoidCallback? onCycleAudioTrack,
  VoidCallback? onCycleSubtitleTrack,
  ValueChanged<int>? onQuickShaderSlot,
  VoidCallback? onOpenShortcuts,
  VoidCallback? onOpenChapters,
  bool osdVisible = false,
  bool hasOsdButtonFocus = false,
  VoidCallback? onShowOsd,
  VoidCallback? onOsdInteraction,
  VoidCallback? onMediaPlay,
  VoidCallback? onMediaPause,
}) {
  if (event is! KeyDownEvent) return KeyEventResult.ignored;
  final key = event.logicalKey;
  final ctrlPressed = HardwareKeyboard.instance.isControlPressed;
  final shiftPressed = HardwareKeyboard.instance.isShiftPressed;
  final altPressed = HardwareKeyboard.instance.isAltPressed;
  final metaPressed = HardwareKeyboard.instance.isMetaPressed;

  // Never intercept OS/window shortcuts (e.g. Alt+Tab, Alt+F4, Win/Cmd combos).
  if (altPressed || metaPressed) return KeyEventResult.ignored;

  // Handle Ctrl-modified shortcuts explicitly without falling through to bare keys.
  if (ctrlPressed) {
    if (locked) {
      onRevealLockHint();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      if (shiftPressed && onOpenDiscPopupMenu != null) {
        onOpenDiscPopupMenu();
        return KeyEventResult.handled;
      }
      if (onOpenDiscTopMenu != null) {
        onOpenDiscTopMenu();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (onQuickShaderSlot != null) {
      if (key == LogicalKeyboardKey.digit0) {
        onQuickShaderSlot(0);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit1) {
        onQuickShaderSlot(1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit2) {
        onQuickShaderSlot(2);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit3) {
        onQuickShaderSlot(3);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  if (key == LogicalKeyboardKey.keyI || key == LogicalKeyboardKey.tab) {
    onToggleStatsHud();
    return KeyEventResult.handled;
  }
  if (key == LogicalKeyboardKey.keyL) {
    onToggleLock();
    return KeyEventResult.handled;
  }
  if (key == LogicalKeyboardKey.escape) {
    onExit();
    return KeyEventResult.handled;
  }
  if (locked) {
    onRevealLockHint();
    return KeyEventResult.handled;
  }
  // HC-Player & YaoPlayer optical disc shortcut: Home (Top Menu).
  if (key == LogicalKeyboardKey.home && onOpenDiscTopMenu != null) {
    onOpenDiscTopMenu();
    return KeyEventResult.handled;
  }
  // When interactive DVD/Blu-ray disc menu is active, route D-Pad & Enter directly to discnav.
  if (discMenuInteractiveMode && onDiscNavKey != null) {
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        onDiscNavKey(BlurayDiscNavCommand.up);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        onDiscNavKey(BlurayDiscNavCommand.down);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        onDiscNavKey(BlurayDiscNavCommand.left);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        onDiscNavKey(BlurayDiscNavCommand.right);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
      case LogicalKeyboardKey.select:
        onDiscNavKey(BlurayDiscNavCommand.select);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.backspace:
        onDiscNavKey(BlurayDiscNavCommand.prev);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f1:
        onDiscNavKey(BlurayDiscNavCommand.red);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f2:
        onDiscNavKey(BlurayDiscNavCommand.green);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f3:
        onDiscNavKey(BlurayDiscNavCommand.yellow);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f4:
        onDiscNavKey(BlurayDiscNavCommand.blue);
        return KeyEventResult.handled;
    }
  }
  // Keyboard Shortcuts Cheat Sheet (`?` or `F1`, after disc menu color buttons).
  final isQuestionShortcut =
      key == LogicalKeyboardKey.question ||
      (key == LogicalKeyboardKey.slash && shiftPressed) ||
      event.character == '?';
  if ((isQuestionShortcut || key == LogicalKeyboardKey.f1) &&
      onOpenShortcuts != null) {
    onOpenShortcuts();
    return KeyEventResult.handled;
  }
  // Hardware / OS media keys (work regardless of OSD focus state)
  switch (key) {
    case LogicalKeyboardKey.mediaPlayPause:
      onPlayOrPause();
      return KeyEventResult.handled;
    case LogicalKeyboardKey.mediaPlay:
      (onMediaPlay ?? onPlayOrPause)();
      return KeyEventResult.handled;
    case LogicalKeyboardKey.mediaPause:
      (onMediaPause ?? onPlayOrPause)();
      return KeyEventResult.handled;
    case LogicalKeyboardKey.mediaFastForward:
      onSeekRelative(const Duration(seconds: 30));
      return KeyEventResult.handled;
    case LogicalKeyboardKey.mediaRewind:
      onSeekRelative(const Duration(seconds: -10));
      return KeyEventResult.handled;
    case LogicalKeyboardKey.mediaTrackNext:
      onNextEpisode();
      return KeyEventResult.handled;
    case LogicalKeyboardKey.mediaTrackPrevious:
      onPreviousEpisode();
      return KeyEventResult.handled;
  }

  // TV D-Pad & keyboard navigation when OSD is visible (and not in optical disc menu):
  // Let Flutter Focus traversal move across OSD buttons instead of hijacking arrows,
  // and let Select/Enter activate the focused button (or play/pause if no button has focus).
  if (osdVisible) {
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      onOsdInteraction?.call();
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA) {
      if (hasOsdButtonFocus) {
        onOsdInteraction?.call();
        return KeyEventResult.ignored;
      }
      onPlayOrPause();
      return KeyEventResult.handled;
    }
  } else if (key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.gameButtonA) {
    if (onShowOsd != null) {
      onShowOsd();
    } else {
      onPlayOrPause();
    }
    return KeyEventResult.handled;
  }

  switch (key) {
    case LogicalKeyboardKey.space:
      onPlayOrPause();
    case LogicalKeyboardKey.arrowRight:
      onSeekRelative(const Duration(seconds: 10));
    case LogicalKeyboardKey.arrowLeft:
      onSeekRelative(const Duration(seconds: -10));
    case LogicalKeyboardKey.arrowUp:
      onVolumeDelta(5);
    case LogicalKeyboardKey.arrowDown:
      onVolumeDelta(-5);
    case LogicalKeyboardKey.keyM:
      onToggleMute();
    case LogicalKeyboardKey.keyD:
      onToggleDanmaku();
    case LogicalKeyboardKey.keyS:
      onSkipActiveSegment();
    case LogicalKeyboardKey.keyN:
      onNextEpisode();
    case LogicalKeyboardKey.keyP:
      onPreviousEpisode();
    case LogicalKeyboardKey.pageUp:
      (onPreviousChannel ?? onPreviousEpisode)();
    case LogicalKeyboardKey.pageDown:
      (onNextChannel ?? onNextEpisode)();
    case LogicalKeyboardKey.keyF:
    case LogicalKeyboardKey.f11:
      if (onToggleFullscreen == null) return KeyEventResult.ignored;
      onToggleFullscreen();
    case LogicalKeyboardKey.f12:
      onCaptureScreenshot();
    case LogicalKeyboardKey.bracketLeft:
      onStepSpeed(-1);
    case LogicalKeyboardKey.bracketRight:
      onStepSpeed(1);
    case LogicalKeyboardKey.backspace:
      if (onResetSpeed == null) return KeyEventResult.ignored;
      onResetSpeed();
    case LogicalKeyboardKey.keyZ:
      if (onSubDelayDelta == null) return KeyEventResult.ignored;
      onSubDelayDelta(-0.1);
    case LogicalKeyboardKey.keyX:
      if (onSubDelayDelta == null) return KeyEventResult.ignored;
      onSubDelayDelta(0.1);
    case LogicalKeyboardKey.keyA:
      if (onCycleAudioTrack == null) return KeyEventResult.ignored;
      onCycleAudioTrack();
    case LogicalKeyboardKey.keyJ:
      if (onCycleSubtitleTrack == null) return KeyEventResult.ignored;
      onCycleSubtitleTrack();
    case LogicalKeyboardKey.keyC:
      if (onOpenChapters == null) return KeyEventResult.ignored;
      onOpenChapters();
    case LogicalKeyboardKey.period:
      onStepFrame(true);
    case LogicalKeyboardKey.comma:
      onStepFrame(false);
    default:
      return KeyEventResult.ignored;
  }
  return KeyEventResult.handled;
}
