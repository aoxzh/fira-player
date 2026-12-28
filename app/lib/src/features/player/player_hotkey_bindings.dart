// GAP-07a: Interactive Custom Hotkey Bindings & Dynamic Key Dispatch (Plezy / IINA parity).
// Persisted as JSON map `actionId -> keySpec` at shared SQLite setting key `'player.custom_hotkeys'`.
// Zero hardcoded hex colors; full 4-locale copy (en / zh / zh-Hant / ja).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';

/// Shared SQLite setting key for customized desktop player keybindings.
const String kPlayerCustomHotkeysSettingKey = 'player.custom_hotkeys';

/// Canonical player hotkey actions that users can inspect and rebind.
enum PlayerHotkeyAction {
  playPause('play_pause', 'Space'),
  frameBackward('frame_backward', 'Comma'),
  frameForward('frame_forward', 'Period'),
  nextEpisode('next_episode', 'KeyN'),
  previousEpisode('previous_episode', 'KeyP'),
  seekBackward('seek_backward', 'ArrowLeft'),
  seekForward('seek_forward', 'ArrowRight'),
  skipSegment('skip_segment', 'KeyS'),
  openChapters('open_chapters', 'KeyC'),
  openQueue('open_queue', 'KeyQ'),
  volumeUp('volume_up', 'ArrowUp'),
  volumeDown('volume_down', 'ArrowDown'),
  toggleMute('toggle_mute', 'KeyM'),
  speedDown('speed_down', 'BracketLeft'),
  speedUp('speed_up', 'BracketRight'),
  resetSpeed('reset_speed', 'Backspace'),
  cycleAudio('cycle_audio', 'KeyA'),
  cycleSubtitle('cycle_subtitle', 'KeyJ'),
  subDelayMinus('sub_delay_minus', 'KeyZ'),
  subDelayPlus('sub_delay_plus', 'KeyX'),
  audioDelayMinus('audio_delay_minus', 'Ctrl+KeyZ'),
  audioDelayPlus('audio_delay_plus', 'Ctrl+KeyX'),
  subSeekPrev('sub_seek_prev', 'Ctrl+ArrowLeft'),
  subSeekNext('sub_seek_next', 'Ctrl+ArrowRight'),
  subSeekRepeat('sub_seek_repeat', 'Ctrl+ArrowDown'),
  abLoop('ab_loop', 'Shift+KeyL'),
  bookmarks('bookmarks', 'Ctrl+KeyB'),
  toggleAlwaysOnTop('toggle_always_on_top', 'Ctrl+KeyT'),
  rotateVideo('rotate_video', 'KeyR'),
  panLeft('pan_left', 'Alt+ArrowLeft'),
  panRight('pan_right', 'Alt+ArrowRight'),
  panUp('pan_up', 'Alt+ArrowUp'),
  panDown('pan_down', 'Alt+ArrowDown'),
  panReset('pan_reset', 'Alt+Digit0'),
  toggleDanmaku('toggle_danmaku', 'KeyD'),
  toggleFullscreen('toggle_fullscreen', 'KeyF'),
  screenshot('screenshot', 'F12'),
  toggleStatsHud('toggle_stats_hud', 'KeyI'),
  flashTimeHud('flash_time_hud', 'KeyO'),
  toggleLock('toggle_lock', 'KeyL'),
  openShortcuts('open_shortcuts', 'F1');

  const PlayerHotkeyAction(this.id, this.defaultKeySpec);

  /// Stable JSON key stored under `'player.custom_hotkeys'`.
  final String id;

  /// Canonical default key specification (e.g. `'Space'`, `'KeyO'`, `'Ctrl+Shift+M'`).
  final String defaultKeySpec;

