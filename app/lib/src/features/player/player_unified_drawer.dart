// GAP-02 Unified 4-Tab Liquid Glass Cinema Player Drawer (`Playback` · `Video` · `Audio` · `Subtitles`).
// Consolidates speed, A-B loop, sleep timer, per-series intro/outro skip (GAP-01),
// live 50%–200% zoom, aspect/fit, Anime4K shaders, HDR tone mapping,
// GAP-08 advanced audio output (sync offset, passthrough, 5.1->stereo downmix, voice boost, DRC, loudnorm),
// and live subtitle timing/position/scale controls into one cohesive cinema drawer.

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../theme/theme.dart';
import 'anime4k_shaders.dart';
import 'player_audio_devices.dart';
import 'player_cinema_drawers.dart';
import 'player_dual_subtitle_helper.dart';
import 'player_engine.dart';
import 'player_gesture_prefs.dart';
import 'player_pro_controls.dart';
import 'player_subtitle_nav.dart';
import 'player_unified_drawer_tabs.dart';
import 'player_video_dsp.dart';
import 'series_skip_preferences.dart';
import 'subtitle_style_sheet.dart';

export 'player_unified_drawer_modal.dart';
export 'player_unified_drawer_tabs.dart';

/// The 4 unified tabs of the Cinema Player Drawer.
enum PlayerDrawerTab { playback, video, audio, subtitles }

