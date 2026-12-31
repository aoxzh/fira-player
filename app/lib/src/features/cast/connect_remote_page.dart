// 沉浸式全屏手机遥控器页面：单手握持控制 PC / 平板 / TV / 手机上的 Fira Player。

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import 'connect_device_badge.dart';
import 'connect_remote_pad_widgets.dart';
import 'connect_runtime.dart';

/// 打开沉浸式全屏手机遥控器页面。
Future<void> openConnectRemotePage(
  BuildContext context, {
  required FiraConnectDevice device,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => ConnectRemotePage(device: device),
    ),
  );
}

class ConnectRemotePage extends ConsumerStatefulWidget {
  const ConnectRemotePage({
    super.key,
    required this.device,
    this.initialMode = RemotePadMode.touchpad,
  });

  final FiraConnectDevice device;
  final RemotePadMode initialMode;

  @override
  ConsumerState<ConnectRemotePage> createState() => _ConnectRemotePageState();
}

class _ConnectRemotePageState extends ConsumerState<ConnectRemotePage> {
  late FiraConnectDevice _activeDevice;
  late RemotePadMode _mode;
  Timer? _pollTimer;
  bool _busy = false;
  bool _pinging = false;
  String? _error;
  String? _lastActionHint;
  int? _seekValue;
  double? _volumeValue;
  double _speed = 1.0;

  @override
  void initState() {
    super.initState();
    _activeDevice = widget.device;
    _mode = widget.initialMode;
    unawaited(_ping());
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_ping(silent: true)),
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  static String _cleanError(Object e) {
    final raw = e.toString();
    return raw.startsWith('Exception: ') ? raw.substring(11) : raw;
  }

