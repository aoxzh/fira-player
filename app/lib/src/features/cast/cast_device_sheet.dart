// 投屏设备面板：发现局域网 Chromecast / DLNA 设备并控制投放播放。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import '../settings/settings_card_primitives.dart';
import 'connect_device_badge.dart';
import 'connect_remote_page.dart';
import 'connect_remote_panel.dart';
import 'connect_runtime.dart';

/// 打开投屏设备面板。
Future<void> showCastDeviceSheet(
  BuildContext context, {
  required int itemId,
  int positionMs = 0,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => CastDeviceSheet(itemId: itemId, positionMs: positionMs),
  );
}

class CastDeviceSheet extends ConsumerStatefulWidget {
  const CastDeviceSheet({
    super.key,
    required this.itemId,
    this.positionMs = 0,
  });

  final int itemId;
  final int positionMs;

  @override
  ConsumerState<CastDeviceSheet> createState() => _CastDeviceSheetState();
}

class _CastDeviceSheetState extends ConsumerState<CastDeviceSheet> {
  List<FiraCastDevice> _devices = const [];
  FiraCastPlaybackState? _status;
  bool _loading = true;
  bool _busy = false;
  String? _busyDeviceId;
  String? _busyFiraId;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  static String _cleanError(Object e) {
    final raw = e.toString();
    return raw.startsWith('Exception: ') ? raw.substring(11) : raw;
  }

