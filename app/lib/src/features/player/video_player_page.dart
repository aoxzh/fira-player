// Fira Player 沉浸式全屏视频播放器（统一 libmpv + libass + libplacebo via media_kit）。
//
// 支持本机直通路径与 Rust 127.0.0.1 回环 Range 代理流、外挂字幕挂载、倍速调节、
// 键盘快捷键与退出自动保存观影进度。

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

class VideoPlayerPage extends ConsumerStatefulWidget {
  const VideoPlayerPage({super.key, required this.target});

  final FiraPlaybackTarget target;

  @override
  ConsumerState<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends ConsumerState<VideoPlayerPage> {
  late final Player _player;
  late final VideoController _controller;
  final FocusNode _focusNode = FocusNode();

  bool _showOsd = true;
  Timer? _hideTimer;
  double _speed = 1.0;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  Tracks _tracks = const Tracks();
  Track _activeTrack = const Track();

  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    _player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 64 * 1024 * 1024,
        title: 'Fira Player',
      ),
    );
    _controller = VideoController(_player);

    _subs.add(
      _player.stream.position.listen((pos) {
        if (mounted) setState(() => _position = pos);
      }),
    );
    _subs.add(
      _player.stream.duration.listen((dur) {
        if (mounted) setState(() => _duration = dur);
      }),
    );
    _subs.add(
      _player.stream.playing.listen((p) {
        if (mounted) setState(() => _playing = p);
      }),
    );
    _subs.add(
      _player.stream.tracks.listen((t) {
        if (mounted) setState(() => _tracks = t);
      }),
    );
    _subs.add(
      _player.stream.track.listen((t) {
        if (mounted) setState(() => _activeTrack = t);
      }),
    );

    unawaited(_openMedia());
    _scheduleHideOsd();
  }

  Future<void> _openMedia() async {
    final target = widget.target;
    await _player.open(
      Media(
        target.uri,
        start: target.resumePositionMs > 0
            ? Duration(milliseconds: target.resumePositionMs)
            : null,
      ),
    );
    // 自动挂载第一条扫描到的外挂字幕（含中文优先）
    if (target.externalSubtitles.isNotEmpty) {
      final preferred = target.externalSubtitles.firstWhere(
        (s) => (s.language ?? '').startsWith('zh'),
        orElse: () => target.externalSubtitles.first,
      );
      await _player.setSubtitleTrack(
        SubtitleTrack.uri(
          preferred.uri,
          title: preferred.title,
          language: preferred.language,
        ),
      );
    }
  }

  void _scheduleHideOsd() {
    _hideTimer?.cancel();
    _hideTimer = Timer(FiraDurations.osdAutoHide, () {
      if (mounted && _playing) {
        setState(() => _showOsd = false);
      }
    });
  }

  void _revealOsd() {
    setState(() => _showOsd = true);
    _scheduleHideOsd();
  }

  Future<void> _persistProgress() async {
    final posMs = _position.inMilliseconds;
    final durMs = _duration.inMilliseconds > 0
        ? _duration.inMilliseconds
        : widget.target.durationMs;
    if (posMs <= 0) return;
    await ref
        .read(firaCoreProvider)
        .saveWatchProgress(
          itemUid: widget.target.itemUid,
          positionMs: posMs,
          durationMs: durMs,
        );
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      _player.playOrPause();
      _revealOsd();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _player.seek(_position + const Duration(seconds: 10));
      _revealOsd();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      final next = _position - const Duration(seconds: 10);
      _player.seek(next.isNegative ? Duration.zero : next);
      _revealOsd();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_persistProgress());
    unawaited(_player.dispose());
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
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
            onTap: () {
              setState(() => _showOsd = !_showOsd);
              if (_showOsd) _scheduleHideOsd();
            },
            onDoubleTap: () {
              _player.playOrPause();
              _revealOsd();
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                Video(controller: _controller, controls: NoVideoControls),
                // 顶栏与底栏影院 OSD
                AnimatedOpacity(
                  opacity: _showOsd ? 1 : 0,
                  duration: FiraDurations.fast,
                  child: IgnorePointer(
                    ignoring: !_showOsd,
                    child: Column(
                      children: [
                        _buildTopBar(l10n),
                        const Spacer(),
                        _buildBottomBar(l10n, colors),
                      ],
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

  Widget _buildTopBar(AppLocalizations l10n) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        FiraSpacing.lg,
        MediaQuery.paddingOf(context).top + FiraSpacing.sm,
        FiraSpacing.lg,
        FiraSpacing.lg,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xCC000000), Colors.transparent],
        ),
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
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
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
            label: widget.target.viaProxy
                ? l10n.playerProxyBadge
                : l10n.playerDirectBadge,
            tone: widget.target.viaProxy
                ? TechBadgeTone.cyan
                : TechBadgeTone.gold,
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(AppLocalizations l10n, FiraColors colors) {
    final totalMs = _duration.inMilliseconds.clamp(1, 1 << 40);
    final posMs = _position.inMilliseconds.clamp(0, totalMs);
    return Container(
      padding: EdgeInsets.fromLTRB(
        FiraSpacing.lg,
        FiraSpacing.xl,
        FiraSpacing.lg,
        MediaQuery.paddingOf(context).bottom + FiraSpacing.md,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xD8000000), Colors.transparent],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                _fmt(_position),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Expanded(
                child: Slider(
                  value: posMs.toDouble(),
                  max: totalMs.toDouble(),
                  activeColor: colors.accent,
                  inactiveColor: Colors.white24,
                  onChanged: (v) {
                    _player.seek(Duration(milliseconds: v.round()));
                    _scheduleHideOsd();
                  },
                ),
              ),
              Text(
                _fmt(_duration),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          Row(
            children: [
              IconButton(
                onPressed: () {
                  final next = _position - const Duration(seconds: 10);
                  _player.seek(next.isNegative ? Duration.zero : next);
                },
                icon: const Icon(Icons.replay_10_rounded, color: Colors.white),
              ),
              IconButton(
                iconSize: 36,
                onPressed: _player.playOrPause,
                icon: Icon(
                  _playing
                      ? Icons.pause_circle_filled_rounded
                      : Icons.play_circle_filled_rounded,
                  color: colors.accent,
                ),
              ),
              IconButton(
                onPressed: () =>
                    _player.seek(_position + const Duration(seconds: 10)),
                icon: const Icon(Icons.forward_10_rounded, color: Colors.white),
              ),
              const Spacer(),
              // 倍速切换
              PopupMenuButton<double>(
                tooltip: l10n.playerSpeed,
                onSelected: (v) {
                  setState(() => _speed = v);
                  _player.setRate(v);
                },
                itemBuilder: (_) => const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]
                    .map(
                      (s) => PopupMenuItem<double>(
                        value: s,
                        child: Text('${s}x'),
                      ),
                    )
                    .toList(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.sm,
                    vertical: FiraSpacing.xs,
                  ),
                  child: Text(
                    '${_speed}x',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              // 音轨选择
              IconButton(
                tooltip: l10n.playerAudio,
                onPressed: () => _showAudioTracks(l10n),
                icon: const Icon(Icons.audiotrack_rounded, color: Colors.white),
              ),
              // 字幕选择
              IconButton(
                tooltip: l10n.playerSubtitles,
                onPressed: () => _showSubtitleTracks(l10n),
                icon: const Icon(Icons.subtitles_rounded, color: Colors.white),
              ),
            ],
          ),
        ],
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
            ListTile(
              title: Text(
                l10n.playerAudio,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            for (final t in _tracks.audio)
              if (t.id != 'auto' && t.id != 'no')
                ListTile(
                  title: Text(t.title ?? t.language ?? 'Track ${t.id}'),
                  subtitle: t.language != null ? Text(t.language!) : null,
                  trailing: _activeTrack.audio.id == t.id
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () {
                    _player.setAudioTrack(t);
                    Navigator.of(context).pop();
                  },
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
            ListTile(
              title: Text(
                l10n.playerSubtitles,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            ListTile(
              title: Text(l10n.playerNoSubtitles),
              trailing: _activeTrack.subtitle.id == 'no'
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () {
                _player.setSubtitleTrack(SubtitleTrack.no());
                Navigator.of(context).pop();
              },
            ),
            for (final ext in widget.target.externalSubtitles)
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(ext.title),
                subtitle: Text(
                  '${ext.format.toUpperCase()} ${ext.language ?? ""}'.trim(),
                ),
                onTap: () {
                  _player.setSubtitleTrack(
                    SubtitleTrack.uri(
                      ext.uri,
                      title: ext.title,
                      language: ext.language,
                    ),
                  );
                  Navigator.of(context).pop();
                },
              ),
            for (final t in _tracks.subtitle)
              if (t.id != 'auto' && t.id != 'no')
                ListTile(
                  title: Text(t.title ?? t.language ?? 'Subtitle ${t.id}'),
                  subtitle: t.language != null ? Text(t.language!) : null,
                  trailing: _activeTrack.subtitle.id == t.id
                      ? const Icon(Icons.check_rounded)
                      : null,
                  onTap: () {
                    _player.setSubtitleTrack(t);
                    Navigator.of(context).pop();
                  },
                ),
          ],
        ),
      ),
    );
  }

  String _fmt(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 86400 * 10);
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}