  static PlayerHotkeyAction? byId(String id) {
    for (final a in values) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// Localized 4-locale action label (`en` / `zh` / `zh-Hant` / `ja`).
  String localizedLabel(Locale locale) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => switch (this) {
        PlayerHotkeyAction.playPause => '播放 / 暫停',
        PlayerHotkeyAction.frameBackward => '上一影格步進',
        PlayerHotkeyAction.frameForward => '下一影格步進',
        PlayerHotkeyAction.nextEpisode => '下一集',
        PlayerHotkeyAction.previousEpisode => '上一集',
        PlayerHotkeyAction.seekBackward => '快退（依手勢步進）',
        PlayerHotkeyAction.seekForward => '快進（依手勢步進）',
        PlayerHotkeyAction.skipSegment => '跳過片頭/片尾（無段落時截圖）',
        PlayerHotkeyAction.openChapters => '開啟章節導覽',
        PlayerHotkeyAction.openQueue => '開啟播放佇列',
        PlayerHotkeyAction.volumeUp => '音量 +5%',
        PlayerHotkeyAction.volumeDown => '音量 -5%',
        PlayerHotkeyAction.toggleMute => '靜音 / 取消靜音',
        PlayerHotkeyAction.speedDown => '降低播放倍速',
        PlayerHotkeyAction.speedUp => '提高播放倍速',
        PlayerHotkeyAction.resetSpeed => '重設為 1.0× 原速',
        PlayerHotkeyAction.cycleAudio => '快速切換下一音軌',
        PlayerHotkeyAction.cycleSubtitle => '快速切換下一字幕 / 關閉',
        PlayerHotkeyAction.subDelayMinus => '字幕偏移 -100ms',
        PlayerHotkeyAction.subDelayPlus => '字幕偏移 +100ms',
        PlayerHotkeyAction.audioDelayMinus => '音訊偏移 -50ms',
        PlayerHotkeyAction.audioDelayPlus => '音訊偏移 +50ms',
        PlayerHotkeyAction.subSeekPrev => '跳至上一句字幕',
        PlayerHotkeyAction.subSeekNext => '跳至下一句字幕',
        PlayerHotkeyAction.subSeekRepeat => '重播目前字幕',
        PlayerHotkeyAction.abLoop => '循環 A-B 復讀區間',
        PlayerHotkeyAction.bookmarks => '開啟 / 新增影片書籤',
        PlayerHotkeyAction.toggleAlwaysOnTop => '視窗釘選置頂開關',
        PlayerHotkeyAction.rotateVideo => '順時針旋轉畫面 90°',
        PlayerHotkeyAction.panLeft => '畫面左移',
        PlayerHotkeyAction.panRight => '畫面右移',
        PlayerHotkeyAction.panUp => '畫面上移',
        PlayerHotkeyAction.panDown => '畫面下移',
        PlayerHotkeyAction.panReset => '重設畫面平移位置',
        PlayerHotkeyAction.toggleDanmaku => '顯示 / 隱藏彈幕',
        PlayerHotkeyAction.toggleFullscreen => '進入 / 退出全螢幕',
        PlayerHotkeyAction.screenshot => '擷取目前畫面並儲存 PNG',
        PlayerHotkeyAction.toggleStatsHud => '開關媒體即時統計 HUD',
        PlayerHotkeyAction.flashTimeHud => '快顯時間與進度 HUD',
        PlayerHotkeyAction.toggleLock => '鎖定 / 解鎖螢幕防誤觸',
        PlayerHotkeyAction.openShortcuts => '開啟快捷鍵設定',
      },
      'zh' => switch (this) {
        PlayerHotkeyAction.playPause => '播放 / 暂停',
        PlayerHotkeyAction.frameBackward => '上一帧步进',
        PlayerHotkeyAction.frameForward => '下一帧步进',
        PlayerHotkeyAction.nextEpisode => '下一集',
        PlayerHotkeyAction.previousEpisode => '上一集',
        PlayerHotkeyAction.seekBackward => '快退（按手势步进）',
        PlayerHotkeyAction.seekForward => '快进（按手势步进）',
        PlayerHotkeyAction.skipSegment => '跳过片头/片尾（无段落时截图）',
        PlayerHotkeyAction.openChapters => '打开章节导航',
        PlayerHotkeyAction.openQueue => '打开播放队列',
        PlayerHotkeyAction.volumeUp => '音量 +5%',
        PlayerHotkeyAction.volumeDown => '音量 -5%',
        PlayerHotkeyAction.toggleMute => '静音 / 取消静音',
        PlayerHotkeyAction.speedDown => '降低播放倍速',
        PlayerHotkeyAction.speedUp => '提高播放倍速',
        PlayerHotkeyAction.resetSpeed => '重置为 1.0× 原速',
        PlayerHotkeyAction.cycleAudio => '快速切换下一音轨',
        PlayerHotkeyAction.cycleSubtitle => '快速切换下一字幕 / 关闭',
        PlayerHotkeyAction.subDelayMinus => '字幕偏移 -100ms',
        PlayerHotkeyAction.subDelayPlus => '字幕偏移 +100ms',
        PlayerHotkeyAction.audioDelayMinus => '音频偏移 -50ms',
        PlayerHotkeyAction.audioDelayPlus => '音频偏移 +50ms',
        PlayerHotkeyAction.subSeekPrev => '跳至上一句字幕',
        PlayerHotkeyAction.subSeekNext => '跳至下一句字幕',
        PlayerHotkeyAction.subSeekRepeat => '重播当前字幕',
        PlayerHotkeyAction.abLoop => '循环 A-B 复读区间',
        PlayerHotkeyAction.bookmarks => '打开 / 添加视频书签',
        PlayerHotkeyAction.toggleAlwaysOnTop => '窗口置顶开关',
        PlayerHotkeyAction.rotateVideo => '顺时针旋转画面 90°',
        PlayerHotkeyAction.panLeft => '画面左移',
        PlayerHotkeyAction.panRight => '画面右移',
        PlayerHotkeyAction.panUp => '画面上移',
        PlayerHotkeyAction.panDown => '画面下移',
        PlayerHotkeyAction.panReset => '重置画面平移位置',
        PlayerHotkeyAction.toggleDanmaku => '显示 / 隐藏弹幕',
        PlayerHotkeyAction.toggleFullscreen => '进入 / 退出全屏',
        PlayerHotkeyAction.screenshot => '截取当前画面并保存 PNG',
        PlayerHotkeyAction.toggleStatsHud => '开关媒体实时统计 HUD',
        PlayerHotkeyAction.flashTimeHud => '闪显时间与进度 HUD',
        PlayerHotkeyAction.toggleLock => '锁定 / 解锁屏幕防误触',
        PlayerHotkeyAction.openShortcuts => '打开快捷键设置',
      },
      'ja' => switch (this) {
        PlayerHotkeyAction.playPause => '再生 / 一時停止',
        PlayerHotkeyAction.frameBackward => '1フレーム戻る',
        PlayerHotkeyAction.frameForward => '1フレーム進む',
        PlayerHotkeyAction.nextEpisode => '次のエピソード',
        PlayerHotkeyAction.previousEpisode => '前のエピソード',
        PlayerHotkeyAction.seekBackward => '巻き戻し',
        PlayerHotkeyAction.seekForward => '早送り',
        PlayerHotkeyAction.skipSegment => 'OP/ED スキップ（未検出時は撮影）',
        PlayerHotkeyAction.openChapters => 'チャプター一覧を開く',
        PlayerHotkeyAction.openQueue => '再生キューを開く',
        PlayerHotkeyAction.volumeUp => '音量 +5%',
        PlayerHotkeyAction.volumeDown => '音量 -5%',
        PlayerHotkeyAction.toggleMute => 'ミュート切替',
        PlayerHotkeyAction.speedDown => '再生速度を下げる',
        PlayerHotkeyAction.speedUp => '再生速度を上げる',
        PlayerHotkeyAction.resetSpeed => '再生速度を 1.0× に戻す',
        PlayerHotkeyAction.cycleAudio => '音声トラック切替',
        PlayerHotkeyAction.cycleSubtitle => '字幕トラック切替 / オフ',
        PlayerHotkeyAction.subDelayMinus => '字幕オフセット -100ms',
        PlayerHotkeyAction.subDelayPlus => '字幕オフセット +100ms',
        PlayerHotkeyAction.audioDelayMinus => '音声オフセット -50ms',
        PlayerHotkeyAction.audioDelayPlus => '音声オフセット +50ms',
        PlayerHotkeyAction.subSeekPrev => '前の字幕へ移動',
        PlayerHotkeyAction.subSeekNext => '次の字幕へ移動',
        PlayerHotkeyAction.subSeekRepeat => '現在の字幕を再再生',
        PlayerHotkeyAction.abLoop => 'A-B ループ切替',
        PlayerHotkeyAction.bookmarks => 'ブックマークを開く',
        PlayerHotkeyAction.toggleAlwaysOnTop => '常に手前に表示切替',
        PlayerHotkeyAction.rotateVideo => '映像を 90° 回転',
        PlayerHotkeyAction.panLeft => '映像を左へ移動',
        PlayerHotkeyAction.panRight => '映像を右へ移動',
        PlayerHotkeyAction.panUp => '映像を上へ移動',
        PlayerHotkeyAction.panDown => '映像を下へ移動',
        PlayerHotkeyAction.panReset => '映像パン位置をリセット',
        PlayerHotkeyAction.toggleDanmaku => '弾幕の表示切替',
        PlayerHotkeyAction.toggleFullscreen => 'フルスクリーン切替',
        PlayerHotkeyAction.screenshot => 'スクリーンショット保存 (PNG)',
        PlayerHotkeyAction.toggleStatsHud => 'メディア統計 HUD 切替',
        PlayerHotkeyAction.flashTimeHud => '時間・進捗 HUD を一時表示',
        PlayerHotkeyAction.toggleLock => '画面ロック切替',
        PlayerHotkeyAction.openShortcuts => 'ショートカット設定を開く',
      },
      _ => switch (this) {
        PlayerHotkeyAction.playPause => 'Play / Pause',
        PlayerHotkeyAction.frameBackward => 'Step Back 1 Frame',
        PlayerHotkeyAction.frameForward => 'Step Forward 1 Frame',
        PlayerHotkeyAction.nextEpisode => 'Next Episode',
        PlayerHotkeyAction.previousEpisode => 'Previous Episode',
        PlayerHotkeyAction.seekBackward => 'Seek Backward',
        PlayerHotkeyAction.seekForward => 'Seek Forward',
        PlayerHotkeyAction.skipSegment => 'Skip Intro / Outro (or Shot)',
        PlayerHotkeyAction.openChapters => 'Open Chapters Drawer',
        PlayerHotkeyAction.openQueue => 'Open Playback Queue',
        PlayerHotkeyAction.volumeUp => 'Volume +5%',
        PlayerHotkeyAction.volumeDown => 'Volume -5%',
        PlayerHotkeyAction.toggleMute => 'Mute / Unmute',
        PlayerHotkeyAction.speedDown => 'Decrease Speed',
        PlayerHotkeyAction.speedUp => 'Increase Speed',
        PlayerHotkeyAction.resetSpeed => 'Reset Speed to 1.0×',
        PlayerHotkeyAction.cycleAudio => 'Cycle Audio Track',
        PlayerHotkeyAction.cycleSubtitle => 'Cycle Subtitle Track / Off',
        PlayerHotkeyAction.subDelayMinus => 'Subtitle Delay -100ms',
        PlayerHotkeyAction.subDelayPlus => 'Subtitle Delay +100ms',
        PlayerHotkeyAction.audioDelayMinus => 'Audio Delay -50ms',
        PlayerHotkeyAction.audioDelayPlus => 'Audio Delay +50ms',
        PlayerHotkeyAction.subSeekPrev => 'Previous Subtitle Line',
        PlayerHotkeyAction.subSeekNext => 'Next Subtitle Line',
        PlayerHotkeyAction.subSeekRepeat => 'Repeat Current Subtitle Line',
        PlayerHotkeyAction.abLoop => 'Cycle A-B Loop (A -> B -> Clear)',
        PlayerHotkeyAction.bookmarks => 'Open Video Bookmarks',
        PlayerHotkeyAction.toggleAlwaysOnTop => 'Toggle Always-on-Top Pin',
        PlayerHotkeyAction.rotateVideo => 'Rotate Video 90°',
        PlayerHotkeyAction.panLeft => 'Pan Video Left',
        PlayerHotkeyAction.panRight => 'Pan Video Right',
        PlayerHotkeyAction.panUp => 'Pan Video Up',
        PlayerHotkeyAction.panDown => 'Pan Video Down',
        PlayerHotkeyAction.panReset => 'Reset Video Pan',
        PlayerHotkeyAction.toggleDanmaku => 'Toggle Danmaku',
        PlayerHotkeyAction.toggleFullscreen => 'Toggle Fullscreen',
        PlayerHotkeyAction.screenshot => 'Capture Screenshot (PNG)',
        PlayerHotkeyAction.toggleStatsHud => 'Toggle Media Stats HUD',
        PlayerHotkeyAction.flashTimeHud => 'Flash Time & Progress HUD',
        PlayerHotkeyAction.toggleLock => 'Lock / Unlock Screen',
        PlayerHotkeyAction.openShortcuts => 'Open Keyboard Shortcuts',
      },
    };
  }
}

