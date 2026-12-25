// 局域网遥控面板：查看已连接设备的播放状态并发送播放控制命令。

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../settings/settings_card_primitives.dart';
import 'connect_device_badge.dart';
import 'connect_remote_pad_widgets.dart';
import 'connect_remote_page.dart';
import 'connect_runtime.dart';

/// 打开某台已配对 / 已连接设备的遥控面板。
Future<void> showRemoteControlDialog(
  BuildContext context, {
  required FiraConnectDevice device,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => RemoteControlDialog(device: device),
  );
}

class RemoteControlDialog extends ConsumerStatefulWidget {
  const RemoteControlDialog({super.key, required this.device});

  final FiraConnectDevice device;

  @override
  ConsumerState<RemoteControlDialog> createState() =>
      _RemoteControlDialogState();
}

class _RemoteControlDialogState extends ConsumerState<RemoteControlDialog> {
  bool _busy = false;
  bool _pinging = false;
  String? _error;
  int? _seekValue;
  double? _volumeValue;
  double _speed = 1.0;

  @override
  void initState() {
    super.initState();
    unawaited(_ping());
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

  Future<void> _ping() async {
    if (_pinging) return;
    if (mounted) {
      setState(() {
        _pinging = true;
        _error = null;
      });
    }
    try {
      await ref
          .read(connectRuntimeProvider.notifier)
          .pingRemote(widget.device.deviceId);
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _pinging = false);
    }
  }

