// 播放器高阶功能引擎：剧集连播队列、OP/ED 智能识别跳过、单影片音字幕记忆、截图与 A-B 复读。

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import 'bluray_menu_overlay.dart';
import 'player_engine.dart';
import 'player_hotkey_bindings.dart';

/// 播放队列循环模式（IINA 1.5 #6171 对标：关闭 / 单曲循环 / 列表循环）。
enum FiraQueueLoopMode {
  off,
  one,
  all;

  FiraQueueLoopMode next() => switch (this) {
    FiraQueueLoopMode.off => FiraQueueLoopMode.one,
    FiraQueueLoopMode.one => FiraQueueLoopMode.all,
    FiraQueueLoopMode.all => FiraQueueLoopMode.off,
  };
}

/// 剧集/片单连播队列（支持上一集/下一集、片尾连播、随机/还原排序、循环模式与拖拽重排）。
@immutable
class FiraPlaybackQueue {
  const FiraPlaybackQueue({
    required this.items,
    required this.currentIndex,
    this.loopMode = FiraQueueLoopMode.off,
    this.isShuffled = false,
    this.originalItems,
  });

  final List<FiraMediaItem> items;
  final int currentIndex;
  final FiraQueueLoopMode loopMode;
  final bool isShuffled;

  /// 开启随机播放前的精确原始顺序；关闭随机时恢复原序。
  final List<FiraMediaItem>? originalItems;

  FiraMediaItem? get currentItem =>
      (currentIndex >= 0 && currentIndex < items.length)
          ? items[currentIndex]
          : null;

  int? get previousIndex {
    if (items.isEmpty) return null;
    if (currentIndex > 0 && currentIndex < items.length) {
      return currentIndex - 1;
    }
    if (loopMode == FiraQueueLoopMode.all && items.length > 1) {
      return items.length - 1;
    }
    return null;
  }

  int? get nextIndex {
    if (items.isEmpty) return null;
    if (currentIndex >= 0 && currentIndex + 1 < items.length) {
      return currentIndex + 1;
    }
    if (loopMode == FiraQueueLoopMode.all && items.length > 1) {
      return 0;
    }
    return null;
  }

  bool get hasPrevious => previousIndex != null;
  bool get hasNext => nextIndex != null;

  FiraMediaItem? get previousItem {
    final idx = previousIndex;
    return idx != null ? items[idx] : null;
  }

  FiraMediaItem? get nextItem {
    final idx = nextIndex;
    return idx != null ? items[idx] : null;
  }

  /// 当前条目播毕时决定自动播放目标索引（支持单曲循环、列表循环与顺序连播）。
  int? resolveAutoNextIndex() {
    if (items.isEmpty) return null;
    if (loopMode == FiraQueueLoopMode.one) {
      return currentIndex.clamp(0, items.length - 1);
    }
    return nextIndex;
  }

  FiraPlaybackQueue withIndex(int targetIndex) => jumpToIndex(targetIndex);

  FiraPlaybackQueue jumpToIndex(int targetIndex) => FiraPlaybackQueue(
    items: items,
    currentIndex: targetIndex.clamp(0, items.isEmpty ? 0 : items.length - 1),
    loopMode: loopMode,
    isShuffled: isShuffled,
    originalItems: originalItems,
  );

  FiraPlaybackQueue withLoopMode(FiraQueueLoopMode mode) => FiraPlaybackQueue(
    items: items,
    currentIndex: currentIndex,
    loopMode: mode,
    isShuffled: isShuffled,
    originalItems: originalItems,
  );

  FiraPlaybackQueue cycleLoopMode() => withLoopMode(loopMode.next());

