// 播放器极客与影院增强控件（PLY-06 / PLY-08 / PLY-11）：
// - A-B 复读区间状态与循环触发
// - 画面旋转（0°/90°/180°/270°）与水平/垂直镜像翻转
// - 音频软件增益（100%–200%）与夜间模式 DRC / 人声增强（mpv `af`）
// - 桌面端置顶小窗（Always-on-Top Mini Window，基于 window_manager）

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'player_audio_eq.dart';
import 'player_engine_types.dart';
import 'video_player_hud.dart';

export 'player_desktop_window_controllers.dart';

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
    bool audioPitchCorrection = true,
    FiraAudioPassthroughMode passthroughMode = FiraAudioPassthroughMode.off,
    FiraAudioEqState audioEq = const FiraAudioEqState(),
  }) {
    if (passthroughMode != FiraAudioPassthroughMode.off) {
      return '';
    }
    final lavfiParts = <String>[
      if (includeLoudnorm) 'loudnorm',
      if (state.nightModeDrc) 'dynaudnorm=f=150:g=15:p=0.95',
      if (state.voiceBoost)
        'acompressor=threshold=-20dB:ratio=4:attack=5:release=50,equalizer=f=2500:width_type=o:width=2:g=4',
      ...audioEq.toLavfiFilters(),
    ];
    final filterParts = <String>[
      if (lavfiParts.isNotEmpty) 'lavfi=[${lavfiParts.join(',')}]',
      if (audioPitchCorrection) 'scaletempo2=max-speed=8',
    ];
    final base = filterParts.join(',');
    return mergeMpvAudioFilterWithChannelMode(base, channelMode);
  }

  static Future<void> applyAudioEnhance(
    Player player,
    PlayerAudioEnhanceState state, {
    bool includeLoudnorm = false,
    FiraAudioChannelMode channelMode = FiraAudioChannelMode.auto,
    bool audioPitchCorrection = true,
    FiraAudioPassthroughMode passthroughMode = FiraAudioPassthroughMode.off,
    FiraAudioEqState audioEq = const FiraAudioEqState(),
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
            audioPitchCorrection: audioPitchCorrection,
            passthroughMode: passthroughMode,
            audioEq: audioEq,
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

  static ({
    String header,
    String abRepeat,
    String setA,
    String setB,
    String clear,
    String rotateMirror,
    String mirrorH,
    String flipV,
    String reset,
    String gainNight,
    String nightTitle,
    String nightSubtitle,
    String voiceTitle,
    String voiceSubtitle,
    String miniTitle,
    String miniSubtitle,
  }) _copyFor(Locale locale) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => (
        header: '進階播控 · 音訊增強與畫面變換',
        abRepeat: 'A-B 區間復讀',
        setA: '設 A 點',
        setB: '設 B 點',
        clear: '清除',
        rotateMirror: '畫面旋轉與鏡像',
        mirrorH: '水平鏡像',
        flipV: '垂直翻轉',
        reset: '重設',
        gainNight: '音訊增益與夜間模式',
        nightTitle: '夜間防爆音模式 (DRC)',
        nightSubtitle: '動態壓縮爆炸聲與低語音量差，深夜觀影更舒適',
        voiceTitle: '人聲對話增強',
        voiceSubtitle: '強化中頻對白清晰度',
        miniTitle: '桌面置頂小窗模式',
        miniSubtitle: '切換為 512×288 置頂小窗，離開時自動還原原尺寸',
      ),
      'zh' => (
        header: '极客播控 · 音频增强与画面变换',
        abRepeat: 'A-B 区间复读',
        setA: '设 A 点',
        setB: '设 B 点',
        clear: '清除',
        rotateMirror: '画面旋转与镜像',
        mirrorH: '水平镜像',
        flipV: '垂直翻转',
        reset: '重置',
        gainNight: '音频增益与夜间模式',
        nightTitle: '夜间防爆音模式 (DRC)',
        nightSubtitle: '动态压缩爆炸声与低语音量差，深夜观影更舒适',
        voiceTitle: '人声对话增强',
        voiceSubtitle: '强化中频对白清晰度',
        miniTitle: '桌面置顶小窗模式',
        miniSubtitle: '切换为 512×288 置顶小窗，退出时自动恢复原尺寸',
      ),
      'ja' => (
        header: '詳細コントロール · 音声強化と画面変形',
        abRepeat: 'A-B リピート',
        setA: 'A 地点を設定',
        setB: 'B 地点を設定',
        clear: 'クリア',
        rotateMirror: '回転とミラー反転',
        mirrorH: '左右反転',
        flipV: '上下反転',
        reset: 'リセット',
        gainNight: '音声ゲインとナイトモード',
        nightTitle: 'ナイトモード (DRC)',
        nightSubtitle: '爆発音とささやき声の音量差を抑えて深夜視聴を快適に',
        voiceTitle: 'セリフ強調',
        voiceSubtitle: '中音域のセリフを聞き取りやすく調整',
        miniTitle: '常に手前のミニウィンドウ',
        miniSubtitle: '512×288 のミニ表示へ切替、終了時に元のサイズへ復元',
      ),
      _ => (
        header: 'Pro Controls · Audio & Transform',
        abRepeat: 'A-B Repeat',
        setA: 'Set A',
        setB: 'Set B',
        clear: 'Clear',
        rotateMirror: 'Rotate & Mirror',
        mirrorH: 'Mirror H',
        flipV: 'Flip V',
        reset: 'Reset',
        gainNight: 'Audio Gain & Night Mode',
        nightTitle: 'Night Mode (DRC)',
        nightSubtitle: 'Dynamic range compression to tame loud peaks at night',
        voiceTitle: 'Voice Boost',
        voiceSubtitle: 'Enhance midrange dialogue clarity',
        miniTitle: 'Always-on-Top Mini Window',
        miniSubtitle: 'Compact 512×288 pinned window; restores bounds on exit',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final copy = _copyFor(Localizations.localeOf(context));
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
                  copy.header,
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.lg),

            // 1. A-B 复读
            Text(
              copy.abRepeat,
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
                  label: Text(copy.setA),
                ),
                FilledButton.tonalIcon(
                  onPressed: onSetPointB,
                  icon: const Icon(Icons.last_page_rounded, size: 18),
                  label: Text(copy.setB),
                ),
                if (abRepeat.hasA)
                  OutlinedButton.icon(
                    onPressed: onClearAb,
                    icon: const Icon(Icons.clear_rounded, size: 18),
                    label: Text(copy.clear),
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
              '${copy.rotateMirror} (${videoTransform.rotationDegrees}°)',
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
                  label: Text(copy.mirrorH),
                  selected: videoTransform.mirrorHorizontal,
                  onSelected: (_) => onTransformChanged(
                    videoTransform.toggleMirrorHorizontal(),
                  ),
                ),
                FilterChip(
                  avatar: const Icon(Icons.swap_vert_rounded, size: 18),
                  label: Text(copy.flipV),
                  selected: videoTransform.mirrorVertical,
                  onSelected: (_) => onTransformChanged(
                    videoTransform.toggleMirrorVertical(),
                  ),
                ),
                if (!videoTransform.isIdentity)
                  TextButton(
                    onPressed: () =>
                        onTransformChanged(videoTransform.reset()),
                    child: Text(copy.reset),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.lg),

            // 3. 音频软件增益与夜间模式 DRC
            Text(
              '${copy.gainNight} (${audioEnhance.clampedGain.round()}%)',
              style: textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            Row(
              children: [
                const Icon(Icons.volume_up_rounded, size: 18),
                Expanded(
                  child: FiraSlider(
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
              title: Text(copy.nightTitle),
              subtitle: Text(copy.nightSubtitle),
              value: audioEnhance.nightModeDrc,
              onChanged: (v) => onAudioEnhanceChanged(
                audioEnhance.copyWith(nightModeDrc: v),
              ),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(copy.voiceTitle),
              subtitle: Text(copy.voiceSubtitle),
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
                title: Text(copy.miniTitle),
                subtitle: Text(copy.miniSubtitle),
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