  Future<void> _control(
    String kind, {
    int? positionMs,
    double? volume,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(firaCoreProvider)
          .connectControl(
            deviceId: widget.device.deviceId,
            kind: kind,
            positionMs: positionMs,
            volume: volume,
          );
      await ref
          .read(connectRuntimeProvider.notifier)
          .pingRemote(widget.device.deviceId);
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _stateLabel(AppLocalizations l10n, String state) {
    return switch (state) {
      'playing' => l10n.connectPlaying,
      'paused' => l10n.connectPaused,
      'buffering' => l10n.connectBuffering,
      _ => l10n.connectIdle,
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final remote = ref.watch(
      connectRuntimeProvider.select(
        (s) => s.remoteStates[widget.device.deviceId],
      ),
    );
    final media = remote?.media;
    final durationMs = remote?.durationMs ?? 0;
    final total = durationMs > 0 ? durationMs : 1;
    final positionMs = (_seekValue ?? remote?.positionMs ?? 0).clamp(0, total);
    final volume = (_volumeValue ?? remote?.volume ?? 1.0).clamp(0.0, 1.0);
    final isPlaying = remote?.isPlaying ?? false;
    final role = inferConnectDeviceRole(widget.device);

    final dialogWidth =
        (MediaQuery.sizeOf(context).width - 64).clamp(240.0, 400.0);

    return AlertDialog(
      title: Row(
        children: [
          SettingsIconBadge(
            icon: connectDeviceRoleIcon(role, platform: widget.device.platform),
            tint: colors.cinemaCyan,
            size: 34,
            iconSize: 18,
          ),
          const SizedBox(width: FiraSpacing.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.connectRemoteControl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        widget.device.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    ConnectDeviceRoleBadge(device: widget.device),
                  ],
                ),
              ],
            ),
          ),
          if (remote != null)
            TechBadge(
              label: _stateLabel(l10n, remote.state),
              tone: isPlaying ? TechBadgeTone.flame : TechBadgeTone.cyan,
            ),
        ],
      ),
      content: SizedBox(
        width: dialogWidth,
        child: remote == null
            ? (_error != null && _error!.trim().isNotEmpty)
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: FiraSpacing.md,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SettingsIconBadge(
                            icon: Icons.wifi_off_rounded,
                            tint: colors.danger,
                            size: 44,
                            iconSize: 22,
                          ),
                          const SizedBox(height: FiraSpacing.md),
                          Text(
                            _error!,
                            key: const Key('connect_remote_error_text'),
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.danger),
                          ),
                          const SizedBox(height: FiraSpacing.md),
                          FilledButton.tonalIcon(
                            key: const Key('connect_remote_retry_btn'),
                            onPressed: _pinging ? null : _ping,
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: Text(l10n.updaterRetry),
                          ),
                        ],
                      ),
                    )
                  : const Padding(
                      padding: EdgeInsets.symmetric(vertical: FiraSpacing.xl),
                      child: Center(child: CircularProgressIndicator()),
                    )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    media?.title ?? l10n.connectIdle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if ((media?.subtitle != null &&
                          media!.subtitle!.isNotEmpty) ||
                      remote.queueLen > 1) ...[
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (media?.subtitle != null &&
                            media!.subtitle!.isNotEmpty)
                          media.subtitle!,
                        if (remote.queueLen > 1)
                          '${remote.queueIndex + 1}/${remote.queueLen}',
                      ].join(' · '),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: FiraSpacing.md),
                  Row(
                    children: [
                      Text(
                        _fmt(positionMs),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Expanded(
                        child: Slider(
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
                                    _control('seek', positionMs: target),
                                  );
                                },
                        ),
                      ),
                      Text(
                        _fmt(durationMs),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.xs),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: l10n.connectRemotePrevious,
                        onPressed: _busy
                            ? null
                            : () => _control('previous'),
                        icon: const Icon(Icons.skip_previous_rounded),
                      ),
                      IconButton(
                        tooltip: l10n.connectRemoteRewind10,
                        onPressed: _busy
                            ? null
                            : () => _control(
                                'seek_backward',
                                positionMs: 10000,
                              ),
                        icon: const Icon(Icons.replay_10_rounded),
                      ),
                      IconButton(
                        iconSize: 44,
                        tooltip: isPlaying
                            ? l10n.connectPause
                            : l10n.connectPlay,
                        onPressed: _busy ? null : () => _control('toggle'),
                        icon: Icon(
                          isPlaying
                              ? Icons.pause_circle_filled_rounded
                              : Icons.play_circle_filled_rounded,
                          color: colors.accent,
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.connectRemoteForward30,
                        onPressed: _busy
                            ? null
                            : () => _control(
                                'seek_forward',
                                positionMs: 30000,
                              ),
                        icon: const Icon(Icons.forward_30_rounded),
                      ),
                      IconButton(
                        tooltip: l10n.connectRemoteNext,
                        onPressed: _busy ? null : () => _control('next'),
                        icon: const Icon(Icons.skip_next_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  Row(
                    children: [
                      IconButton(
                        tooltip: l10n.connectRemoteMute,
                        visualDensity: VisualDensity.compact,
                        onPressed: _busy ? null : () => _control('toggle_mute'),
                        icon: Icon(
                          volume <= 0
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                          size: 18,
                          color: volume <= 0
                              ? colors.danger
                              : colors.onSurfaceVariant,
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: volume.toDouble(),
                          max: 1,
                          onChanged: _busy
                              ? null
                              : (v) => setState(() => _volumeValue = v),
                          onChangeEnd: (v) {
                            setState(() => _volumeValue = null);
                            unawaited(_control('volume', volume: v));
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.xs),
                  Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    children: [
                      ActionChip(
                        avatar: const Icon(Icons.speed_rounded, size: 15),
                        label: Text(formatRemoteSpeed(_speed)),
                        onPressed: _busy
                            ? null
                            : () {
                                final next = nextRemotePlaybackSpeed(_speed);
                                setState(() => _speed = next);
                                unawaited(_control('set_speed', volume: next));
                              },
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.audiotrack_rounded, size: 15),
                        label: Text(l10n.playerAudio),
                        onPressed: _busy
                            ? null
                            : () => _control('cycle_audio'),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.subtitles_rounded, size: 15),
                        label: Text(l10n.connectRemoteSubtitle),
                        onPressed: _busy
                            ? null
                            : () => _control('cycle_subtitle'),
                      ),
                      ActionChip(
                        avatar: const Icon(Icons.fullscreen_rounded, size: 15),
                        label: Text(l10n.connectRemoteFullscreen),
                        onPressed: _busy
                            ? null
                            : () => _control('toggle_fullscreen'),
                      ),
                    ],
                  ),
                  if (_error != null && _error!.trim().isNotEmpty) ...[
                    const SizedBox(height: FiraSpacing.sm),
                    Text(
                      _error!,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: colors.danger),
                    ),
                  ],
                ],
              ),
      ),
      actions: [
        OutlinedButton.icon(
          key: const Key('connect_remote_open_pad_btn'),
          onPressed: () {
            final navigator = Navigator.of(context);
            navigator.pop();
            unawaited(
              navigator.push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => ConnectRemotePage(device: widget.device),
                ),
              ),
            );
          },
          icon: const Icon(Icons.touch_app_rounded, size: 17),
          label: Text(l10n.connectRemoteFullScreenPad),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectClose),
        ),
      ],
    );
  }
}

