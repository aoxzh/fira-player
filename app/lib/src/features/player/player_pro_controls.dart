// 播放器极客与影院增强控件（PLY-06 / PLY-08 / PLY-11）：
// - A-B 复读区间状态与循环触发
// - 画面旋转（0°/90°/180°/270°）与水平/垂直镜像翻转
// - 音频软件增益（100%–200%）与夜间模式 DRC / 人声增强（mpv `af`）
// - 桌面端置顶小窗（Always-on-Top Mini Window，基于 window_manager）

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/window_manager.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'player_engine_types.dart';
import 'video_player_hud.dart';

/// A-B 区间复读状态（PLY-08）。
@immutable
class PlayerAbRepeatState {
  const PlayerAbRepeatState({this.pointA, this.pointB});

  final Duration? pointA;
  final Duration? pointB;

  bool get hasA => pointA != null;
  bool get isActive => pointA != null && pointB != null && pointB! > pointA!;

  /// 当播放位置抵达或超过 B 点时返回 true，指示播放器立即回跳至 A 点。
  bool shouldLoop(Duration position) => isActive && position >= pointB!;

  PlayerAbRepeatState setA(Duration pos) {
    final safePos = pos.isNegative ? Duration.zero : pos;
    if (pointB != null && pointB! <= safePos) {
      return PlayerAbRepeatState(pointA: safePos);
    }
    return PlayerAbRepeatState(pointA: safePos, pointB: pointB);
  }

  PlayerAbRepeatState setB(Duration pos) {
    final safePos = pos.isNegative ? Duration.zero : pos;
    final a = pointA ?? Duration.zero;
    if (safePos <= a) {
      return PlayerAbRepeatState(pointA: safePos, pointB: a);
    }
    return PlayerAbRepeatState(pointA: a, pointB: safePos);
  }

  PlayerAbRepeatState clear() => const PlayerAbRepeatState();

  String formatLabel() {
    if (pointA == null && pointB == null) return 'A-B';
    if (pointA != null && pointB == null) {
      return 'A ${formatPlayerDuration(pointA!)} → …';
    }
    return 'A ${formatPlayerDuration(pointA!)} ↔ B ${formatPlayerDuration(pointB!)}';
  }
}

/// 视频画面旋转与镜像变换状态（PLY-08）。
@immutable
class PlayerVideoTransform {
  const PlayerVideoTransform({
    this.rotationQuarterTurns = 0,
    this.mirrorHorizontal = false,
    this.mirrorVertical = false,
  });

  /// 顺时针 90° 步数：0=0°、1=90°、2=180°、3=270°。
  final int rotationQuarterTurns;
  final bool mirrorHorizontal;
  final bool mirrorVertical;

  int get normalizedTurns => ((rotationQuarterTurns % 4) + 4) % 4;
  int get rotationDegrees => normalizedTurns * 90;
  bool get isIdentity =>
      normalizedTurns == 0 && !mirrorHorizontal && !mirrorVertical;

  PlayerVideoTransform rotateNext() => PlayerVideoTransform(rotationQuarterTurns: (normalizedTurns + 1) % 4, mirrorHorizontal: mirrorHorizontal, mirrorVertical: mirrorVertical);
  PlayerVideoTransform toggleMirrorHorizontal() => PlayerVideoTransform(rotationQuarterTurns: normalizedTurns, mirrorHorizontal: !mirrorHorizontal, mirrorVertical: mirrorVertical);
  PlayerVideoTransform toggleMirrorVertical() => PlayerVideoTransform(rotationQuarterTurns: normalizedTurns, mirrorHorizontal: mirrorHorizontal, mirrorVertical: !mirrorVertical);
  PlayerVideoTransform reset() => const PlayerVideoTransform();
}

/// 将 [PlayerVideoTransform] 无损应用到视频渲染层（跨平台零闪烁，并可在 Widget 测试中直接验证）。
class VideoTransformWrapper extends StatelessWidget {
  const VideoTransformWrapper({
    super.key,
    required this.transform,
    required this.child,
  });

  final PlayerVideoTransform transform;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    Widget result = child;
    if (transform.mirrorHorizontal || transform.mirrorVertical) {
      result = Transform.flip(
        flipX: transform.mirrorHorizontal,
        flipY: transform.mirrorVertical,
        child: result,
      );
    }
    if (transform.normalizedTurns != 0) {
      result = RotatedBox(
        quarterTurns: transform.normalizedTurns,
        child: result,
      );
    }
    return result;
  }
}