/// Bi-directional canonical token table for keyboard keys.
final Map<String, LogicalKeyboardKey> _tokenToKey = <String, LogicalKeyboardKey>{
  'Space': LogicalKeyboardKey.space,
  'Enter': LogicalKeyboardKey.enter,
  'Backspace': LogicalKeyboardKey.backspace,
  'Tab': LogicalKeyboardKey.tab,
  'ArrowUp': LogicalKeyboardKey.arrowUp,
  'ArrowDown': LogicalKeyboardKey.arrowDown,
  'ArrowLeft': LogicalKeyboardKey.arrowLeft,
  'ArrowRight': LogicalKeyboardKey.arrowRight,
  'PageUp': LogicalKeyboardKey.pageUp,
  'PageDown': LogicalKeyboardKey.pageDown,
  'Home': LogicalKeyboardKey.home,
  'End': LogicalKeyboardKey.end,
  'Insert': LogicalKeyboardKey.insert,
  'Delete': LogicalKeyboardKey.delete,
  'BracketLeft': LogicalKeyboardKey.bracketLeft,
  'BracketRight': LogicalKeyboardKey.bracketRight,
  'Period': LogicalKeyboardKey.period,
  'Comma': LogicalKeyboardKey.comma,
  'Slash': LogicalKeyboardKey.slash,
  'Backslash': LogicalKeyboardKey.backslash,
  'Semicolon': LogicalKeyboardKey.semicolon,
  'Quote': LogicalKeyboardKey.quoteSingle,
  'Minus': LogicalKeyboardKey.minus,
  'Equal': LogicalKeyboardKey.equal,
  'Backquote': LogicalKeyboardKey.backquote,
  'KeyA': LogicalKeyboardKey.keyA,
  'KeyB': LogicalKeyboardKey.keyB,
  'KeyC': LogicalKeyboardKey.keyC,
  'KeyD': LogicalKeyboardKey.keyD,
  'KeyE': LogicalKeyboardKey.keyE,
  'KeyF': LogicalKeyboardKey.keyF,
  'KeyG': LogicalKeyboardKey.keyG,
  'KeyH': LogicalKeyboardKey.keyH,
  'KeyI': LogicalKeyboardKey.keyI,
  'KeyJ': LogicalKeyboardKey.keyJ,
  'KeyK': LogicalKeyboardKey.keyK,
  'KeyL': LogicalKeyboardKey.keyL,
  'KeyM': LogicalKeyboardKey.keyM,
  'KeyN': LogicalKeyboardKey.keyN,
  'KeyO': LogicalKeyboardKey.keyO,
  'KeyP': LogicalKeyboardKey.keyP,
  'KeyQ': LogicalKeyboardKey.keyQ,
  'KeyR': LogicalKeyboardKey.keyR,
  'KeyS': LogicalKeyboardKey.keyS,
  'KeyT': LogicalKeyboardKey.keyT,
  'KeyU': LogicalKeyboardKey.keyU,
  'KeyV': LogicalKeyboardKey.keyV,
  'KeyW': LogicalKeyboardKey.keyW,
  'KeyX': LogicalKeyboardKey.keyX,
  'KeyY': LogicalKeyboardKey.keyY,
  'KeyZ': LogicalKeyboardKey.keyZ,
  'Digit0': LogicalKeyboardKey.digit0,
  'Digit1': LogicalKeyboardKey.digit1,
  'Digit2': LogicalKeyboardKey.digit2,
  'Digit3': LogicalKeyboardKey.digit3,
  'Digit4': LogicalKeyboardKey.digit4,
  'Digit5': LogicalKeyboardKey.digit5,
  'Digit6': LogicalKeyboardKey.digit6,
  'Digit7': LogicalKeyboardKey.digit7,
  'Digit8': LogicalKeyboardKey.digit8,
  'Digit9': LogicalKeyboardKey.digit9,
  'F1': LogicalKeyboardKey.f1,
  'F2': LogicalKeyboardKey.f2,
  'F3': LogicalKeyboardKey.f3,
  'F4': LogicalKeyboardKey.f4,
  'F5': LogicalKeyboardKey.f5,
  'F6': LogicalKeyboardKey.f6,
  'F7': LogicalKeyboardKey.f7,
  'F8': LogicalKeyboardKey.f8,
  'F9': LogicalKeyboardKey.f9,
  'F10': LogicalKeyboardKey.f10,
  'F11': LogicalKeyboardKey.f11,
  'F12': LogicalKeyboardKey.f12,
};

