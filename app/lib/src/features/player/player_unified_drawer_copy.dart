// 4-locale localized copy & shared building blocks for the Unified Cinema Player Drawer.
// Zero hardcoded hex colors, zero `zh ?` ternaries (clean 4-locale switch for en / zh / zh-Hant / ja).

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'player_cinema_drawers.dart';

/// 4-locale localized copy for the Unified Cinema Player Drawer.
@immutable
class PlayerDrawerCopy {
  const PlayerDrawerCopy._({
    required this.drawerTitle,
    required this.tabPlayback,
    required this.tabVideo,
    required this.tabAudio,
    required this.tabSubtitles,
    required this.engineStatusTitle,
    required this.maxQualityBadge,
    required this.restoreMaxQuality,
    required this.speedSection,
    required this.rememberSpeed,
    required this.abLoopSection,
    required this.setA,
    required this.setB,
    required this.clearAb,
    required this.sleepTimerSection,
    required this.seriesSkipSection,
    required this.introDurationLabel,
    required this.outroDurationLabel,
    required this.autoSkipLabel,
    required this.autoNextLabel,
    required this.resetLabel,
    required this.zoomSection,
    required this.videoEqQuickEntry,
    required this.audioTracksSection,
    required this.trackMemoryActive,
    required this.audioSyncSection,
    required this.channelOutputSection,
    required this.channelAuto,
    required this.channelStereoDownmix,
    required this.channelSurround51,
    required this.audioEnhancementSection,
    required this.voiceBoostTitle,
    required this.nightModeDrcTitle,
    required this.loudnormTitle,
    required this.gainBoostLabel,
    required this.subtitleTracksSection,
    required this.subtitleSyncSection,
    required this.subtitlePositionLabel,
    required this.subtitleScaleLabel,
    required this.quickToolsSection,
    required this.onlineSubSearch,
    required this.aiBilingual,
    required this.subtitleStyleSheet,
    required this.noTracksAvailable,
    required this.offLabel,
    required this.gesturesSection,
    required this.doubleTapSeekLabel,
    required this.holdBoostSpeedLabel,
    required this.swipeVolumeMaxLabel,
    required this.preciseSeekTitle,
    required this.preciseSeekSubtitle,
    required this.screenshotSubsTitle,
    required this.queueQuickLabel,
  });

  final String drawerTitle;
  final String tabPlayback;
  final String tabVideo;
  final String tabAudio;
  final String tabSubtitles;
  final String engineStatusTitle;
  final String maxQualityBadge;
  final String restoreMaxQuality;
  final String speedSection;
  final String rememberSpeed;
  final String abLoopSection;
  final String setA;
  final String setB;
  final String clearAb;
  final String sleepTimerSection;
  final String seriesSkipSection;
  final String introDurationLabel;
  final String outroDurationLabel;
  final String autoSkipLabel;
  final String autoNextLabel;
  final String resetLabel;
  final String zoomSection;
  final String videoEqQuickEntry;
  final String audioTracksSection;
  final String trackMemoryActive;
  final String audioSyncSection;
  final String channelOutputSection;
  final String channelAuto;
  final String channelStereoDownmix;
  final String channelSurround51;
  final String audioEnhancementSection;
  final String voiceBoostTitle;
  final String nightModeDrcTitle;
  final String loudnormTitle;
  final String gainBoostLabel;
  final String subtitleTracksSection;
  final String subtitleSyncSection;
  final String subtitlePositionLabel;
  final String subtitleScaleLabel;
  final String quickToolsSection;
  final String onlineSubSearch;
  final String aiBilingual;
  final String subtitleStyleSheet;
  final String noTracksAvailable;
  final String offLabel;
  final String gesturesSection;
  final String doubleTapSeekLabel;
  final String holdBoostSpeedLabel;
  final String swipeVolumeMaxLabel;
  final String preciseSeekTitle;
  final String preciseSeekSubtitle;
  final String screenshotSubsTitle;
  final String queueQuickLabel;