/// 音频软件增益、夜间模式（DRC 动态范围压缩）与人声增强状态（PLY-06）。
@immutable
class PlayerAudioEnhanceState {
  const PlayerAudioEnhanceState({
    this.gainPercent = 100.0,
    this.nightModeDrc = false,
    this.voiceBoost = false,
  });

  /// 软件增益百分比（100%–200%）。
  final double gainPercent;

  /// 夜间模式防爆音（dynaudnorm 动态压缩）。
  final bool nightModeDrc;

  /// 人声对话增强（中频均衡 + 轻度压缩）。
  final bool voiceBoost;

  double get clampedGain => gainPercent.clamp(100.0, 200.0);
  bool get hasFilters => nightModeDrc || voiceBoost;

  PlayerAudioEnhanceState copyWith({
    double? gainPercent,
    bool? nightModeDrc,
    bool? voiceBoost,
  }) => PlayerAudioEnhanceState(
    gainPercent: (gainPercent ?? this.gainPercent).clamp(100.0, 200.0),
    nightModeDrc: nightModeDrc ?? this.nightModeDrc,
    voiceBoost: voiceBoost ?? this.voiceBoost,
  );

  /// 生成安全标准的 libmpv `af` 滤镜链（空字符串表示清空滤镜）。
  String buildMpvAudioFilter() {
    final filters = <String>[
      if (nightModeDrc) 'dynaudnorm=f=150:g=15:p=0.95',
      if (voiceBoost)
        'acompressor=threshold=-20dB:ratio=4:attack=5:release=50,equalizer=f=2500:width_type=o:width=2:g=4',
    ];
    if (filters.isEmpty) return '';
    return 'lavfi=[${filters.join(',')}]';
  }
}

/// 底层 libmpv 进阶音视频控制下发器（在纯 Dart 测试/无原生引擎环境中静默降级）。
abstract final class MpvProControls {
  static String composeMpvAudioFilter(
    PlayerAudioEnhanceState state, {
    bool includeLoudnorm = false,
    FiraAudioChannelMode channelMode = FiraAudioChannelMode.auto,
  }) {
    final lavfiParts = <String>[
      if (includeLoudnorm) 'loudnorm',
      if (state.nightModeDrc) 'dynaudnorm=f=150:g=15:p=0.95',
      if (state.voiceBoost)
        'acompressor=threshold=-20dB:ratio=4:attack=5:release=50,equalizer=f=2500:width_type=o:width=2:g=4',
    ];
    final base = lavfiParts.isEmpty
        ? 'scaletempo2=max-speed=8'
        : 'lavfi=[${lavfiParts.join(',')}],scaletempo2=max-speed=8';
    return mergeMpvAudioFilterWithChannelMode(base, channelMode);
  }