final Map<LogicalKeyboardKey, String> _keyToToken = <LogicalKeyboardKey, String>{
  for (final e in _tokenToKey.entries) e.value: e.key,
};

bool _isModifierKey(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.control ||
    key == LogicalKeyboardKey.controlLeft ||
    key == LogicalKeyboardKey.controlRight ||
    key == LogicalKeyboardKey.shift ||
    key == LogicalKeyboardKey.shiftLeft ||
    key == LogicalKeyboardKey.shiftRight ||
    key == LogicalKeyboardKey.alt ||
    key == LogicalKeyboardKey.altLeft ||
    key == LogicalKeyboardKey.altRight ||
    key == LogicalKeyboardKey.meta ||
    key == LogicalKeyboardKey.metaLeft ||
    key == LogicalKeyboardKey.metaRight;

/// Normalizes a keySpec string (e.g. `'ctrl+shift+k'` -> `'Ctrl+Shift+KeyK'`).
String normalizeKeySpec(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final parts = trimmed
      .split('+')
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '';

  var ctrl = false;
  var alt = false;
  var shift = false;
  String? mainToken;

  for (final part in parts) {
    final lower = part.toLowerCase();
    if (lower == 'ctrl' || lower == 'control') {
      ctrl = true;
    } else if (lower == 'alt' || lower == 'option') {
      alt = true;
    } else if (lower == 'shift') {
      shift = true;
    } else {
      mainToken = _normalizeSingleToken(part);
    }
  }
  if (mainToken == null || mainToken.isEmpty) return '';

  final out = <String>[
    if (ctrl) 'Ctrl',
    if (alt) 'Alt',
    if (shift) 'Shift',
    mainToken,
  ];
  return out.join('+');
}

String _normalizeSingleToken(String token) {
  if (_tokenToKey.containsKey(token)) return token;
  if (token.length == 1) {
    final upper = token.toUpperCase();
    if (upper.codeUnitAt(0) >= 65 && upper.codeUnitAt(0) <= 90) {
      return 'Key$upper';
    }
    if (upper.codeUnitAt(0) >= 48 && upper.codeUnitAt(0) <= 57) {
      return 'Digit$upper';
    }
  }
  for (final candidate in _tokenToKey.keys) {
    if (candidate.toLowerCase() == token.toLowerCase()) {
      return candidate;
    }
  }
  return token;
}

/// Captures a canonical `keySpec` from a [KeyDownEvent], or returns `null` for
/// pure modifier keys, Escape, or unsupported keys.
String? keySpecFromKeyEvent(
  KeyEvent event, {
  bool? ctrlOverride,
  bool? shiftOverride,
  bool? altOverride,
  bool? metaOverride,
}) {
  if (event is! KeyDownEvent) return null;
  final key = event.logicalKey;
  if (_isModifierKey(key) || key == LogicalKeyboardKey.escape) return null;

  final meta = metaOverride ?? HardwareKeyboard.instance.isMetaPressed;
  if (meta) return null;

  final token = _keyToToken[key];
  if (token == null) return null;

  final ctrl = ctrlOverride ?? HardwareKeyboard.instance.isControlPressed;
  final alt = altOverride ?? HardwareKeyboard.instance.isAltPressed;
  final shift = shiftOverride ?? HardwareKeyboard.instance.isShiftPressed;

  final out = <String>[
    if (ctrl) 'Ctrl',
    if (alt) 'Alt',
    if (shift) 'Shift',
    token,
  ];
  return out.join('+');
}

/// Checks whether a [KeyDownEvent] matches a canonical `keySpec`.
bool matchesKeySpec(
  KeyDownEvent event,
  String keySpec, {
  bool? ctrlPressed,
  bool? shiftPressed,
  bool? altPressed,
}) {
  final norm = normalizeKeySpec(keySpec);
  if (norm.isEmpty) return false;
  final parts = norm.split('+');
  final wantCtrl = parts.contains('Ctrl');
  final wantAlt = parts.contains('Alt');
  final wantShift = parts.contains('Shift');
  final mainToken = parts.last;
  final wantKey = _tokenToKey[mainToken];
  if (wantKey == null) return false;

  final hasCtrl = ctrlPressed ?? HardwareKeyboard.instance.isControlPressed;
  final hasAlt = altPressed ?? HardwareKeyboard.instance.isAltPressed;
  final hasShift = shiftPressed ?? HardwareKeyboard.instance.isShiftPressed;

  return event.logicalKey == wantKey &&
      hasCtrl == wantCtrl &&
      hasAlt == wantAlt &&
      hasShift == wantShift;
}

/// Formats a canonical `keySpec` into a crisp keycap label (e.g. `'ArrowRight'` -> `'→'`,
/// `'Ctrl+KeyK'` -> `'Ctrl+K'`, `''` -> `'—'`).
String formatKeySpecDisplay(String keySpec) {
  final norm = normalizeKeySpec(keySpec);
  if (norm.isEmpty) return '—';
  final parts = norm.split('+');
  final formatted = parts.map((p) {
    if (p.startsWith('Key') && p.length == 4) return p.substring(3);
    if (p.startsWith('Digit') && p.length == 6) return p.substring(5);
    return switch (p) {
      'ArrowUp' => '↑',
      'ArrowDown' => '↓',
      'ArrowLeft' => '←',
      'ArrowRight' => '→',
      'BracketLeft' => '[',
      'BracketRight' => ']',
      'Period' => '.',
      'Comma' => ',',
      'Slash' => '/',
      'Backslash' => r'\',
      'Semicolon' => ';',
      'Quote' => "'",
      'Minus' => '-',
      'Equal' => '=',
      'Backquote' => '`',
      'PageUp' => 'PgUp',
      'PageDown' => 'PgDn',
      _ => p,
    };
  });
  return formatted.join('+');
}

/// Immutable map of desktop player hotkey bindings with conflict detection & SQLite persistence.
@immutable
class PlayerHotkeyBindings {
  const PlayerHotkeyBindings({this.overrides = const <String, String>{}});

  /// Customized entries (`actionId -> keySpec`; empty string `''` means explicitly unbound).
  final Map<String, String> overrides;

  /// Effective `keySpec` for [action] (custom override if set, otherwise canonical default).
  String keySpecFor(PlayerHotkeyAction action) {
    if (overrides.containsKey(action.id)) {
      return overrides[action.id]!;
    }
    return action.defaultKeySpec;
  }

  /// Whether [action] differs from its canonical default.
  bool isCustomized(PlayerHotkeyAction action) {
    if (!overrides.containsKey(action.id)) return false;
    return overrides[action.id] != action.defaultKeySpec;
  }

  /// Whether any action has a non-default binding.
  bool get hasCustomBindings =>
      PlayerHotkeyAction.values.any(isCustomized);

  /// Finds another action currently bound to [candidateKeySpec], or `null` if free.
  PlayerHotkeyAction? findConflict(
    PlayerHotkeyAction targetAction,
    String candidateKeySpec,
  ) {
    final norm = normalizeKeySpec(candidateKeySpec);
    if (norm.isEmpty) return null;
    for (final action in PlayerHotkeyAction.values) {
      if (action == targetAction) continue;
      if (normalizeKeySpec(keySpecFor(action)) == norm) {
        return action;
      }
    }
    return null;
  }

  /// Resolves a [KeyDownEvent] to its currently bound [PlayerHotkeyAction], if any.
  PlayerHotkeyAction? resolveAction(
    KeyDownEvent event, {
    bool? ctrlPressed,
    bool? shiftPressed,
    bool? altPressed,
  }) {
    for (final action in PlayerHotkeyAction.values) {
      final spec = keySpecFor(action);
      if (spec.isEmpty) continue;
      if (matchesKeySpec(
        event,
        spec,
        ctrlPressed: ctrlPressed,
        shiftPressed: shiftPressed,
        altPressed: altPressed,
      )) {
        return action;
      }
    }
    return null;
  }

  /// Returns a new [PlayerHotkeyBindings] with [action] bound to [keySpec].
  /// When [clearConflicts] is true, any conflicting action is unbound (`''`).
  PlayerHotkeyBindings withBinding(
    PlayerHotkeyAction action,
    String keySpec, {
    bool clearConflicts = false,
  }) {
    final norm = normalizeKeySpec(keySpec);
    final next = Map<String, String>.from(overrides);
    if (clearConflicts && norm.isNotEmpty) {
      for (final other in PlayerHotkeyAction.values) {
        if (other == action) continue;
        if (normalizeKeySpec(keySpecFor(other)) == norm) {
          next[other.id] = '';
        }
      }
    }
    if (norm == action.defaultKeySpec) {
      next.remove(action.id);
    } else {
      next[action.id] = norm;
    }
    return PlayerHotkeyBindings(overrides: Map<String, String>.unmodifiable(next));
  }

  /// Explicitly unbinds [action] (`keySpec == ''`).
  PlayerHotkeyBindings clearBinding(PlayerHotkeyAction action) =>
      withBinding(action, '');

  /// Restores a single [action] to its default keySpec.
  PlayerHotkeyBindings resetAction(PlayerHotkeyAction action) {
    if (!overrides.containsKey(action.id)) return this;
    final next = Map<String, String>.from(overrides)..remove(action.id);
    return PlayerHotkeyBindings(overrides: Map<String, String>.unmodifiable(next));
  }

  /// Restores all actions to their canonical defaults.
  PlayerHotkeyBindings resetAll() => const PlayerHotkeyBindings();

  /// Serializes custom bindings as JSON map `actionId -> keySpec`.
  Map<String, String> toJson() => Map<String, String>.from(overrides);

  /// Deserializes from a JSON map `actionId -> keySpec` (tolerates both partial & full maps).
  factory PlayerHotkeyBindings.fromJson(Map<String, dynamic> json) {
    final parsed = <String, String>{};
    for (final entry in json.entries) {
      final action = PlayerHotkeyAction.byId(entry.key);
      if (action == null) continue;
      final rawVal = entry.value?.toString() ?? '';
      final norm = rawVal.trim().isEmpty ? '' : normalizeKeySpec(rawVal);
      if (norm != action.defaultKeySpec) {
        parsed[action.id] = norm;
      }
    }
    return PlayerHotkeyBindings(
      overrides: Map<String, String>.unmodifiable(parsed),
    );
  }

  static Future<PlayerHotkeyBindings> load(FiraCoreService core) async {
    try {
      final raw = await core.getSetting(kPlayerCustomHotkeysSettingKey);
      if (raw == null || raw.trim().isEmpty) {
        return const PlayerHotkeyBindings();
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return PlayerHotkeyBindings.fromJson(decoded);
      }
    } catch (_) {}
    return const PlayerHotkeyBindings();
  }

  Future<void> save(FiraCoreService core) async {
    try {
      await core.setSetting(
        kPlayerCustomHotkeysSettingKey,
        jsonEncode(toJson()),
      );
    } catch (_) {}
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! PlayerHotkeyBindings) return false;
    if (overrides.length != other.overrides.length) return false;
    for (final e in overrides.entries) {
      if (other.overrides[e.key] != e.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAllUnordered(
    overrides.entries.map((e) => Object.hash(e.key, e.value)),
  );
}

/// Riverpod notifier managing persisted custom player hotkeys across Settings & Player.
class PlayerHotkeyBindingsNotifier extends Notifier<PlayerHotkeyBindings> {
  Future<PlayerHotkeyBindings>? _loadFuture;
  bool _loaded = false;

  @override
  PlayerHotkeyBindings build() {
    unawaited(ensureLoaded());
    return const PlayerHotkeyBindings();
  }

  Future<PlayerHotkeyBindings> ensureLoaded() {
    if (_loaded) return Future<PlayerHotkeyBindings>.value(state);
    final existing = _loadFuture;
    if (existing != null) return existing;
    final core = ref.read(firaCoreProvider);
    final fut = PlayerHotkeyBindings.load(core).then((loaded) {
      _loaded = true;
      if (loaded != state) {
        state = loaded;
      }
      return state;
    });
    _loadFuture = fut;
    return fut;
  }

  Future<void> updateBindings(PlayerHotkeyBindings next) async {
    _loaded = true;
    state = next;
    await next.save(ref.read(firaCoreProvider));
  }

  Future<void> setBinding(
    PlayerHotkeyAction action,
    String keySpec, {
    bool clearConflicts = true,
  }) => updateBindings(
    state.withBinding(action, keySpec, clearConflicts: clearConflicts),
  );

  Future<void> clearBinding(PlayerHotkeyAction action) =>
      updateBindings(state.clearBinding(action));

  Future<void> resetAction(PlayerHotkeyAction action) =>
      updateBindings(state.resetAction(action));

  Future<void> resetAll() => updateBindings(state.resetAll());
}

final playerHotkeyBindingsProvider =
    NotifierProvider<PlayerHotkeyBindingsNotifier, PlayerHotkeyBindings>(
      PlayerHotkeyBindingsNotifier.new,
    );

/// Single shortcut row entry (either editable via [action] or read-only informational).
@immutable
class PlayerShortcutEntry {
  const PlayerShortcutEntry({
    this.action,
    this.keys = const [],
    this.labelZh = '',
    this.labelZhHant = '',
    this.labelJa = '',
    this.labelEn = '',
  });

  final PlayerHotkeyAction? action;
  final List<String> keys;
  final String labelZh;
  final String labelZhHant;
  final String labelJa;
  final String labelEn;

  String localizedLabel(Locale locale) {
    if (action != null) return action!.localizedLabel(locale);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => labelZhHant.isNotEmpty ? labelZhHant : labelZh,
      'zh' => labelZh,
      'ja' => labelJa.isNotEmpty ? labelJa : labelEn,
      _ => labelEn,
    };
  }
}

/// Shortcut category card group.
@immutable
class PlayerShortcutGroup {
  const PlayerShortcutGroup({
    required this.titleZh,
    required this.titleZhHant,
    required this.titleJa,
    required this.titleEn,
    required this.icon,
    required this.accentColor,
    required this.entries,
  });

  final String titleZh;
  final String titleZhHant;
  final String titleJa;
  final String titleEn;
  final IconData icon;
  final Color accentColor;
  final List<PlayerShortcutEntry> entries;

  String localizedTitle(Locale locale) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => titleZhHant,
      'zh' => titleZh,
      'ja' => titleJa,
      _ => titleEn,
    };
  }
}