/// 嵌入在 Fira Connect 互联面板内的快速手机遥控器条：
/// 展示当前已连接设备角色、正在播放标题，提供一键快捷播控与全屏遥控器入口。
class ConnectRemoteEmbeddedPanel extends ConsumerStatefulWidget {
  const ConnectRemoteEmbeddedPanel({
    super.key,
    required this.device,
  });

  final FiraConnectDevice device;

  @override
  ConsumerState<ConnectRemoteEmbeddedPanel> createState() =>
      _ConnectRemoteEmbeddedPanelState();
}

class _ConnectRemoteEmbeddedPanelState
    extends ConsumerState<ConnectRemoteEmbeddedPanel> {
  bool _busy = false;

  Future<void> _send(String kind, {int? positionMs}) async {
    if (_busy) return;
    setState(() => _busy = true);
    unawaited(HapticFeedback.selectionClick());
    try {
      await ref
          .read(connectRuntimeProvider.notifier)
          .sendControl(
            deviceId: widget.device.deviceId,
            kind: kind,
            positionMs: positionMs,
          );
    } catch (_) {
      // Quietly keep the embedded panel responsive; full error details live in ConnectRemotePage.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final remote = ref.watch(
      connectRuntimeProvider.select(
        (s) => s.remoteStates[widget.device.deviceId],
      ),
    );
    final isPlaying = remote?.isPlaying ?? false;
    final role = inferConnectDeviceRole(widget.device);

    return Container(
      key: const Key('connect_embedded_remote_panel'),
      padding: const EdgeInsets.all(FiraSpacing.md),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(FiraRadius.md),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.accent.withValues(alpha: 0.14),
            colors.surfaceElevated,
          ],
        ),
        border: Border.all(
          color: colors.accent.withValues(alpha: 0.35),
          width: 0.9,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SettingsIconBadge(
                icon: connectDeviceRoleIcon(
                  role,
                  platform: widget.device.platform,
                ),
                tint: colors.accent,
                size: 34,
                iconSize: 18,
              ),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.device.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 6),
                        ConnectDeviceRoleBadge(device: widget.device),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      remote?.media?.title != null
                          ? l10n.connectRemoteOnScreen(remote!.media!.title)
                          : l10n.connectRemotePanelSubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              FilledButton.icon(
                key: const Key('connect_hub_open_remote_pad_btn'),
                onPressed: () => openConnectRemotePage(
                  context,
                  device: widget.device,
                ),
                icon: const Icon(Icons.settings_remote_rounded, size: 17),
                label: Text(l10n.connectRemotePhoneRemote),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                key: const Key('connect_embedded_rewind_btn'),
                tooltip: l10n.connectRemoteRewind10,
                onPressed: _busy
                    ? null
                    : () => unawaited(
                        _send('seek_backward', positionMs: 10000),
                      ),
                icon: const Icon(Icons.replay_10_rounded),
              ),
              IconButton(
                key: const Key('connect_embedded_play_pause_btn'),
                tooltip: l10n.connectRemoteQuickPlayPause,
                onPressed: _busy ? null : () => unawaited(_send('toggle')),
                icon: Icon(
                  isPlaying
                      ? Icons.pause_circle_filled_rounded
                      : Icons.play_circle_filled_rounded,
                  size: 34,
                  color: colors.accent,
                ),
              ),
              IconButton(
                key: const Key('connect_embedded_forward_btn'),
                tooltip: l10n.connectRemoteForward30,
                onPressed: _busy
                    ? null
                    : () => unawaited(
                        _send('seek_forward', positionMs: 30000),
                      ),
                icon: const Icon(Icons.forward_30_rounded),
              ),
              IconButton(
                key: const Key('connect_embedded_mute_btn'),
                tooltip: l10n.connectRemoteMute,
                onPressed: _busy
                    ? null
                    : () => unawaited(_send('toggle_mute')),
                icon: const Icon(Icons.volume_off_rounded, size: 20),
              ),
              IconButton(
                key: const Key('connect_embedded_fullscreen_btn'),
                tooltip: l10n.connectRemoteFullscreen,
                onPressed: _busy
                    ? null
                    : () => unawaited(_send('toggle_fullscreen')),
                icon: const Icon(Icons.fullscreen_rounded, size: 22),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
