// 设置页 · 局域网遥控与多设备卡片（连接、配对、手动添加与遥控入口）。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../settings/settings_card_primitives.dart';
import 'connect_device_badge.dart';
import 'connect_remote_page.dart';
import 'connect_remote_panel.dart';
import 'connect_runtime.dart';
import 'pairing_code_dialog.dart';

class ConnectSettingsCard extends ConsumerStatefulWidget {
  const ConnectSettingsCard({super.key});

  @override
  ConsumerState<ConnectSettingsCard> createState() =>
      _ConnectSettingsCardState();
}

class _ConnectSettingsCardState extends ConsumerState<ConnectSettingsCard> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _hostController = TextEditingController();
  final TextEditingController _portController = TextEditingController(
    text: '47655',
  );

  bool _nameHydrated = false;
  bool _busy = false;
  bool _serviceBusy = false;
  String? _pairingId;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _hostController.dispose();
    _portController.dispose();
    super.dispose();
  }

  static String _cleanError(Object e) {
    final raw = e.toString();
    return raw.startsWith('Exception: ') ? raw.substring(11) : raw;
  }

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  Future<void> _save(AppLocalizations l10n) async {
    if (_busy) return;
    final runtime = ref.read(connectRuntimeProvider);
    final name = _nameController.text.trim().isEmpty
        ? runtime.settings.deviceName
        : _nameController.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(firaCoreProvider)
          .connectSetSettings(
            deviceName: name,
            allowControl: runtime.settings.allowControl,
          );
      await ref.read(connectRuntimeProvider.notifier).refresh();
      _showSnack(l10n.connectSaved);
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleService() async {
    if (_serviceBusy) return;
    setState(() {
      _serviceBusy = true;
      _error = null;
    });
    try {
      final notifier = ref.read(connectRuntimeProvider.notifier);
      if (ref.read(connectRuntimeProvider).started) {
        await notifier.stopService();
      } else {
        await notifier.startService();
      }
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _serviceBusy = false);
    }
  }

  Future<void> _pair(FiraConnectDevice device, AppLocalizations l10n) async {
    if (_pairingId != null) return;
    setState(() {
      _pairingId = device.deviceId;
      _error = null;
    });
    final core = ref.read(firaCoreProvider);
    try {
      final needsCode = await core.connectPair(device.deviceId);
      if (needsCode) {
        if (!mounted) return;
        final code = await showPairingCodeInputDialog(context, device: device);
        if (code == null) {
          await core.connectPairCancel(device.deviceId);
          return;
        }
        await core.connectPairConfirm(device.deviceId, code);
      }
      await ref.read(connectRuntimeProvider.notifier).refresh();
      if (!mounted) return;
      if (device.paired) {
        await openConnectRemotePage(context, device: device);
      } else {
        _showSnack('${l10n.connectPaired}: ${device.name}');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = '${l10n.connectPairFailed}: ${_cleanError(e)}');
      }
    } finally {
      if (mounted) setState(() => _pairingId = null);
    }
  }

  Future<void> _disconnect(FiraConnectDevice device) async {
    setState(() => _error = null);
    try {
      await ref.read(firaCoreProvider).connectDisconnect(device.deviceId);
      await ref.read(connectRuntimeProvider.notifier).refresh();
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    }
  }

  Future<void> _forget(FiraConnectDevice device) async {
    setState(() => _error = null);
    try {
      await ref.read(firaCoreProvider).connectForget(device.deviceId);
      await ref.read(connectRuntimeProvider.notifier).refresh();
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    }
  }

  Future<void> _addManual() async {
    final host = _hostController.text.trim();
    final port = int.tryParse(_portController.text.trim()) ?? 0;
    if (host.isEmpty || port < 1 || port > 65535) return;
    setState(() => _error = null);
    try {
      await ref.read(firaCoreProvider).connectAddDevice(host: host, port: port);
      _hostController.clear();
      await ref.read(connectRuntimeProvider.notifier).refresh();
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final runtime = ref.watch(connectRuntimeProvider);
    final settings = runtime.settings;
    if (!_nameHydrated && settings.deviceName.isNotEmpty) {
      _nameHydrated = true;
      _nameController.text = settings.deviceName;
    }
    final hostText = _hostController.text.trim();
    final portParsed = int.tryParse(_portController.text.trim()) ?? 0;
    final canAdd = hostText.isNotEmpty && portParsed >= 1 && portParsed <= 65535;

    return SettingsCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.podcasts_rounded,
            tint: colors.cinemaCyan,
            title: l10n.connectSectionTitle,
            subtitle: l10n.connectSectionNote,
            trailing: TechBadge(
              label: runtime.started ? ':${runtime.port}' : 'OFF',
              tone: runtime.started
                  ? TechBadgeTone.cyan
                  : TechBadgeTone.neutral,
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
            Row(
              children: [
                Icon(
                  runtime.started
                      ? Icons.wifi_tethering_rounded
                      : Icons.wifi_tethering_off_rounded,
                  size: 16,
                  color: runtime.started
                      ? colors.cinemaCyan
                      : colors.onSurfaceVariant,
                ),
                const SizedBox(width: FiraSpacing.xs),
                Expanded(
                  child: Text(
                    runtime.started
                        ? '${l10n.connectRunningOn}: ${runtime.port}'
                        : l10n.connectStopped,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                if (runtime.started && runtime.controllers.isNotEmpty)
                  Text(
                    '${l10n.connectConnected}: ${runtime.controllers.join(' / ')}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.cinemaCyan,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              controller: _nameController,
              enabled: !_busy,
              maxLength: 40,
              decoration: InputDecoration(
                labelText: l10n.connectDeviceName,
                border: const OutlineInputBorder(),
                counterText: '',
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.connectAllowControl),
              subtitle: Text(l10n.connectAllowControlHint),
              value: settings.allowControl,
              onChanged: _busy
                  ? null
                  : (value) async {
                      try {
                        await ref
                            .read(firaCoreProvider)
                            .connectSetSettings(
                              deviceName: settings.deviceName,
                              allowControl: value,
                            );
                        await ref
                            .read(connectRuntimeProvider.notifier)
                            .refresh();
                      } catch (e) {
                        if (mounted) {
                          setState(() => _error = _cleanError(e));
                        }
                      }
                    },
            ),
            if (settings.deviceId.isNotEmpty) ...[
              Text(
                '${l10n.connectDeviceId}: ${settings.deviceId}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFamily: 'monospace',
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
            ],
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.sm,
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : () => _save(l10n),
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: Text(l10n.connectSave),
                ),
                OutlinedButton.icon(
                  onPressed: _serviceBusy ? null : _toggleService,
                  icon: Icon(
                    runtime.started
                        ? Icons.stop_circle_outlined
                        : Icons.play_circle_outline_rounded,
                    size: 18,
                  ),
                  label: Text(
                    runtime.started ? l10n.connectStop : l10n.connectStart,
                  ),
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
            const SizedBox(height: FiraSpacing.md),
            Divider(color: colors.outline),
            const SizedBox(height: FiraSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.connectNearby,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                TextButton.icon(
                  onPressed: () =>
                      ref.read(connectRuntimeProvider.notifier).refresh(),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(l10n.connectRefresh),
                ),
              ],
            ),
            if (runtime.devices.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: FiraSpacing.sm),
                child: Text(
                  l10n.connectNoDevices,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else
              for (final device in runtime.devices)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    connectDeviceRoleIcon(
                      inferConnectDeviceRole(device),
                      platform: device.platform,
                    ),
                    color: device.connected
                        ? colors.accent
                        : colors.cinemaCyan,
                  ),
                  title: Row(
                    children: [
                      Flexible(
                        child: Text(
                          device.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      ConnectDeviceRoleBadge(device: device),
                    ],
                  ),
                  subtitle: Text(
                    [
                      if (device.platform.isNotEmpty)
                        connectPlatformDisplayName(device.platform),
                      '${device.host}:${device.port}',
                      if (device.connected)
                        l10n.connectConnected
                      else if (device.paired)
                        l10n.connectPaired,
                    ].join(' · '),
                  ),
                  trailing: Wrap(
                    spacing: 0,
                    children: [
                      if (device.connected) ...[
                        IconButton(
                          key: Key('connect_pad_btn_${device.deviceId}'),
                          tooltip: l10n.connectRemotePhoneRemote,
                          onPressed: () =>
                              openConnectRemotePage(context, device: device),
                          icon: Icon(
                            Icons.touch_app_rounded,
                            size: 19,
                            color: colors.accent,
                          ),
                        ),
                        TextButton(
                          onPressed: () => showRemoteControlDialog(
                            context,
                            device: device,
                          ),
                          child: Text(l10n.connectOpenRemote),
                        ),
                        TextButton(
                          onPressed: () => _disconnect(device),
                          child: Text(l10n.connectDisconnect),
                        ),
                      ] else ...[
                        TextButton(
                          onPressed: _pairingId != null
                              ? null
                              : () => _pair(device, l10n),
                          child: _pairingId == device.deviceId
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(
                                  device.paired
                                      ? l10n.connectConnect
                                      : l10n.connectPair,
                                ),
                        ),
                        if (device.paired)
                          TextButton(
                            onPressed: () => _forget(device),
                            child: Text(l10n.connectForget),
                          ),
                      ],
                    ],
                  ),
                ),
            if (runtime.devices.any((d) => d.connected)) ...[
              const SizedBox(height: FiraSpacing.sm),
              ConnectRemoteEmbeddedPanel(
                device: runtime.devices.firstWhere((d) => d.connected),
              ),
              const SizedBox(height: FiraSpacing.xs),
            ],
            const SizedBox(height: FiraSpacing.sm),
            Text(
              l10n.connectAddByAddress,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: FiraSpacing.xs),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _hostController,
                    autocorrect: false,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: l10n.connectHost,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _portController,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      labelText: l10n.connectPort,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FilledButton.tonal(
                  onPressed: canAdd ? _addManual : null,
                  child: Text(l10n.connectAdd),
                ),
              ],
            ),
          ],
        ),
      );
  }
}