/// Sleek 4-Tab Liquid Glass Cinema Player Drawer widget.
class PlayerUnifiedDrawer extends StatefulWidget {
  const PlayerUnifiedDrawer({
    super.key,
    this.initialTab = PlayerDrawerTab.playback,
    required this.settings,
    required this.speed,
    this.speedSteps = const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0],
    this.abRepeat = const PlayerAbRepeatState(),
    this.sleepTimer,
    this.seriesSkip = const SeriesSkipPreference(),
    this.onMarkIntroHere,
    this.onMarkOutroHere,
    this.videoZoom = 1.0,
    this.videoFit = FiraVideoFit.contain,
    this.shaderPreset = FiraShaderPreset.off,
    this.shaderOnlySub4k = true,
    this.videoEq = const FiraVideoEqState(),
    this.tracks = const Tracks(),
    this.activeTrack = const Track(),
    this.externalSubtitles = const [],
    this.audioDelaySec = 0.0,
    this.subDelaySec = 0.0,
    this.audioEnhance = const PlayerAudioEnhanceState(),
    this.subtitleStyle = const SubtitleStyleConfig(),
    this.secondarySubId,
    this.onSecondarySubChanged,
    this.secondarySubPos = DualSubtitleMpvControls.defaultSecondaryPos,
    this.secondarySubDelaySec = 0.0,
    this.onSecondarySubPosChanged,
    this.onSecondarySubDelayChanged,
    this.secondarySubAssOverride = FiraSecondarySubAssOverride.no,
    this.onSecondarySubAssOverrideChanged,
    this.onSwitchToLibmpv,
    this.onPreviousSubtitleLine,
    this.onRepeatSubtitleLine,
    this.onNextSubtitleLine,
    this.subtitleEncoding = FiraSubtitleEncoding.auto,
    this.onSubtitleEncodingChanged,
    this.audioOutputDevices = const [],
    this.activeAudioOutputDevice = FiraAudioDevice.autoDeviceName,
    this.onSelectAudioOutputDevice,
    this.onRefreshAudioOutputDevices,
    this.audioOutputDevicesLoading = false,
    this.onVideoEqChanged,
    this.sharpen = 0.0,
    this.onSharpenChanged,
    this.cropPreset = FiraVideoCropPreset.none,
    this.onCropPresetChanged,
    this.videoTransform = const PlayerVideoTransform(),
    this.onVideoTransformChanged,
    this.videoPan = const FiraVideoPanState(),
    this.onResetPan,
    this.deinterlaceMode = FiraDeinterlaceMode.auto,
    this.onDeinterlaceModeChanged,
    this.media3DspNotice,
    this.bookmarkCount = 0,
    this.onOpenBookmarks,
    this.editions = const [],
    this.onSelectEdition,
    this.isRecording = false,
    this.onToggleRecording,
    this.isMedia3Active = false,
    this.deletableSubtitleUris = const {},
    this.onDeleteDownloadedSubtitle,
    this.onBrowseRemoteSubtitles,
    this.onResetSubtitleStyle,
    this.qualityLabel,
    this.hasRouteSwitcher = false,
    this.hasChapters = false,
    this.hasQueue = false,
    this.gesturePrefs = const PlayerGesturePrefs(),
    this.onGesturePrefsChanged,
    required this.onSettingsChanged,
    required this.onSelectSpeed,
    required this.onSetPointA,
    required this.onSetPointB,
    required this.onClearAb,
    required this.onSeriesSkipChanged,
    required this.onVideoZoomChanged,
    required this.onVideoFitChanged,
    required this.onShaderPresetChanged,
    required this.onShaderOnlySub4kChanged,
    required this.onSelectAudioTrack,
    required this.onAudioDelayChanged,
    required this.onAudioEnhanceChanged,
    this.onAudioEqChanged,
    required this.onSelectSubtitleTrack,
    required this.onSubDelayChanged,
    required this.onSubtitleStyleChanged,
    this.onOpenQuality,
    this.onOpenRoutes,
    this.onOpenChapters,
    this.onOpenQueue,
    this.onOpenAdvancedEngine,
    this.onOpenShaderStudio,
    this.customShaderCount = 0,
    this.onSearchOnlineSubtitles,
    this.onAiTranslateBilingual,
    this.onOpenSubtitleStyleSheet,
  });

  final PlayerDrawerTab initialTab;
  final PlayerEngineSettings settings;
  final double speed;
  final List<double> speedSteps;
  final PlayerAbRepeatState abRepeat;
  final PlayerSleepTimerController? sleepTimer;
  final SeriesSkipPreference seriesSkip;
  final VoidCallback? onMarkIntroHere;
  final VoidCallback? onMarkOutroHere;
  final double videoZoom;
  final FiraVideoFit videoFit;
  final FiraShaderPreset shaderPreset;
  final bool shaderOnlySub4k;
  final FiraVideoEqState videoEq;
  final Tracks tracks;
  final Track activeTrack;
  final List<FiraExternalSubtitle> externalSubtitles;
  final double audioDelaySec;
  final double subDelaySec;
  final PlayerAudioEnhanceState audioEnhance;
  final SubtitleStyleConfig subtitleStyle;
  final String? secondarySubId;
  final ValueChanged<String?>? onSecondarySubChanged;
  final int secondarySubPos;
  final double secondarySubDelaySec;
  final ValueChanged<int>? onSecondarySubPosChanged;
  final ValueChanged<double>? onSecondarySubDelayChanged;
  final FiraSecondarySubAssOverride secondarySubAssOverride;
  final ValueChanged<FiraSecondarySubAssOverride>? onSecondarySubAssOverrideChanged;
  final VoidCallback? onSwitchToLibmpv;
  final VoidCallback? onPreviousSubtitleLine;
  final VoidCallback? onRepeatSubtitleLine;
  final VoidCallback? onNextSubtitleLine;
  final FiraSubtitleEncoding subtitleEncoding;
  final ValueChanged<FiraSubtitleEncoding>? onSubtitleEncodingChanged;
  final List<FiraAudioDevice> audioOutputDevices;
  final String activeAudioOutputDevice;
  final ValueChanged<String>? onSelectAudioOutputDevice;
  final VoidCallback? onRefreshAudioOutputDevices;
  final bool audioOutputDevicesLoading;
  final ValueChanged<FiraVideoEqState>? onVideoEqChanged;
  final double sharpen;
  final ValueChanged<double>? onSharpenChanged;
  final FiraVideoCropPreset cropPreset;
  final ValueChanged<FiraVideoCropPreset>? onCropPresetChanged;
  final PlayerVideoTransform videoTransform;
  final ValueChanged<PlayerVideoTransform>? onVideoTransformChanged;
  final FiraVideoPanState videoPan;
  final VoidCallback? onResetPan;
  final FiraDeinterlaceMode deinterlaceMode;
  final ValueChanged<FiraDeinterlaceMode>? onDeinterlaceModeChanged;
  final FiraMedia3DspPolicyResult? media3DspNotice;
  final int bookmarkCount;
  final VoidCallback? onOpenBookmarks;
  final List<FiraMediaEdition> editions;
  final ValueChanged<int>? onSelectEdition;
  final bool isRecording;
  final VoidCallback? onToggleRecording;
  final bool isMedia3Active;
  final Set<String> deletableSubtitleUris;
  final Future<void> Function(FiraExternalSubtitle sub)?
  onDeleteDownloadedSubtitle;
  final VoidCallback? onBrowseRemoteSubtitles;
  final VoidCallback? onResetSubtitleStyle;
  final String? qualityLabel;
  final bool hasRouteSwitcher;
  final bool hasChapters;
  final bool hasQueue;
  final PlayerGesturePrefs gesturePrefs;
  final ValueChanged<PlayerGesturePrefs>? onGesturePrefsChanged;

  final ValueChanged<PlayerEngineSettings> onSettingsChanged;
  final ValueChanged<double> onSelectSpeed;
  final VoidCallback onSetPointA;
  final VoidCallback onSetPointB;
  final VoidCallback onClearAb;
  final ValueChanged<SeriesSkipPreference> onSeriesSkipChanged;
  final ValueChanged<double> onVideoZoomChanged;
  final ValueChanged<FiraVideoFit> onVideoFitChanged;
  final ValueChanged<FiraShaderPreset> onShaderPresetChanged;
  final ValueChanged<bool> onShaderOnlySub4kChanged;
  final ValueChanged<AudioTrack> onSelectAudioTrack;
  final ValueChanged<double> onAudioDelayChanged;
  final ValueChanged<PlayerAudioEnhanceState> onAudioEnhanceChanged;
  final ValueChanged<FiraAudioEqState>? onAudioEqChanged;
  final ValueChanged<SubtitleTrack> onSelectSubtitleTrack;
  final ValueChanged<double> onSubDelayChanged;
  final ValueChanged<SubtitleStyleConfig> onSubtitleStyleChanged;
  final VoidCallback? onOpenQuality;
  final VoidCallback? onOpenRoutes;
  final VoidCallback? onOpenChapters;
  final VoidCallback? onOpenQueue;
  final VoidCallback? onOpenAdvancedEngine;
  final VoidCallback? onOpenShaderStudio;
  final int customShaderCount;
  final VoidCallback? onSearchOnlineSubtitles;
  final VoidCallback? onAiTranslateBilingual;
  final VoidCallback? onOpenSubtitleStyleSheet;

  @override
  State<PlayerUnifiedDrawer> createState() => _PlayerUnifiedDrawerState();
}

