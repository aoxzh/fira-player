// 播放器会话辅助动作（媒体打开、轨道偏好读写、Connect 遥控命令、截图、AI 双语字幕、弹幕/投屏弹窗）。

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../cast/cast_device_sheet.dart';
import 'danmaku_engine.dart';
import 'player_cinema_drawers.dart';
import 'player_danmaku_sheet.dart';
import 'player_engine.dart';
import 'player_features.dart';
import 'subtitle_tools.dart';
import 'video_player_hud.dart';

/// 应用 libmpv 引擎配置、打开媒体并在存在外挂字幕时自动挂载首选字幕轨。
Future<void> openPlayerMediaTarget({
  required Player player,
  required FiraPlaybackTarget target,
  required PlayerEngineSettings engineSettings,
  required bool autoPlay,
  required bool Function() isMounted,
  Map<String, String>? httpHeaders,
}) async {
  await MpvEngineConfigurator.applySettings(player, engineSettings);
  if (!isMounted()) return;
  await player.open(
    Media(
      target.uri,
      httpHeaders: httpHeaders,
      start: target.resumePositionMs > 0
          ? Duration(milliseconds: target.resumePositionMs)
          : null,
    ),
    play: autoPlay,
  );
  if (target.externalSubtitles.isNotEmpty) {
    final preferred = target.externalSubtitles.firstWhere(
      (s) => (s.language ?? '').startsWith('zh'),
      orElse: () => target.externalSubtitles.first,
    );
    await player.setSubtitleTrack(
      SubtitleTrack.uri(
        preferred.uri,
        title: preferred.title,
        language: preferred.language,
      ),
    );
  }
}

/// 恢复单影片音轨、字幕轨与音画同步偏移偏好。
Future<(double audioDelay, double subDelay)?> restorePlayerTrackPref({
  required FiraCoreService core,
  required Player player,
  required String itemUid,
  required Tracks tracks,
}) async {
  final pref = await FiraMediaTrackPreference.load(core, itemUid);
  if (pref == null) return null;
  if (pref.audioDelaySec != 0 || pref.subDelaySec != 0) {
    await MpvEngineConfigurator.setDelays(
      player,
      audioDelaySec: pref.audioDelaySec,
      subDelaySec: pref.subDelaySec,
    );
  }
  await pref.applyTracksToPlayer(player, tracks);
  return (pref.audioDelaySec, pref.subDelaySec);
}

/// 持久化单影片音轨、字幕轨与同步偏移偏好。
void persistPlayerTrackPref({
  required FiraCoreService core,
  required String itemUid,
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
}

/// 执行单条 Fira Connect 局域网遥控指令。
Future<void> applyPlayerConnectCommand({
  required FiraLocalCommand cmd,
  required Player player,
  required VoidCallback onStop,
  required ValueChanged<double> onSetVolume,
  required Future<void> Function(FiraPlaybackTarget target, bool autoPlay)
  onOpenQueueTarget,
}) async {
  switch (cmd.kind) {
    case 'play':
      await player.play();
    case 'pause':
      await player.pause();
    case 'toggle':
      await player.playOrPause();
    case 'stop':
      onStop();
    case 'seek':
      if (cmd.positionMs case final pos?) {
        await player.seek(Duration(milliseconds: pos.clamp(0, 1 << 40)));
      }
    case 'volume':
      onSetVolume((cmd.volume ?? 0).clamp(0.0, 1.0) * 100.0);
    case 'play_queue':
      final next = resolveConnectQueueTarget(cmd);
      if (next != null) await onOpenQueueTarget(next, cmd.play ?? true);
  }
}

/// 截取当前播放画面（含 libass 特效字幕）并保存到本地截图目录。
Future<FiraTransientFeedback?> capturePlayerScreenshotFeedback({
  required Player player,
  required String title,
  required bool zh,
}) async {
  try {
    final bytes = await player.screenshot(
      format: 'image/png',
      includeLibassSubtitles: true,
    );
    if (bytes == null || bytes.isEmpty) return null;
    final saved = await savePlayerScreenshotBytes(bytes, title: title);
    return FiraTransientFeedback(
      icon: Icons.photo_camera_rounded,
      label: saved != null
          ? (zh ? '截图已保存' : 'Screenshot Saved')
          : (zh ? '截图失败' : 'Screenshot Failed'),
      accentColor: FiraPalette.darkCinemaCyan,
    );
  } catch (_) {
    return null;
  }
}

/// 弹出 AI 双语字幕翻译对话框并挂载生成的双语字幕。
Future<FiraTransientFeedback?> runAiBilingualSubtitleAction({
  required BuildContext context,
  required Player player,
}) async {
  final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final outPath = await promptAiBilingualSubtitleTranslate(context);
    if (outPath == null) return null;
    await player.setSubtitleTrack(
      SubtitleTrack.uri(outPath, title: zh ? 'AI 双语字幕' : 'AI Bilingual'),
    );
    return FiraTransientFeedback(
      icon: Icons.check_circle_rounded,
      label: zh ? '双语字幕已挂载' : 'Bilingual Subtitles Loaded',
      accentColor: FiraPalette.darkFlameGold,
    );
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text('$e')));
    return null;
  }
}

/// 弹出弹幕加载与配置面板。
Future<void> showPlayerDanmakuModal(
  BuildContext context, {
  required String title,
  required int loadedCount,
  required DanmakuConfig config,
  required ValueChanged<DanmakuConfig> onConfigChanged,
  required ValueChanged<List<DanmakuItem>> onItemsLoaded,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => PlayerDanmakuSheet(
      initialQuery: title,
      loadedCount: loadedCount,
      config: config,
      onConfigChanged: onConfigChanged,
      onItemsLoaded: onItemsLoaded,
    ),
  );
}

/// 弹出投屏设备选择面板（无有效媒体 ID 时提示错误）。
void openPlayerCastSheet(
  BuildContext context, {
  required int itemId,
  required int positionMs,
}) {
  if (itemId <= 0) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).castFailed)),
    );
    return;
  }
  unawaited(
    showCastDeviceSheet(context, itemId: itemId, positionMs: positionMs),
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
