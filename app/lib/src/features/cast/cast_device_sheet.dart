// 投屏设备自适应面板：发现局域网 Chromecast / DLNA 设备并控制投放播放。

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_player_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/lan_discovery_lock.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_mascot.dart';
import 'cast_delivery_controls.dart';
import 'connect_device_badge.dart';
import 'connect_remote_page.dart';
import 'connect_remote_panel.dart';
import 'connect_runtime.dart';

/// 打开投屏设备自适应面板。
Future<void> showCastDeviceSheet(
  BuildContext context, {
  required int itemId,
  int positionMs = 0,
  String? directUri,
  String? directTitle,
  Map<String, String>? directHeaders,
  ValueChanged<int>? onResumeLocally,
}) {
  final l10n = AppLocalizations.of(context);
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: l10n.castTitle,
    sideSheetWidth: 420,
    builder: (_) => CastDeviceSheet(
      itemId: itemId,
      positionMs: positionMs,
      directUri: directUri,
      directTitle: directTitle,
      directHeaders: directHeaders,
      onResumeLocally: onResumeLocally,
      embeddedInAdaptiveSheet: true,
    ),
  );
}

class CastDeviceSheet extends ConsumerStatefulWidget {
  const CastDeviceSheet({
    super.key,
    required this.itemId,
    this.positionMs = 0,
    this.directUri,
    this.directTitle,
    this.directHeaders,
    this.onResumeLocally,
    this.embeddedInAdaptiveSheet = false,
  });

  final int itemId;
  final int positionMs;
  final String? directUri;
  final String? directTitle;
  final Map<String, String>? directHeaders;

  /// Optional handback callback invoked with the TV's latest `positionMs` when
  /// the user taps "Continue on This Device".
  final ValueChanged<int>? onResumeLocally;
  final bool embeddedInAdaptiveSheet;

  @override
  ConsumerState<CastDeviceSheet> createState() => _CastDeviceSheetState();
}