  /// 切换随机播放 / 还原原始顺序：
  /// - 开启随机时保存精确原始列表，将当前播放项固定在首位并随机打乱其余条目；
  /// - 再次调用（取消随机）时完整还原原始顺序，并保持当前播放项索引对齐。
  FiraPlaybackQueue toggleShuffle({math.Random? random}) {
    if (items.isEmpty) return this;
    if (isShuffled) {
      final restored = List<FiraMediaItem>.unmodifiable(originalItems ?? items);
      final active = currentItem;
      var restoredIdx = 0;
      if (active != null) {
        final byUid = restored.indexWhere((e) => e.uid == active.uid);
        if (byUid >= 0) {
          restoredIdx = byUid;
        } else {
          final byId = restored.indexWhere((e) => e.id == active.id);
          if (byId >= 0) restoredIdx = byId;
        }
      }
      return FiraPlaybackQueue(
        items: restored,
        currentIndex: restoredIdx,
        loopMode: loopMode,
        isShuffled: false,
        originalItems: null,
      );
    }

    final savedOriginal = List<FiraMediaItem>.unmodifiable(items);
    if (items.length <= 1) {
      return FiraPlaybackQueue(
        items: savedOriginal,
        currentIndex: 0,
        loopMode: loopMode,
        isShuffled: true,
        originalItems: savedOriginal,
      );
    }

    final safeCur = currentIndex.clamp(0, items.length - 1);
    final active = items[safeCur];
    final rest = <FiraMediaItem>[
      for (var i = 0; i < items.length; i++)
        if (i != safeCur) items[i],
    ];
    final rng = random ?? math.Random();
    for (var i = rest.length - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final tmp = rest[i];
      rest[i] = rest[j];
      rest[j] = tmp;
    }
    final shuffled = List<FiraMediaItem>.unmodifiable([active, ...rest]);
    return FiraPlaybackQueue(
      items: shuffled,
      currentIndex: 0,
      loopMode: loopMode,
      isShuffled: true,
      originalItems: savedOriginal,
    );
  }

  /// 将队列中 [oldIndex] 处的条目移动到 [newIndex]，同时自动维护 [currentIndex] 指向同一播放项。
  FiraPlaybackQueue moveItem(int oldIndex, int newIndex) {
    if (items.length <= 1) return this;
    if (oldIndex < 0 || oldIndex >= items.length) return this;
    final clampedNew = newIndex.clamp(0, items.length - 1);
    if (oldIndex == clampedNew) return this;

    final mutable = List<FiraMediaItem>.from(items);
    final moved = mutable.removeAt(oldIndex);
    mutable.insert(clampedNew, moved);

    var nextCur = currentIndex;
    if (currentIndex == oldIndex) {
      nextCur = clampedNew;
    } else if (oldIndex < currentIndex && clampedNew >= currentIndex) {
      nextCur = currentIndex - 1;
    } else if (oldIndex > currentIndex && clampedNew <= currentIndex) {
      nextCur = currentIndex + 1;
    }

    return FiraPlaybackQueue(
      items: List<FiraMediaItem>.unmodifiable(mutable),
      currentIndex: nextCur.clamp(0, mutable.length - 1),
      loopMode: loopMode,
      isShuffled: isShuffled,
      originalItems: originalItems,
    );
  }

  /// Removes the entry at [index] from the queue, preserving playback cursor
  /// alignment and syncing [originalItems] when shuffled.
  FiraPlaybackQueue removeAt(int index) {
    if (index < 0 || index >= items.length) return this;
    final removed = items[index];
    final mutable = List<FiraMediaItem>.from(items)..removeAt(index);

    List<FiraMediaItem>? nextOriginal = originalItems;
    if (originalItems != null) {
      final origMutable = List<FiraMediaItem>.from(originalItems!);
      final origIdx = origMutable.indexWhere(
        (e) => e.uid == removed.uid || (removed.id > 0 && e.id == removed.id),
      );
      if (origIdx >= 0) {
        origMutable.removeAt(origIdx);
      }
      nextOriginal = List<FiraMediaItem>.unmodifiable(origMutable);
    }

    if (mutable.isEmpty) {
      return FiraPlaybackQueue(
        items: const [],
        currentIndex: 0,
        loopMode: loopMode,
        isShuffled: false,
        originalItems: null,
      );
    }

    var nextCur = currentIndex;
    if (index < currentIndex) {
      nextCur = currentIndex - 1;
    } else if (nextCur >= mutable.length) {
      nextCur = mutable.length - 1;
    }

    return FiraPlaybackQueue(
      items: List<FiraMediaItem>.unmodifiable(mutable),
      currentIndex: nextCur.clamp(0, mutable.length - 1),
      loopMode: loopMode,
      isShuffled: isShuffled,
      originalItems: nextOriginal,
    );
  }

  /// Appends [extra] entries to the tail of the queue (and [originalItems] when
  /// shuffled) without interrupting the currently playing item.
  FiraPlaybackQueue appendItems(List<FiraMediaItem> extra) {
    if (extra.isEmpty) return this;
    final combined = List<FiraMediaItem>.unmodifiable([...items, ...extra]);
    final nextOriginal = originalItems == null
        ? null
        : List<FiraMediaItem>.unmodifiable([...originalItems!, ...extra]);
    return FiraPlaybackQueue(
      items: combined,
      currentIndex: items.isEmpty ? 0 : currentIndex.clamp(0, combined.length - 1),
      loopMode: loopMode,
      isShuffled: isShuffled,
      originalItems: nextOriginal,
    );
  }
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
    profileId: raw.profileId,
    fileId: raw.fileId,
  );
}