  static String _fmt(num ms) {
    final value = ms.toInt();
    final total = (value / 1000).floor().clamp(0, 86400 * 10);
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  FiraCastPlaybackState _copyStatus({
    bool? isPlaying,
    int? positionMs,
    double? volume,
  }) {
    final s = _status!;
    return FiraCastPlaybackState(
      deviceId: s.deviceId,
      deviceName: s.deviceName,
      kind: s.kind,
      isPlaying: isPlaying ?? s.isPlaying,
      positionMs: positionMs ?? s.positionMs,
      durationMs: s.durationMs,
      volume: volume ?? s.volume,
      itemId: s.itemId,
      itemUid: s.itemUid,
      title: s.title,
      subtitle: s.subtitle,
    );
  }

  Future<void> _refresh() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final core = ref.read(firaCoreProvider);
      final results = await Future.wait<Object?>([
        core.castDiscover(),
        core.castStatus(),
      ]);
      if (!mounted) return;
      setState(() {
        _devices = results[0] as List<FiraCastDevice>;
        _status = results[1] as FiraCastPlaybackState?;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _cleanError(e);
      });
    }
  }

  Future<void> _playOnFira(FiraConnectDevice device) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyFiraId = device.deviceId;
      _error = null;
    });
    try {
      await ref
          .read(firaCoreProvider)
          .connectPlayOn(
            deviceId: device.deviceId,
            itemIds: [widget.itemId],
            start: 0,
            positionMs: widget.positionMs,
            play: true,
          );
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('${l10n.castPlayingOnFira} ${device.name}'),
        ),
      );
      await ref.read(connectRuntimeProvider.notifier).refresh();
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyFiraId = null;
        });
      }
    }
  }

  Future<void> _cast(FiraCastDevice device) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyDeviceId = device.id;
      _error = null;
    });
    try {
      final state = await ref
          .read(firaCoreProvider)
          .castPlay(
            device: device,
            itemId: widget.itemId,
            positionMs: widget.positionMs,
          );
      if (!mounted) return;
      setState(() => _status = state);
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('${l10n.castNowPlaying} ${device.name}'),
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyDeviceId = null;
        });
      }
    }
  }

  Future<void> _togglePlay() async {
    final s = _status;
    if (s == null || _busy) return;
    setState(() => _busy = true);
    try {
      final core = ref.read(firaCoreProvider);
      if (s.isPlaying) {
        await core.castPause();
      } else {
        await core.castResume();
      }
      if (mounted) {
        setState(() => _status = _copyStatus(isPlaying: !s.isPlaying));
      }
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _seekMs(int ms) async {
    try {
      await ref.read(firaCoreProvider).castSeek(ms);
      if (mounted) setState(() => _status = _copyStatus(positionMs: ms));
    } catch (_) {}
  }

  Future<void> _setVolume(double volume) async {
    final v = volume.clamp(0.0, 1.0);
    try {
      await ref.read(firaCoreProvider).castSetVolume(v);
      if (mounted) setState(() => _status = _copyStatus(volume: v));
    } catch (_) {}
  }

  Future<void> _stop() async {
    try {
      await ref.read(firaCoreProvider).castStop();
      if (mounted) setState(() => _status = null);
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final status = _status;
    final firaDevices = ref
        .watch(connectRuntimeProvider.select((s) => s.devices))
        .where((d) => d.paired || d.connected)
        .toList();
    final maxBottom = MediaQuery.paddingOf(context).bottom;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            FiraSpacing.lg,
            0,
            FiraSpacing.lg,
            maxBottom + FiraSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SettingsIconBadge(
                    icon: Icons.cast_connected_rounded,
                    tint: colors.cinemaCyan,
                    size: 36,
                    iconSize: 18,
                  ),
                  const SizedBox(width: FiraSpacing.md),
                  Expanded(
                    child: Text(
                      l10n.castTitle,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (_devices.isNotEmpty) ...[
                    TechBadge(
                      label: '${_devices.length}',
                      tone: TechBadgeTone.cyan,
                    ),
                    const SizedBox(width: FiraSpacing.xs),
                  ],
                  IconButton(
                    tooltip: l10n.castRefresh,
                    onPressed: _loading ? null : _refresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              if (status != null) _buildActiveCard(context, l10n, status),
              if (_error != null && _error!.trim().isNotEmpty) ...[
                const SizedBox(height: FiraSpacing.sm),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                    vertical: FiraSpacing.sm,
                  ),
                  decoration: BoxDecoration(
                    color: colors.danger.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(FiraRadius.sm),
                    border: Border.all(
                      color: colors.danger.withValues(alpha: 0.35),
                      width: 0.75,
                    ),
                  ),
                  child: Text(
                    _error!,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: colors.danger),
                  ),
                ),
              ],
              const SizedBox(height: FiraSpacing.sm),
              if (firaDevices.isNotEmpty) ...[
                SettingsSubLabel(l10n.castFiraDevices),
                SettingsGroupContainer(
                  children: [
                    for (final d in firaDevices)
                      SettingsInteractiveRow(
                        icon: connectDeviceRoleIcon(
                          inferConnectDeviceRole(d),
                          platform: d.platform,
                        ),
                        tint: colors.flameGold,
                        title: d.name,
                        subtitle: [
                          connectDeviceRoleLabel(
                            inferConnectDeviceRole(d),
                            l10n,
                          ),
                          if (d.platform.isNotEmpty)
                            connectPlatformDisplayName(d.platform),
                          '${d.host}:${d.port}',
                        ].join(' · '),
                        badge: TechBadge(
                          label: d.connected
                              ? l10n.connectConnected
                              : l10n.connectPaired,
                          tone: d.connected
                              ? TechBadgeTone.cyan
                              : TechBadgeTone.gold,
                        ),
                        trailing: _busyFiraId == d.deviceId
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : d.connected
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: l10n.connectRemotePhoneRemote,
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () => openConnectRemotePage(
                                      context,
                                      device: d,
                                    ),
                                    icon: Icon(
                                      Icons.settings_remote_rounded,
                                      size: 19,
                                      color: colors.accent,
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () => showRemoteControlDialog(
                                      context,
                                      device: d,
                                    ),
                                    child: Text(l10n.connectOpenRemote),
                                  ),
                                ],
                              )
                            : const Icon(Icons.play_arrow_rounded),
                        onTap: _busy ? null : () => _playOnFira(d),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
              ],
              if (_loading && _devices.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(FiraSpacing.lg),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: FiraSpacing.md),
                      Text(l10n.castSearching),
                    ],
                  ),
                )
              else if (_devices.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: FiraSpacing.lg),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const FiraMascot(
                          pose: FiraMascotPose.sleeping,
                          size: 72,
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        Text(
                          l10n.castNoDevices,
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      SettingsGroupContainer(
                        children: [
                          for (final d in _devices)
                            SettingsInteractiveRow(
                              icon: d.isChromecast
                                  ? Icons.cast_rounded
                                  : Icons.tv_rounded,
                              tint: status?.deviceId == d.id
                                  ? colors.accent
                                  : colors.cinemaCyan,
                              title: d.name,
                              subtitle: [
                                '${d.host}:${d.port}',
                                if (d.model != null &&
                                    d.model!.isNotEmpty &&
                                    d.model!.toLowerCase() !=
                                        (d.isChromecast
                                                ? l10n.castDeviceKindChromecast
                                                : l10n.castDeviceKindDlna)
                                            .toLowerCase())
                                  d.model!,
                              ].join(' · '),
                              badge: TechBadge(
                                label: d.isChromecast
                                    ? l10n.castDeviceKindChromecast
                                    : l10n.castDeviceKindDlna,
                                tone: status?.deviceId == d.id
                                    ? TechBadgeTone.flame
                                    : TechBadgeTone.cyan,
                              ),
                              trailing: _busyDeviceId == d.id
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : status?.deviceId == d.id
                                  ? Icon(
                                      Icons.check_circle_rounded,
                                      color: colors.cinemaCyan,
                                    )
                                  : const Icon(Icons.chevron_right_rounded),
                              onTap: _busy ? null : () => _cast(d),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveCard(
    BuildContext context,
    AppLocalizations l10n,
    FiraCastPlaybackState status,
  ) {
    final colors = context.firaColors;
    final total = status.durationMs > 0 ? status.durationMs : 1;
    final pos = status.positionMs.clamp(0, total);
    return SettingsCardSurface(
      margin: const EdgeInsets.only(bottom: FiraSpacing.sm),
      padding: const EdgeInsets.all(FiraSpacing.md),
      borderColor: colors.flameGold.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
            Row(
              children: [
                Icon(Icons.cast_connected_rounded, color: colors.flameGold),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    '${l10n.castNowPlaying} ${status.deviceName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              status.subtitle.isEmpty
                  ? status.title
                  : '${status.title} · ${status.subtitle}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: FiraSpacing.xs),
            Row(
              children: [
                Text(
                  _fmt(pos),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                Expanded(
                  child: Slider(
                    value: pos.toDouble(),
                    max: total.toDouble(),
                    onChanged: (v) =>
                        setState(() => _status = _copyStatus(positionMs: v.round())),
                    onChangeEnd: (v) => unawaited(_seekMs(v.round())),
                  ),
                ),
                Text(
                  _fmt(status.durationMs),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
            Row(
              children: [
                IconButton(
                  tooltip: status.isPlaying
                      ? l10n.connectPause
                      : l10n.connectPlay,
                  onPressed: _busy ? null : _togglePlay,
                  icon: Icon(
                    status.isPlaying
                        ? Icons.pause_circle_filled_rounded
                        : Icons.play_circle_filled_rounded,
                    size: 34,
                    color: colors.accent,
                  ),
                ),
                Icon(
                  status.volume <= 0
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
                Expanded(
                  child: Slider(
                    value: status.volume.clamp(0.0, 1.0).toDouble(),
                    max: 1,
                    onChanged: (v) =>
                        setState(() => _status = _copyStatus(volume: v)),
                    onChangeEnd: (v) => unawaited(_setVolume(v)),
                  ),
                ),
                TextButton.icon(
                  onPressed: _busy ? null : _stop,
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: Text(l10n.castStop),
                ),
              ],
            ),
          ],
        ),
      );
  }
}