  static Future<void> applyAudioEnhance(
    Player player,
    PlayerAudioEnhanceState state, {
    bool includeLoudnorm = false,
    FiraAudioChannelMode channelMode = FiraAudioChannelMode.auto,
  }) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty('volume-max', '200');
      } catch (_) {}
      try {
        await platform.setProperty(
          'af',
          composeMpvAudioFilter(
            state,
            includeLoudnorm: includeLoudnorm,
            channelMode: channelMode,
          ),
        );
      } catch (_) {}
    }
    try {
      await player.setVolume(state.clampedGain);
    } catch (_) {}
  }

  static Future<void> applyVideoRotateProperty(
    Player player,
    int rotationDegrees,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty('video-rotate', '${rotationDegrees % 360}');
    } catch (_) {}
  }

  /// Applies subtitle appearance/timing properties (`sub-font-size`, `sub-bold`,
  /// `sub-color`, `sub-border-size`, `sub-back-color`, `sub-pos`, `sub-delay`)
  /// safely to libmpv (gracefully no-ops in pure-Dart / widget tests).
  static Future<void> applySubtitleProperties(
    Player player,
    Map<String, String> properties,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    for (final entry in properties.entries) {
      try {
        await platform.setProperty(entry.key, entry.value);
      } catch (_) {}
    }
  }

  /// Sets per-session secondary subtitle track (`secondary-sid`) without leaking into global style.
  static Future<void> setSecondarySubtitle(
    Player player,
    String? secondarySubId,
  ) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty(
        'secondary-sid',
        (secondarySubId == null || secondarySubId.isEmpty)
            ? 'no'
            : secondarySubId,
      );
    } catch (_) {}
  }

  /// Formats a duration for libmpv `ab-loop-a` / `ab-loop-b` (`'no'` to clear).
  static String formatAbLoopTimestamp(Duration? pos) =>
      pos == null ? 'no' : ((pos.inMilliseconds < 0 ? 0 : pos.inMilliseconds) / 1000.0).toStringAsFixed(3);

  /// Builds libmpv `ab-loop-a` / `ab-loop-b` properties (clears `b` if `b <= a`).
  static Map<String, String> buildMpvAbLoopProperties(Duration? a, Duration? b) => {
    'ab-loop-a': formatAbLoopTimestamp(a),
    'ab-loop-b': (b != null && (a == null || b > a)) ? formatAbLoopTimestamp(b) : 'no',
  };

  /// Syncs native libmpv `ab-loop-a` / `ab-loop-b` for frame-accurate gapless looping.
  static Future<void> applyMpvAbLoop(
    Player player,
    Duration? a,
    Duration? b, {
    Future<void> Function(String key, String value)? propertyWriter,
  }) async {
    final props = buildMpvAbLoopProperties(a, b);
    if (propertyWriter != null) {
      for (final e in props.entries) {
        await propertyWriter(e.key, e.value);
      }
      return;
    }
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    for (final e in props.entries) {
      try {
        await platform.setProperty(e.key, e.value);
      } catch (_) {}
    }
  }
}

/// Matroska (MKV) multi-edition entry (e.g. Theatrical Cut vs Director's Cut).
@immutable
class FiraMediaEdition {
  const FiraMediaEdition({
    required this.id,
    required this.title,
    this.isDefault = false,
    this.isSelected = false,
  });

  final int id;
  final String title;
  final bool isDefault;
  final bool isSelected;

  String get displayTitle => title.trim().isNotEmpty ? title.trim() : 'Edition ${id + 1}';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FiraMediaEdition && id == other.id && title == other.title && isDefault == other.isDefault && isSelected == other.isSelected;

  @override
  int get hashCode => Object.hash(id, title, isDefault, isSelected);
}

