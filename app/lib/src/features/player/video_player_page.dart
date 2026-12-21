// Fira Player 沉浸式全屏视频播放器（统一 libmpv + libass + libplacebo via media_kit）。
//
// 支持本机直通路径与 Rust 127.0.0.1 回环 Range 代理流、外挂字幕挂载、倍速调节、
// 屏幕锁、左亮度/右音量/横滑进度预览/分区双击/长按倍速手势、实时媒体信息 HUD、
// 完整键盘快捷键与退出自动保存观影进度。

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../cast/cast_device_sheet.dart';
import '../cast/connect_runtime.dart';
import 'video_player_hud.dart';

enum _DragGestureMode { none, brightness, volume, seek }

class _TransientFeedback {
  const _TransientFeedback({required this.icon, required this.label, this.subtitle, this.progress, this.accentColor});

  final IconData icon;
  final String label;
  final String? subtitle;
  final double? progress;
  final Color? accentColor;
}

class VideoPlayerPage extends ConsumerStatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.target,
    this.autoPlay = true,
  });

  final FiraPlaybackTarget target;
  final bool autoPlay;

  @override
  ConsumerState<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends ConsumerState<VideoPlayerPage> {
  static const List<double> _speedSteps = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

  late final Player _player;
  late final VideoController _controller;
  final FocusNode _focusNode = FocusNode();

  bool _showOsd = true;
  bool _locked = false;
  bool _showLockHint = false;
  bool _showStatsHud = false;

  Timer? _hideTimer;
  Timer? _lockHintTimer;
  Timer? _feedbackTimer;
  Timer? _connectTimer;
  int _connectTick = 0;

  double _speed = 1.0;
  double _volume = 100.0;
  double _preMuteVolume = 100.0;
  double _brightness = 1.0;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffer = Duration.zero;
  bool _playing = false;
  Tracks _tracks = const Tracks();
  Track _activeTrack = const Track();
  int? _videoWidth;
  int? _videoHeight;
  VideoParams _videoParams = const VideoParams();

  _DragGestureMode _dragMode = _DragGestureMode.none;
  Duration _seekOrigin = Duration.zero;
  Duration? _scrubPreviewPos;
  Offset? _lastTapDownPos;
  bool _speedBoostActive = false;
  double _speedBeforeBoost = 1.0;
  _TransientFeedback? _transientFeedback;

  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    _player = Player(configuration: const PlayerConfiguration(bufferSize: 64 * 1024 * 1024, title: 'Fira Player'));
    _controller = VideoController(_player);

    void on<T>(Stream<T> stream, void Function(T value) apply) {
      _subs.add(stream.listen((v) { if (mounted) setState(() => apply(v)); }));
    }

    on(_player.stream.position, (v) => _position = v);
    on(_player.stream.duration, (v) => _duration = v);
    on(_player.stream.buffer, (v) => _buffer = v);
    on(_player.stream.playing, (v) => _playing = v);
    on(_player.stream.tracks, (v) => _tracks = v);
    on(_player.stream.track, (v) => _activeTrack = v);
    on(_player.stream.width, (v) => _videoWidth = v);
    on(_player.stream.height, (v) => _videoHeight = v);
    on(_player.stream.videoParams, (v) => _videoParams = v);
    on(_player.stream.volume, (v) { if (_dragMode != _DragGestureMode.volume) _volume = v.clamp(0.0, 100.0); });

    unawaited(_openMedia());
    _scheduleHideOsd();
    ref.read(connectRuntimeProvider.notifier).setPlayerActive(true);
    _connectTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _onConnectTick(),
    );
  }

  Future<void> _openMedia() async {
    final target = widget.target;
    await _player.open(Media(
      target.uri,
      start: target.resumePositionMs > 0 ? Duration(milliseconds: target.resumePositionMs) : null,
    ));
    if (target.externalSubtitles.isNotEmpty) {
      final preferred = target.externalSubtitles.firstWhere(
        (s) => (s.language ?? '').startsWith('zh'),
        orElse: () => target.externalSubtitles.first,
      );
      await _player.setSubtitleTrack(
        SubtitleTrack.uri(preferred.uri, title: preferred.title, language: preferred.language),
      );
    }
    if (!widget.autoPlay) {
      await _player.pause();
    }
  }

  void _onConnectTick() {
    _connectTick++;
    if (_connectTick % 2 == 0) {
      unawaited(_reportConnectState());
    }
    unawaited(_pollConnectCommands());
  }

  Future<void> _reportConnectState() async {
    if (!mounted) return;
    final durMs = _duration.inMilliseconds > 0
        ? _duration.inMilliseconds
        : widget.target.durationMs;
    try {
      await ref.read(firaCoreProvider).connectReportState(
        FiraConnectPlaybackReport(
          state: _playing ? 'playing' : 'paused',
          uid: widget.target.itemUid,
          title: widget.target.title,
          subtitle: widget.target.subtitle,
          container: widget.target.container,
          positionMs: _position.inMilliseconds,
          durationMs: durMs,
          volume: (_volume / 100.0).clamp(0.0, 1.0),
          queueIndex: 0,
          queueLen: 1,
          queue: [
            FiraMediaRef(
              uid: widget.target.itemUid,
              title: widget.target.title,
              subtitle: widget.target.subtitle,
              container: widget.target.container,
              durationMs: durMs,
            ),
          ],
        ),
      );
    } catch (_) {}
  }

  Future<void> _reportConnectIdle() async {
    try {
      await ref.read(firaCoreProvider).connectReportState(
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

  Future<void> _pollConnectCommands() async {
    if (!mounted) return;
    try {
      final commands = await ref.read(firaCoreProvider).connectPollCommands();
      for (final cmd in commands) {
        if (!mounted) return;
        await _applyConnectCommand(cmd);
      }
    } catch (_) {}
  }

  Future<void> _applyConnectCommand(FiraLocalCommand cmd) async {
    switch (cmd.kind) {
      case 'play':
        await _player.play();
      case 'pause':
        await _player.pause();
      case 'toggle':
        await _player.playOrPause();
      case 'stop':
        if (mounted) Navigator.of(context).maybePop();
      case 'seek':
        final pos = cmd.positionMs;
        if (pos != null) {
          await _player.seek(Duration(milliseconds: pos.clamp(0, 1 << 40)));
        }
      case 'volume':
        _setVolumeLevel((cmd.volume ?? 0).clamp(0.0, 1.0) * 100.0);
      case 'play_queue':
        if (cmd.targets.isEmpty) return;
        final index = (cmd.start ?? 0).clamp(0, cmd.targets.length - 1);
        final raw = cmd.targets[index];
        final next = FiraPlaybackTarget(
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
        if (mounted) {
          await Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => VideoPlayerPage(
                target: next,
                autoPlay: cmd.play ?? true,
              ),
            ),
          );
        }
    }
  }

  void _scheduleHideOsd() {
    _hideTimer?.cancel();
    _hideTimer = Timer(FiraDurations.osdAutoHide, () {
      if (mounted && _playing && _dragMode == _DragGestureMode.none) setState(() => _showOsd = false);
    });
  }

  void _revealOsd() {
    if (_locked) return;
    setState(() => _showOsd = true);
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
    setState(() {
      _locked = nextLocked;
      if (nextLocked) {
        _showOsd = false;
        _dragMode = _DragGestureMode.none;
        _scrubPreviewPos = null;
      } else {
        _showLockHint = false;
        _showOsd = true;
      }
    });
    if (nextLocked) {
      _revealLockHint();
    } else {
      _scheduleHideOsd();
    }
  }

  void _showTransient(_TransientFeedback feedback) {
    _feedbackTimer?.cancel();
    setState(() => _transientFeedback = feedback);
    _feedbackTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _transientFeedback = null);
    });
  }

  void _seekRelative(Duration delta) {
    final maxPos = _duration > Duration.zero ? _duration : const Duration(hours: 24);
    final raw = _position + delta;
    final clamped = raw.isNegative ? Duration.zero : (raw > maxPos ? maxPos : raw);
    unawaited(_player.seek(clamped));
    _showTransient(_TransientFeedback(
      icon: delta.isNegative ? Icons.replay_10_rounded : Icons.forward_10_rounded,
      label: delta.isNegative ? '${delta.inSeconds}s' : '+${delta.inSeconds}s',
      subtitle: formatPlayerDuration(clamped),
      accentColor: FiraPalette.darkAccent,
    ));
  }

  void _setVolumeLevel(double target) {
    final next = target.clamp(0.0, 100.0);
    setState(() => _volume = next);
    unawaited(_player.setVolume(next));
    _showTransient(_TransientFeedback(
      icon: next <= 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
      label: '${next.round()}%',
      progress: next / 100.0,
      accentColor: FiraPalette.darkCinemaCyan,
    ));
  }

  void _toggleMute() {
    if (_volume > 0) {
      _preMuteVolume = _volume;
      _setVolumeLevel(0);
    } else {
      _setVolumeLevel(_preMuteVolume > 0 ? _preMuteVolume : 100.0);
    }
  }

  void _stepSpeed(int stepDelta) {
    var idx = _speedSteps.indexWhere((s) => (s - _speed).abs() < 0.01);
    if (idx < 0) idx = 2;
    final nextSpeed = _speedSteps[(idx + stepDelta).clamp(0, _speedSteps.length - 1)];
    setState(() => _speed = nextSpeed);
    unawaited(_player.setRate(nextSpeed));
    _showTransient(_TransientFeedback(
      icon: Icons.speed_rounded,
      label: '$nextSpeed×',
      accentColor: FiraPalette.darkFlameGold,
    ));
  }

  void _handleDoubleTap() {
    if (_locked) { _revealLockHint(); return; }
    final width = MediaQuery.sizeOf(context).width;
    final dx = _lastTapDownPos?.dx ?? (width / 2);
    if (dx < width * 0.30) {
      _seekRelative(const Duration(seconds: -10));
    } else if (dx > width * 0.70) {
      _seekRelative(const Duration(seconds: 10));
    } else {
      final willPlay = !_playing;
      unawaited(_player.playOrPause());
      _showTransient(_TransientFeedback(
        icon: willPlay ? Icons.play_arrow_rounded : Icons.pause_rounded,
        label: willPlay ? 'Play' : 'Pause',
        accentColor: FiraPalette.darkAccent,
      ));
      _revealOsd();
    }
  }

  void _handleLongPressStart(LongPressStartDetails _) {
    if (_locked) { _revealLockHint(); return; }
    _speedBeforeBoost = _speed;
    final boost = _speed >= 2.0 ? 3.0 : 2.0;
    setState(() => _speedBoostActive = true);
    unawaited(_player.setRate(boost));
  }

  void _endSpeedBoost() {
    if (!_speedBoostActive) return;
    setState(() => _speedBoostActive = false);
    unawaited(_player.setRate(_speedBeforeBoost));
  }

  void _handleVerticalDragStart(DragStartDetails details) {
    if (_locked) { _revealLockHint(); return; }
    setState(() {
      _dragMode = details.localPosition.dx < MediaQuery.sizeOf(context).width / 2
          ? _DragGestureMode.brightness
          : _DragGestureMode.volume;
    });
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_locked) return;
    final height = MediaQuery.sizeOf(context).height.clamp(240.0, 2000.0);
    final delta = -details.delta.dy / (height * 0.65);
    if (_dragMode == _DragGestureMode.brightness) {
      setState(() => _brightness = (_brightness + delta).clamp(0.15, 1.0));
    } else if (_dragMode == _DragGestureMode.volume) {
      final next = (_volume + delta * 100.0).clamp(0.0, 100.0);
      setState(() => _volume = next);
      unawaited(_player.setVolume(next));
    }
  }

  void _handleHorizontalDragStart(DragStartDetails _) {
    if (_locked) { _revealLockHint(); return; }
    setState(() {
      _dragMode = _DragGestureMode.seek;
      _seekOrigin = _position;
      _scrubPreviewPos = _position;
    });
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    if (_locked || _dragMode != _DragGestureMode.seek) return;
    final width = MediaQuery.sizeOf(context).width.clamp(300.0, 2000.0);
    final deltaMs = (details.delta.dx / width * 120000).round();
    final maxPos = _duration > Duration.zero ? _duration : const Duration(hours: 24);
    final raw = (_scrubPreviewPos ?? _seekOrigin) + Duration(milliseconds: deltaMs);
    setState(() => _scrubPreviewPos = raw.isNegative ? Duration.zero : (raw > maxPos ? maxPos : raw));
  }

  void _handleHorizontalDragEnd(DragEndDetails _) {
    if (_dragMode == _DragGestureMode.seek && _scrubPreviewPos != null) {
      unawaited(_player.seek(_scrubPreviewPos!));
    }
    _resetDrag();
  }

  void _resetDrag() {
    if (_dragMode == _DragGestureMode.none && _scrubPreviewPos == null) return;
    setState(() { _dragMode = _DragGestureMode.none; _scrubPreviewPos = null; });
  }

  Future<void> _persistProgress() async {
    final posMs = _position.inMilliseconds;
    final durMs = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : widget.target.durationMs;
    if (posMs <= 0) return;
    await ref.read(firaCoreProvider).saveWatchProgress(
      itemUid: widget.target.itemUid,
      positionMs: posMs,
      durationMs: durMs,
    );
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.keyI || key == LogicalKeyboardKey.tab) {
      setState(() => _showStatsHud = !_showStatsHud);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyL) { _toggleScreenLock(); return KeyEventResult.handled; }
    if (key == LogicalKeyboardKey.escape) { Navigator.of(context).maybePop(); return KeyEventResult.handled; }
    if (_locked) { _revealLockHint(); return KeyEventResult.handled; }
    switch (key) {
      case LogicalKeyboardKey.space:
        unawaited(_player.playOrPause());
        _revealOsd();
      case LogicalKeyboardKey.arrowRight:
        _seekRelative(const Duration(seconds: 10));
        _revealOsd();
      case LogicalKeyboardKey.arrowLeft:
        _seekRelative(const Duration(seconds: -10));
        _revealOsd();
      case LogicalKeyboardKey.arrowUp:
        _setVolumeLevel(_volume + 5);
      case LogicalKeyboardKey.arrowDown:
        _setVolumeLevel(_volume - 5);
      case LogicalKeyboardKey.keyM:
        _toggleMute();
      case LogicalKeyboardKey.bracketLeft:
        _stepSpeed(-1);
      case LogicalKeyboardKey.bracketRight:
        _stepSpeed(1);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _lockHintTimer?.cancel();
    _feedbackTimer?.cancel();
    _connectTimer?.cancel();
    ref.read(connectRuntimeProvider.notifier).setPlayerActive(false);
    unawaited(_reportConnectIdle());
    for (final s in _subs) { unawaited(s.cancel()); }
    unawaited(_persistProgress());
    unawaited(_player.dispose());
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final topPad = MediaQuery.paddingOf(context).top;
    final boostSpeed = _speedBeforeBoost >= 2.0 ? 3.0 : 2.0;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: MouseRegion(
          onHover: (_) => _revealOsd(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _lastTapDownPos = d.localPosition,
            onDoubleTapDown: (d) => _lastTapDownPos = d.localPosition,
            onTap: () {
              if (_locked) { _revealLockHint(); return; }
              setState(() => _showOsd = !_showOsd);
              if (_showOsd) _scheduleHideOsd();
            },
            onDoubleTap: _handleDoubleTap,
            onLongPressStart: _handleLongPressStart,
            onLongPressEnd: (_) => _endSpeedBoost(),
            onLongPressCancel: _endSpeedBoost,
            onVerticalDragStart: _handleVerticalDragStart,
            onVerticalDragUpdate: _handleVerticalDragUpdate,
            onVerticalDragEnd: (_) => _resetDrag(),
            onVerticalDragCancel: _resetDrag,
            onHorizontalDragStart: _handleHorizontalDragStart,
            onHorizontalDragUpdate: _handleHorizontalDragUpdate,
            onHorizontalDragEnd: _handleHorizontalDragEnd,
            onHorizontalDragCancel: _resetDrag,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Video(controller: _controller, controls: NoVideoControls),
                if (_brightness < 0.999)
                  IgnorePointer(
                    child: ColoredBox(color: Colors.black.withValues(alpha: (1.0 - _brightness).clamp(0.0, 0.85))),
                  ),
                AnimatedOpacity(
                  opacity: (_showOsd && !_locked) ? 1 : 0,
                  duration: FiraDurations.fast,
                  child: IgnorePointer(
                    ignoring: !_showOsd || _locked,
                    child: Column(children: [_buildTopBar(l10n), const Spacer(), _buildBottomBar(l10n, colors)]),
                  ),
                ),
                if (_showStatsHud)
                  Positioned(
                    top: topPad + 68,
                    left: FiraSpacing.lg,
                    child: VideoPlayerStatsHud(
                      viaProxy: widget.target.viaProxy,
                      container: widget.target.container,
                      fileSizeBytes: widget.target.sizeBytes,
                      videoWidth: _videoWidth,
                      videoHeight: _videoHeight,
                      videoParams: _videoParams,
                      activeTrack: _activeTrack,
                      speed: _speedBoostActive ? boostSpeed : _speed,
                      volume: _volume,
                      position: _position,
                      duration: _duration,
                      buffer: _buffer,
                      onClose: () => setState(() => _showStatsHud = false),
                    ),
                  ),
                if (_speedBoostActive)
                  Positioned(
                    top: topPad + FiraSpacing.xl,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: GestureOverlayPill(
                          icon: Icons.bolt_rounded,
                          label: '${boostSpeed.toStringAsFixed(1)}×',
                          accentColor: FiraPalette.darkFlameGold,
                          compact: true,
                        ),
                      ),
                    ),
                  ),
                if (_buildCenterFeedbackPill() case final pill?) IgnorePointer(child: Center(child: pill)),
                if (_locked && _showLockHint)
                  Positioned(
                    left: FiraSpacing.lg,
                    top: 0,
                    bottom: 0,
                    child: Center(child: ScreenUnlockPill(onUnlock: _toggleScreenLock)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget? _buildCenterFeedbackPill() {
    if (_dragMode == _DragGestureMode.brightness) {
      return GestureOverlayPill(
        icon: Icons.wb_sunny_rounded,
        label: '${(_brightness * 100).round()}%',
        progress: _brightness,
        accentColor: FiraPalette.darkFlameGold,
      );
    }
    if (_dragMode == _DragGestureMode.volume) {
      return GestureOverlayPill(
        icon: _volume <= 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
        label: '${_volume.round()}%',
        progress: _volume / 100.0,
        accentColor: FiraPalette.darkCinemaCyan,
      );
    }
    if (_dragMode == _DragGestureMode.seek && _scrubPreviewPos != null) {
      final delta = _scrubPreviewPos! - _seekOrigin;
      return GestureOverlayPill(
        icon: delta.isNegative ? Icons.fast_rewind_rounded : Icons.fast_forward_rounded,
        label: formatPlayerDuration(_scrubPreviewPos!),
        subtitle: formatSignedDuration(delta),
        accentColor: FiraPalette.darkAccent,
      );
    }
    if (_transientFeedback case final fb?) {
      return GestureOverlayPill(
        icon: fb.icon, label: fb.label, subtitle: fb.subtitle,
        progress: fb.progress, accentColor: fb.accentColor,
      );
    }
    return null;
  }

  Widget _buildTopBar(AppLocalizations l10n) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    return Container(
      padding: EdgeInsets.fromLTRB(FiraSpacing.lg, MediaQuery.paddingOf(context).top + FiraSpacing.sm, FiraSpacing.lg, FiraSpacing.lg),
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xCC000000), Colors.transparent]),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: l10n.playerBack,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.target.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                ),
                if (widget.target.subtitle != null)
                  Text(
                    widget.target.subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
              ],
            ),
          ),
          TechBadge(
            label: widget.target.viaProxy ? l10n.playerProxyBadge : l10n.playerDirectBadge,
            tone: widget.target.viaProxy ? TechBadgeTone.cyan : TechBadgeTone.gold,
          ),
          const SizedBox(width: FiraSpacing.xs),
          IconButton(
            tooltip: l10n.castTitle,
            onPressed: _openCastSheet,
            icon: const Icon(Icons.cast_rounded, color: Colors.white),
          ),
          const SizedBox(width: FiraSpacing.xs),
          IconButton(
            tooltip: zh ? '媒体信息 HUD (I / Tab)' : 'Media Stats HUD (I / Tab)',
            onPressed: () { setState(() => _showStatsHud = !_showStatsHud); _scheduleHideOsd(); },
            icon: Icon(Icons.query_stats_rounded, color: _showStatsHud ? FiraPalette.darkCinemaCyan : Colors.white),
          ),
          IconButton(
            tooltip: zh ? '锁定屏幕 (L)' : 'Lock Screen (L)',
            onPressed: _toggleScreenLock,
            icon: const Icon(Icons.lock_outline_rounded, color: Colors.white),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(AppLocalizations l10n, FiraColors colors) {
    final displayPos = _scrubPreviewPos ?? _position;
    final totalMs = _duration.inMilliseconds.clamp(1, 1 << 40);
    final posMs = displayPos.inMilliseconds.clamp(0, totalMs);
    return Container(
      padding: EdgeInsets.fromLTRB(FiraSpacing.lg, FiraSpacing.xl, FiraSpacing.lg, MediaQuery.paddingOf(context).bottom + FiraSpacing.md),
      decoration: const BoxDecoration(
        gradient: LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [Color(0xD8000000), Colors.transparent]),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                formatPlayerDuration(displayPos),
                style: const TextStyle(color: Colors.white, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]),
              ),
              Expanded(
                child: Slider(
                  value: posMs.toDouble(),
                  max: totalMs.toDouble(),
                  activeColor: colors.accent,
                  inactiveColor: Colors.white24,
                  onChanged: (v) { _player.seek(Duration(milliseconds: v.round())); _scheduleHideOsd(); },
                ),
              ),
              Text(
                formatPlayerDuration(_duration),
                style: const TextStyle(color: Colors.white70, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ],
          ),
          Row(
            children: [
              IconButton(onPressed: () => _seekRelative(const Duration(seconds: -10)), icon: const Icon(Icons.replay_10_rounded, color: Colors.white)),
              IconButton(
                iconSize: 36,
                onPressed: _player.playOrPause,
                icon: Icon(_playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_filled_rounded, color: colors.accent),
              ),
              IconButton(onPressed: () => _seekRelative(const Duration(seconds: 10)), icon: const Icon(Icons.forward_10_rounded, color: Colors.white)),
              IconButton(
                onPressed: _toggleMute,
                icon: Icon(_volume <= 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white),
              ),
              const Spacer(),
              PopupMenuButton<double>(
                tooltip: l10n.playerSpeed,
                onSelected: (v) { setState(() => _speed = v); _player.setRate(v); },
                itemBuilder: (_) => _speedSteps.map((s) => PopupMenuItem<double>(value: s, child: Text('${s}x'))).toList(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: FiraSpacing.sm, vertical: FiraSpacing.xs),
                  child: Text('${_speed}x', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                ),
              ),
              IconButton(tooltip: l10n.playerAudio, onPressed: () => _showAudioTracks(l10n), icon: const Icon(Icons.audiotrack_rounded, color: Colors.white)),
              IconButton(tooltip: l10n.playerSubtitles, onPressed: () => _showSubtitleTracks(l10n), icon: const Icon(Icons.subtitles_rounded, color: Colors.white)),
            ],
          ),
        ],
      ),
    );
  }

  void _openCastSheet() {
    if (widget.target.itemId <= 0) {
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(l10n.castFailed)),
      );
      return;
    }
    unawaited(
      showCastDeviceSheet(
        context,
        itemId: widget.target.itemId,
        positionMs: _position.inMilliseconds,
      ),
    );
  }

  void _showAudioTracks(AppLocalizations l10n) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text(l10n.playerAudio, style: const TextStyle(fontWeight: FontWeight.w700))),
            for (final t in _tracks.audio)
              if (t.id != 'auto' && t.id != 'no')
                ListTile(
                  title: Text(t.title ?? t.language ?? 'Track ${t.id}'),
                  subtitle: t.language != null ? Text(t.language!) : null,
                  trailing: _activeTrack.audio.id == t.id ? const Icon(Icons.check_rounded) : null,
                  onTap: () { _player.setAudioTrack(t); Navigator.of(context).pop(); },
                ),
          ],
        ),
      ),
    );
  }

  void _showSubtitleTracks(AppLocalizations l10n) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(title: Text(l10n.playerSubtitles, style: const TextStyle(fontWeight: FontWeight.w700))),
            ListTile(
              title: Text(l10n.playerNoSubtitles),
              trailing: _activeTrack.subtitle.id == 'no' ? const Icon(Icons.check_rounded) : null,
              onTap: () { _player.setSubtitleTrack(SubtitleTrack.no()); Navigator.of(context).pop(); },
            ),
            for (final ext in widget.target.externalSubtitles)
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(ext.title),
                subtitle: Text('${ext.format.toUpperCase()} ${ext.language ?? ""}'.trim()),
                onTap: () {
                  _player.setSubtitleTrack(SubtitleTrack.uri(ext.uri, title: ext.title, language: ext.language));
                  Navigator.of(context).pop();
                },
              ),
            for (final t in _tracks.subtitle)
              if (t.id != 'auto' && t.id != 'no')
                ListTile(
                  title: Text(t.title ?? t.language ?? 'Subtitle ${t.id}'),
                  subtitle: t.language != null ? Text(t.language!) : null,
                  trailing: _activeTrack.subtitle.id == t.id ? const Icon(Icons.check_rounded) : null,
                  onTap: () { _player.setSubtitleTrack(t); Navigator.of(context).pop(); },
                ),
          ],
        ),
      ),
    );
  }
}
