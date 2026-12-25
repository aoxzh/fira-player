// Fira Player 沉浸式全屏视频播放器（统一 libmpv + FFmpeg + libass + libplacebo）。
// 集成 4K HDR/Anime4K、章节刻度（PLY-09）、OP/ED 跳过（ENR-08）、A-B/旋转/增益 DRC（PLY-06/08）与置顶小窗（PLY-11）。

import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/android_pip.dart';
import '../../platform/wakelock.dart';
import '../../theme/theme.dart';
import '../cast/connect_runtime.dart';
import 'anime4k_shaders.dart';
import 'bluray_menu_overlay.dart';
import 'bluray_runtime.dart';
import 'danmaku_engine.dart';
import 'disc_menu_interactive_layer.dart';
import 'live_thumbnail_preview.dart';
import 'player_engine.dart';
import 'player_features.dart';
import 'player_format_badges.dart';
import 'player_online_subtitle_sheet.dart';
import 'player_pro_controls.dart';
import 'player_session_helpers.dart';
import 'player_settings_sheet.dart';
import 'subtitle_style_sheet.dart';
import 'syncplay_sheet.dart';
import 'video_player_hud.dart';
import 'video_player_osd.dart';

part 'video_player_page_sheets.dart';

class VideoPlayerPage extends ConsumerStatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.target,
    this.autoPlay = true,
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
    this.teardownCoordinator,
    this.androidPipController,
  });

  final FiraPlaybackTarget target;
  final bool autoPlay;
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
  final PlayerTeardownCoordinator? teardownCoordinator;
  final AndroidPipController? androidPipController;

  @override
  ConsumerState<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends ConsumerState<VideoPlayerPage> {
  static const List<double> _speedSteps = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

  late final Player _player;
  late final VideoController _controller;
  late final PlayerTeardownCoordinator _teardown;
  late final FiraCoreService _core;
  late final ConnectRuntimeNotifier _connectNotifier;
  late final LibraryRefreshTickNotifier _refreshTickNotifier;
  late final Listenable _timelineListenable;
  late final DesktopFullscreenController _fullscreen;
  late final LiveThumbnailPreviewController _liveThumbController;
  late final TrickplayFrameLoader _trickplayLoader;
  final FocusNode _focusNode = FocusNode();
  final DesktopMiniWindowController _miniWindow = DesktopMiniWindowController();
  late final AndroidPipController _androidPip;
  final PlayerScrobbleSessionGuard _scrobbleGuard = PlayerScrobbleSessionGuard();
  bool _androidPipSupported = false;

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
  final _telemetryVN = ValueNotifier<FiraLivePlaybackTelemetry>(const FiraLivePlaybackTelemetry());
  final _startupBadgesVN = ValueNotifier<List<FiraMediaFormatBadge>>(const []);
  final _startupBadgesVisibleVN = ValueNotifier<bool>(false);
  bool _locked = false, _showLockHint = false, _showStatsHud = false, _autoSkipIntro = false;
  bool _discMenuInteractive = false, _discFallbackAttempted = false, _startupBadgeShown = false;
  bool _handingOffToReplacement = false;
  Future<void> Function()? _unobserveDiscMenuActive;
  BlurayDiagnosticAlert? _lastBlurayAlert;
  String? _customShaderPath;
  DateTime _lastHoverReset = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastAbSeekAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastPosUiAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _hideTimer, _lockHintTimer, _feedbackTimer, _connectTimer, _telemetryTimer, _autoNextTimer, _badgeHideTimer;
  double _speed = 1.0, _volume = 100.0, _preMuteVolume = 100.0, _brightness = 1.0;
  double _audioDelaySec = 0.0, _subDelaySec = 0.0;
  FiraVideoFit _videoFit = FiraVideoFit.contain;
  FiraShaderPreset _shaderPreset = FiraShaderPreset.off;
  bool _shaderOnlySub4k = true;
  FiraSubtitleStyle _subtitleStyle = const FiraSubtitleStyle();
  PlayerAbRepeatState _abRepeat = const PlayerAbRepeatState();
  PlayerVideoTransform _videoTransform = const PlayerVideoTransform();
  PlayerAudioEnhanceState _audioEnhance = const PlayerAudioEnhanceState();
  List<DanmakuItem> _danmakuItems = const [];
  DanmakuConfig _danmakuConfig = const DanmakuConfig();
  bool _playing = false, _trackPrefApplied = false, _switchingEpisode = false, _autoNextDismissed = false;
  Tracks _tracks = const Tracks();
  Track _activeTrack = const Track();
  int? _videoWidth, _videoHeight, _autoNextSecondsLeft;
  VideoParams _videoParams = const VideoParams();
  List<FiraPlayerChapter> _chapters = const [];
  List<FiraSkipSegment> _skipSegments = const [];
  List<FiraIntroSegment> _persistedIntros = const [];
  FiraDragGestureMode _dragMode = FiraDragGestureMode.none;
  Duration _seekOrigin = Duration.zero;
  bool _speedBoostActive = false;
  double _boostRate = 2.0;
  late final PlayerSleepTimerController _sleepTimer;
  late final SyncPlayController _syncPlay;
  PlayerQualityPreset _qualityPreset = PlayerQualityPreset.original;
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    _core = ref.read(firaCoreProvider);
    _connectNotifier = ref.read(connectRuntimeProvider.notifier);
    _refreshTickNotifier = ref.read(libraryRefreshTickProvider.notifier);
    _fullscreen = widget.fullscreenController ?? DesktopFullscreenController();
    _androidPip = widget.androidPipController ?? AndroidPipController();
    _initAndroidPip();
    _sleepTimer = PlayerSleepTimerController(
      onTriggerPause: () {
        if (_teardown.isDisposed) return;
        unawaited(_player.pause());
        if (mounted) {
          _showTransient(FiraTransientFeedback(
            icon: Icons.bedtime_rounded, label: AppLocalizations.of(context).playerSleepTimerTitle,
            accentColor: FiraPalette.darkFlameGold,
          ));
        }
      },
    );
    _syncPlay = SyncPlayController(
      onRemotePlay: () { if (!_teardown.isDisposed) unawaited(_player.play()); },
      onRemotePause: () { if (!_teardown.isDisposed) unawaited(_player.pause()); },
      onRemoteSeek: (pos) { if (!_teardown.isDisposed) unawaited(_player.seek(pos)); },
    );
    final engineSettings = ref.read(playerEngineSettingsProvider);
    _videoFit = engineSettings.aspectRatio == FiraAspectRatioPreset.fill
        ? FiraVideoFit.fill
        : engineSettings.defaultVideoFit;
    final lowerInitUri = widget.target.uri.toLowerCase();
    _discMenuInteractive =
        (widget.opticalDisc?.interactiveMenu ?? false) ||
        lowerInitUri.startsWith('bd://') ||
        lowerInitUri.startsWith('dvd://');
    if (_discMenuInteractive) {
      // Do not obscure the opening Blu-ray/DVD menu with the normal seekbar OSD.
      _osdVisibleVN.value = false;
    }
    _player = Player(configuration: MpvEngineConfigurator.createPlayerConfiguration(engineSettings));
    _teardown = widget.teardownCoordinator ?? PlayerTeardownCoordinator(MediaKitPlayerControl(_player));
    _controller = VideoController(_player, configuration: MpvEngineConfigurator.createVideoControllerConfiguration(engineSettings));
    _timelineListenable = Listenable.merge([_positionVN, _durationVN, _bufferVN]);
    final platform = _player.platform;
    _liveThumbController = LiveThumbnailPreviewController(
      uri: widget.target.uri,
      httpHeaders: widget.httpHeaders,
      libmpvPath: platform is NativePlayer ? platform.nativeLibraryPath : null,
    );
    final primaryTrickplay = widget.onRequestTrickplayFrame ??
        (widget.target.itemId > 0
            ? createLiveTrickplayLoader(core: _core, itemId: widget.target.itemId)
            : null);
    _trickplayLoader = _liveThumbController.composeWithPrimary(primaryTrickplay);
    unawaited(AppDiagnosticLog.instance.info(
      'Player',
      'Open "${widget.target.title}" (${widget.target.container}, viaProxy=${widget.target.viaProxy})',
    ));

    _subs.add(_player.stream.position.listen(_onPositionUpdate));
    _subs.add(_player.stream.duration.listen((v) {
      if (_teardown.isDisposed) return;
      _durationVN.value = v;
      if (_chapters.isNotEmpty || _persistedIntros.isNotEmpty) {
        _skipSegments = mergeIntroSegments(persisted: _persistedIntros, chapters: _chapters, totalDuration: v);
      }
    }));
    _subs.add(_player.stream.buffer.listen((v) { if (!_teardown.isDisposed) _bufferVN.value = v; }));
    _subs.add(_player.stream.log.listen(_handlePlayerLogForBluray));
    _subs.add(_player.stream.error.listen((e) {
      if (!_teardown.isDisposed && e.trim().isNotEmpty) {
        final msg = e.trim();
        unawaited(AppDiagnosticLog.instance.error('Player', 'libmpv error: $msg'));
        // If native bd://menu or dvd://menu failed before video started and a
        // Rust BDMV fallback stream exists, recover seamlessly instead of black-screening.
        final fallbackUri = widget.opticalDisc?.fallbackPlayableUri;
        if (_discMenuInteractive &&
            !_discFallbackAttempted &&
            fallbackUri != null &&
            fallbackUri.isNotEmpty &&
            (_videoWidth ?? 0) <= 0) {
          _discFallbackAttempted = true;
          unawaited(_fallbackFromNativeDiscMenu(fallbackUri));
          return;
        }
        // 忽略播放正常进行时的非致命属性提示，避免视频已流畅渲染却被报错条遮挡。
        final activelyRendering =
            _playing &&
            _positionVN.value > const Duration(milliseconds: 500) &&
            (_videoWidth ?? 0) > 0;
        if (!activelyRendering) {
          _playbackErrorVN.value = msg;
        }
      }
    }));
    _subs.add(_player.stream.buffering.listen((v) { if (!_teardown.isDisposed) _bufferingVN.value = v; }));
    _subs.add(_player.stream.completed.listen((done) {
      if (done && mounted && !_teardown.isDisposed && !_sleepTimer.handleEpisodeCompleted()) _triggerAutoNextCountdown();
    }));

    void onUi<T>(Stream<T> stream, void Function(T value) apply) =>
        _subs.add(stream.listen((v) { if (mounted && !_teardown.isDisposed) setState(() => apply(v)); }));

    _subs.add(_player.stream.playing.listen((v) {
      if (_teardown.isDisposed) return;
      _playing = v; _playingVN.value = v; FiraWakelock.setKeepScreenOn(v);
      _syncAndroidAutoPip();
    }));
    onUi(_player.stream.tracks, (v) {
      _tracks = v;
      if (!_trackPrefApplied && (v.audio.length > 2 || v.subtitle.length > 2)) {
        _trackPrefApplied = true; unawaited(_restoreTrackPreferences(v));
      }
    });
    onUi(_player.stream.track, (v) => _activeTrack = v);
    onUi(_player.stream.width, (v) {
      _videoWidth = v;
      if (_shaderPreset != FiraShaderPreset.off) unawaited(_applyShaderPreset());
      if (v != null && v > 0) _syncAndroidAutoPip();
      if (v != null && v > 0 && !_startupBadgeShown) {
        _startupBadgeShown = true;
        unawaited(Future<void>.delayed(const Duration(milliseconds: 650), _refreshStartupFormatBadges));
      }
    });
    onUi(_player.stream.height, (v) {
      _videoHeight = v;
      if (v != null && v > 0) _syncAndroidAutoPip();
    });
    onUi(_player.stream.videoParams, (v) => _videoParams = v);
    _subs.add(_player.stream.volume.listen((v) {
      if (!_teardown.isDisposed && _dragMode != FiraDragGestureMode.volume) { _volume = v.clamp(0.0, 200.0); _volumeVN.value = _volume; }
    }));

    unawaited(_openMedia(engineSettings));
    _scheduleHideOsd();
    _connectNotifier.setPlayerActive(true);
    _connectTimer = Timer.periodic(const Duration(seconds: 2), (_) => _onConnectTick());
  }

  void _onPositionUpdate(Duration pos) {
    if (_teardown.isDisposed) return;
    if (_playbackErrorVN.value != null &&
        _playing &&
        pos > const Duration(milliseconds: 500) &&
        (_videoWidth ?? 0) > 0) {
      _playbackErrorVN.value = null;
    }
    if (_abRepeat.shouldLoop(pos)) {
      final now = DateTime.now();
      if (now.difference(_lastAbSeekAt) >= const Duration(milliseconds: 350)) {
        _lastAbSeekAt = now;
        unawaited(_player.seek(_abRepeat.pointA!));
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
  }

  Future<void> _openMedia(PlayerEngineSettings engineSettings) async {
    final isOptical = widget.opticalDisc != null ||
        widget.target.uri.toLowerCase().startsWith('bd://') ||
        widget.target.uri.toLowerCase().startsWith('dvd://');
    await openPlayerMediaTarget(
      player: _player, target: widget.target, engineSettings: engineSettings,
      autoPlay: widget.autoPlay, isMounted: () => mounted,
      isDisposed: () => _teardown.isDisposed, teardown: _teardown,
      httpHeaders: widget.httpHeaders, opticalDisc: widget.opticalDisc,
      bluraySettings: ref.read(blurayMenuSettingsProvider),
    );
    if (mounted && !_teardown.isDisposed) {
      if (isOptical) unawaited(_attachDiscMenuActiveObserver());
      unawaited(_loadPersistedIntros());
      unawaited(_loadChaptersDelayed());
    }
  }

  Future<void> _loadPersistedIntros() async {
    if (widget.target.itemId <= 0 || _teardown.isDisposed) return;
    try {
      final list = await _core.getIntroSegmentsForItem(widget.target.itemId);
      if (!mounted || _teardown.isDisposed || list.isEmpty) return;
      setState(() {
        _persistedIntros = list;
        _skipSegments = mergeIntroSegments(
          persisted: list, chapters: _chapters, totalDuration: _durationVN.value,
        );
      });
    } catch (_) {}
  }

  Future<void> _restoreTrackPreferences(Tracks tracks) async {
    if (_teardown.isDisposed) return;
    final delays = await restorePlayerTrackPref(
      core: _core, player: _player,
      itemUid: widget.target.itemUid, tracks: tracks,
    );
    if (delays != null && mounted && !_teardown.isDisposed && (delays.$1 != 0 || delays.$2 != 0)) {
      setState(() { _audioDelaySec = delays.$1; _subDelaySec = delays.$2; });
    }
  }

  void _saveTrackPreferences() {
    if (_teardown.isDisposed) return;
    persistPlayerTrackPref(
      core: _core, itemUid: widget.target.itemUid,
      activeTrack: _activeTrack, audioDelaySec: _audioDelaySec, subDelaySec: _subDelaySec,
    );
  }

  Future<void> _loadChaptersDelayed() async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted || _teardown.isDisposed) return;
    final list = await MpvEngineConfigurator.queryChapters(_player);
    if (mounted && !_teardown.isDisposed && list.isNotEmpty) {
      setState(() {
        _chapters = list;
        _skipSegments = mergeIntroSegments(
          persisted: _persistedIntros, chapters: list, totalDuration: _durationVN.value,
        );
      });
    }
  }

  Future<void> _applyShaderPreset({String? customPath}) => FiraShaderManager.applyToPlayer(
    _player, preset: _shaderPreset, onlySub4k: _shaderOnlySub4k,
    videoWidth: _videoWidth, videoHeight: _videoHeight, customShaderPath: customPath,
  );

  void _triggerAutoNextCountdown() {
    final queue = widget.queue;
    if (queue == null || !queue.hasNext || _autoNextDismissed || _autoNextTimer != null || _discMenuInteractive || _androidPip.isInPipMode.value) return;
    setState(() => _autoNextSecondsLeft = 8);
    _autoNextTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) { t.cancel(); return; }
      final left = (_autoNextSecondsLeft ?? 1) - 1;
      if (left <= 0) {
        t.cancel(); _autoNextTimer = null;
        unawaited(_playQueuedEpisode(queue.currentIndex + 1));
      } else {
        setState(() => _autoNextSecondsLeft = left);
      }
    });
  }

  void _cancelAutoNext() {
    _autoNextTimer?.cancel(); _autoNextTimer = null;
    setState(() { _autoNextSecondsLeft = null; _autoNextDismissed = true; });
  }

  Future<void> _playQueuedEpisode(int nextIndex) async {
    final queue = widget.queue;
    if (queue == null || _switchingEpisode || _teardown.isDisposed || nextIndex < 0 || nextIndex >= queue.items.length) return;
    _switchingEpisode = true; _autoNextTimer?.cancel();
    try {
      await _persistProgress();
      if (_teardown.isDisposed || !mounted) return;
      FiraPlaybackTarget? target;
      Map<String, String>? nextHeaders = widget.httpHeaders;
      if (widget.onResolveQueueEpisode != null) {
        final resolved = await widget.onResolveQueueEpisode!(nextIndex);
        target = resolved?.$1; nextHeaders = resolved?.$2;
      } else {
        target = await _core.resolvePlayback(queue.items[nextIndex].id);
      }
      if (target == null || !mounted || _teardown.isDisposed) { _switchingEpisode = false; return; }
      _handingOffToReplacement = true;
      _stopAndSilenceSync();
      await Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          target: target!, queue: queue.withIndex(nextIndex), httpHeaders: nextHeaders,
          routes: widget.routes, initialRouteIndex: widget.initialRouteIndex,
          onResolveRouteEpisode: widget.onResolveRouteEpisode,
          onResolveQueueEpisode: widget.onResolveQueueEpisode,
          onRequestTrickplayFrame: widget.onRequestTrickplayFrame,
          onPreviousChannel: widget.onPreviousChannel, onNextChannel: widget.onNextChannel,
          fullscreenController: _fullscreen, androidPipController: _androidPip,
        ),
      ));
    } catch (_) {
      _switchingEpisode = false;
    }
  }

  Future<void> _captureScreenshot() async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final feedback = await capturePlayerScreenshotFeedback(
      player: _player, title: widget.target.title, zh: zh,
    );
    if (feedback != null && mounted) _showTransient(feedback);
  }

  void _markCurrentAsIntro() {
    final seg = createManualIntroSegment(_positionVN.value, _durationVN.value);
    setState(() {
      _skipSegments = [..._skipSegments.where((s) => s.kind != FiraSkipSegmentKind.intro), seg];
    });
    if (widget.target.itemId > 0) {
      unawaited(persistManualIntroSegment(
        core: ref.read(firaCoreProvider), itemId: widget.target.itemId, segment: seg,
      ));
    }
    _showTransient(FiraTransientFeedback(
      icon: Icons.flag_rounded, label: AppLocalizations.of(context).skipIntroButton,
      subtitle: '${formatPlayerDuration(seg.start)}–${formatPlayerDuration(seg.end)}',
      accentColor: FiraPalette.darkFlameGold,
    ));
  }

  Future<void> _toggleMiniWindow() async {
    await _miniWindow.toggleMiniMode();
    if (mounted) setState(() {});
  }

  void _openProControlsSheet() => _openModalWithOsdHold(showPlayerProControlsModal(
    context,
    getAbRepeat: () => _abRepeat, getVideoTransform: () => _videoTransform,
    getAudioEnhance: () => _audioEnhance, getIsMiniWindow: () => _miniWindow.isMiniMode,
    canMiniWindow: _miniWindow.isSupported, getAutoSkipIntro: () => _autoSkipIntro,
    onAutoSkipIntroChanged: (v) => setState(() => _autoSkipIntro = v),
    onSetPointA: () => setState(() => _abRepeat = _abRepeat.setA(_positionVN.value)),
    onSetPointB: () => setState(() => _abRepeat = _abRepeat.setB(_positionVN.value)),
    onClearAb: () => setState(() => _abRepeat = _abRepeat.clear()),
    onTransformChanged: (next) => setState(() => _videoTransform = next),
    onAudioEnhanceChanged: (next) {
      setState(() { _audioEnhance = next; _volume = next.clampedGain; _volumeVN.value = _volume; });
      unawaited(MpvProControls.applyAudioEnhance(
        _player, next, includeLoudnorm: ref.read(playerEngineSettingsProvider).audioLoudnorm,
      ));
    },
    onToggleMiniWindow: () => unawaited(_toggleMiniWindow()),
  ));

  void _toggleStatsHud() {
    final next = !_showStatsHud;
    setState(() => _showStatsHud = next);
    _telemetryTimer?.cancel();
    if (next) {
      unawaited(_refreshTelemetry());
      _telemetryTimer = Timer.periodic(const Duration(milliseconds: 1200), (_) => unawaited(_refreshTelemetry()));
    }
  }

  Future<void> _refreshTelemetry() async {
    if (!mounted || !_showStatsHud) return;
    final snapshot = await MpvEngineConfigurator.queryTelemetry(_player);
    if (mounted && _showStatsHud) _telemetryVN.value = snapshot;
  }

  void _onConnectTick() {
    if (!mounted) return;
    final cs = ref.read(connectRuntimeProvider);
    if (!cs.started || !cs.settings.allowControl || (cs.devices.isEmpty && cs.controllers.isEmpty)) return;
    unawaited(reportPlayerConnectState(
      core: ref.read(firaCoreProvider), target: widget.target, playing: _playing,
      position: _positionVN.value, duration: _durationVN.value,
      volume: _volume.clamp(0.0, 100.0), queue: widget.queue,
    ));
    unawaited(_pollConnectCommands());
  }

  Future<void> _pollConnectCommands() async {
    if (!mounted) return;
    try {
      for (final cmd in await ref.read(firaCoreProvider).connectPollCommands()) {
        if (!mounted) return;
        await applyPlayerConnectCommand(
          cmd: cmd, player: _player,
          onStop: () { if (mounted) Navigator.of(context).maybePop(); },
          onSetVolume: _setVolumeLevel,
          onOpenQueueTarget: (next, autoPlay) async {
            if (!mounted) return;
            _handingOffToReplacement = true;
            _stopAndSilenceSync();
            await Navigator.of(context).pushReplacement(
              MaterialPageRoute<void>(builder: (_) => VideoPlayerPage(
                target: next, autoPlay: autoPlay,
                fullscreenController: _fullscreen, androidPipController: _androidPip,
              )),
            );
          },
        );
      }
    } catch (_) {}
  }

  void _scheduleHideOsd() {
    _hideTimer?.cancel();
    _hideTimer = Timer(FiraDurations.osdAutoHide, () {
      if (mounted && _playing && _dragMode == FiraDragGestureMode.none && _sliderDragMsVN.value == null) {
        _osdVisibleVN.value = false;
      }
    });
  }

  void _revealOsd({bool fromHover = false}) {
    if (_locked) return;
    if (fromHover) {
      final now = DateTime.now();
      if (_osdVisibleVN.value && now.difference(_lastHoverReset) < const Duration(milliseconds: 250)) return;
      _lastHoverReset = now;
    }
    if (!_osdVisibleVN.value) _osdVisibleVN.value = true;
    _scheduleHideOsd();
  }

  void _revealLockHint() {
    _lockHintTimer?.cancel();
    setState(() => _showLockHint = true);
    _lockHintTimer = Timer(FiraDurations.osdAutoHide, () {
      if (mounted) setState(() => _showLockHint = false);
    });
  }

  void _toggleScreenLock() {
    final nextLocked = !_locked;
    if (nextLocked) {
      _osdVisibleVN.value = false;
      _scrubPreviewPosVN.value = null;
    } else {
      _osdVisibleVN.value = true;
    }
    setState(() {
      _locked = nextLocked;
      if (nextLocked) {
        _dragMode = FiraDragGestureMode.none;
      } else {
        _showLockHint = false;
      }
    });
    if (nextLocked) { _revealLockHint(); } else { _scheduleHideOsd(); }
  }

  void _showTransient(FiraTransientFeedback feedback) {
    _feedbackTimer?.cancel();
    _transientFeedbackVN.value = feedback;
    _feedbackTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) _transientFeedbackVN.value = null;
    });
  }

  Future<void> _toggleFullscreen() async {
    if (!_fullscreen.isSupported) { _handleDoubleTapPlayPause(); return; }
    final next = await _fullscreen.toggleFullScreen();
    if (!mounted) return;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    _showTransient(buildFullscreenFeedback(next, zh: zh));
  }

  void _cancelTimersAndSubs() {
    final unobserve = _unobserveDiscMenuActive;
    _unobserveDiscMenuActive = null;
    if (unobserve != null) unawaited(unobserve());
    for (final t in [_hideTimer, _lockHintTimer, _feedbackTimer, _connectTimer, _telemetryTimer, _autoNextTimer, _badgeHideTimer]) {
      try { t?.cancel(); } catch (_) {}
    }
    for (final s in _subs) {
      try { unawaited(s.cancel()); } catch (_) {}
    }
    _subs.clear();
  }

  void _stopAndSilenceSync() {
    _cancelTimersAndSubs();
    unawaited(_teardown.stopImmediately());
  }

  Future<void> _exitPlayer() async {
    _stopAndSilenceSync();
    try { unawaited(_fullscreen.restoreIfNeeded()); } catch (_) {}
    if (mounted) await Navigator.of(context).maybePop();
  }

  Future<void> _handleExit() async {
    if (await _fullscreen.handleEscapeKey()) {
      if (!mounted || _teardown.isDisposed) return;
      final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
      _showTransient(buildFullscreenFeedback(false, zh: zh));
      return;
    }
    await _exitPlayer();
  }

  void _zapPrevious() {
    if (widget.onPreviousChannel != null) { widget.onPreviousChannel!(); return; }
    if (widget.queue?.hasPrevious ?? false) unawaited(_playQueuedEpisode(widget.queue!.currentIndex - 1));
  }

  void _zapNext() {
    if (widget.onNextChannel != null) { widget.onNextChannel!(); return; }
    if (widget.queue?.hasNext ?? false) unawaited(_playQueuedEpisode(widget.queue!.currentIndex + 1));
  }

  void _seekRelative(Duration delta) {
    final dur = _durationVN.value;
    final maxPos = dur > Duration.zero ? dur : const Duration(hours: 24);
    final raw = _positionVN.value + delta;
    final clamped = raw.isNegative ? Duration.zero : (raw > maxPos ? maxPos : raw);
    unawaited(_player.seek(clamped));
    _syncPlay.sendSeek(clamped, playing: _playing);
    _showTransient(buildSeekFeedback(delta, clamped));
  }

  void _setVolumeLevel(double target) {
    final next = target.clamp(0.0, 200.0);
    _volume = next;
    _volumeVN.value = next;
    unawaited(_player.setVolume(next));
    _showTransient(buildVolumeFeedback(next));
  }

  void _toggleMute() => _setVolumeLevel(_volume > 0 ? (_preMuteVolume = _volume) * 0 : (_preMuteVolume > 0 ? _preMuteVolume : 100.0));

  void _stepSpeed(int stepDelta) {
    var idx = _speedSteps.indexWhere((s) => (s - _speed).abs() < 0.01);
    if (idx < 0) idx = 2;
    final nextSpeed = _speedSteps[(idx + stepDelta).clamp(0, _speedSteps.length - 1)];
    setState(() => _speed = nextSpeed);
    unawaited(_player.setRate(nextSpeed));
    _showTransient(buildSpeedFeedback(nextSpeed));
  }

  void _handleDoubleTapPlayPause() {
    final willPlay = !_playing;
    unawaited(_player.playOrPause());
    if (willPlay) { _syncPlay.sendPlay(_positionVN.value); } else { _syncPlay.sendPause(_positionVN.value); }
    _showTransient(buildPlayPauseFeedback(willPlay));
    _revealOsd();
  }

  Future<void> _persistProgress({bool fromDispose = false}) async {
    final posMs = _positionVN.value.inMilliseconds;
    final durMs = _durationVN.value.inMilliseconds > 0
        ? _durationVN.value.inMilliseconds
        : widget.target.durationMs;
    if (posMs <= 0) return;
    _maybeTriggerScrobble(_positionVN.value);
    try {
      await _core.saveWatchProgress(
        itemUid: widget.target.itemUid, positionMs: posMs, durationMs: durMs,
      );
      if (fromDispose) {
        unawaited(Future.microtask(() { try { _refreshTickNotifier.bump(); } catch (_) {} }));
      } else if (mounted && !_teardown.isDisposed) {
        _refreshTickNotifier.bump();
      }
    } catch (_) {}
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) => dispatchPlayerKeyShortcut(
    event,
    locked: _locked,
    onToggleStatsHud: _toggleStatsHud,
    onToggleLock: _toggleScreenLock,
    onExit: () => unawaited(_handleExit()),
    onRevealLockHint: _revealLockHint,
    onPlayOrPause: () { unawaited(_player.playOrPause()); _revealOsd(); },
    onSeekRelative: (d) { _seekRelative(d); _revealOsd(); },
    onVolumeDelta: (d) => _setVolumeLevel(_volume + d),
    onToggleMute: _toggleMute,
    onToggleDanmaku: () => setState(
      () => _danmakuConfig = _danmakuConfig.copyWith(enabled: !_danmakuConfig.enabled),
    ),
    onSkipActiveSegment: () {
      final seg = _skipSegments.where((s) => s.contains(_positionVN.value)).firstOrNull;
      if (seg != null) {
        unawaited(_player.seek(seg.end));
      } else {
        unawaited(_captureScreenshot());
      }
    },
    onNextEpisode: _zapNext,
    onPreviousEpisode: _zapPrevious,
    onPreviousChannel: _zapPrevious,
    onNextChannel: _zapNext,
    onToggleFullscreen: () => unawaited(_toggleFullscreen()),
    onCaptureScreenshot: () => unawaited(_captureScreenshot()),
    onStepSpeed: _stepSpeed,
    onStepFrame: (fwd) => unawaited(MpvEngineConfigurator.stepFrame(_player, forward: fwd)),
    discMenuInteractiveMode: _discMenuInteractive,
    onOpenDiscTopMenu: (widget.opticalDisc != null ||
            widget.target.uri.toLowerCase().startsWith('bd://') ||
            widget.target.uri.toLowerCase().startsWith('dvd://'))
        ? () => unawaited(_openOrToggleInteractiveDiscMenu(popup: false))
        : null,
    onOpenDiscPopupMenu: (widget.opticalDisc != null ||
            widget.target.uri.toLowerCase().startsWith('bd://'))
        ? () => unawaited(_openOrToggleInteractiveDiscMenu(popup: true))
        : null,
    onDiscNavKey: (cmd) => unawaited(MpvInteractiveDiscNav.sendCommand(_player, cmd)),
    onResetSpeed: _resetPlaybackSpeed,
    onSubDelayDelta: _adjustSubDelayBy,
    onCycleAudioTrack: _cycleAudioTrack,
    onCycleSubtitleTrack: _cycleSubtitleTrack,
    onQuickShaderSlot: _applyQuickShaderSlot,
  );

  void _update(VoidCallback fn) { if (mounted && !_teardown.isDisposed) setState(fn); }

  @override
  void dispose() {
    _cancelTimersAndSubs();
    _androidPip.isInPipMode.removeListener(_onAndroidPipModeChanged);
    final handoff = _handingOffToReplacement;
    unawaited(_teardown.shutdownAndDispose(safeCleanups: [
      () => unawaited(_liveThumbController.dispose()),
      if (!handoff) () => FiraWakelock.setKeepScreenOn(false),
      if (!handoff) () => unawaited(_fullscreen.restoreIfNeeded()),
      if (!handoff) () => unawaited(_miniWindow.restoreIfNeeded()),
      if (!handoff) () => unawaited(_androidPip.dispose(disableAutoPip: true)),
      if (!handoff) () => _connectNotifier.setPlayerActive(false),
      if (!handoff) () => unawaited(reportPlayerConnectIdle(_core)),
      () => unawaited(_persistProgress(fromDispose: true)),
    ]));
    for (final n in <ChangeNotifier>[
      _positionVN, _durationVN, _bufferVN, _bufferingVN, _osdVisibleVN,
      _playingVN, _volumeVN, _brightnessVN, _sliderDragMsVN, _scrubPreviewPosVN,
      _transientFeedbackVN, _playbackErrorVN, _telemetryVN, _startupBadgesVN,
      _startupBadgesVisibleVN, _focusNode, _sleepTimer, _syncPlay,
    ]) {
      try { n.dispose(); } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final queue = widget.queue;
    final hasPrev = widget.onPreviousChannel != null || (queue?.hasPrevious ?? false);
    final hasNext = widget.onNextChannel != null || (queue?.hasNext ?? false);
    final proActive = _abRepeat.hasA || !_videoTransform.isIdentity ||
        _audioEnhance.hasFilters || _audioEnhance.clampedGain > 100.5;

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) { if (didPop) _stopAndSilenceSync(); },
      child: Focus(
      focusNode: _focusNode, autofocus: true, onKeyEvent: _handleKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: MouseRegion(
          onHover: (_) { if (!_discMenuInteractive) _revealOsd(fromHover: true); },
          child: Stack(
            fit: StackFit.expand,
            children: [
              VideoPlayerGestureLayer(
                locked: _locked, gesturesDisabled: _discMenuInteractive,
                volume: _volume.clamp(0.0, 100.0), brightness: _brightness,
                volumeVN: _volumeVN, brightnessVN: _brightnessVN,
                speed: _speed, positionVN: _positionVN, durationVN: _durationVN,
                onHover: () { if (!_discMenuInteractive) _revealOsd(fromHover: true); },
                onTapToggleOsd: () { _osdVisibleVN.value = !_osdVisibleVN.value; if (_osdVisibleVN.value) _scheduleHideOsd(); },
                onRevealLockHint: _revealLockHint, onSeekRelative: _seekRelative,
                onSeekCommit: (pos) => unawaited(_player.seek(pos)),
                onDoubleTapPlayPause: _handleDoubleTapPlayPause,
                onMouseWheelVolumeDelta: (delta) => _setVolumeLevel(_volume + delta),
                onDoubleClickToggleFullscreen: () => unawaited(_toggleFullscreen()),
                onBrightnessChanged: (b) { _brightness = b; _brightnessVN.value = b; },
                onVolumeChanged: (v) { _volume = v; _volumeVN.value = v; unawaited(_player.setVolume(v)); },
                onDragStateChanged: (mode, origin, preview) {
                  _scrubPreviewPosVN.value = preview;
                  if (mode != _dragMode || origin != _seekOrigin) setState(() { _dragMode = mode; _seekOrigin = origin; });
                },
                onSpeedBoostChanged: (active, rate) {
                  setState(() { _speedBoostActive = active; if (active) _boostRate = rate; });
                  unawaited(_player.setRate(rate));
                },
                child: RepaintBoundary(
                  child: VideoTransformWrapper(
                    transform: _videoTransform,
                    child: Video(controller: _controller, controls: NoVideoControls, fit: _videoFit.boxFit),
                  ),
                ),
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
                onExitInteractive: () => setState(() => _discMenuInteractive = false),
              ),
              DanmakuOverlay(items: _danmakuItems, positionListenable: _positionVN, config: _danmakuConfig),
              ValueListenableBuilder<double>(
                valueListenable: _brightnessVN,
                builder: (_, b, _) => b < 0.999
                    ? IgnorePointer(child: ColoredBox(color: Colors.black.withValues(alpha: (1.0 - b).clamp(0.0, 0.85))))
                    : const SizedBox.shrink(),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: _osdVisibleVN,
                builder: (_, showOsd, _) {
                  final osdVisible = showOsd && !_locked;
                  return Column(
                    children: [
                      OsdAnimatedChrome(
                        key: const Key('osd_top_bar_chrome'),
                        visible: osdVisible, hiddenOffset: const Offset(0, -0.22),
                        child: RepaintBoundary(child: ListenableBuilder(
                          listenable: Listenable.merge([_sleepTimer, _syncPlay]),
                          builder: (_, _) => VideoPlayerTopBar(
                            target: widget.target, hasChapters: _chapters.isNotEmpty, showStatsHud: _showStatsHud,
                            danmakuEnabled: _danmakuItems.isNotEmpty && _danmakuConfig.enabled, proControlsActive: proActive,
                            showMiniWindowToggle: _miniWindow.isSupported, isMiniWindow: _miniWindow.isMiniMode,
                            showAndroidPipButton: _androidPipSupported,
                            onEnterAndroidPip: _androidPipSupported ? () => unawaited(_enterAndroidPip()) : null,
                            hasBlurayMenu: widget.blurayMenu != null || widget.opticalDisc != null ||
                                widget.target.uri.toLowerCase().startsWith('bd://') || widget.target.uri.toLowerCase().startsWith('dvd://'),
                            sleepTimerLabel: _sleepTimer.isActive ? _sleepTimer.formattedRemaining : null,
                            syncPlayParticipants: _syncPlay.isConnected ? _syncPlay.participants : 0,
                            onBack: () => unawaited(_exitPlayer()),
                            onOpenChapters: () => _openModalWithOsdHold(
                              showPlayerChaptersModal(context, chapters: _chapters, onSeek: (pos) => unawaited(_player.seek(pos))),
                            ),
                            onOpenBlurayMenu: _openBlurayMenuSheet,
                            onOpenSleepTimer: () => _openModalWithOsdHold(showPlayerSleepTimerSheet(context, controller: _sleepTimer)),
                            onOpenSyncPlay: () => _openModalWithOsdHold(showSyncPlaySheet(
                              context, controller: _syncPlay, mediaId: widget.target.itemUid, title: widget.target.title,
                            )),
                            onOpenDanmaku: _openDanmakuSheet, onCaptureScreenshot: () => unawaited(_captureScreenshot()),
                            onOpenProControls: _openProControlsSheet, onToggleMiniWindow: () => unawaited(_toggleMiniWindow()),
                            onOpenEngineSettings: _openEngineSettingsSheet,
                            onOpenCast: () => openPlayerCastSheet(context, itemId: widget.target.itemId, positionMs: _positionVN.value.inMilliseconds),
                            onToggleStatsHud: () { _toggleStatsHud(); _scheduleHideOsd(); }, onToggleLock: _toggleScreenLock,
                          ),
                        )),
                      ),
                      const Spacer(),
                      OsdAnimatedChrome(
                        key: const Key('osd_bottom_bar_chrome'),
                        visible: osdVisible, hiddenOffset: const Offset(0, 0.22),
                        child: RepaintBoundary(child: VideoPlayerBottomBar(
                          timelineListenable: _timelineListenable, positionVN: _positionVN,
                          durationVN: _durationVN, bufferVN: _bufferVN, osdVisibleListenable: _osdVisibleVN,
                          sliderDragMsListenable: _sliderDragMsVN, scrubPreviewPosListenable: _scrubPreviewPosVN,
                          playingListenable: _playingVN, volumeListenable: _volumeVN,
                          playing: _playing, volume: _volume, speed: _speed, speedSteps: _speedSteps,
                          chapters: _chapters, hasPreviousEpisode: hasPrev, hasNextEpisode: hasNext,
                          hasRouteSwitcher: widget.routes.isNotEmpty && widget.onResolveRouteEpisode != null,
                          qualityLabel: _qualityPreset == PlayerQualityPreset.original ? null : _qualityPreset.shortLabel,
                          liveSpecStrip: PlayerLiveSpecStrip(
                            telemetryListenable: _telemetryVN, videoWidth: _videoWidth, videoHeight: _videoHeight,
                            videoParams: _videoParams, activeTrack: _activeTrack,
                          ),
                          onRequestTrickplayFrame: _trickplayLoader,
                          onPreviousEpisode: hasPrev ? _zapPrevious : null, onNextEpisode: hasNext ? _zapNext : null,
                          onOpenRoutes: widget.routes.isNotEmpty && widget.onResolveRouteEpisode != null ? _openRoutesSheet : null,
                          onOpenQuality: _openQualitySheet, onSliderStart: () => _hideTimer?.cancel(),
                          onSliderChange: (v) => _sliderDragMsVN.value = v,
                          onSliderEnd: (v) {
                            _sliderDragMsVN.value = null;
                            final targetPos = Duration(milliseconds: v.round());
                            unawaited(_player.seek(targetPos)); _syncPlay.sendSeek(targetPos, playing: _playing); _scheduleHideOsd();
                          },
                          onSeekRelative: _seekRelative,
                          onPlayOrPause: () {
                            final willPlay = !_playing;
                            unawaited(_player.playOrPause());
                            if (willPlay) { _syncPlay.sendPlay(_positionVN.value); } else { _syncPlay.sendPause(_positionVN.value); }
                          },
                          onToggleMute: _toggleMute, onSelectSpeed: (v) { setState(() => _speed = v); _player.setRate(v); },
                          onOpenAudioTracks: _openAudioTracksModal, onOpenSubtitleTracks: _openSubtitleTracksModal,
                        )),
                      ),
                    ],
                  );
                },
              ),
              VideoPlayerAuxOverlays(
                topPad: topPad, target: widget.target, bufferingVN: _bufferingVN,
                positionVN: _positionVN, durationVN: _durationVN, bufferVN: _bufferVN,
                timelineListenable: _timelineListenable, telemetryVN: _telemetryVN,
                locked: _locked, showLockHint: _showLockHint, showStatsHud: _showStatsHud,
                speedBoostActive: _speedBoostActive, boostSpeed: _boostRate,
                speed: _speed, volume: _volume, brightness: _brightness,
                videoWidth: _videoWidth, videoHeight: _videoHeight, videoParams: _videoParams,
                activeTrack: _activeTrack, skipSegments: _skipSegments, queue: queue,
                autoNextSecondsLeft: _autoNextSecondsLeft, dragMode: _dragMode,
                seekOrigin: _seekOrigin, scrubPreviewPos: _scrubPreviewPosVN.value,
                scrubPreviewPosListenable: _scrubPreviewPosVN,
                volumeListenable: _volumeVN, brightnessListenable: _brightnessVN,
                osdVisibleListenable: _osdVisibleVN,
                transientFeedback: null,
                transientFeedbackListenable: _transientFeedbackVN, showOsd: _osdVisibleVN.value,
                autoSkipIntro: _autoSkipIntro, onMarkIntroHere: _markCurrentAsIntro,
                abRepeat: _abRepeat, onClearAbRepeat: () => setState(() => _abRepeat = _abRepeat.clear()),
                playingListenable: _playingVN, playing: _playing, chapters: _chapters,
                isInPipModeListenable: _androidPip.isInPipMode, isDiscMenuActive: _discMenuInteractive,
                autoNextDismissed: _autoNextDismissed,
                onSkipTo: (pos) => unawaited(_player.seek(pos)),
                onPlayNextEpisode: queue?.hasNext ?? false
                    ? () => unawaited(_playQueuedEpisode(queue!.currentIndex + 1)) : null,
                onCancelAutoNext: _cancelAutoNext, onToggleStatsHud: _toggleStatsHud,
                onUnlockScreen: _toggleScreenLock,
              ),
              StartupFormatBadgeOverlay(
                visibleListenable: _startupBadgesVisibleVN,
                badgesListenable: _startupBadgesVN,
                topPad: topPad,
              ),
              _PlaybackErrorBanner(
                errorListenable: _playbackErrorVN,
                topPad: topPad,
                onDismiss: () => _playbackErrorVN.value = null,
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
