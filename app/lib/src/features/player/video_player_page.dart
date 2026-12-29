// Fira Player 沉浸式全屏视频播放器（统一 libmpv + FFmpeg + libass + libplacebo）。
// 集成 4K HDR/Anime4K、章节刻度（PLY-09）、OP/ED 跳过（ENR-08）、A-B/旋转/增益 DRC（PLY-06/08）与置顶小窗（PLY-11）。

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart'
    show DeviceOrientation, HapticFeedback, SystemChrome, SystemUiMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_media_extra_metadata.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../bridge/fira_player_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../layout/tv_focus.dart';
import '../../platform/android_pip.dart';
import '../../platform/file_drop.dart';
import '../../platform/media_session_bridge.dart';
import '../../platform/wakelock.dart';
import '../../theme/theme.dart';
import '../cast/connect_runtime.dart';
import '../library/media_context_menu.dart' show triggerAutoCleanWatchedIfEnabled;
import '../plugins/shader_studio_sheet.dart';
import '../settings/auto_sync_controller.dart';
import '../settings/lan_sync_controller.dart';
import 'android_brightness.dart';
import 'android_media3_engine.dart';
import 'android_player_device_bridge.dart';
import 'anime4k_shaders.dart';
import 'bluray_menu_overlay.dart';
import 'bluray_runtime.dart';
import 'danmaku_engine.dart';
import 'desktop_platform_bridge.dart';
import 'disc_menu_interactive_layer.dart';
import 'dovi_p5_fallback_shader.dart';
import 'live_thumbnail_preview.dart';
import 'media_kit_lazy_init.dart';
import 'mpv_error_resilience.dart';
import 'pc_native_hdr_surface.dart';
import 'playback_backend_resolver.dart';
import 'player_audio_devices.dart';
import 'player_bookmarks_sheet.dart';
import 'player_cellular_guard.dart';
import 'player_dual_subtitle_helper.dart';
import 'player_engine.dart';
import 'player_features.dart';
import 'player_format_badges.dart';
import 'player_gesture_prefs.dart';
import 'player_hwdec_fallback_watcher.dart';
import 'player_online_subtitle_sheet.dart';
import 'player_osd_hover_region.dart';
import 'player_pro_controls.dart';
import 'player_remote_subtitle_browser.dart';
import 'player_render_snapshot.dart';
import 'player_session_helpers.dart';
import 'player_settings_sheet.dart';
import 'player_subtitle_lifecycle.dart';
import 'player_subtitle_nav.dart';
import 'player_tabletop_deck.dart';
import 'player_track_selection.dart';
import 'player_unified_drawer.dart';
import 'player_video_dsp.dart';
import 'series_skip_preferences.dart';
import 'stream_resilience_guard.dart';
import 'subtitle_pgs_probe.dart';
import 'subtitle_style_sheet.dart';
import 'syncplay_sheet.dart';
import 'video_player_hud.dart';
import 'video_player_osd.dart';

part 'video_player_page_sheets.dart';
part 'video_player_page_platform.dart';
part 'video_player_page_native_backend.dart';
part 'video_player_page_backend_sync.dart';
part 'video_player_page_ergonomics.dart';
part 'video_player_page_mobile_system.dart';
part 'video_player_page_v042.dart';
part 'video_player_page_resilience.dart';