/// Full desktop / remote shortcut groups aligned with `PlayerHotkeyAction` & `dispatchPlayerKeyShortcut`.
const List<PlayerShortcutGroup> kPlayerShortcutGroups = [
  PlayerShortcutGroup(
    titleZh: '播放控制',
    titleZhHant: '播放控制',
    titleJa: '再生コントロール',
    titleEn: 'Playback',
    icon: Icons.play_circle_outline_rounded,
    accentColor: FiraPalette.darkAccent,
    entries: [
      PlayerShortcutEntry(action: PlayerHotkeyAction.playPause),
      PlayerShortcutEntry(action: PlayerHotkeyAction.frameBackward),
      PlayerShortcutEntry(action: PlayerHotkeyAction.frameForward),
      PlayerShortcutEntry(action: PlayerHotkeyAction.nextEpisode),
      PlayerShortcutEntry(action: PlayerHotkeyAction.previousEpisode),
      PlayerShortcutEntry(
        keys: ['PgUp', 'PgDn'],
        labelZh: '切换上一 / 下一频道',
        labelZhHant: '切換上一 / 下一頻道',
        labelJa: '前 / 次のチャンネル',
        labelEn: 'Previous / Next Channel',
      ),
    ],
  ),
  PlayerShortcutGroup(
    titleZh: '进度、章节与队列',
    titleZhHant: '進度、章節與佇列',
    titleJa: 'シーク・チャプター・キュー',
    titleEn: 'Seeking & Chapters',
    icon: Icons.bookmarks_outlined,
    accentColor: FiraPalette.darkCinemaCyan,
    entries: [
      PlayerShortcutEntry(action: PlayerHotkeyAction.seekBackward),
      PlayerShortcutEntry(action: PlayerHotkeyAction.seekForward),
      PlayerShortcutEntry(action: PlayerHotkeyAction.skipSegment),
      PlayerShortcutEntry(action: PlayerHotkeyAction.openChapters),
      PlayerShortcutEntry(action: PlayerHotkeyAction.openQueue),
      PlayerShortcutEntry(action: PlayerHotkeyAction.abLoop),
      PlayerShortcutEntry(action: PlayerHotkeyAction.bookmarks),
    ],
  ),
  PlayerShortcutGroup(
    titleZh: '音量与倍速',
    titleZhHant: '音量與倍速',
    titleJa: '音量と再生速度',
    titleEn: 'Volume & Speed',
    icon: Icons.speed_rounded,
    accentColor: FiraPalette.darkFlameGold,
    entries: [
      PlayerShortcutEntry(action: PlayerHotkeyAction.volumeUp),
      PlayerShortcutEntry(action: PlayerHotkeyAction.volumeDown),
      PlayerShortcutEntry(action: PlayerHotkeyAction.toggleMute),
      PlayerShortcutEntry(action: PlayerHotkeyAction.speedDown),
      PlayerShortcutEntry(action: PlayerHotkeyAction.speedUp),
      PlayerShortcutEntry(action: PlayerHotkeyAction.resetSpeed),
    ],
  ),
  PlayerShortcutGroup(
    titleZh: '音轨、字幕与滤镜',
    titleZhHant: '音軌、字幕與濾鏡',
    titleJa: '音声・字幕・シェーダー',
    titleEn: 'Audio, Subtitles & Shaders',
    icon: Icons.subtitles_outlined,
    accentColor: FiraPalette.darkCinemaCyan,
    entries: [
      PlayerShortcutEntry(action: PlayerHotkeyAction.cycleAudio),
      PlayerShortcutEntry(action: PlayerHotkeyAction.cycleSubtitle),
      PlayerShortcutEntry(action: PlayerHotkeyAction.subDelayMinus),
      PlayerShortcutEntry(action: PlayerHotkeyAction.subDelayPlus),
      PlayerShortcutEntry(action: PlayerHotkeyAction.audioDelayMinus),
      PlayerShortcutEntry(action: PlayerHotkeyAction.audioDelayPlus),
      PlayerShortcutEntry(action: PlayerHotkeyAction.subSeekPrev),
      PlayerShortcutEntry(action: PlayerHotkeyAction.subSeekNext),
      PlayerShortcutEntry(action: PlayerHotkeyAction.subSeekRepeat),
      PlayerShortcutEntry(action: PlayerHotkeyAction.toggleDanmaku),
      PlayerShortcutEntry(
        keys: ['Ctrl+0..3'],
        labelZh: 'Anime4K / 着色器快速档位',
        labelZhHant: 'Anime4K / 著色器快速檔位',
        labelJa: 'Anime4K / シェーダー切替',
        labelEn: 'Anime4K / Shader Quick Slots',
      ),
    ],
  ),
  PlayerShortcutGroup(
    titleZh: '窗口、统计与实用工具',
    titleZhHant: '視窗、統計與實用工具',
    titleJa: 'ウィンドウ・HUD・ツール',
    titleEn: 'Window, HUD & Tools',
    icon: Icons.tune_rounded,
    accentColor: FiraPalette.darkFlameGold,
    entries: [
      PlayerShortcutEntry(action: PlayerHotkeyAction.toggleFullscreen),
      PlayerShortcutEntry(action: PlayerHotkeyAction.toggleAlwaysOnTop),
      PlayerShortcutEntry(action: PlayerHotkeyAction.rotateVideo),
      PlayerShortcutEntry(action: PlayerHotkeyAction.panLeft),
      PlayerShortcutEntry(action: PlayerHotkeyAction.panRight),
      PlayerShortcutEntry(action: PlayerHotkeyAction.panUp),
      PlayerShortcutEntry(action: PlayerHotkeyAction.panDown),
      PlayerShortcutEntry(action: PlayerHotkeyAction.panReset),
      PlayerShortcutEntry(action: PlayerHotkeyAction.screenshot),
      PlayerShortcutEntry(action: PlayerHotkeyAction.flashTimeHud),
      PlayerShortcutEntry(action: PlayerHotkeyAction.toggleStatsHud),
      PlayerShortcutEntry(action: PlayerHotkeyAction.toggleLock),
      PlayerShortcutEntry(action: PlayerHotkeyAction.openShortcuts),
    ],
  ),
  PlayerShortcutGroup(
    titleZh: '蓝光 / DVD 菜单与小窗',
    titleZhHant: '藍光 / DVD 選單與小窗',
    titleJa: 'ディスクメニュー・小窓',
    titleEn: 'Disc Menu & Mini-Window',
    icon: Icons.album_outlined,
    accentColor: FiraPalette.darkAccent,
    entries: [
      PlayerShortcutEntry(
        keys: ['Ctrl+M', 'Home'],
        labelZh: '打开蓝光 / DVD 主菜单',
        labelZhHant: '開啟藍光 / DVD 主選單',
        labelJa: 'ディスクメインメニューを開く',
        labelEn: 'Open Disc Top Menu',
      ),
      PlayerShortcutEntry(
        keys: ['Ctrl+Shift+M'],
        labelZh: '打开蓝光弹出菜单',
        labelZhHant: '開啟藍光彈出選單',
        labelJa: 'Blu-ray ポップアップメニュー',
        labelEn: 'Open Blu-ray Popup Menu',
      ),
      PlayerShortcutEntry(
        keys: ['Esc'],
        labelZh: '退出全屏或关闭播放器',
        labelZhHant: '退出全螢幕或關閉播放器',
        labelJa: '全画面終了 / プレーヤーを閉じる',
        labelEn: 'Exit Fullscreen / Player',
      ),
    ],
  ),
];