class _CastDeviceSheetState extends ConsumerState<CastDeviceSheet> {
  List<FiraCastDevice> _devices = const [];
  FiraCastPlaybackState? _status;
  CastDeliveryMode _deliveryMode = CastDeliveryMode.unknown;
  bool _loading = true;
  bool _busy = false;
  bool _probing = false;
  String? _probeError;
  int _probeClearCounter = 0;
  int _refreshGen = 0;
  bool? _manualProbeExpandedOverride;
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
      deliveryMode: s.deliveryMode,
    );
  }

  Future<void> _refresh() async {
    final gen = ++_refreshGen;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final core = ref.read(firaCoreProvider);
      final results = await Future.wait<Object?>([
        withLanMulticastLock(() => core.castDiscover()),
        core.castStatus(),
      ]);
      if (!mounted || gen != _refreshGen) return;
      final nextStatus = results[1] as FiraCastPlaybackState?;
      setState(() {
        _devices = results[0] as List<FiraCastDevice>;
        _status = nextStatus;
        _deliveryMode = CastDeliveryMode.fromPlaybackState(nextStatus);
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _refreshGen) return;
      setState(() {
        _loading = false;
        _error = _cleanError(e);
      });
    }
  }

  bool get _hasDirectUri =>
      widget.directUri != null && widget.directUri!.trim().isNotEmpty;

  bool get _canPlayOnFira => widget.itemId > 0 || _hasDirectUri;

  static String _handoffUnavailableLabel(Locale locale) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => '目前項目無可接力串流位址',
      'zh' => '当前项目无可接力播放地址',
      'ja' => '引き継ぎ可能な再生ソースがありません',
      _ => 'No playable source available for handoff',
    };
  }

  Future<void> _playOnFira(FiraConnectDevice device) async {
    if (_busy || !_canPlayOnFira) return;
    setState(() {
      _busy = true;
      _busyFiraId = device.deviceId;
      _error = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      if (widget.itemId <= 0 && _hasDirectUri) {
        await core.connectPlayDirect(
          deviceId: device.deviceId,
          uri: widget.directUri!.trim(),
          title: (widget.directTitle ?? '').trim(),
          headers: widget.directHeaders,
          positionMs: widget.positionMs,
        );
      } else {
        await core.connectPlayOn(
          deviceId: device.deviceId,
          itemIds: [widget.itemId],
          start: 0,
          positionMs: widget.positionMs,
          play: true,
        );
      }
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
      final core = ref.read(firaCoreProvider);
      final FiraCastPlaybackState state;
      CastDeliveryMode nextMode = CastDeliveryMode.unknown;
      if (widget.itemId <= 0 &&
          widget.directUri != null &&
          widget.directUri!.trim().isNotEmpty) {
        final payload = <String, Object?>{
          'device': {
            'id': device.id,
            'name': device.name,
            if (device.model != null) 'model': device.model,
            'kind': device.kind,
            'host': device.host,
            'port': device.port,
            if (device.locationUrl != null) 'location_url': device.locationUrl,
          },
          'uri': widget.directUri!.trim(),
          if (widget.directTitle != null &&
              widget.directTitle!.trim().isNotEmpty)
            'title': widget.directTitle!.trim(),
          if (widget.directHeaders != null && widget.directHeaders!.isNotEmpty)
            'headers': widget.directHeaders,
          'position_ms': widget.positionMs,
        };
        final raw = await core.getSetting(
          '__fira_query__:cast:direct:${jsonEncode(payload)}',
        );
        if (raw == null || raw.trim().isEmpty) {
          throw Exception('Direct cast failed');
        }
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final uid = (m['item_uid'] as String?) ?? '';
        nextMode = CastDeliveryMode.fromStateJson(m);
        state = FiraCastPlaybackState(
          deviceId: (m['device_id'] as String?) ?? device.id,
          deviceName: (m['device_name'] as String?) ?? device.name,
          kind: (m['kind'] as String?) ?? device.kind,
          isPlaying: m['is_playing'] == true,
          positionMs: (m['position_ms'] as num?)?.toInt() ?? widget.positionMs,
          durationMs: (m['duration_ms'] as num?)?.toInt() ?? 0,
          volume: (m['volume'] as num?)?.toDouble() ?? 1.0,
          itemId: (m['item_id'] as num?)?.toInt(),
          itemUid: uid,
          title: (m['title'] as String?) ?? (widget.directTitle ?? ''),
          subtitle: (m['subtitle'] as String?) ?? '',
          deliveryMode:
              (m['delivery_mode'] as String?) ??
              (m['deliveryMode'] as String?),
        );
      } else {
        state = await core.castPlay(
          device: device,
          itemId: widget.itemId,
          positionMs: widget.positionMs,
        );
        nextMode = CastDeliveryMode.fromPlaybackState(state);
      }
      if (!mounted) return;
      setState(() {
        _status = state;
        _deliveryMode = nextMode;
      });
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
      if (mounted && _status != null) {
        setState(() => _status = _copyStatus(positionMs: ms));
      }
    } catch (_) {}
  }

  Future<void> _setVolume(double volume) async {
    final v = volume.clamp(0.0, 1.0);
    try {
      await ref.read(firaCoreProvider).castSetVolume(v);
      if (mounted && _status != null) {
        setState(() => _status = _copyStatus(volume: v));
      }
    } catch (_) {}
  }

  Future<void> _probeManualIp(String target) async {
    if (_probing) return;
    setState(() {
      _probing = true;
      _probeError = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      final raw = await core.getSetting(
        '__fira_query__:cast:probe_dlna:${jsonEncode({'target': target})}',
      );
      if (raw == null || raw.trim().isEmpty) {
        final l10n = mounted
            ? Localizations.of<AppLocalizations>(context, AppLocalizations)
            : null;
        throw Exception(
          l10n?.castManualNotFound(target) ??
              'No DLNA renderer found at $target',
        );
      }
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final device = FiraCastDevice(
        id: (m['id'] as String?) ?? 'dlna:$target',
        name: (m['name'] as String?) ?? target,
        model: m['model'] as String?,
        kind: (m['kind'] as String?) ?? 'dlna',
        host: (m['host'] as String?) ?? target,
        port: (m['port'] as num?)?.toInt() ?? 80,
        locationUrl: m['location_url'] as String?,
      );
      if (!mounted) return;
      setState(() {
        final next = [
          device,
          for (final d in _devices)
            if (d.id != device.id) d,
        ];
        _devices = next;
        _probing = false;
        _probeError = null;
        _probeClearCounter++;
      });
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(l10n.castManualFoundToast(device.name, device.host)),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _probing = false;
        _probeError = _cleanError(e);
      });
    }
  }

  Future<void> _resumeLocally(int positionMs) async {
    final cb = widget.onResumeLocally;
    if (cb == null || _busy) return;
    setState(() => _busy = true);
    var handbackMs = positionMs;
    try {
      final core = ref.read(firaCoreProvider);
      final latest = await core.castStatus();
      if (latest != null) handbackMs = latest.positionMs;
      await core.castStop();
      if (!mounted) return;
      setState(() {
        _status = null;
        _deliveryMode = CastDeliveryMode.unknown;
      });
      cb(handbackMs);
      Navigator.of(context).maybePop();
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop() async {
    try {
      await ref.read(firaCoreProvider).castStop();
      if (mounted) {
        setState(() {
          _status = null;
          _deliveryMode = CastDeliveryMode.unknown;
        });
      }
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

    final refreshButton = IconButton(
      tooltip: l10n.castRefresh,
      visualDensity: VisualDensity.compact,
      onPressed: _loading ? null : _refresh,
      icon: const Icon(Icons.refresh_rounded, size: 20),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embeddedInAdaptiveSheet)
          FiraSheetHeader(
            title: l10n.castTitle,
            leading: Icon(
              Icons.cast_connected_rounded,
              size: 20,
              color: colors.onSurfaceVariant,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_devices.isNotEmpty) ...[
                  FiraMetaTag(label: '${_devices.length}'),
                  const SizedBox(width: FiraSpacing.xs),
                ],
                refreshButton,
              ],
            ),
            onClose: () => Navigator.of(context).maybePop(),
            closeTooltip: l10n.connectClose,
          ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (status != null) _buildActiveCard(context, l10n, status),
                if (_error != null && _error!.trim().isNotEmpty) ...[
                  FiraSurfaceCard(
                    isError: true,
                    margin: const EdgeInsets.only(bottom: FiraSpacing.md),
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.md,
                      vertical: FiraSpacing.sm,
                    ),
                    child: Text(
                      _error!,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: colors.danger),
                    ),
                  ),
                ],
                if (firaDevices.isNotEmpty) ...[
                  FiraSectionHeader(
                    title: l10n.castFiraDevices,
                    count: firaDevices.length,
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  if (!_canPlayOnFira) ...[
                    FiraSurfaceCard(
                      key: const Key('cast_fira_handoff_unavailable_note'),
                      margin: const EdgeInsets.only(bottom: FiraSpacing.sm),
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.md,
                        vertical: FiraSpacing.sm,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 16,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(width: FiraSpacing.sm),
                          Expanded(
                            child: Text(
                              _handoffUnavailableLabel(
                                Localizations.localeOf(context),
                              ),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  FiraGroupedList(
                    children: [
                      for (final d in firaDevices)
                        Opacity(
                          opacity: _canPlayOnFira ? 1.0 : 0.56,
                          child: FiraListRow(
                            key: Key('cast_fira_peer_${d.deviceId}'),
                            icon: connectDeviceRoleIcon(
                              inferConnectDeviceRole(d),
                              platform: d.platform,
                            ),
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
                            badge: FiraMetaTag(
                              label: d.connected
                                  ? l10n.connectConnected
                                  : l10n.connectPaired,
                              tone: d.connected
                                  ? FiraMetaTagTone.success
                                  : FiraMetaTagTone.neutral,
                            ),
                            trailing: _busyFiraId == d.deviceId
                                ? const SizedBox.square(
                                    dimension: 18,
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
                                        onPressed: () =>
                                            showRemoteControlDialog(
                                              context,
                                              device: d,
                                            ),
                                        child: Text(l10n.connectOpenRemote),
                                      ),
                                    ],
                                  )
                                : Icon(
                                    _canPlayOnFira
                                        ? Icons.play_arrow_rounded
                                        : Icons.block_rounded,
                                    size: 20,
                                    color: _canPlayOnFira
                                        ? null
                                        : colors.onSurfaceVariant,
                                  ),
                            onTap: (_busy || !_canPlayOnFira)
                                ? null
                                : () => _playOnFira(d),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.lg),
                ],
                if (widget.embeddedInAdaptiveSheet) ...[
                  FiraSectionHeader(
                    title:
                        '${l10n.castDeviceKindChromecast} / ${l10n.castDeviceKindDlna}',
                    count: _devices.isNotEmpty ? _devices.length : null,
                    trailing: refreshButton,
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                ],
                if (_loading && _devices.isEmpty)
                  FiraSurfaceCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.lg,
                      vertical: FiraSpacing.xl,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: FiraSpacing.md),
                        Flexible(
                          child: Text(
                            l10n.castSearching,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (_devices.isEmpty)
                  FiraSurfaceCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.lg,
                      vertical: FiraSpacing.xl,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const FiraMascot(
                          pose: FiraMascotPose.sleeping,
                          size: 68,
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
                  )
                else
                  FiraGroupedList(
                    children: [
                      for (final d in _devices)
                        FiraListRow(
                          icon: d.isChromecast
                              ? Icons.cast_rounded
                              : Icons.tv_rounded,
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
                          badge: FiraMetaTag(
                            label: d.isChromecast
                                ? l10n.castDeviceKindChromecast
                                : l10n.castDeviceKindDlna,
                          ),
                          trailing: _busyDeviceId == d.id
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : status?.deviceId == d.id
                              ? Icon(
                                  Icons.check_circle_rounded,
                                  size: 20,
                                  color: colors.accent,
                                )
                              : null,
                          onTap: _busy ? null : () => _cast(d),
                        ),
                    ],
                  ),
                const SizedBox(height: FiraSpacing.lg),
                _buildManualProbeFooter(context),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildManualProbeFooter(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context);
    final autoExpand = _devices.isEmpty && !_loading;
    final expanded =
        _manualProbeExpandedOverride ??
        (autoExpand || _probing || (_probeError != null && _probeError!.isNotEmpty));
    final title = l10n.castManualProbeFooterTitle;

    return FiraSurfaceCard(
      key: const Key('cast_manual_probe_footer'),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            key: const Key('cast_manual_probe_toggle'),
            borderRadius: BorderRadius.circular(FiraRadius.card),
            onTap: () => setState(() {
              _manualProbeExpandedOverride = !expanded;
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: FiraSpacing.md,
                vertical: FiraSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.router_rounded,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 20,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.md,
                0,
                FiraSpacing.md,
                FiraSpacing.md,
              ),
              child: CastManualProbeRow(
                onProbe: _probeManualIp,
                busy: _probing,
                errorText: _probeError,
                clearCounter: _probeClearCounter,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildActiveCard(
    BuildContext context,
    AppLocalizations l10n,
    FiraCastPlaybackState status,
  ) {
    final colors = context.firaColors;
    final hasDuration = status.durationMs > 0;
    final total = hasDuration ? status.durationMs : 1;
    final pos = hasDuration ? status.positionMs.clamp(0, total) : 0;
    return FiraSurfaceCard(
      key: const Key('cast_active_session_card'),
      margin: const EdgeInsets.only(bottom: FiraSpacing.md),
      padding: const EdgeInsets.all(FiraSpacing.md),
      selected: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.cast_connected_rounded, size: 19, color: colors.accent),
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
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: colors.danger,
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _busy ? null : _stop,
                icon: const Icon(Icons.stop_circle_outlined, size: 17),
                label: Text(l10n.castStop),
              ),
            ],
          ),
          if (_deliveryMode != CastDeliveryMode.unknown) ...[
            const SizedBox(height: FiraSpacing.sm),
            CastDeliveryModeBadge(mode: _deliveryMode),
          ],
          const SizedBox(height: FiraSpacing.xs + 2),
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
                _fmt(status.positionMs),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Expanded(
                child: FiraSlider(
                  sliderKey: const Key('cast_seek_slider'),
                  value: pos.toDouble(),
                  max: total.toDouble(),
                  onChanged: hasDuration && !_busy
                      ? (v) => setState(
                            () => _status = _copyStatus(positionMs: v.round()),
                          )
                      : null,
                  onChangeEnd: hasDuration && !_busy
                      ? (v) => unawaited(_seekMs(v.round()))
                      : null,
                ),
              ),
              Text(
                _fmt(status.durationMs),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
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
                  size: 32,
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
                child: FiraSlider(
                  value: status.volume.clamp(0.0, 1.0).toDouble(),
                  max: 1,
                  onChanged: (v) =>
                      setState(() => _status = _copyStatus(volume: v)),
                  onChangeEnd: (v) => unawaited(_setVolume(v)),
                ),
              ),
            ],
          ),
          if (widget.onResumeLocally != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            SizedBox(
              width: double.infinity,
              child: CastResumeLocallyButton(
                positionMs: status.positionMs,
                onResumeLocally: _resumeLocally,
                busy: _busy,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