class VideoPlayerPage extends ConsumerStatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.target,
    this.autoPlay = true,
    this.initialAudioIndex,
    this.initialSubtitleIndex,
    this.startFromBeginning = false,
    this.queue,
    this.httpHeaders,
    this.blurayMenu,
    this.opticalDisc,
    this.onResolveBlurayPlaylist,
    this.onResolveQueueEpisode,
    this.routes = const [],
    this.initialRouteIndex = 0,
    this.onResolveRouteEpisode,
    this.onRequestTrickplayFrame,
    this.onPreviousChannel,
    this.onNextChannel,
    this.fullscreenController,
    this.alwaysOnTopController,
    this.teardownCoordinator,
    this.androidPipController,
    this.platformSessionController,
    this.desktopPlatformBridge,
    this.cellularGuard,
    this.androidDeviceBridge,
    this.artworkUrl,
    this.isSensitive = false,
  });

  final FiraPlaybackTarget target;
  final bool autoPlay;
  final int? initialAudioIndex;
  final int? initialSubtitleIndex;
  final bool startFromBeginning;
  final FiraPlaybackQueue? queue;
  final Map<String, String>? httpHeaders;
  final BlurayDiscMenuData? blurayMenu;
  final OpticalDiscLaunchConfig? opticalDisc;
  final Future<FiraPlaybackTarget?> Function(BlurayPlaylistItem playlist)?
  onResolveBlurayPlaylist;
  final Future<(FiraPlaybackTarget, Map<String, String>?)?> Function(int nextIndex)?
  onResolveQueueEpisode;
  final List<PlayerRouteOption> routes;
  final int initialRouteIndex;
  final Future<(FiraPlaybackTarget, Map<String, String>?)?> Function(int routeIndex, int episodeIndex)?
  onResolveRouteEpisode;
  final TrickplayFrameLoader? onRequestTrickplayFrame;
  final VoidCallback? onPreviousChannel;
  final VoidCallback? onNextChannel;
  final DesktopFullscreenController? fullscreenController;
  final DesktopAlwaysOnTopController? alwaysOnTopController;
  final PlayerTeardownCoordinator? teardownCoordinator;
  final AndroidPipController? androidPipController;
  final PlayerPlatformSessionController? platformSessionController;
  final DesktopPlatformBridge? desktopPlatformBridge;
  final PlayerCellularGuard? cellularGuard;
  final AndroidPlayerDeviceBridge? androidDeviceBridge;
  final String? artworkUrl;

  /// Marks this playback session as sensitive (NSFW / Vault) so OS media
  /// sessions redact title/subtitle/artwork and external scrobbling is skipped.
  final bool isSensitive;

  @override
  ConsumerState<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends ConsumerState<VideoPlayerPage>
    with WidgetsBindingObserver {
  static const List<double> _speedSteps = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

  late final Player _player;
  VideoController? _controller;
  FiraActivePlaybackKernel _activeKernel = FiraActivePlaybackKernel.libmpvTexture;
  PcNativeHdrSurfaceController? _pcNativeHdr;
  AndroidMedia3Engine? _androidMedia3;
  bool _androidKernelHandedOff = false;
  bool _switchingKernel = false;
  bool _checkingDv5Fix = false;
  SubtitleTrack? _pendingPostSwitchSubtitle;
  AudioTrack? _pendingPostSwitchAudio;
  final TvDoubleBackGuard _tvBackGuard = TvDoubleBackGuard();
  final List<StreamSubscription<dynamic>> _media3Subs = [];
  late final PlayerTeardownCoordinator _teardown;
  late final FiraCoreService _core;
  late final ConnectRuntimeNotifier _connectNotifier;
  late final LibraryRefreshTickNotifier _refreshTickNotifier;
  late final Listenable _timelineListenable;
  late final DesktopFullscreenController _fullscreen;
  late LiveThumbnailPreviewController _liveThumbController;
  late final TrickplayFrameLoader? _primaryTrickplayLoader;
  late final TrickplayFrameLoader _trickplayLoader;
  bool _autoCleanWatchedTriggered = false;
  final FocusNode _focusNode = FocusNode();
  final DesktopMiniWindowController _miniWindow = DesktopMiniWindowController();
  final _V042PlayerState _v042 = _V042PlayerState();
  late final AndroidPipController _androidPip;
  late final AndroidScreenBrightnessController _androidBrightness;
  late final AndroidPlayerDeviceBridge _androidDevice;
  late final PlayerPlatformSessionController _platformSession;
  final ValueNotifier<AndroidBatteryStatus?> _batteryStatusVN =
      ValueNotifier<AndroidBatteryStatus?>(null);
  PlayerOrientationLock _orientationLock = PlayerOrientationLock.auto;
  bool _usesAndroidHardwareVolume = false;
  double _lastAppliedSoftwareVolume = 100.0;
  String? _resolvedArtworkUrl;
  bool _isSensitivePlayback = false;
  Timer? _batteryPollTimer;
  late final DesktopPlatformBridge _desktopPlatform;
  StreamSubscription<FiraMediaSessionAction>? _desktopMediaSub;
  late final FiraDirectMediaRef? _directMediaRef;
  final GlobalKey _videoSurfaceKey = GlobalKey();
  final PlayerScrobbleSessionGuard _scrobbleGuard = PlayerScrobbleSessionGuard();
  bool _androidPipSupported = false;
  bool _usesNativeBrightness = false;
  bool? _tabletopOverride;
  bool _lastDeviceTabletop = false;
  DateTime _lastDirectReportAt = DateTime.fromMillisecondsSinceEpoch(0);

  final _positionVN = ValueNotifier<Duration>(Duration.zero);
  final _durationVN = ValueNotifier<Duration>(Duration.zero);
  final _bufferVN = ValueNotifier<Duration>(Duration.zero);
  final _bufferingVN = ValueNotifier<bool>(false);
  final _osdVisibleVN = ValueNotifier<bool>(true);
  final _playingVN = ValueNotifier<bool>(false);
  final _volumeVN = ValueNotifier<double>(100.0);
  final _brightnessVN = ValueNotifier<double>(1.0);
  final _sliderDragMsVN = ValueNotifier<double?>(null);
  final _scrubPreviewPosVN = ValueNotifier<Duration?>(null);
  final _transientFeedbackVN = ValueNotifier<FiraTransientFeedback?>(null);
  final _playbackErrorVN = ValueNotifier<String?>(null);
  final _playbackEndedVN = ValueNotifier<bool>(false);
  final _telemetryVN = ValueNotifier<FiraLivePlaybackTelemetry>(const FiraLivePlaybackTelemetry());
  final _startupBadgesVN = ValueNotifier<List<FiraMediaFormatBadge>>(const []);
  final _startupBadgesVisibleVN = ValueNotifier<bool>(false);
  final _timeHudFlashVN = ValueNotifier<bool>(false);
  FiraPlaybackQueue? _queue;
  bool _locked = false, _showLockHint = false, _showStatsHud = false, _autoSkipIntro = false;
  bool _discMenuInteractive = false, _discMenuPinned = false, _discMenuActiveProp = true, _discFallbackAttempted = false, _startupBadgeShown = false, _androidDv5FixApplied = false, _initialVideoProbeRan = false;
  bool _handingOffToReplacement = false, _shortcutsDialogOpen = false, _pointerOverOsd = false;
  Future<void> Function()? _unobserveDiscMenuActive;
  Future<void> Function()? _unobserveHwdecCurrent;
  late final PlayerCellularGuard _cellularGuard;
  late final HwdecFallbackWatcher _hwdecWatcher;
  final Set<String> _registeredExternalSubKeys = <String>{};
  int _secondarySubPos = DualSubtitleMpvControls.defaultSecondaryPos;
  double _secondarySubDelaySec = 0.0;
  BlurayDiagnosticAlert? _lastBlurayAlert;
  String? _customShaderPath;
  DateTime _lastHoverReset = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastAbSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastPosUiAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _hideTimer, _lockHintTimer, _feedbackTimer, _connectTimer, _telemetryTimer, _autoNextTimer, _badgeHideTimer, _timeHudTimer;
  double _speed = 1.0, _volume = 100.0, _preMuteVolume = 100.0, _brightness = 1.0;
  double _audioDelaySec = 0.0, _subDelaySec = 0.0, _videoZoom = 1.0;
  FiraVideoFit _videoFit = FiraVideoFit.contain;
  FiraShaderPreset _shaderPreset = FiraShaderPreset.off;
  bool _shaderOnlySub4k = true;
  String? _secondarySubId;
  FiraVideoEqState _videoEq = const FiraVideoEqState();
  PlayerAbRepeatState _abRepeat = const PlayerAbRepeatState();
  PlayerVideoTransform _videoTransform = const PlayerVideoTransform();
  PlayerAudioEnhanceState _audioEnhance = const PlayerAudioEnhanceState();
  List<DanmakuItem> _danmakuItems = const [];
  DanmakuConfig _danmakuConfig = const DanmakuConfig();
  bool _playing = false, _desiredPlaying = false, _trackPrefApplied = false, _switchingEpisode = false, _switchingQuality = false, _autoNextDismissed = false;
  bool _userChangedAudioTrack = false, _userChangedSubtitleTrack = false;
  Media3InitialTrackApplier? _media3InitialTrackApplier;
  late String _activeStreamUri;
  FiraPlaybackStreamInfo? _playbackStreamInfo;
  Tracks _tracks = const Tracks();
  Track _activeTrack = const Track();
  int? _videoWidth, _videoHeight, _autoNextSecondsLeft;
  VideoParams _videoParams = const VideoParams();
  List<FiraPlayerChapter> _chapters = const [];
  List<FiraSkipSegment> _skipSegments = const [];
  List<FiraIntroSegment> _persistedIntros = const [];
  List<FiraExternalSubtitle> _downloadedSubs = const [];
  List<FiraExternalSubtitle> _sidecarSubs = const [];
  SeriesSkipPreference _seriesSkipPref = const SeriesSkipPreference();
  FiraDragGestureMode _dragMode = FiraDragGestureMode.none;
  Duration _seekOrigin = Duration.zero;
  bool _speedBoostActive = false;
  double _boostRate = 2.0;
  late final PlayerSleepTimerController _sleepTimer;
  late final SyncPlayController _syncPlay;
  late final AutoSyncController _autoSyncController;
  late final LanSyncController _lanSyncNotifier;
  final _errorSelfHeal = MpvStreamErrorSelfHealState();
  PlayerQualityPreset _qualityPreset = PlayerQualityPreset.original;
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _desiredPlaying = widget.autoPlay;
    _activeStreamUri = widget.target.uri;
    _queue = widget.queue;
    _core = ref.read(firaCoreProvider);
    _connectNotifier = ref.read(connectRuntimeProvider.notifier);
    _refreshTickNotifier = ref.read(libraryRefreshTickProvider.notifier);
    _autoSyncController = ref.read(autoSyncControllerProvider.notifier);
    _lanSyncNotifier = ref.read(lanSyncControllerProvider.notifier);
    _fullscreen = widget.fullscreenController ?? DesktopFullscreenController();
    _androidPip = widget.androidPipController ?? AndroidPipController();
    _androidBrightness = AndroidScreenBrightnessController();
    _androidDevice = widget.androidDeviceBridge ?? AndroidPlayerDeviceBridge();
    _platformSession =
        widget.platformSessionController ?? PlayerPlatformSessionController();
    _desktopPlatform = widget.desktopPlatformBridge ?? DesktopPlatformBridge.instance;
    _desktopPlatform.isPipActiveVN.addListener(_onDesktopPipChanged);
    _cellularGuard = widget.cellularGuard ?? PlayerCellularGuard();
    _directMediaRef = parseDirectModeItemUid(widget.target.itemUid);
    _isSensitivePlayback =
        widget.isSensitive || isSensitivePlaybackTarget(widget.target);
    _resolvedArtworkUrl = _isSensitivePlayback
        ? null
        : _resolveInitialArtworkUrl();
    _initAndroidPip(); _initAndroidBrightness(); _initMobileSystemControls();
    _sleepTimer = PlayerSleepTimerController(
      onTriggerPause: () {
        if (_teardown.isDisposed) return;
        unawaited(_backendPause());
        if (mounted) {
          _showTransient(FiraTransientFeedback(
            icon: Icons.bedtime_rounded, label: AppLocalizations.of(context).playerSleepTimerTitle,
            accentColor: FiraPalette.darkFlameGold,
          ));
        }
      },
    );
    _syncPlay = SyncPlayController(
      onRemotePlay: () { if (!_teardown.isDisposed) unawaited(_backendPlay()); },
      onRemotePause: () { if (!_teardown.isDisposed) unawaited(_backendPause()); },
      onRemoteSeek: (pos) { if (!_teardown.isDisposed) unawaited(_backendSeek(pos)); },
    );
    final engineSettings = ref.read(playerEngineSettingsProvider);
    _hwdecWatcher = HwdecFallbackWatcher(requestedMode: engineSettings.hwdecMode);
    _hydrateLocalPrefsFromEngine(engineSettings);
    final lowerInitUri = widget.target.uri.toLowerCase();
    _discMenuInteractive =
        (widget.opticalDisc?.interactiveMenu ?? false) ||
        lowerInitUri.startsWith('bd://') ||
        lowerInitUri.startsWith('dvd://');
    if (_discMenuInteractive) {
      // Only auto-pin BD-J menus (where libbluray reports disc-menu-active=no
      // while Java Xlet overlays are still active); standard HDMV/DVD menus
      // auto-exit cleanly into feature playback once duration >= 35 min.
      final hasBdj = (widget.opticalDisc?.hasBdjMenu ?? false) ||
          (widget.blurayMenu?.hasBdjMenu ?? false);
      _discMenuPinned = hasBdj;
      _osdVisibleVN.value = false;
    }
    ensureMediaKitInitialized();
    _player = Player(configuration: MpvEngineConfigurator.createPlayerConfiguration(engineSettings));
    _teardown = widget.teardownCoordinator ?? PlayerTeardownCoordinator(MediaKitPlayerControl(_player));
    _initV042Session();
    _initControllerIfTextureKernel(engineSettings);
    _timelineListenable = Listenable.merge([_positionVN, _durationVN, _bufferVN]);
    _liveThumbController = _buildLiveThumbController(widget.target.uri);
    _primaryTrickplayLoader = _resolvePrimaryTrickplayLoader();
    _trickplayLoader = _requestTrickplayFrame;
    unawaited(AppDiagnosticLog.instance.info(
      'Player',
      'Open "${widget.target.title}" (${widget.target.container}, viaProxy=${widget.target.viaProxy})',
    ));

    _subs.add(_player.stream.position.listen((pos) {
      if (!_isMedia3Active) _onPositionUpdate(pos);
    }));
    _subs.add(_player.stream.duration.listen((v) {
      if (_teardown.isDisposed || _isMedia3Active) return;
      _durationVN.value = v;
      _syncPlatformMediaSession(force: true, duration: v);
      if (_discMenuInteractive && !_discMenuActiveProp) {
        _maybeAutoExitDiscMenuOnDuration(v);
      }
      if (_chapters.isNotEmpty ||
          _persistedIntros.isNotEmpty ||
          _seriesSkipPref.hasCustomWindow) {
        _syncSkipSegmentsIfChanged(v);
      }
    }));
    _subs.add(_player.stream.buffer.listen((v) { if (!_teardown.isDisposed && !_isMedia3Active) _bufferVN.value = v; }));
    _subs.add(_player.stream.log.listen(_handlePlayerLogForBluray));
    _subs.add(_player.stream.error.listen(_handleMpvStreamError));
    _subs.add(_player.stream.buffering.listen((v) { if (!_teardown.isDisposed && !_isMedia3Active) _onResilienceBufferingChanged(v, isMedia3: false); }));
    _subs.add(_player.stream.completed.listen((done) {
      if (done && mounted && !_teardown.isDisposed && !_isMedia3Active && !_playbackEndedVN.value && !_sleepTimer.handleEpisodeCompleted()) _handlePlaybackCompleted();
    }));

    void onUi<T>(Stream<T> stream, void Function(T value) apply) =>
        _subs.add(stream.listen((v) { if (mounted && !_teardown.isDisposed && !_isMedia3Active) setState(() => apply(v)); }));

    _subs.add(_player.stream.playing.listen((v) {
      if (_teardown.isDisposed || _isMedia3Active) return;
      final wasPlaying = _playing;
      _playing = v; _playingVN.value = v; FiraWakelock.setKeepScreenOn(v); _syncAlwaysOnTopPlaybackV042(v);
      if (v && !wasPlaying && _osdVisibleVN.value) _scheduleHideOsd();
      if (!_switchingKernel) _desiredPlaying = v;
      if (v && _playbackEndedVN.value) _playbackEndedVN.value = false;
      _syncAndroidAutoPip();
      _syncPlatformMediaSession(force: true);
      _maybeReportDirectLiveProgress(force: true);
      if (_androidPip.isInPipMode.value) {
        unawaited(_androidPip.updatePlaybackState(
          playing: v, aspectWidth: _videoWidth, aspectHeight: _videoHeight,
          sourceRectHint: _computeVideoSourceRectPhysicalPx(),
        ));
      }
    }));
    onUi(_player.stream.tracks, (v) {
      _tracks = v;
      if (shouldRunInitialVideoStreamProbe(
        alreadyProbed: _initialVideoProbeRan,
        tracks: v,
      )) {
        _initialVideoProbeRan = true;
        unawaited(_maybeApplyAndroidDolbyVisionProfile5Fix());
      }
      if (hasRealMediaTracks(v)) {
        final pendingAudio = _pendingPostSwitchAudio;
        if (pendingAudio != null) {
          _pendingPostSwitchAudio = null;
          final matchedAudio = matchAudioTrackAfterKernelSwitch(v.audio, pendingAudio);
          if (matchedAudio != null) unawaited(_backendSelectAudioTrack(matchedAudio));
        }
        final pendingSub = _pendingPostSwitchSubtitle;
        if (pendingSub != null) {
          _pendingPostSwitchSubtitle = null;
          final matched = matchSubtitleTrackAfterKernelSwitch(v.subtitle, pendingSub);
          if (matched != null) {
            unawaited(_selectSubtitleTrack(matched, persistPref: false));
          }
        }
      }
      if (!_trackPrefApplied && hasRealMediaTracks(v)) {
        _trackPrefApplied = true;
        unawaited(_restoreTrackPreferences(v));
      }
    });
    onUi(_player.stream.track, (v) => _activeTrack = v);
    onUi(_player.stream.width, (v) {
      _videoWidth = v;
      if (_shaderPreset != FiraShaderPreset.off || _hasActiveCustomShaderChainV042) unawaited(_applyShaderPreset());
      if (v != null && v > 0) _syncAndroidAutoPip();
      if (v != null && v > 0 && !_startupBadgeShown) {
        _startupBadgeShown = true;
        unawaited(recordFirstFrameRenderSnapshot(_player, _videoParams, v, _videoHeight));
        if (!_initialVideoProbeRan) {
          _initialVideoProbeRan = true;
          unawaited(_maybeApplyAndroidDolbyVisionProfile5Fix());
        }
        unawaited(Future<void>.delayed(const Duration(milliseconds: 650), _refreshStartupFormatBadges));
        unawaited(Future<void>.delayed(const Duration(milliseconds: 500), _maybeApplyAutoFrameRate));
        unawaited(Future<void>.delayed(const Duration(milliseconds: 1200), () {
          if (mounted && !_teardown.isDisposed && !_trackPrefApplied) {
            _trackPrefApplied = true;
            unawaited(_restoreTrackPreferences(_tracks));
          }
        }));
      }
    });
    onUi(_player.stream.height, (v) {
      _videoHeight = v;
      if (v != null && v > 0) _syncAndroidAutoPip();
    });
    onUi(_player.stream.videoParams, (v) => _videoParams = v);
    _subs.add(_player.stream.volume.listen((v) {
      if (!_teardown.isDisposed && !_isMedia3Active && _dragMode != FiraDragGestureMode.volume && !_usesAndroidHardwareVolume) {
        _volume = v.clamp(0.0, 200.0); _volumeVN.value = _volume;
      }
    }));

    unawaited(_openMedia(engineSettings));
    _scheduleHideOsd();
    _connectNotifier.setPlayerActive(true);
    _connectTimer = Timer.periodic(const Duration(seconds: 2), (_) => _onConnectTick());
  }

  void _onPositionUpdate(Duration pos) {
    if (_teardown.isDisposed || _switchingKernel || _switchingEpisode || _handingOffToReplacement) return;
    if (!_isMedia3Active && _errorSelfHeal.onPositionTick(position: pos, isPlaying: _playing, isBuffering: _bufferingVN.value, hasVideoFrame: (_videoWidth ?? 0) > 0, playbackSpeed: _speed)) { _playbackErrorVN.value = null; }
    if (_abRepeat.shouldLoop(pos)) {
      final now = DateTime.now();
      if (now.difference(_lastAbSeekAt) >= const Duration(milliseconds: 350)) {
        _lastAbSeekAt = now;
        unawaited(_backendSeek(_abRepeat.pointA!));
      }
    }
    // Keep 60Hz updates when Danmaku is active; otherwise quantize to ~10Hz to eliminate
    // unnecessary desktop OSD rebuilds during normal playback.
    final danmakuActive = _danmakuConfig.enabled && _danmakuItems.isNotEmpty;
    if (!danmakuActive) {
      final now = DateTime.now();
      if (now.difference(_lastPosUiAt) < const Duration(milliseconds: 100) &&
          (pos - _positionVN.value).abs() < const Duration(milliseconds: 450)) {
        return;
      }
      _lastPosUiAt = now;
    }
    _positionVN.value = pos;
    _maybeTriggerScrobble(pos);
    _maybeTriggerAutoCleanWatched(pos);
    _syncPlatformMediaSession();
    _maybeReportDirectLiveProgress();
  }

  Future<void> _openMedia(PlayerEngineSettings initialSettings) async {
    final loadedSettings =
        await ref.read(playerEngineSettingsProvider.notifier).ensureLoaded();
    final engineSettings =
        await PlayerEngineSettings.resolveWithDiskCacheSettings(
          _core,
          loadedSettings,
        );
    _hwdecWatcher.updateRequestedMode(engineSettings.hwdecMode);
    if (!await _ensureCellularStreamingAllowed()) return;
    if (mounted && !_teardown.isDisposed && engineSettings != initialSettings) {
      setState(() => _hydrateLocalPrefsFromEngine(engineSettings));
    }
    final subtitleStyle =
        await ref.read(subtitleStyleConfigProvider.notifier).ensureLoaded();
    final gesturePrefs =
        await ref.read(playerGesturePrefsProvider.notifier).ensureLoaded();
    unawaited(ref.read(playerHotkeyBindingsProvider.notifier).ensureLoaded());
    final appLocale = mounted
        ? Localizations.maybeLocaleOf(context)?.toLanguageTag()
        : null;
    final isOptical = widget.opticalDisc != null ||
        widget.target.uri.toLowerCase().startsWith('bd://') ||
        widget.target.uri.toLowerCase().startsWith('dvd://');
    final discoveredSubs = await DownloadedSubtitleStore.discoverAllForTarget(
      core: _core,
      target: widget.target,
    );
    if (mounted && !_teardown.isDisposed) {
      _downloadedSubs = discoveredSubs.downloaded;
      _sidecarSubs = discoveredSubs.sidecarsAndTarget;
    }
    unawaited(_loadPlaybackStreamInfo());
    if (await _preparePlaybackKernelForOpen(engineSettings, subtitleStyle)) {
      return;
    }
    await openPlayerMediaTarget(
      player: _player,
      target: widget.target,
      engineSettings: engineSettings,
      autoPlay: widget.autoPlay,
      isMounted: () => mounted,
      isDisposed: () => _teardown.isDisposed,
      teardown: _teardown,
      httpHeaders: widget.httpHeaders,
      opticalDisc: widget.opticalDisc,
      bluraySettings: ref.read(blurayMenuSettingsProvider),
      subtitleStyle: subtitleStyle,
      startFromBeginning: widget.startFromBeginning,
      appLocale: appLocale,
      deferExternalSubtitleMount: true,
    );
    if (mounted && !_teardown.isDisposed) {
      unawaited(PlayerGesturePrefs.applyToPlayer(_player, gesturePrefs));
      if (isOptical) unawaited(_attachDiscMenuActiveObserver());
      unawaited(_reapplyLibmpvPlaybackStateAfterOpen(engineSettings));
      unawaited(_startPlatformMediaSession(engineSettings));
      unawaited(_loadSeriesSkipPreferences());
      unawaited(_loadPersistedIntros());
      unawaited(_loadChaptersDelayed());
      unawaited(_onV042MediaOpened(isMedia3: false));
    }
  }

  Future<void> _applyShaderPreset({String? customPath}) =>
      _applyActiveShadersV042(customPath: customPath);

  void _scheduleHideOsd() => _scheduleHideOsdAfter(FiraDurations.osdAutoHide);

  void _scheduleHideOsdAfter(Duration delay) {
    _hideTimer?.cancel();
    _hideTimer = Timer(delay, () {
      if (mounted && _playing && !_pointerOverOsd && _dragMode == FiraDragGestureMode.none &&
          _sliderDragMsVN.value == null && (ModalRoute.of(context)?.isCurrent ?? true)) {
        _osdVisibleVN.value = false;
      }
    });
  }

  void _revealOsd({bool fromHover = false}) {
    if (_locked || _discMenuInteractive) return;
    if (fromHover) {
      final now = DateTime.now();
      if (_osdVisibleVN.value && now.difference(_lastHoverReset) < const Duration(milliseconds: 250)) return;
      _lastHoverReset = now;
    }
    if (!_osdVisibleVN.value) _osdVisibleVN.value = true;
    _scheduleHideOsd();
  }

  void _showTransient(
    FiraTransientFeedback feedback, {
    Duration duration = const Duration(milliseconds: 900),
  }) {
    _feedbackTimer?.cancel();
    _transientFeedbackVN.value = feedback;
    _feedbackTimer = Timer(duration, () {
      if (mounted) _transientFeedbackVN.value = null;
    });
  }

  void _cancelTimersAndSubs() {
    final unobserve = _unobserveDiscMenuActive;
    _unobserveDiscMenuActive = null;
    if (unobserve != null) unawaited(unobserve());
    final unobserveHw = _unobserveHwdecCurrent;
    _unobserveHwdecCurrent = null;
    if (unobserveHw != null) unawaited(unobserveHw());
    for (final t in [_hideTimer, _lockHintTimer, _feedbackTimer, _connectTimer, _telemetryTimer, _autoNextTimer, _badgeHideTimer, _timeHudTimer, _batteryPollTimer]) {
      try { t?.cancel(); } catch (_) {}
    }
    for (final s in _subs) {
      try { unawaited(s.cancel()); } catch (_) {}
    }
    _subs.clear();
  }

  void _stopAndSilenceSync() {
    _cancelTimersAndSubs();
    if (_v042.streamRecorder.isRecording) {
      unawaited(_v042.streamRecorder.stop(_player));
    }
    unawaited(_disposeNativeBackends());
    unawaited(_teardown.stopImmediately());
  }

  Future<void> _exitPlayer() async {
    _stopAndSilenceSync();
    try { unawaited(_fullscreen.restoreIfNeeded()); } catch (_) {}
    if (mounted) {
      final nav = Navigator.of(context);
      if (nav.canPop()) nav.pop();
    }
  }

  Future<void> _handleExit() async {
    if (_locked) {
      _showLockedBackReminder();
      return;
    }
    if (_desktopPlatform.isPipActive) {
      await _desktopPlatform.exitDesktopPip();
      return;
    }
    if (await _fullscreen.handleEscapeKey()) {
      if (!mounted || _teardown.isDisposed) return;
      setState(() {});
      final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
      _showTransient(buildFullscreenFeedback(false, zh: zh));
      return;
    }
    if (mounted && !_shouldAllowImmediateTvExit()) return;
    await _exitPlayer();
  }

  void _update(VoidCallback fn) { if (mounted && !_teardown.isDisposed) setState(fn); }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _handleMobileLifecycleResumed();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelTimersAndSubs();
    _androidPip.isInPipMode.removeListener(_onAndroidPipModeChanged);
    _desktopPlatform.isPipActiveVN.removeListener(_onDesktopPipChanged);
    final desktopSub = _desktopMediaSub;
    _desktopMediaSub = null;
    if (desktopSub != null) unawaited(desktopSub.cancel());
    final handoff = _handingOffToReplacement;
    _disposeV042Session(handoff: handoff);
    unawaited(_disposeNativeBackends());
    unawaited(_teardown.shutdownAndDispose(safeCleanups: [
      () => unawaited(_liveThumbController.dispose()),
      () => unawaited(_platformSession.dispose(handoffToNextPlayer: handoff)),
      () => unawaited(_desktopPlatform.restoreAll(handoffToNextPlayer: handoff)),
      if (!handoff) () => FiraWakelock.setKeepScreenOn(false),
      if (!handoff) () => unawaited(_fullscreen.restoreIfNeeded()),
      if (!handoff) () => unawaited(_restoreMobileSystemUiOnDispose()),
      if (!handoff) () => unawaited(_miniWindow.restoreIfNeeded()),
      if (!handoff) () => unawaited(_androidPip.dispose(disableAutoPip: true)),
      if (!handoff) () => unawaited(_androidBrightness.resetBrightness()),
      if (!handoff) () => _connectNotifier.setPlayerActive(false),
      if (!handoff) () => unawaited(reportPlayerConnectIdle(_core)),
      () => unawaited(_persistProgress(fromDispose: true)),
      () => _lanSyncNotifier.scheduleSyncOnPlaybackExit(),
    ]));
    for (final n in <ChangeNotifier>[
      _positionVN, _durationVN, _bufferVN, _bufferingVN, _osdVisibleVN,
      _playingVN, _volumeVN, _brightnessVN, _sliderDragMsVN, _scrubPreviewPosVN,
      _transientFeedbackVN, _playbackErrorVN, _playbackEndedVN, _telemetryVN, _startupBadgesVN,
      _startupBadgesVisibleVN, _timeHudFlashVN, _batteryStatusVN, _focusNode, _sleepTimer, _syncPlay,
    ]) {
      try { n.dispose(); } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<SubtitleStyleConfig>(subtitleStyleConfigProvider, (_, next) {
      _backendApplySubtitleStyle(next);
    });
    final isTv = context.uiProfile.isTv;
    final adaptive = FiraAdaptiveInfo.of(context);
    if (adaptive.isTabletop != _lastDeviceTabletop) {
      _lastDeviceTabletop = adaptive.isTabletop;
      _tabletopOverride = null;
    }
    final isTabletopActive = _tabletopOverride ?? adaptive.isTabletop;
    final topPad = MediaQuery.paddingOf(context).top;
    final queue = _queue;
    final gesturePrefs = ref.watch(playerGesturePrefsProvider);
    final activeSpeed = _speedBoostActive ? _boostRate : _speed;
    final hasPrev = widget.onPreviousChannel != null || (queue?.hasPrevious ?? false);
    final hasNext = widget.onNextChannel != null || (queue?.hasNext ?? false);
    final proActive = _abRepeat.hasA || !_videoTransform.isIdentity ||
        _audioEnhance.hasFilters || _audioEnhance.clampedGain > 100.5;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) =>
          unawaited(_handlePopScopeBack(didPop, isTv: isTv)),
      child: Focus(
      focusNode: _focusNode, autofocus: true, onKeyEvent: _handleKey,
      child: Scaffold(
        backgroundColor: _usesTransparentNativeSurface ? Colors.transparent : Colors.black,
        body: isTabletopActive && !_discMenuInteractive && !_locked
            ? _buildTabletopView(context, hasPrev: hasPrev, hasNext: hasNext)
            : PlayerCursorAutoHideRegion(
          osdVisibleListenable: _osdVisibleVN, playingListenable: _playingVN,
          desktopPipActiveListenable: _desktopPlatform.isPipActiveVN,
          locked: _locked, discMenuInteractive: _discMenuInteractive,
          isPointerOverOsd: () => _pointerOverOsd,
          pointerOverOsdListenable: _v042.pointerOverOsdVN,
          onHover: (_) { if (!_discMenuInteractive) _revealOsd(fromHover: true); },
          onExit: (_) { _onOsdChromeHoverChanged(false); if (_osdVisibleVN.value) _scheduleHideOsdAfter(const Duration(milliseconds: 250)); },
          child: Stack(
            fit: StackFit.expand,
            children: [
              VideoPlayerGestureLayer(
                locked: _locked, gesturesDisabled: _discMenuInteractive,
                volume: _volume.clamp(0.0, gesturePrefs.swipeVolumeMax.toDouble()), brightness: _brightness,
                volumeVN: _volumeVN, brightnessVN: _brightnessVN,
                speed: _speed, zoomScale: _videoZoom, zoomScaleVN: _v042.zoomVN,
                doubleTapSeekSec: gesturePrefs.doubleTapSeekSec, holdBoostSpeed: gesturePrefs.holdBoostSpeed,
                swipeVolumeMax: gesturePrefs.swipeVolumeMax.toDouble(),
                mouseWheelAction: gesturePrefs.mouseWheelAction, invertMouseWheel: gesturePrefs.invertMouseWheel,
                ctrlWheelZoom: gesturePrefs.ctrlWheelZoom, mouseMiddleClickAction: gesturePrefs.mouseMiddleClickAction,
                positionVN: _positionVN, durationVN: _durationVN,
                onHover: () { if (!_discMenuInteractive) _revealOsd(fromHover: true); },
                onTapToggleOsd: () { _osdVisibleVN.value = !_osdVisibleVN.value; if (_osdVisibleVN.value) _scheduleHideOsd(); },
                onRevealLockHint: _revealLockHint, onSeekRelative: _seekRelative,
                onCumulativeDoubleTapSeek: (step, _) => _seekRelative(step, showCenterFeedback: false),
                onSeekCommit: _commitUserSeek,
                onDoubleTapPlayPause: _handleDoubleTapPlayPause,
                onMouseWheelVolumeDelta: (delta) => _setVolumeLevel(_volume + delta),
                onToggleMute: _toggleMute, onTakeScreenshot: () => unawaited(_captureScreenshot()),
                onSpeedChanged: (s) => _setPlaybackSpeed(s, showFeedback: true),
                onDoubleClickToggleFullscreen: () => unawaited(_toggleFullscreen()),
                onVolumeDragStart: () => unawaited(_syncAndroidHardwareVolumeFromSystem()),
                onZoomChanged: _onPinchZoomChanged, onZoomEnd: _onPinchZoomEnd, onPanDelta: _handlePanViewportDragV042,
                onBrightnessChanged: _onBrightnessGestureChanged,
                onVolumeChanged: (v) => _applyHybridVolumeLevel(v),
                onDragStateChanged: (mode, origin, preview) {
                  _scrubPreviewPosVN.value = preview;
                  if (mode != _dragMode || origin != _seekOrigin) setState(() { _dragMode = mode; _seekOrigin = origin; });
                },
                onSpeedBoostChanged: (active, rate) {
                  setState(() { _speedBoostActive = active; if (active) _boostRate = rate; });
                  unawaited(_backendSetRate(rate));
                },
                child: _buildSharedVideoSurface(),
              ),
              DiscMenuInteractiveLayer(
                active: _discMenuInteractive && !_locked,
                discKind: widget.opticalDisc?.kind ??
                    (widget.target.uri.toLowerCase().startsWith('dvd://')
                        ? OpticalDiscKind.dvd
                        : OpticalDiscKind.bluray),
                isBdj: (widget.opticalDisc?.hasBdjMenu ?? false) ||
                    (widget.blurayMenu?.hasBdjMenu ?? false),
                videoFit: _videoFit.boxFit,
                videoWidth: _videoWidth,
                videoHeight: _videoHeight,
                topPad: topPad,
                onMouseMove: (norm) => unawaited(MpvInteractiveDiscNav.sendMouseMove(_player, norm)),
                onMouseClick: (norm) => unawaited(MpvInteractiveDiscNav.sendMouseClick(_player, norm)),
                onDiscNav: (cmd) => unawaited(MpvInteractiveDiscNav.sendCommand(_player, cmd)),
                onOpenTitleList: _openBlurayMenuSheet,
                onExitInteractive: () => setState(() {
                  _discMenuInteractive = false;
                  _discMenuPinned = false;
                }),
              ),
              DanmakuOverlay(items: _danmakuItems, positionListenable: _positionVN, config: _danmakuConfig, playbackSpeed: activeSpeed),
              ValueListenableBuilder<double>(
                valueListenable: _brightnessVN,
                builder: (_, b, _) => (!_usesNativeBrightness && b < 0.999)
                    ? IgnorePointer(child: ColoredBox(color: Colors.black.withValues(alpha: (1.0 - b).clamp(0.0, 0.85))))
                    : const SizedBox.shrink(),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: _osdVisibleVN,
                builder: (_, showOsd, _) {
                  final osdVisible = showOsd && !_locked && !_discMenuInteractive && !_desktopPlatform.isPipActive;
                  return Column(
                    children: [
                      OsdAnimatedChrome(
                        key: const Key('osd_top_bar_chrome'),
                        visible: osdVisible, hiddenOffset: const Offset(0, -0.22),
                        child: PlayerOsdHoverGuard(onHoverChanged: _onOsdChromeHoverChanged, child: RepaintBoundary(child: ListenableBuilder(
                          listenable: Listenable.merge([_sleepTimer, _syncPlay, _platformSession.afrStatusVN, _desktopPlatform.isPipActiveVN]),
                          builder: (_, _) => VideoPlayerTopBar(
                            target: widget.target, hasChapters: _chapters.isNotEmpty, showStatsHud: _showStatsHud,
                            danmakuEnabled: _danmakuItems.isNotEmpty && _danmakuConfig.enabled, proControlsActive: proActive,
                            showMiniWindowToggle: _desktopPlatform.isPipSupported || _miniWindow.isSupported,
                            isMiniWindow: _desktopPlatform.isPipActive || _miniWindow.isMiniMode,
                            showAlwaysOnTopButton: _v042.alwaysOnTop.isSupported, isAlwaysOnTop: _v042.alwaysOnTop.isPinned,
                            onToggleAlwaysOnTop: () => unawaited(_toggleAlwaysOnTopV042()), onOpenBookmarks: _openBookmarksSheetV042,
                            showAndroidPipButton: _androidPipSupported || _desktopPlatform.isPipSupported,
                            onEnterAndroidPip: _androidPipSupported
                                ? () => unawaited(_enterAndroidPip())
                                : (_desktopPlatform.isPipSupported ? () => unawaited(_toggleDesktopPip()) : null),
                            hasBlurayMenu: widget.blurayMenu != null || widget.opticalDisc != null ||
                                widget.target.uri.toLowerCase().startsWith('bd://') || widget.target.uri.toLowerCase().startsWith('dvd://'),
                            sleepTimerLabel: _sleepTimer.isActive ? _sleepTimer.formattedRemaining : null,
                            syncPlayParticipants: _syncPlay.isConnected ? _syncPlay.participants : 0,
                            afrBadgeLabel: _platformSession.afrStatusVN.value.badgeLabel,
                            canToggleTabletop: adaptive.isTabletop || adaptive.hasHorizontalHinge,
                            isTabletopMode: isTabletopActive,
                            hasRouteSwitcher: widget.routes.isNotEmpty && widget.onResolveRouteEpisode != null,
                            hasQueue: queue != null && queue.items.isNotEmpty,
                            qualityLabel: _qualityPreset == PlayerQualityPreset.original ? null : _qualityPreset.shortLabel,
                            showMobileSystemStatus: _isMobilePlatform && !isTv,
                            orientationLock: _orientationLock,
                            onToggleOrientationLock: (_isMobilePlatform && !isTv) ? () => unawaited(_toggleOrientationLock()) : null,
                            batteryStatusListenable: _androidDevice.isAndroid ? _batteryStatusVN : null,
                            onToggleTabletop: _toggleTabletopMode,
                            onOpenShortcuts: _openShortcutsSheet,
                            onOpenRoutes: widget.routes.isNotEmpty && widget.onResolveRouteEpisode != null ? _openRoutesSheet : null,
                            onOpenQueue: queue != null && queue.items.isNotEmpty ? _openQueueDrawer : null,
                            onOpenQuality: _openQualitySheet,
                            onBack: () => unawaited(_exitPlayer()),
                            onOpenChapters: _openChaptersSheet,
                            onOpenBlurayMenu: _openBlurayMenuSheet,
                            onOpenSleepTimer: () => _openModalWithOsdHold(showPlayerSleepTimerSheet(context, controller: _sleepTimer)),
                            onOpenSyncPlay: () => _openModalWithOsdHold(showSyncPlaySheet(
                              context, controller: _syncPlay, mediaId: widget.target.itemUid, title: widget.target.title, core: _core,
                            )),
                            onOpenDanmaku: _openDanmakuSheet, onCaptureScreenshot: () => unawaited(_captureScreenshot()),
                            onOpenProControls: _openProControlsSheet, onToggleMiniWindow: () => unawaited(_toggleDesktopPip()),
                            onOpenEngineSettings: () => _openUnifiedCinemaDrawer(PlayerDrawerTab.playback),
                            onOpenCast: () => openPlayerCastSheet(context, itemId: widget.target.itemId, positionMs: _positionVN.value.inMilliseconds, directUri: widget.target.uri, directTitle: widget.target.title, directHeaders: widget.httpHeaders, onResumeLocally: (posMs) { unawaited(_backendSeek(Duration(milliseconds: posMs))); unawaited(_backendPlay()); }),
                            onToggleStatsHud: () { _toggleStatsHud(); _scheduleHideOsd(); }, onToggleLock: _toggleScreenLock,
                            onMenuOpened: () => _hideTimer?.cancel(), onMenuClosed: _scheduleHideOsd,
                          ),
                        ))),
                      ),
                      const Spacer(),
                      OsdAnimatedChrome(
                        key: const Key('osd_bottom_bar_chrome'),
                        visible: osdVisible, hiddenOffset: const Offset(0, 0.22),
                        child: PlayerOsdHoverGuard(onHoverChanged: _onOsdChromeHoverChanged, child: RepaintBoundary(child: VideoPlayerBottomBar(
                          timelineListenable: _timelineListenable, positionVN: _positionVN,
                          durationVN: _durationVN, bufferVN: _bufferVN, osdVisibleListenable: _osdVisibleVN,
                          sliderDragMsListenable: _sliderDragMsVN, scrubPreviewPosListenable: _scrubPreviewPosVN,
                          playingListenable: _playingVN, volumeListenable: _volumeVN,
                          playing: _playing, volume: _volume, speed: _speed, speedSteps: _speedSteps,
                          chapters: _chapters, abLoopStart: _abRepeat.pointA, abLoopEnd: _abRepeat.pointB,
                          bookmarks: _v042.bookmarks, onTapBookmark: (bm) => unawaited(_backendSeek(bm.position)),
                          hasPreviousEpisode: hasPrev, hasNextEpisode: hasNext,
                          hasRouteSwitcher: widget.routes.isNotEmpty && widget.onResolveRouteEpisode != null,
                          showQuickSkipOp: shouldShowQuickSkipOpButton(
                            target: widget.target, queue: queue,
                            routes: widget.routes, skipSegments: _skipSegments,
                          ),
                          videoFit: _videoFit,
                          showFullscreenButton: _fullscreen.isSupported,
                          isFullScreen: _fullscreen.isFullScreen,
                          qualityLabel: _qualityPreset == PlayerQualityPreset.original ? null : _qualityPreset.shortLabel,
                          liveSpecStrip: PlayerLiveSpecStrip(
                            telemetryListenable: _telemetryVN, videoWidth: _videoWidth, videoHeight: _videoHeight,
                            videoParams: _videoParams, activeTrack: _activeTrack,
                          ),
                          onRequestTrickplayFrame: _trickplayLoader,
                          onPreviousEpisode: hasPrev ? _zapPrevious : null, onNextEpisode: hasNext ? _zapNext : null,
                          onOpenRoutes: widget.routes.isNotEmpty && widget.onResolveRouteEpisode != null ? _openRoutesSheet : null,
                          onOpenQuality: _openQualitySheet,
                          onOpenChapters: _chapters.isNotEmpty ? _openChaptersSheet : null,
                          onVolumeChanged: _setVolumeLevel,
                          onToggleFitCrop: _toggleFitCrop,
                          onToggleFullscreen: () => unawaited(_toggleFullscreen()),
                          onSliderStart: () => _hideTimer?.cancel(),
                          onSliderChange: (v) => _sliderDragMsVN.value = v,
                          onSliderEnd: (v) {
                            _sliderDragMsVN.value = null;
                            _commitUserSeek(Duration(milliseconds: v.round()), rescheduleOsd: true);
                          },
                          onSeekRelative: _seekRelative,
                          onPlayOrPause: () {
                            if (_togglePlayPauseWithSyncPlay()) _scheduleHideOsd();
                          },
                          onToggleMute: _toggleMute, onSelectSpeed: (v) => _setPlaybackSpeed(v),
                          onOpenAudioTracks: () => _openUnifiedCinemaDrawer(PlayerDrawerTab.audio),
                          onOpenSubtitleTracks: () => _openUnifiedCinemaDrawer(PlayerDrawerTab.subtitles),
                          onOpenUnifiedTracks: () => _openUnifiedCinemaDrawer(PlayerDrawerTab.subtitles),
                          onMenuOpened: () => _hideTimer?.cancel(), onMenuClosed: _scheduleHideOsd,
                        ))),
                      ),
                    ],
                  );
                },
              ),
              ValueListenableBuilder<bool>(
                valueListenable: _desktopPlatform.isPipActiveVN,
                builder: (_, pipActive, _) => pipActive
                    ? DesktopPipOverlay(
                        playingListenable: _playingVN,
                        onPlayOrPause: _handleDoubleTapPlayPause,
                        onExitPip: () => unawaited(_desktopPlatform.exitDesktopPip()),
                        onStartDrag: () => unawaited(_desktopPlatform.startWindowDrag()),
                      )
                    : const SizedBox.shrink(),
              ),
              VideoPlayerAuxOverlays(
                topPad: topPad, target: widget.target, bufferingVN: _bufferingVN,
                positionVN: _positionVN, durationVN: _durationVN, bufferVN: _bufferVN,
                timelineListenable: _timelineListenable, telemetryVN: _telemetryVN,
                afrStatusListenable: _platformSession.afrStatusVN,
                proxyDiagnosticsListenable: _v042.proxyDiagnosticsVN,
                locked: _locked, showLockHint: _showLockHint, showStatsHud: _showStatsHud,
                speedBoostActive: _speedBoostActive, boostSpeed: _boostRate,
                speed: _speed, volume: _volume, brightness: _brightness,
                videoWidth: _videoWidth, videoHeight: _videoHeight, videoParams: _videoParams,
                activeTrack: _activeTrack, skipSegments: _skipSegments, queue: queue,
                autoNextSecondsLeft: _autoNextSecondsLeft, dragMode: _dragMode,
                seekOrigin: _seekOrigin, scrubPreviewPos: _scrubPreviewPosVN.value,
                scrubPreviewPosListenable: _scrubPreviewPosVN,
                volumeListenable: _volumeVN, brightnessListenable: _brightnessVN,
                zoomScale: _videoZoom, zoomScaleListenable: _v042.zoomVN,
                osdVisibleListenable: _osdVisibleVN,
                transientFeedback: null,
                transientFeedbackListenable: _transientFeedbackVN, showOsd: _osdVisibleVN.value,
                autoSkipIntro: _autoSkipIntro || _seriesSkipPref.autoSkip,
                autoAdvanceOnOutro: _seriesSkipPref.autoSkip && _seriesSkipPref.autoNext,
                onMarkIntroHere: _hasOpticalDiscSupport ? null : _markCurrentAsIntro,
                abRepeat: _abRepeat, onClearAbRepeat: _clearAbLoopV042,
                playingListenable: _playingVN, playing: _playing, chapters: _chapters,
                isInPipModeListenable: _androidPip.isInPipMode, isDiscMenuActive: _discMenuInteractive,
                autoNextDismissed: _autoNextDismissed,
                streamInfo: _playbackStreamInfo,
                qualityPreset: _qualityPreset,
                onRequestTrickplayFrame: _trickplayLoader,
                onSkipTo: (pos) => unawaited(_backendSeek(pos)),
                onPlayNextEpisode: queue?.nextIndex != null
                    ? () => unawaited(_playQueuedEpisode(queue!.nextIndex!)) : null,
                onCancelAutoNext: _cancelAutoNext, onToggleStatsHud: _toggleStatsHud,
                onUnlockScreen: _toggleScreenLock,
              ),
              PlayerTimeHudFlashOverlay(
                visibleListenable: _timeHudFlashVN, positionListenable: _positionVN,
                durationListenable: _durationVN, topPad: topPad, speed: activeSpeed, chapters: _chapters,
              ),
              StartupFormatBadgeOverlay(
                visibleListenable: _startupBadgesVisibleVN,
                badgesListenable: _startupBadgesVN,
                topPad: topPad,
              ),
              PlayerEndOverlay(
                visibleListenable: _playbackEndedVN,
                title: widget.target.title,
                onReplay: () => unawaited(_replayFromEndScreen()),
                onExit: () => unawaited(_exitPlayer()),
              ),
              PlayerErrorRecoveryOverlay(
                errorListenable: _playbackErrorVN,
                topPad: topPad,
                onRetry: () => unawaited(_retryPlaybackFromError()),
                onSwitchSwDecode: () => unawaited(_switchToSoftwareDecodeAndReopen()),
                onDismiss: () { _errorSelfHeal.clearError(); _playbackErrorVN.value = null; },
                onExit: () => unawaited(_exitPlayer()),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}