/// 统一处理桌面端键盘快捷键（支持自定义热键绑定 GAP-07a、IINA `O` 键时间 HUD 快显、
/// 队列抽屉以及 DVD/蓝光交互菜单导航），返回 [KeyEventResult]。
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
  ValueChanged<double>? onAudioDelayDelta,
  ValueChanged<int>? onSubSeekRelative,
  VoidCallback? onCycleAbLoop,
  VoidCallback? onOpenBookmarks,
  VoidCallback? onToggleAlwaysOnTop,
  VoidCallback? onRotateVideo,
  ValueChanged<Offset>? onPanStep,
  VoidCallback? onPanReset,
  VoidCallback? onCycleAudioTrack,
  VoidCallback? onCycleSubtitleTrack,
  ValueChanged<int>? onQuickShaderSlot,
  VoidCallback? onOpenShortcuts,
  VoidCallback? onOpenChapters,
  VoidCallback? onFlashTimeHud,
  VoidCallback? onOpenQueue,
  PlayerHotkeyBindings? customBindings,
  Duration seekStep = const Duration(seconds: 10),
  bool osdVisible = false,
  bool hasOsdButtonFocus = false,
  bool enableOsdArrowFocusTraversal = true,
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
  final bindings = customBindings ?? const PlayerHotkeyBindings();

  // Never intercept OS/window shortcuts (e.g. Win/Cmd combos or Alt+F4).
  if (metaPressed || (altPressed && key == LogicalKeyboardKey.f4)) {
    return KeyEventResult.ignored;
  }

  // Always allow Esc to exit fullscreen or player.
  if (key == LogicalKeyboardKey.escape && !ctrlPressed && !altPressed) {
    onExit();
    return KeyEventResult.handled;
  }

  // Resolve bound action dynamically first for Lock & Stats HUD (which work even when locked).
  final resolvedAction = bindings.resolveAction(
    event,
    ctrlPressed: ctrlPressed,
    shiftPressed: shiftPressed,
    altPressed: altPressed,
  );
  if (resolvedAction == PlayerHotkeyAction.toggleLock) {
    onToggleLock();
    return KeyEventResult.handled;
  }
  if (resolvedAction == PlayerHotkeyAction.toggleStatsHud ||
      (!ctrlPressed &&
          !altPressed &&
          !shiftPressed &&
          key == LogicalKeyboardKey.tab &&
          !bindings.isCustomized(PlayerHotkeyAction.toggleStatsHud))) {
    onToggleStatsHud();
    return KeyEventResult.handled;
  }

  if (locked) {
    if (altPressed) return KeyEventResult.ignored;
    onRevealLockHint();
    return KeyEventResult.handled;
  }

  // Handle built-in Ctrl-modified shortcuts (disc menu & shader slots) if not claimed by a custom binding.
  if (ctrlPressed && resolvedAction == null) {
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

  // HC-Player & YaoPlayer optical disc shortcut: Home (Top Menu).
  if (!ctrlPressed &&
      !altPressed &&
      key == LogicalKeyboardKey.home &&
      onOpenDiscTopMenu != null &&
      resolvedAction == null) {
    onOpenDiscTopMenu();
    return KeyEventResult.handled;
  }
  // When interactive DVD/Blu-ray disc menu is active, route D-Pad & Enter directly to discnav.
  if (discMenuInteractiveMode && onDiscNavKey != null && !ctrlPressed && !altPressed) {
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
  if (!ctrlPressed && !altPressed && !shiftPressed) {
    if (osdVisible) {
      if (enableOsdArrowFocusTraversal &&
          (key == LogicalKeyboardKey.arrowUp ||
              key == LogicalKeyboardKey.arrowDown ||
              key == LogicalKeyboardKey.arrowLeft ||
              key == LogicalKeyboardKey.arrowRight)) {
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
  }

  // Dynamic dispatch via PlayerHotkeyBindings (GAP-07a).
  if (resolvedAction != null) {
    return _dispatchResolvedAction(
      resolvedAction,
      seekStep: seekStep,
      onPlayOrPause: onPlayOrPause,
      onSeekRelative: onSeekRelative,
      onVolumeDelta: onVolumeDelta,
      onToggleMute: onToggleMute,
      onToggleDanmaku: onToggleDanmaku,
      onSkipActiveSegment: onSkipActiveSegment,
      onNextEpisode: onNextEpisode,
      onPreviousEpisode: onPreviousEpisode,
      onCaptureScreenshot: onCaptureScreenshot,
      onStepSpeed: onStepSpeed,
      onStepFrame: onStepFrame,
      onToggleFullscreen: onToggleFullscreen,
      onResetSpeed: onResetSpeed,
      onSubDelayDelta: onSubDelayDelta,
      onAudioDelayDelta: onAudioDelayDelta,
      onSubSeekRelative: onSubSeekRelative,
      onCycleAbLoop: onCycleAbLoop,
      onOpenBookmarks: onOpenBookmarks,
      onToggleAlwaysOnTop: onToggleAlwaysOnTop,
      onRotateVideo: onRotateVideo,
      onPanStep: onPanStep,
      onPanReset: onPanReset,
      onCycleAudioTrack: onCycleAudioTrack,
      onCycleSubtitleTrack: onCycleSubtitleTrack,
      onOpenShortcuts: onOpenShortcuts,
      onOpenChapters: onOpenChapters,
      onFlashTimeHud: onFlashTimeHud,
      onOpenQueue: onOpenQueue,
    );
  }

  if (altPressed) return KeyEventResult.ignored;

  // Secondary non-overridden aliases (`?` for shortcuts, `F11` for fullscreen, `PgUp`/`PgDn` for channels).
  final isQuestionShortcut =
      key == LogicalKeyboardKey.question ||
      (key == LogicalKeyboardKey.slash && shiftPressed) ||
      event.character == '?';
  if (isQuestionShortcut &&
      !bindings.isCustomized(PlayerHotkeyAction.openShortcuts) &&
      onOpenShortcuts != null) {
    onOpenShortcuts();
    return KeyEventResult.handled;
  }
  if (!ctrlPressed && !shiftPressed) {
    if (key == LogicalKeyboardKey.f11 &&
        !bindings.isCustomized(PlayerHotkeyAction.toggleFullscreen) &&
        onToggleFullscreen != null) {
      onToggleFullscreen();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      (onPreviousChannel ?? onPreviousEpisode)();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      (onNextChannel ?? onNextEpisode)();
      return KeyEventResult.handled;
    }
  }
  return KeyEventResult.ignored;
}

KeyEventResult _dispatchResolvedAction(
  PlayerHotkeyAction action, {
  required Duration seekStep,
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
  VoidCallback? onToggleFullscreen,
  VoidCallback? onResetSpeed,
  ValueChanged<double>? onSubDelayDelta,
  ValueChanged<double>? onAudioDelayDelta,
  ValueChanged<int>? onSubSeekRelative,
  VoidCallback? onCycleAbLoop,
  VoidCallback? onOpenBookmarks,
  VoidCallback? onToggleAlwaysOnTop,
  VoidCallback? onRotateVideo,
  ValueChanged<Offset>? onPanStep,
  VoidCallback? onPanReset,
  VoidCallback? onCycleAudioTrack,
  VoidCallback? onCycleSubtitleTrack,
  VoidCallback? onOpenShortcuts,
  VoidCallback? onOpenChapters,
  VoidCallback? onFlashTimeHud,
  VoidCallback? onOpenQueue,
}) {
  switch (action) {
    case PlayerHotkeyAction.playPause:
      onPlayOrPause();
    case PlayerHotkeyAction.seekForward:
      onSeekRelative(seekStep);
    case PlayerHotkeyAction.seekBackward:
      onSeekRelative(-seekStep);
    case PlayerHotkeyAction.volumeUp:
      onVolumeDelta(5);
    case PlayerHotkeyAction.volumeDown:
      onVolumeDelta(-5);
    case PlayerHotkeyAction.toggleMute:
      onToggleMute();
    case PlayerHotkeyAction.toggleDanmaku:
      onToggleDanmaku();
    case PlayerHotkeyAction.skipSegment:
      onSkipActiveSegment();
    case PlayerHotkeyAction.nextEpisode:
      onNextEpisode();
    case PlayerHotkeyAction.previousEpisode:
      onPreviousEpisode();
    case PlayerHotkeyAction.toggleFullscreen:
      if (onToggleFullscreen == null) return KeyEventResult.ignored;
      onToggleFullscreen();
    case PlayerHotkeyAction.screenshot:
      onCaptureScreenshot();
    case PlayerHotkeyAction.speedDown:
      onStepSpeed(-1);
    case PlayerHotkeyAction.speedUp:
      onStepSpeed(1);
    case PlayerHotkeyAction.resetSpeed:
      if (onResetSpeed == null) return KeyEventResult.ignored;
      onResetSpeed();
    case PlayerHotkeyAction.subDelayMinus:
      if (onSubDelayDelta == null) return KeyEventResult.ignored;
      onSubDelayDelta(-0.1);
    case PlayerHotkeyAction.subDelayPlus:
      if (onSubDelayDelta == null) return KeyEventResult.ignored;
      onSubDelayDelta(0.1);
    case PlayerHotkeyAction.audioDelayMinus:
      if (onAudioDelayDelta == null) return KeyEventResult.ignored;
      onAudioDelayDelta(-0.05);
    case PlayerHotkeyAction.audioDelayPlus:
      if (onAudioDelayDelta == null) return KeyEventResult.ignored;
      onAudioDelayDelta(0.05);
    case PlayerHotkeyAction.subSeekPrev:
      if (onSubSeekRelative == null) return KeyEventResult.ignored;
      onSubSeekRelative(-1);
    case PlayerHotkeyAction.subSeekNext:
      if (onSubSeekRelative == null) return KeyEventResult.ignored;
      onSubSeekRelative(1);
    case PlayerHotkeyAction.subSeekRepeat:
      if (onSubSeekRelative == null) return KeyEventResult.ignored;
      onSubSeekRelative(0);
    case PlayerHotkeyAction.abLoop:
      if (onCycleAbLoop == null) return KeyEventResult.ignored;
      onCycleAbLoop();
    case PlayerHotkeyAction.bookmarks:
      if (onOpenBookmarks == null) return KeyEventResult.ignored;
      onOpenBookmarks();
    case PlayerHotkeyAction.toggleAlwaysOnTop:
      if (onToggleAlwaysOnTop == null) return KeyEventResult.ignored;
      onToggleAlwaysOnTop();
    case PlayerHotkeyAction.rotateVideo:
      if (onRotateVideo == null) return KeyEventResult.ignored;
      onRotateVideo();
    case PlayerHotkeyAction.panLeft:
      if (onPanStep == null) return KeyEventResult.ignored;
      onPanStep(const Offset(-1, 0));
    case PlayerHotkeyAction.panRight:
      if (onPanStep == null) return KeyEventResult.ignored;
      onPanStep(const Offset(1, 0));
    case PlayerHotkeyAction.panUp:
      if (onPanStep == null) return KeyEventResult.ignored;
      onPanStep(const Offset(0, -1));
    case PlayerHotkeyAction.panDown:
      if (onPanStep == null) return KeyEventResult.ignored;
      onPanStep(const Offset(0, 1));
    case PlayerHotkeyAction.panReset:
      if (onPanReset == null) return KeyEventResult.ignored;
      onPanReset();
    case PlayerHotkeyAction.cycleAudio:
      if (onCycleAudioTrack == null) return KeyEventResult.ignored;
      onCycleAudioTrack();
    case PlayerHotkeyAction.cycleSubtitle:
      if (onCycleSubtitleTrack == null) return KeyEventResult.ignored;
      onCycleSubtitleTrack();
    case PlayerHotkeyAction.openChapters:
      if (onOpenChapters == null) return KeyEventResult.ignored;
      onOpenChapters();
    case PlayerHotkeyAction.openQueue:
      if (onOpenQueue == null) return KeyEventResult.ignored;
      onOpenQueue();
    case PlayerHotkeyAction.flashTimeHud:
      if (onFlashTimeHud == null) return KeyEventResult.ignored;
      onFlashTimeHud();
    case PlayerHotkeyAction.openShortcuts:
      if (onOpenShortcuts == null) return KeyEventResult.ignored;
      onOpenShortcuts();
    case PlayerHotkeyAction.frameForward:
      onStepFrame(true);
    case PlayerHotkeyAction.frameBackward:
      onStepFrame(false);
    case PlayerHotkeyAction.toggleStatsHud:
    case PlayerHotkeyAction.toggleLock:
      return KeyEventResult.ignored;
  }
  return KeyEventResult.handled;
}