/// Queries and switches Matroska editions via libmpv `edition-list` / `edition`.
abstract final class MpvEditionController {
  static List<FiraMediaEdition> parseEditionListJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final out = <FiraMediaEdition>[];
      for (int i = 0; i < decoded.length; i++) {
        final item = decoded[i];
        if (item is! Map) continue;
        final rawId = item['id'];
        final id = rawId is int ? rawId : (rawId is num ? rawId.round() : i);
        final rawTitle = item['title']?.toString().trim() ?? '';
        out.add(FiraMediaEdition(
          id: id,
          title: rawTitle.isNotEmpty ? rawTitle : 'Edition ${id + 1}',
          isDefault: item['default'] == true,
          isSelected: item['selected'] == true,
        ));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<FiraMediaEdition>> queryEditions(
    Player player, {
    Future<String?> Function(String key)? propertyReader,
  }) async {
    if (propertyReader != null) return parseEditionListJson(await propertyReader('edition-list'));
    final platform = player.platform;
    if (platform is! NativePlayer) return const [];
    try {
      return parseEditionListJson(await platform.getProperty('edition-list'));
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> setEdition(
    Player player,
    int index, {
    Future<void> Function(String key, String value)? propertyWriter,
  }) async {
    if (index < 0) return false;
    if (propertyWriter != null) {
      await propertyWriter('edition', '$index');
      return true;
    }
    final platform = player.platform;
    if (platform is! NativePlayer) return false;
    try {
      await platform.setProperty('edition', '$index');
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Standalone desktop Always-on-Top pin mode (decoupled from Mini-Window sizing).
enum FiraAlwaysOnTopMode { off, always, whilePlaying }

/// Controls main desktop window Always-on-Top state independently of
/// [DesktopMiniWindowController] (never mutates window bounds or minimum size).
class DesktopAlwaysOnTopController {
  DesktopAlwaysOnTopController({DesktopWindowAdapter? adapter})
    : _adapter = adapter ?? const _RealWindowManagerAdapter();

  final DesktopWindowAdapter _adapter;
  FiraAlwaysOnTopMode _mode = FiraAlwaysOnTopMode.off;
  bool _isPlaying = false;
  bool _isPinned = false;

  bool get isSupported => _adapter.isSupported;
  FiraAlwaysOnTopMode get mode => _mode;
  bool get isPlaying => _isPlaying;
  bool get isPinned => _isPinned;
  bool get shouldBePinned =>
      _mode == FiraAlwaysOnTopMode.always || (_mode == FiraAlwaysOnTopMode.whilePlaying && _isPlaying);

  Future<bool> _applyPin(bool target) async {
    if (!_adapter.isSupported) return false;
    try {
      await _adapter.setAlwaysOnTop(target);
      _isPinned = target;
    } catch (_) {}
    return _isPinned;
  }

  Future<bool> setMode(FiraAlwaysOnTopMode mode) {
    _mode = mode;
    return _applyPin(shouldBePinned);
  }

  Future<bool> togglePin() => setMode(
    _mode == FiraAlwaysOnTopMode.off ? FiraAlwaysOnTopMode.always : FiraAlwaysOnTopMode.off,
  );

  Future<bool> cycleMode() => setMode(switch (_mode) {
    FiraAlwaysOnTopMode.off => FiraAlwaysOnTopMode.always,
    FiraAlwaysOnTopMode.always => FiraAlwaysOnTopMode.whilePlaying,
    FiraAlwaysOnTopMode.whilePlaying => FiraAlwaysOnTopMode.off,
  });

  Future<bool> syncPlaybackState({required bool isPlaying}) async {
    _isPlaying = isPlaying;
    if (_mode != FiraAlwaysOnTopMode.whilePlaying) return _isPinned;
    final desired = shouldBePinned;
    return desired == _isPinned ? _isPinned : _applyPin(desired);
  }

  Future<void> restoreIfNeeded() async {
    final wasPinned = _isPinned;
    _mode = FiraAlwaysOnTopMode.off;
    if (wasPinned) await _applyPin(false);
  }
}

/// 桌面窗口管理适配器（便于测试注入，不依赖真实桌面窗口句柄）。
abstract class DesktopWindowAdapter {
  bool get isSupported;
  Future<Rect> getBounds();
  Future<void> setBounds(Rect bounds);
  Future<void> setAlwaysOnTop(bool alwaysOnTop);
  Future<void> setMinimumSize(Size size);
}

class _RealWindowManagerAdapter implements DesktopWindowAdapter {
  const _RealWindowManagerAdapter();

  @override
  bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Window? get _win => WindowManager.instance.getCurrent();

  @override
  Future<Rect> getBounds() async => _win?.bounds.toRect() ?? Rect.zero;

  @override
  Future<void> setBounds(Rect bounds) async {
    final win = _win;
    if (win != null) win.bounds = bounds.toNative();
  }

  @override
  Future<void> setAlwaysOnTop(bool alwaysOnTop) async {
    final win = _win;
    if (win != null) win.isAlwaysOnTop = alwaysOnTop;
  }

  @override
  Future<void> setMinimumSize(Size size) async {
    final win = _win;
    if (win != null) win.minimumSize = size.toNative();
  }
}

/// 桌面端置顶小窗（Always-on-Top Mini Window，PLY-11）控制器。
class DesktopMiniWindowController {
  DesktopMiniWindowController({
    DesktopWindowAdapter? adapter,
    this.miniSize = const Size(512, 288),
    this.defaultMinSize = const Size(960, 620),
  }) : _adapter = adapter ?? const _RealWindowManagerAdapter();

  final DesktopWindowAdapter _adapter;
  final Size miniSize;
  final Size defaultMinSize;

  bool _isMiniMode = false;
  Rect? _savedBounds;

  bool get isSupported => _adapter.isSupported;
  bool get isMiniMode => _isMiniMode;
  Rect? get savedBounds => _savedBounds;

  Future<bool> enterMiniMode() async {
    if (!_adapter.isSupported || _isMiniMode) return _isMiniMode;
    try {
      final current = await _adapter.getBounds();
      _savedBounds = current;
      await _adapter.setMinimumSize(const Size(360, 202));
      await _adapter.setAlwaysOnTop(true);
      await _adapter.setBounds(
        Rect.fromLTWH(
          current.right - miniSize.width,
          current.bottom - miniSize.height,
          miniSize.width,
          miniSize.height,
        ),
      );
      _isMiniMode = true;
    } catch (_) {
      return false;
    }
    return true;
  }

  Future<bool> exitMiniMode() async {
    if (!_adapter.isSupported || !_isMiniMode) return false;
    try {
      await _adapter.setAlwaysOnTop(false);
      await _adapter.setMinimumSize(defaultMinSize);
      final prev = _savedBounds;
      if (prev != null) {
        await _adapter.setBounds(prev);
      }
      _isMiniMode = false;
      _savedBounds = null;
    } catch (_) {
      return false;
    }
    return true;
  }

  Future<bool> toggleMiniMode() async {
    if (_isMiniMode) {
      await exitMiniMode();
    } else {
      await enterMiniMode();
    }
    return _isMiniMode;
  }

  Future<void> restoreIfNeeded() async {
    if (_isMiniMode) {
      await exitMiniMode();
    }
  }
}

/// 桌面端全屏切换适配器（独立于 [DesktopWindowAdapter]，便于测试注入）。
abstract class DesktopFullscreenAdapter {
  bool get isSupported;
  Future<bool> getFullScreen();
  Future<void> setFullScreen(bool fullscreen);
}

class _RealFullscreenAdapter implements DesktopFullscreenAdapter {
  const _RealFullscreenAdapter();

  @override
  bool get isSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Window? get _win => WindowManager.instance.getCurrent();

  @override
  Future<bool> getFullScreen() async => _win?.isFullScreen ?? false;

  @override
  Future<void> setFullScreen(bool fullscreen) async {
    final win = _win;
    if (win != null) win.isFullScreen = fullscreen;
  }
}

/// 桌面端影院全屏状态控制器（支持双击切换全屏、Esc 优先退出全屏、退出播放器自动恢复窗口）。
class DesktopFullscreenController {
  DesktopFullscreenController({DesktopFullscreenAdapter? adapter})
    : _adapter = adapter ?? const _RealFullscreenAdapter();

  final DesktopFullscreenAdapter _adapter;
  bool _isFullScreen = false;

  bool get isSupported => _adapter.isSupported;
  bool get isFullScreen => _isFullScreen;

  Future<bool> syncState() async {
    if (!_adapter.isSupported) return false;
    try {
      _isFullScreen = await _adapter.getFullScreen();
    } catch (_) {}
    return _isFullScreen;
  }

  Future<bool> setFullScreen(bool value) async {
    if (!_adapter.isSupported) return false;
    try {
      await _adapter.setFullScreen(value);
      _isFullScreen = value;
    } catch (_) {
      return _isFullScreen;
    }
    return _isFullScreen;
  }

  Future<bool> toggleFullScreen() async {
    await syncState();
    return setFullScreen(!_isFullScreen);
  }

  /// 处理 Esc 键：若当前处于全屏则仅退出全屏并返回 `true`，否则返回 `false` 交由上层退出页面。
  Future<bool> handleEscapeKey() async {
    if (!_adapter.isSupported) return false;
    await syncState();
    if (!_isFullScreen) return false;
    await setFullScreen(false);
    return true;
  }

  Future<void> restoreIfNeeded() async {
    if (_isFullScreen) {
      await setFullScreen(false);
    }
  }
}

/// 播放器悬浮 A-B 复读状态胶囊。
class AbRepeatBadgePill extends StatelessWidget {
  const AbRepeatBadgePill({
    super.key,
    required this.state,
    required this.onClear,
  });

  final PlayerAbRepeatState state;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    if (!state.hasA) return const SizedBox.shrink();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: FiraPalette.darkSurfaceElevated.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        border: Border.all(
          color: FiraPalette.darkFlameGold.withValues(alpha: 0.8),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.md,
          FiraSpacing.xs,
          FiraSpacing.xs,
          FiraSpacing.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.repeat_rounded,
              size: 16,
              color: FiraPalette.darkFlameGold,
            ),
            const SizedBox(width: FiraSpacing.xs + 2),
            Text(
              state.formatLabel(),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: FiraSpacing.xs),
            InkWell(
              onTap: onClear,
              borderRadius: BorderRadius.circular(FiraRadius.pill),
              child: const Padding(
                padding: EdgeInsets.all(FiraSpacing.xs),
                child: Icon(Icons.close_rounded, size: 15, color: Colors.white70),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 播放器极客工具箱抽屉（A-B 复读、旋转镜像、音频增益/夜间模式 DRC、置顶小窗）。
class PlayerProControlsSheet extends StatelessWidget {
  const PlayerProControlsSheet({
    super.key,
    required this.abRepeat,
    required this.videoTransform,
    required this.audioEnhance,
    required this.isMiniWindow,
    required this.canMiniWindow,
    this.autoSkipIntro = false,
    this.onAutoSkipIntroChanged,
    required this.onSetPointA,
    required this.onSetPointB,
    required this.onClearAb,
    required this.onTransformChanged,
    required this.onAudioEnhanceChanged,
    required this.onToggleMiniWindow,
  });

  final PlayerAbRepeatState abRepeat;
  final PlayerVideoTransform videoTransform;
  final PlayerAudioEnhanceState audioEnhance;
  final bool isMiniWindow;
  final bool canMiniWindow;
  final bool autoSkipIntro;
  final ValueChanged<bool>? onAutoSkipIntroChanged;
  final VoidCallback onSetPointA;
  final VoidCallback onSetPointB;
  final VoidCallback onClearAb;
  final ValueChanged<PlayerVideoTransform> onTransformChanged;
  final ValueChanged<PlayerAudioEnhanceState> onAudioEnhanceChanged;
  final VoidCallback onToggleMiniWindow;

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.md,
          FiraSpacing.lg,
          FiraSpacing.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.auto_fix_high_rounded,
                  color: colors.flameGold,
                  size: 20,
                ),
                const SizedBox(width: FiraSpacing.sm),
                Text(
                  zh ? '极客播控 · 音频增强与画面变换' : 'Pro Controls · Audio & Transform',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.lg),

            // 1. A-B 复读
            Text(
              zh ? 'A-B 区间复读' : 'A-B Repeat',
              style: textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: onSetPointA,
                  icon: const Icon(Icons.first_page_rounded, size: 18),
                  label: Text(zh ? '设 A 点' : 'Set A'),
                ),
                FilledButton.tonalIcon(
                  onPressed: onSetPointB,
                  icon: const Icon(Icons.last_page_rounded, size: 18),
                  label: Text(zh ? '设 B 点' : 'Set B'),
                ),
                if (abRepeat.hasA)
                  OutlinedButton.icon(
                    onPressed: onClearAb,
                    icon: const Icon(Icons.clear_rounded, size: 18),
                    label: Text(zh ? '清除' : 'Clear'),
                  ),
                if (abRepeat.hasA)
                  Text(
                    abRepeat.formatLabel(),
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.flameGold,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.lg),

            // 2. 画面旋转与镜像
            Text(
              zh
                  ? '画面旋转与镜像 (${videoTransform.rotationDegrees}°)'
                  : 'Rotate & Mirror (${videoTransform.rotationDegrees}°)',
              style: textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.rotate_right_rounded, size: 18),
                  label: Text('${videoTransform.rotationDegrees}°'),
                  onPressed: () =>
                      onTransformChanged(videoTransform.rotateNext()),
                ),
                FilterChip(
                  avatar: const Icon(Icons.flip_rounded, size: 18),
                  label: Text(zh ? '水平镜像' : 'Mirror H'),
                  selected: videoTransform.mirrorHorizontal,
                  onSelected: (_) => onTransformChanged(
                    videoTransform.toggleMirrorHorizontal(),
                  ),
                ),
                FilterChip(
                  avatar: const Icon(Icons.swap_vert_rounded, size: 18),
                  label: Text(zh ? '垂直翻转' : 'Flip V'),
                  selected: videoTransform.mirrorVertical,
                  onSelected: (_) => onTransformChanged(
                    videoTransform.toggleMirrorVertical(),
                  ),
                ),
                if (!videoTransform.isIdentity)
                  TextButton(
                    onPressed: () =>
                        onTransformChanged(videoTransform.reset()),
                    child: Text(zh ? '重置' : 'Reset'),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.lg),

            // 3. 音频软件增益与夜间模式 DRC
            Text(
              zh
                  ? '音频增益与夜间模式 (${audioEnhance.clampedGain.round()}%)'
                  : 'Audio Gain & Night Mode (${audioEnhance.clampedGain.round()}%)',
              style: textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            Row(
              children: [
                const Icon(Icons.volume_up_rounded, size: 18),
                Expanded(
                  child: Slider(
                    value: audioEnhance.clampedGain,
                    min: 100,
                    max: 200,
                    divisions: 20,
                    label: '${audioEnhance.clampedGain.round()}%',
                    onChanged: (v) => onAudioEnhanceChanged(
                      audioEnhance.copyWith(gainPercent: v),
                    ),
                  ),
                ),
                SizedBox(
                  width: 48,
                  child: Text(
                    '${audioEnhance.clampedGain.round()}%',
                    textAlign: TextAlign.end,
                    style: textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(zh ? '夜间防爆音模式 (DRC)' : 'Night Mode (DRC)'),
              subtitle: Text(
                zh
                    ? '动态压缩爆炸声与低语音量差，深夜观影更舒适'
                    : 'Dynamic range compression to tame loud peaks at night',
              ),
              value: audioEnhance.nightModeDrc,
              onChanged: (v) => onAudioEnhanceChanged(
                audioEnhance.copyWith(nightModeDrc: v),
              ),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(zh ? '人声对话增强' : 'Voice Boost'),
              subtitle: Text(
                zh ? '强化中频对白清晰度' : 'Enhance midrange dialogue clarity',
              ),
              value: audioEnhance.voiceBoost,
              onChanged: (v) =>
                  onAudioEnhanceChanged(audioEnhance.copyWith(voiceBoost: v)),
            ),
            if (onAutoSkipIntroChanged != null)
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(AppLocalizations.of(context).skipIntroAutoToggle),
                value: autoSkipIntro,
                onChanged: onAutoSkipIntroChanged,
              ),

            if (canMiniWindow) ...[
              const Divider(height: FiraSpacing.lg),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                secondary: Icon(
                  Icons.picture_in_picture_alt_rounded,
                  color: colors.cinemaCyan,
                ),
                title: Text(zh ? '桌面置顶小窗模式' : 'Always-on-Top Mini Window'),
                subtitle: Text(
                  zh
                      ? '切换为 512×288 置顶小窗，退出时自动恢复原尺寸'
                      : 'Compact 512×288 pinned window; restores bounds on exit',
                ),
                value: isMiniWindow,
                onChanged: (_) => onToggleMiniWindow(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 弹出极客播控抽屉。
Future<void> showPlayerProControlsModal(
  BuildContext context, {
  required PlayerAbRepeatState Function() getAbRepeat,
  required PlayerVideoTransform Function() getVideoTransform,
  required PlayerAudioEnhanceState Function() getAudioEnhance,
  required bool Function() getIsMiniWindow,
  required bool canMiniWindow,
  bool Function()? getAutoSkipIntro,
  ValueChanged<bool>? onAutoSkipIntroChanged,
  required VoidCallback onSetPointA,
  required VoidCallback onSetPointB,
  required VoidCallback onClearAb,
  required ValueChanged<PlayerVideoTransform> onTransformChanged,
  required ValueChanged<PlayerAudioEnhanceState> onAudioEnhanceChanged,
  required VoidCallback onToggleMiniWindow,
}) {
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (_) => Material(
      type: MaterialType.transparency,
      child: StatefulBuilder(
      builder: (ctx, setModalState) => PlayerProControlsSheet(
        abRepeat: getAbRepeat(),
        videoTransform: getVideoTransform(),
        audioEnhance: getAudioEnhance(),
        isMiniWindow: getIsMiniWindow(),
        canMiniWindow: canMiniWindow,
        autoSkipIntro: getAutoSkipIntro?.call() ?? false,
        onAutoSkipIntroChanged: onAutoSkipIntroChanged == null
            ? null
            : (v) { onAutoSkipIntroChanged(v); setModalState(() {}); },
        onSetPointA: () { onSetPointA(); setModalState(() {}); },
        onSetPointB: () { onSetPointB(); setModalState(() {}); },
        onClearAb: () { onClearAb(); setModalState(() {}); },
        onTransformChanged: (next) { onTransformChanged(next); setModalState(() {}); },
        onAudioEnhanceChanged: (next) { onAudioEnhanceChanged(next); setModalState(() {}); },
        onToggleMiniWindow: () { onToggleMiniWindow(); setModalState(() {}); },
      ),
      ),
    ),
  );
}