class _PlayerUnifiedDrawerState extends State<PlayerUnifiedDrawer> {
  late PlayerDrawerTab _activeTab;
  final ScrollController _bodyScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab;
  }

  @override
  void dispose() {
    _bodyScrollController.dispose();
    super.dispose();
  }

  void _selectTab(PlayerDrawerTab tab) {
    if (_activeTab == tab) return;
    setState(() => _activeTab = tab);
    if (_bodyScrollController.hasClients) {
      _bodyScrollController.jumpTo(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = PlayerDrawerCopy.of(context);
    final colors = context.firaColors;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    final (IconData headerIcon, Color headerAccent) = switch (_activeTab) {
      PlayerDrawerTab.playback => (Icons.play_circle_outline_rounded, colors.accent),
      PlayerDrawerTab.video => (Icons.display_settings_rounded, colors.cinemaCyan),
      PlayerDrawerTab.audio => (Icons.graphic_eq_rounded, colors.flameGold),
      PlayerDrawerTab.subtitles => (Icons.subtitles_rounded, colors.cinemaCyan),
    };

    return Material(
      key: const Key('player_unified_drawer'),
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlayerDrawerHeader(
              icon: headerIcon,
              title: copy.drawerTitle,
              accentColor: headerAccent,
              onClose: Navigator.of(context).canPop()
                  ? () => Navigator.of(context).pop()
                  : null,
            ),
            // 4-Tab Pill Strip (flat surface, zero nested FiraGlassSurface)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.lg,
                0,
                FiraSpacing.lg,
                FiraSpacing.sm,
              ),
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                  border: Border.all(color: colors.hairlineBorder),
                ),
                child: Row(
                  children: [
                    for (final tab in PlayerDrawerTab.values)
                      Expanded(
                        child: _DrawerTabSegment(
                          tabKey: Key('drawer_tab_${tab.name}'),
                          icon: switch (tab) {
                            PlayerDrawerTab.playback => Icons.speed_rounded,
                            PlayerDrawerTab.video => Icons.aspect_ratio_rounded,
                            PlayerDrawerTab.audio => Icons.audiotrack_rounded,
                            PlayerDrawerTab.subtitles => Icons.subtitles_outlined,
                          },
                          label: switch (tab) {
                            PlayerDrawerTab.playback => copy.tabPlayback,
                            PlayerDrawerTab.video => copy.tabVideo,
                            PlayerDrawerTab.audio => copy.tabAudio,
                            PlayerDrawerTab.subtitles => copy.tabSubtitles,
                          },
                          selected: _activeTab == tab,
                          disableAnimations: disableAnimations,
                          onTap: () => _selectTab(tab),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                controller: _bodyScrollController,
                padding: const EdgeInsets.fromLTRB(
                  FiraSpacing.lg,
                  FiraSpacing.md,
                  FiraSpacing.lg,
                  FiraSpacing.xl,
                ),
                child: switch (_activeTab) {
                  PlayerDrawerTab.playback => PlaybackDrawerTab(
                    copy: copy,
                    settings: widget.settings,
                    speed: widget.speed,
                    speedSteps: widget.speedSteps,
                    abRepeat: widget.abRepeat,
                    sleepTimer: widget.sleepTimer,
                    seriesSkip: widget.seriesSkip,
                    onSettingsChanged: widget.onSettingsChanged,
                    onSelectSpeed: widget.onSelectSpeed,
                    onSetPointA: widget.onSetPointA,
                    onSetPointB: widget.onSetPointB,
                    onClearAb: widget.onClearAb,
                    onSeriesSkipChanged: widget.onSeriesSkipChanged,
                    onMarkIntroHere: widget.onMarkIntroHere,
                    onMarkOutroHere: widget.onMarkOutroHere,
                    qualityLabel: widget.qualityLabel,
                    onOpenQuality: widget.onOpenQuality,
                    hasRouteSwitcher: widget.hasRouteSwitcher,
                    onOpenRoutes: widget.onOpenRoutes,
                    hasChapters: widget.hasChapters,
                    onOpenChapters: widget.onOpenChapters,
                    hasQueue: widget.hasQueue,
                    onOpenQueue: widget.onOpenQueue,
                    bookmarkCount: widget.bookmarkCount,
                    onOpenBookmarks: widget.onOpenBookmarks,
                    editions: widget.editions,
                    onSelectEdition: widget.onSelectEdition,
                    isRecording: widget.isRecording,
                    onToggleRecording: widget.onToggleRecording,
                    gesturePrefs: widget.gesturePrefs,
                    onGesturePrefsChanged: widget.onGesturePrefsChanged,
                  ),
                  PlayerDrawerTab.video => VideoDrawerTab(
                    copy: copy,
                    settings: widget.settings,
                    videoZoom: widget.videoZoom,
                    videoFit: widget.videoFit,
                    shaderPreset: widget.shaderPreset,
                    shaderOnlySub4k: widget.shaderOnlySub4k,
                    videoEq: widget.videoEq,
                    onVideoZoomChanged: widget.onVideoZoomChanged,
                    onVideoFitChanged: widget.onVideoFitChanged,
                    onSettingsChanged: widget.onSettingsChanged,
                    onShaderPresetChanged: widget.onShaderPresetChanged,
                    onShaderOnlySub4kChanged: widget.onShaderOnlySub4kChanged,
                    onVideoEqChanged: widget.onVideoEqChanged,
                    sharpen: widget.sharpen,
                    onSharpenChanged: widget.onSharpenChanged,
                    cropPreset: widget.cropPreset,
                    onCropPresetChanged: widget.onCropPresetChanged,
                    videoTransform: widget.videoTransform,
                    onVideoTransformChanged: widget.onVideoTransformChanged,
                    videoPan: widget.videoPan,
                    onResetPan: widget.onResetPan,
                    deinterlaceMode: widget.deinterlaceMode,
                    onDeinterlaceModeChanged: widget.onDeinterlaceModeChanged,
                    media3DspNotice: widget.media3DspNotice,
                    onSwitchToLibmpv: widget.onSwitchToLibmpv,
                    onOpenAdvancedEngine: widget.onOpenAdvancedEngine,
                    onOpenShaderStudio: widget.onOpenShaderStudio,
                    customShaderCount: widget.customShaderCount,
                  ),
                  PlayerDrawerTab.audio => AudioDrawerTab(
                    copy: copy,
                    tracks: widget.tracks,
                    activeTrack: widget.activeTrack,
                    settings: widget.settings,
                    audioDelaySec: widget.audioDelaySec,
                    audioEnhance: widget.audioEnhance,
                    onSelectAudioTrack: widget.onSelectAudioTrack,
                    onAudioDelayChanged: widget.onAudioDelayChanged,
                    onSettingsChanged: widget.onSettingsChanged,
                    onAudioEnhanceChanged: widget.onAudioEnhanceChanged,
                    onAudioEqChanged: widget.onAudioEqChanged,
                    audioOutputDevices: widget.audioOutputDevices,
                    activeAudioOutputDevice: widget.activeAudioOutputDevice,
                    onSelectAudioOutputDevice: widget.onSelectAudioOutputDevice,
                    onRefreshAudioOutputDevices: widget.onRefreshAudioOutputDevices,
                    audioOutputDevicesLoading: widget.audioOutputDevicesLoading,
                  ),
                  PlayerDrawerTab.subtitles => SubtitlesDrawerTab(
                    copy: copy,
                    tracks: widget.tracks,
                    activeTrack: widget.activeTrack,
                    externalSubtitles: widget.externalSubtitles,
                    subDelaySec: widget.subDelaySec,
                    subtitleStyle: widget.subtitleStyle,
                    onSelectSubtitleTrack: widget.onSelectSubtitleTrack,
                    onSubDelayChanged: widget.onSubDelayChanged,
                    onSubtitleStyleChanged: widget.onSubtitleStyleChanged,
                    secondarySubId: widget.secondarySubId,
                    onSecondarySubChanged: widget.onSecondarySubChanged,
                    secondarySubPos: widget.secondarySubPos,
                    secondarySubDelaySec: widget.secondarySubDelaySec,
                    onSecondarySubPosChanged: widget.onSecondarySubPosChanged,
                    onSecondarySubDelayChanged:
                        widget.onSecondarySubDelayChanged,
                    secondarySubAssOverride: widget.secondarySubAssOverride,
                    onSecondarySubAssOverrideChanged:
                        widget.onSecondarySubAssOverrideChanged,
                    onSwitchToLibmpv: widget.onSwitchToLibmpv,
                    onPreviousSubtitleLine: widget.onPreviousSubtitleLine,
                    onRepeatSubtitleLine: widget.onRepeatSubtitleLine,
                    onNextSubtitleLine: widget.onNextSubtitleLine,
                    subtitleEncoding: widget.subtitleEncoding,
                    onSubtitleEncodingChanged: widget.onSubtitleEncodingChanged,
                    isMedia3Active: widget.isMedia3Active,
                    deletableSubtitleUris: widget.deletableSubtitleUris,
                    onDeleteDownloadedSubtitle:
                        widget.onDeleteDownloadedSubtitle,
                    onBrowseRemoteSubtitles: widget.onBrowseRemoteSubtitles,
                    onResetSubtitleStyle: widget.onResetSubtitleStyle,
                    onSearchOnlineSubtitles: widget.onSearchOnlineSubtitles,
                    onAiTranslateBilingual: widget.onAiTranslateBilingual,
                    onOpenSubtitleStyleSheet: widget.onOpenSubtitleStyleSheet,
                  ),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DrawerTabSegment extends StatelessWidget {
  const _DrawerTabSegment({
    required this.tabKey,
    required this.icon,
    required this.label,
    required this.selected,
    required this.disableAnimations,
    required this.onTap,
  });

  final Key tabKey;
  final IconData icon;
  final String label;
  final bool selected;
  final bool disableAnimations;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final fg = selected ? colors.onAccent : colors.onSurfaceVariant;
    final radius = BorderRadius.circular(
      FiraRadius.concentric(FiraRadius.control, 3),
    );
    return Material(
      key: tabKey,
      color: Colors.transparent,
      child: InkWell(
        borderRadius: radius,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: FiraSizes.touchTargetMin),
          child: AnimatedContainer(
            duration: disableAnimations ? Duration.zero : FiraDurations.fast,
            curve: FiraCurves.standard,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? colors.accent : Colors.transparent,
              borderRadius: radius,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 17, color: fg),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      color: fg,
                      fontSize: 11,
                      height: 1.15,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