  static String _fmt(int ms) {
    final total = (ms / 1000).floor().clamp(0, 86400 * 10);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  Future<void> _ping({bool silent = false}) async {
    if (_pinging) return;
    if (mounted && !silent) {
      setState(() {
        _pinging = true;
        _error = null;
      });
    } else {
      _pinging = true;
    }
    try {
      await ref
          .read(connectRuntimeProvider.notifier)
          .pingRemote(_activeDevice.deviceId);
    } catch (e) {
      if (mounted && !silent) {
        setState(() => _error = _cleanError(e));
      }
    } finally {
      _pinging = false;
      if (mounted && !silent) setState(() {});
    }
  }

  Future<void> _control(
    String kind, {
    int? positionMs,
    double? volume,
    String? hint,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      if (hint != null) _lastActionHint = hint;
    });
    try {
      await ref
          .read(connectRuntimeProvider.notifier)
          .sendControl(
            deviceId: _activeDevice.deviceId,
            kind: kind,
            positionMs: positionMs,
            volume: volume,
          );
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _adjustVolume(double delta, double currentVolume) async {
    final l10n = AppLocalizations.of(context);
    final next = (currentVolume + delta).clamp(0.0, 1.0);
    await _control(
      'volume',
      volume: next,
      hint: l10n.connectRemoteVolumeHint((next * 100).round()),
    );
  }

  Future<void> _cycleSpeed() async {
    final l10n = AppLocalizations.of(context);
    final next = nextRemotePlaybackSpeed(_speed);
    setState(() => _speed = next);
    await _control(
      'set_speed',
      volume: next,
      hint: l10n.connectRemoteSpeedHint(formatRemoteSpeed(next)),
    );
  }

  Future<void> _openKeyboardInput() async {
    final submitted = await showDialog<String>(
      context: context,
      builder: (_) => const _RemoteKeyboardDialog(),
    );
    if (submitted == null || submitted.isEmpty || !mounted) return;
    final l10n = AppLocalizations.of(context);
    await _control(
      'text:$submitted',
      hint: l10n.connectRemoteSentHint(submitted),
    );
  }

  String _stateLabel(AppLocalizations l10n, String state) => switch (state) {
    'playing' => l10n.connectPlaying,
    'paused' => l10n.connectPaused,
    'buffering' => l10n.connectBuffering,
    _ => l10n.connectIdle,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final runtime = ref.watch(connectRuntimeProvider);
    final liveDevice =
        runtime.devices
            .where((d) => d.deviceId == _activeDevice.deviceId)
            .firstOrNull ??
        _activeDevice;
    final switchableDevices = runtime.devices
        .where((d) => d.connected || d.paired)
        .toList();
    final remote = runtime.remoteStates[liveDevice.deviceId];
    final media = remote?.media;
    final durationMs = remote?.durationMs ?? 0;
    final total = durationMs > 0 ? durationMs : 1;
    final positionMs = (_seekValue ?? remote?.positionMs ?? 0).clamp(0, total);
    final volume = (_volumeValue ?? remote?.volume ?? 1.0).clamp(0.0, 1.0);
    final isPlaying = remote?.isPlaying ?? false;
    final role = inferConnectDeviceRole(liveDevice);
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final canPop = Navigator.of(context).canPop();
    final statusSubtitle = remote != null
        ? _stateLabel(l10n, remote.state)
        : (liveDevice.connected ? l10n.connectConnected : l10n.connectPaired);

    return Scaffold(
      key: const Key('connect_remote_page'),
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FiraPageHeader(
              leading: canPop
                  ? IconButton(
                      key: const Key('connect_remote_back_btn'),
                      tooltip: l10n.playerBack,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                    )
                  : null,
              title: liveDevice.name,
              subtitle: statusSubtitle,
              padding: EdgeInsets.fromLTRB(
                gutter,
                FiraSpacing.lg,
                gutter,
                FiraSpacing.sm,
              ),
              actions: [
                if (switchableDevices.length > 1)
                  PopupMenuButton<FiraConnectDevice>(
                    key: const Key('remote_device_switcher_btn'),
                    tooltip: l10n.connectRemoteSwitchDevice,
                    icon: const Icon(Icons.devices_rounded),
                    onSelected: (next) {
                      setState(() {
                        _activeDevice = next;
                        _error = null;
                        _seekValue = null;
                        _volumeValue = null;
                      });
                      unawaited(_ping());
                    },
                    itemBuilder: (_) => [
                      for (final d in switchableDevices)
                        PopupMenuItem<FiraConnectDevice>(
                          value: d,
                          child: Row(
                            children: [
                              Icon(
                                connectDeviceRoleIcon(
                                  inferConnectDeviceRole(d),
                                  platform: d.platform,
                                ),
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: Text(d.name)),
                              if (d.deviceId == liveDevice.deviceId)
                                Icon(
                                  Icons.check_rounded,
                                  size: 16,
                                  color: colors.accent,
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                IconButton(
                  key: const Key('remote_refresh_btn'),
                  tooltip: l10n.connectRefresh,
                  onPressed: _pinging ? null : () => unawaited(_ping()),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      FiraSpacing.lg,
                      FiraSpacing.xs,
                      FiraSpacing.lg,
                      FiraSpacing.xl + MediaQuery.paddingOf(context).bottom,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              connectDeviceRoleIcon(
                                role,
                                platform: liveDevice.platform,
                              ),
                              size: 16,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: FiraSpacing.xs),
                            ConnectDeviceRoleBadge(device: liveDevice),
                            const SizedBox(width: FiraSpacing.sm),
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: liveDevice.connected
                                    ? colors.success
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                statusSubtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        // 1. 正在播放信息条 + 实时进度拖动条
                        _buildNowPlayingCard(
                    context,
                    l10n: l10n,
                    remote: remote,
                    media: media,
                    positionMs: positionMs,
                    durationMs: durationMs,
                    total: total,
                    isPlaying: isPlaying,
                  ),
                  const SizedBox(height: FiraSpacing.md),

                  // 2. 触控板 / 方向盘 一键模式切换
                  _buildModeToggle(context, l10n),
                  const SizedBox(height: FiraSpacing.md),

                  // 3. 主控触控面（手势触控板 or 圆形方向盘）
                  AnimatedSwitcher(
                    duration: FiraDurations.normal,
                    switchInCurve: FiraCurves.standard,
                    switchOutCurve: FiraCurves.exit,
                    child: _mode == RemotePadMode.touchpad
                        ? RemoteTouchpadSurface(
                            key: const ValueKey('mode_touchpad'),
                            isPlaying: isPlaying,
                            enabled: !_busy,
                            onTogglePlay: () => unawaited(
                              _control(
                                'toggle',
                                hint: isPlaying
                                    ? l10n.connectPaused
                                    : l10n.connectPlaying,
                              ),
                            ),
                            onDoubleTapAction: () => unawaited(
                              _control(
                                'toggle_fullscreen',
                                hint: l10n.connectRemoteFullscreen,
                              ),
                            ),
                            onSeekRelativeMs: (deltaMs) => unawaited(
                              _control(
                                deltaMs >= 0 ? 'seek_forward' : 'seek_backward',
                                positionMs: deltaMs.abs(),
                                hint: deltaMs >= 0
                                    ? '+${deltaMs ~/ 1000}s'
                                    : '-${deltaMs.abs() ~/ 1000}s',
                              ),
                            ),
                            onVolumeDelta: (delta) =>
                                unawaited(_adjustVolume(delta, volume)),
                          )
                        : RemoteDpadSurface(
                            key: const ValueKey('mode_dpad'),
                            enabled: !_busy,
                            isPlaying: isPlaying,
                            onDirection: (kind) =>
                                unawaited(_control(kind, hint: kind)),
                          ),
                  ),
                  const SizedBox(height: FiraSpacing.lg),

                  // 4. 影院传输控制栏（上一集 / -10s / 播放暂停 / +30s / 下一集）
                  _buildTransportBar(context, l10n: l10n, isPlaying: isPlaying),
                  const SizedBox(height: FiraSpacing.md),

                  // 5. 音量与静音控制条
                  _buildVolumeBar(context, l10n: l10n, volume: volume),
                  const SizedBox(height: FiraSpacing.md),

                  // 6. 影院快捷功能网格（倍速 / 音轨 / 字幕 / 全屏 / 键盘）
                  RemoteQuickControlsGrid(
                    enabled: !_busy,
                    speed: _speed,
                    onCycleSpeed: () => unawaited(_cycleSpeed()),
                    onCycleAudio: () => unawaited(
                      _control('cycle_audio', hint: l10n.connectRemoteAudioTrack),
                    ),
                    onCycleSubtitle: () => unawaited(
                      _control('cycle_subtitle', hint: l10n.connectRemoteSubtitle),
                    ),
                    onToggleFullscreen: () => unawaited(
                      _control(
                        'toggle_fullscreen',
                        hint: l10n.connectRemoteFullscreen,
                      ),
                    ),
                    onOpenKeyboard: () => unawaited(_openKeyboardInput()),
                  ),

                  // 7. 底部瞬时反馈或错误提示
                  if (_error != null && _error!.trim().isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.md),
                    _buildErrorBanner(context, l10n, _error!),
                  ] else if (_lastActionHint != null) ...[
                    const SizedBox(height: FiraSpacing.md),
                    Center(
                      child: FiraMetaTag(label: _lastActionHint!),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNowPlayingCard(
    BuildContext context, {
    required AppLocalizations l10n,
    required FiraRemoteState? remote,
    required FiraRemoteMediaInfo? media,
    required int positionMs,
    required int durationMs,
    required int total,
    required bool isPlaying,
  }) {
    final colors = context.firaColors;
    return FiraSurfaceCard(
      padding: const EdgeInsets.all(FiraSpacing.md),
      selected: isPlaying,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isPlaying ? Icons.graphic_eq_rounded : Icons.movie_outlined,
                size: 18,
                color: isPlaying ? colors.accent : colors.onSurfaceVariant,
              ),
              const SizedBox(width: FiraSpacing.xs),
              Expanded(
                child: Text(
                  media?.title ?? l10n.connectIdle,
                  key: const Key('remote_now_playing_title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (remote != null)
                FiraMetaTag(
                  label: _stateLabel(l10n, remote.state),
                  tone: isPlaying
                      ? FiraMetaTagTone.accent
                      : FiraMetaTagTone.neutral,
                ),
            ],
          ),
          if ((media?.subtitle != null && media!.subtitle!.isNotEmpty) ||
              (remote != null && remote.queueLen > 1)) ...[
            const SizedBox(height: 2),
            Text(
              [
                if (media?.subtitle != null && media!.subtitle!.isNotEmpty)
                  media.subtitle!,
                if (remote != null && remote.queueLen > 1)
                  '${remote.queueIndex + 1}/${remote.queueLen}',
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.xs),
          Row(
            children: [
              Text(
                _fmt(positionMs),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Expanded(
                child: FiraSlider(
                  sliderKey: const Key('remote_seek_slider'),
                  value: positionMs.toDouble(),
                  max: total.toDouble(),
                  onChanged: media == null || _busy
                      ? null
                      : (v) => setState(() => _seekValue = v.round()),
                  onChangeEnd: media == null || _busy
                      ? null
                      : (v) {
                          final target = v.round();
                          setState(() => _seekValue = null);
                          unawaited(
                            _control(
                              'seek',
                              positionMs: target,
                              hint: l10n.connectRemoteSeekHint(_fmt(target)),
                            ),
                          );
                        },
                ),
              ),
              Text(
                _fmt(durationMs),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildModeToggle(BuildContext context, AppLocalizations l10n) {
    return Center(
      child: SegmentedButton<RemotePadMode>(
        key: const Key('remote_mode_toggle'),
        segments: [
          ButtonSegment<RemotePadMode>(
            value: RemotePadMode.touchpad,
            icon: const Icon(Icons.touch_app_rounded, size: 17),
            label: Text(l10n.connectRemoteTouchpad),
          ),
          ButtonSegment<RemotePadMode>(
            value: RemotePadMode.dpad,
            icon: const Icon(Icons.gamepad_rounded, size: 17),
            label: Text(l10n.connectRemoteDpad),
          ),
        ],
        selected: {_mode},
        onSelectionChanged: (selection) {
          if (selection.isEmpty) return;
          unawaited(HapticFeedback.selectionClick());
          setState(() => _mode = selection.first);
        },
      ),
    );
  }

  Widget _buildTransportBar(
    BuildContext context, {
    required AppLocalizations l10n,
    required bool isPlaying,
  }) {
    final colors = context.firaColors;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          key: const Key('remote_btn_previous'),
          tooltip: l10n.connectRemotePrevEpisode,
          onPressed: _busy
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  unawaited(
                    _control('previous', hint: l10n.connectRemotePrevious),
                  );
                },
          icon: const Icon(Icons.skip_previous_rounded),
        ),
        IconButton(
          key: const Key('remote_btn_seek_back'),
          tooltip: l10n.connectRemoteRewind10,
          iconSize: 28,
          onPressed: _busy
              ? null
              : () {
                  unawaited(HapticFeedback.lightImpact());
                  unawaited(
                    _control(
                      'seek_backward',
                      positionMs: 10000,
                      hint: '-10s',
                    ),
                  );
                },
          icon: const Icon(Icons.replay_10_rounded),
        ),
        Material(
          color: colors.accent,
          shape: const CircleBorder(),
          elevation: 4,
          shadowColor: colors.accent.withValues(alpha: 0.4),
          child: IconButton(
            key: const Key('remote_btn_play_pause'),
            iconSize: 34,
            padding: const EdgeInsets.all(14),
            tooltip: isPlaying ? l10n.connectPause : l10n.connectPlay,
            color: colors.onAccent,
            onPressed: _busy
                ? null
                : () {
                    unawaited(HapticFeedback.lightImpact());
                    unawaited(
                      _control(
                        'toggle',
                        hint: isPlaying
                            ? l10n.connectPaused
                            : l10n.connectPlaying,
                      ),
                    );
                  },
            icon: Icon(
              isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            ),
          ),
        ),
        IconButton(
          key: const Key('remote_btn_seek_forward'),
          tooltip: l10n.connectRemoteForward30,
          iconSize: 28,
          onPressed: _busy
              ? null
              : () {
                  unawaited(HapticFeedback.lightImpact());
                  unawaited(
                    _control(
                      'seek_forward',
                      positionMs: 30000,
                      hint: '+30s',
                    ),
                  );
                },
          icon: const Icon(Icons.forward_30_rounded),
        ),
        IconButton(
          key: const Key('remote_btn_next'),
          tooltip: l10n.connectRemoteNextEpisode,
          onPressed: _busy
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  unawaited(_control('next', hint: l10n.connectRemoteNext));
                },
          icon: const Icon(Icons.skip_next_rounded),
        ),
      ],
    );
  }

  Widget _buildVolumeBar(
    BuildContext context, {
    required AppLocalizations l10n,
    required double volume,
  }) {
    final colors = context.firaColors;
    return FiraSurfaceCard(
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.sm,
        vertical: FiraSpacing.xs,
      ),
      child: Row(
        children: [
          IconButton(
            key: const Key('remote_btn_mute'),
            tooltip: l10n.connectRemoteMute,
            onPressed: _busy
                ? null
                : () {
                    unawaited(HapticFeedback.selectionClick());
                    unawaited(
                      _control('toggle_mute', hint: l10n.connectRemoteMute),
                    );
                  },
            icon: Icon(
              volume <= 0.001
                  ? Icons.volume_off_rounded
                  : Icons.volume_up_rounded,
              size: 20,
              color: volume <= 0.001 ? colors.danger : colors.onSurfaceVariant,
            ),
          ),
          IconButton(
            key: const Key('remote_btn_vol_down'),
            tooltip: l10n.connectRemoteVolDown,
            onPressed: _busy
                ? null
                : () {
                    unawaited(HapticFeedback.selectionClick());
                    unawaited(_adjustVolume(-0.1, volume));
                  },
            icon: const Icon(Icons.remove_rounded, size: 18),
          ),
          Expanded(
            child: FiraSlider(
              sliderKey: const Key('remote_volume_slider'),
              value: volume.toDouble(),
              max: 1.0,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _volumeValue = v),
              onChangeEnd: (v) {
                setState(() => _volumeValue = null);
                unawaited(
                  _control(
                    'volume',
                    volume: v,
                    hint: l10n.connectRemoteVolumeHint((v * 100).round()),
                  ),
                );
              },
            ),
          ),
          IconButton(
            key: const Key('remote_btn_vol_up'),
            tooltip: l10n.connectRemoteVolUp,
            onPressed: _busy
                ? null
                : () {
                    unawaited(HapticFeedback.selectionClick());
                    unawaited(_adjustVolume(0.1, volume));
                  },
            icon: const Icon(Icons.add_rounded, size: 18),
          ),
          SizedBox(
            width: 38,
            child: Text(
              '${(volume * 100).round()}%',
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(
    BuildContext context,
    AppLocalizations l10n,
    String message,
  ) {
    final colors = context.firaColors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(FiraRadius.md),
        border: Border.all(color: colors.danger.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(Icons.wifi_off_rounded, size: 18, color: colors.danger),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(
              message,
              key: const Key('connect_remote_page_error_text'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.danger,
              ),
            ),
          ),
          TextButton(
            key: const Key('connect_remote_page_retry_btn'),
            onPressed: _pinging ? null : () => unawaited(_ping()),
            child: Text(l10n.updaterRetry),
          ),
        ],
      ),
    );
  }
}

class _RemoteKeyboardDialog extends StatefulWidget {
  const _RemoteKeyboardDialog();

  @override
  State<_RemoteKeyboardDialog> createState() => _RemoteKeyboardDialogState();
}

class _RemoteKeyboardDialogState extends State<_RemoteKeyboardDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.connectRemoteKeyboardTitle),
      content: TextField(
        key: const Key('remote_keyboard_input_field'),
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: l10n.connectRemoteKeyboardLabel,
          hintText: l10n.connectRemoteKeyboardHint,
          border: const OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectCancel),
        ),
        FilledButton(
          key: const Key('remote_keyboard_send_btn'),
          onPressed: _submit,
          child: Text(l10n.connectRemoteSend),
        ),
      ],
    );
  }
}