  static PlayerDrawerCopy of(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => const PlayerDrawerCopy._(
        drawerTitle: '影院播放設定',
        tabPlayback: '播放',
        tabVideo: '畫面',
        tabAudio: '音訊',
        tabSubtitles: '字幕',
        engineStatusTitle: '目前引擎畫質狀態',
        maxQualityBadge: '最高畫質',
        restoreMaxQuality: '一鍵恢復最高畫質預設',
        speedSection: '播放倍速',
        rememberSpeed: '記住目前倍速',
        abLoopSection: 'A-B 區間複讀',
        setA: '設為 A 點',
        setB: '設為 B 點',
        clearAb: '清除',
        sleepTimerSection: '定時關閉',
        seriesSkipSection: '單劇片頭 / 片尾跳過與連播',
        introDurationLabel: '片頭跳過時長',
        outroDurationLabel: '片尾跳過時長',
        autoSkipLabel: '自動跳過片頭 / 片尾',
        autoNextLabel: '播畢自動連播下一集',
        resetLabel: '重設',
        zoomSection: '畫面縮放 (50%–200%)',
        videoEqQuickEntry: '畫質 EQ 與進階引擎設定',
        audioTracksSection: '音軌選擇',
        trackMemoryActive: '已按劇集記憶',
        audioSyncSection: '音畫同步偏移 (±50ms)',
        channelOutputSection: '聲道輸出與下混',
        channelAuto: '自動',
        channelStereoDownmix: '5.1 → 2.0 立體聲',
        channelSurround51: '5.1 環繞',
        audioEnhancementSection: '夜間與對白增強',
        voiceBoostTitle: '中置人聲對白增強',
        nightModeDrcTitle: '夜間模式動態壓縮 (DRC)',
        loudnormTitle: '響度標準化 (Loudnorm)',
        gainBoostLabel: '軟體音量增益',
        subtitleTracksSection: '字幕軌道',
        subtitleSyncSection: '字幕時間偏移 (±100ms)',
        subtitlePositionLabel: '字幕垂直位置',
        subtitleScaleLabel: '字幕縮放比例',
        quickToolsSection: '字幕工具與樣式',
        onlineSubSearch: '線上搜尋字幕',
        aiBilingual: 'AI 雙語翻譯',
        subtitleStyleSheet: '字幕外觀與字體設定',
        noTracksAvailable: '目前媒體無可選軌道',
        offLabel: '關閉',
        gesturesSection: '手勢、跳轉與截圖',
        doubleTapSeekLabel: '雙擊快退 / 快進步進',
        holdBoostSpeedLabel: '長按倍速播放',
        swipeVolumeMaxLabel: '手勢音量增益上限',
        preciseSeekTitle: '精確時間軸跳轉 (hr-seek)',
        preciseSeekSubtitle: '關閉時依關鍵影格快速跳轉',
        screenshotSubsTitle: '截圖包含字幕層',
        queueQuickLabel: '播放佇列',
      ),
      'zh' => const PlayerDrawerCopy._(
        drawerTitle: '影院播放设置',
        tabPlayback: '播放',
        tabVideo: '画面',
        tabAudio: '音频',
        tabSubtitles: '字幕',
        engineStatusTitle: '当前引擎画质状态',
        maxQualityBadge: '最高画质',
        restoreMaxQuality: '一键恢复最高画质预设',
        speedSection: '播放倍速',
        rememberSpeed: '记住当前倍速',
        abLoopSection: 'A-B 区间复读',
        setA: '设为 A 点',
        setB: '设为 B 点',
        clearAb: '清除',
        sleepTimerSection: '定时关闭',
        seriesSkipSection: '单剧片头 / 片尾跳过与连播',
        introDurationLabel: '片头跳过时长',
        outroDurationLabel: '片尾跳过时长',
        autoSkipLabel: '自动跳过片头 / 片尾',
        autoNextLabel: '播毕自动连播下一集',
        resetLabel: '重置',
        zoomSection: '画面缩放 (50%–200%)',
        videoEqQuickEntry: '画质 EQ 与进阶引擎设置',
        audioTracksSection: '音轨选择',
        trackMemoryActive: '已按剧集记忆',
        audioSyncSection: '音画同步偏移 (±50ms)',
        channelOutputSection: '声道输出与下混',
        channelAuto: '自动',
        channelStereoDownmix: '5.1 → 2.0 立体声',
        channelSurround51: '5.1 环绕',
        audioEnhancementSection: '夜间与对白增强',
        voiceBoostTitle: '中置人声对白增强',
        nightModeDrcTitle: '夜间模式动态压缩 (DRC)',
        loudnormTitle: '响度标准化 (Loudnorm)',
        gainBoostLabel: '软件音量增益',
        subtitleTracksSection: '字幕轨道',
        subtitleSyncSection: '字幕时间偏移 (±100ms)',
        subtitlePositionLabel: '字幕垂直位置',
        subtitleScaleLabel: '字幕缩放比例',
        quickToolsSection: '字幕工具与样式',
        onlineSubSearch: '在线搜索字幕',
        aiBilingual: 'AI 双语翻译',
        subtitleStyleSheet: '字幕外观与字体设置',
        noTracksAvailable: '当前媒体无可选轨道',
        offLabel: '关闭',
        gesturesSection: '手势、跳转与截图',
        doubleTapSeekLabel: '双击快退 / 快进步进',
        holdBoostSpeedLabel: '长按临时倍速',
        swipeVolumeMaxLabel: '手势音量增益上限',
        preciseSeekTitle: '精确时间轴跳转 (hr-seek)',
        preciseSeekSubtitle: '关闭时按关键帧快速跳转',
        screenshotSubsTitle: '截图包含字幕层',
        queueQuickLabel: '播放队列',
      ),
      'ja' => const PlayerDrawerCopy._(
        drawerTitle: 'シネマ再生設定',
        tabPlayback: '再生',
        tabVideo: '映像',
        tabAudio: '音声',
        tabSubtitles: '字幕',
        engineStatusTitle: 'アクティブエンジン状態',
        maxQualityBadge: '最高画質',
        restoreMaxQuality: '最高画質プリセットに戻す',
        speedSection: '再生速度',
        rememberSpeed: '再生速度を記憶',
        abLoopSection: 'A-B リピート',
        setA: 'A 点を設定',
        setB: 'B 点を設定',
        clearAb: 'クリア',
        sleepTimerSection: 'スリープタイマー',
        seriesSkipSection: 'OP/ED スキップと連続再生',
        introDurationLabel: 'OP スキップ時間',
        outroDurationLabel: 'ED スキップ時間',
        autoSkipLabel: 'OP/ED を自動スキップ',
        autoNextLabel: '次のエピソードを自動再生',
        resetLabel: 'リセット',
        zoomSection: '映像ズーム (50%–200%)',
        videoEqQuickEntry: '映像 EQ と詳細エンジン設定',
        audioTracksSection: '音声トラック',
        trackMemoryActive: 'シリーズ別に記憶',
        audioSyncSection: '音声同期オフセット (±50ms)',
        channelOutputSection: 'チャンネル出力 / ダウンミックス',
        channelAuto: '自動',
        channelStereoDownmix: '5.1 → 2.0 ステレオ',
        channelSurround51: '5.1 サラウンド',
        audioEnhancementSection: 'ナイトモードと音声強化',
        voiceBoostTitle: 'センター音声・セリフ強調',
        nightModeDrcTitle: 'ナイトモード圧縮 (DRC)',
        loudnormTitle: 'ラウドネス正規化 (Loudnorm)',
        gainBoostLabel: '音量ブースト',
        subtitleTracksSection: '字幕トラック',
        subtitleSyncSection: '字幕タイミング調整 (±100ms)',
        subtitlePositionLabel: '字幕の縦位置',
        subtitleScaleLabel: '字幕スケール',
        quickToolsSection: '字幕ツールとスタイル',
        onlineSubSearch: 'オンライン字幕検索',
        aiBilingual: 'AI バイリンガル翻訳',
        subtitleStyleSheet: '字幕スタイル・フォント設定',
        noTracksAvailable: '利用可能なトラックがありません',
        offLabel: 'オフ',
        gesturesSection: 'ジェスチャー・シーク・撮影',
        doubleTapSeekLabel: 'ダブルタップのシーク幅',
        holdBoostSpeedLabel: '長押しブースト速度',
        swipeVolumeMaxLabel: 'スワイプ音量上限',
        preciseSeekTitle: '高精度シーク (hr-seek)',
        preciseSeekSubtitle: 'オフ時はキーフレーム単位で高速シーク',
        screenshotSubsTitle: 'スクリーンショットに字幕を含める',
        queueQuickLabel: '再生キュー',
      ),
      _ => const PlayerDrawerCopy._(
        drawerTitle: 'Cinema Controls',
        tabPlayback: 'Playback',
        tabVideo: 'Video',
        tabAudio: 'Audio',
        tabSubtitles: 'Subtitles',
        engineStatusTitle: 'Active Engine Quality',
        maxQualityBadge: 'Max Quality',
        restoreMaxQuality: 'Restore Max Quality Preset',
        speedSection: 'Playback Speed',
        rememberSpeed: 'Remember Speed',
        abLoopSection: 'A-B Loop',
        setA: 'Set A',
        setB: 'Set B',
        clearAb: 'Clear',
        sleepTimerSection: 'Sleep Timer',
        seriesSkipSection: 'Series Intro / Outro Skip & Auto-Next',
        introDurationLabel: 'Intro Skip Window',
        outroDurationLabel: 'Outro Skip Window',
        autoSkipLabel: 'Auto-Skip Intro / Outro',
        autoNextLabel: 'Auto-Play Next Episode',
        resetLabel: 'Reset',
        zoomSection: 'Live Zoom (50%–200%)',
        videoEqQuickEntry: 'Video EQ & Advanced Engine',
        audioTracksSection: 'Audio Tracks',
        trackMemoryActive: 'Series Memory',
        audioSyncSection: 'Audio Sync Offset (±50ms)',
        channelOutputSection: 'Channel Output & Downmix',
        channelAuto: 'Auto',
        channelStereoDownmix: '5.1 → Stereo',
        channelSurround51: '5.1 Surround',
        audioEnhancementSection: 'Dialogue & Night Mode',
        voiceBoostTitle: 'Center Dialogue Boost',
        nightModeDrcTitle: 'Night Mode DRC',
        loudnormTitle: 'Loudnorm Equalizer',
        gainBoostLabel: 'Volume Boost',
        subtitleTracksSection: 'Subtitle Tracks',
        subtitleSyncSection: 'Subtitle Sync Offset (±100ms)',
        subtitlePositionLabel: 'Subtitle Position',
        subtitleScaleLabel: 'Subtitle Scale',
        quickToolsSection: 'Subtitle Tools & Style',
        onlineSubSearch: 'Online Subtitles',
        aiBilingual: 'AI Bilingual',
        subtitleStyleSheet: 'Subtitle Style & Font',
        noTracksAvailable: 'No tracks available',
        offLabel: 'Off',
        gesturesSection: 'Gestures, Seek & Capture',
        doubleTapSeekLabel: 'Double-Tap Seek Step',
        holdBoostSpeedLabel: 'Hold-Boost Speed',
        swipeVolumeMaxLabel: 'Swipe Volume Ceiling',
        preciseSeekTitle: 'Precise Seek (hr-seek)',
        preciseSeekSubtitle: 'Off uses fast keyframe seeking',
        screenshotSubsTitle: 'Include Subtitles in Screenshot',
        queueQuickLabel: 'Queue',
      ),
    };
  }
}

/// Shared section heading inside drawer tabs.
class DrawerSectionTitle extends StatelessWidget {
  const DrawerSectionTitle(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.xs + 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Shared selectable track tile with language/codec/Atmos/Forced/SDH pills.
class DrawerTrackOptionTile extends StatelessWidget {
  const DrawerTrackOptionTile({
    super.key,
    required this.selected,
    required this.title,
    required this.tags,
    required this.onTap,
    this.trailing,
  });

  final bool selected;
  final String title;
  final List<String> tags;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
      child: Material(
        color: selected
            ? colors.accent.withValues(alpha: 0.14)
            : colors.surfaceVariant.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        child: InkWell(
          borderRadius: BorderRadius.circular(FiraRadius.control),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      if (tags.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            for (final tag in tags)
                              PlayerTrackBadgePill(
                                label: tag,
                                tone: PlayerTrackBadgePill.inferToneForTag(tag),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: FiraSpacing.xs),
                  trailing!,
                ],
                if (selected) ...[
                  const SizedBox(width: FiraSpacing.xs),
                  Icon(Icons.check_rounded, size: 18, color: colors.accent),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
