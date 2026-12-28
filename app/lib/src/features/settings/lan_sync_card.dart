// Settings card for Zero-Config P2P LAN Watch-Progress Sync (`v0.4.4`).
//
// Styled strictly with FirePlayer Obsidian Cinema / Liquid Glass design tokens
// (`SettingsCardSurface`, `SettingsCardHeader`, `SettingsGroupContainer`,
// `context.firaColors`, `FiraSpacing`, `FiraRadius`) with zero hardcoded hex
// colors and zero legacy app bars.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'lan_sync_controller.dart';
import 'settings_card_primitives.dart';

/// Settings card exposing zero-config P2P LAN watch-progress sync controls,
/// discovered LAN peer badges, privacy guarantee pill, and manual Sync Now.
class LanSyncCard extends ConsumerStatefulWidget {
  const LanSyncCard({super.key});

  @override
  ConsumerState<LanSyncCard> createState() => _LanSyncCardState();
}

class _LanSyncCardState extends ConsumerState<LanSyncCard> {
  // TODO(l10n): lanSyncTitle
  static const String _titleFallback = 'LAN Watch-Progress Sync';
  // TODO(l10n): lanSyncSubtitle
  static const String _subtitleFallback =
      'Automatically discover FirePlayer devices on the same Wi-Fi to merge watch history and resume positions without a NAS or server.';
  // TODO(l10n): lanSyncEnable
  static const String _enableFallback = 'Enable LAN progress sync';
  // TODO(l10n): lanSyncPrivacyNote
  static const String _privacyFallback = 'Progress Only · Zero Credentials';
  // TODO(l10n): lanSyncNoPeers
  static const String _noPeersFallback =
      'Listening on local Wi-Fi… Open FirePlayer on another device on the same network.';
  // TODO(l10n): lanSyncSyncNow
  static const String _syncNowFallback = 'Sync Now';

  // TODO(l10n): lanSyncPeersOnline
  static String _peersOnlineFallback(int count) =>
      count == 1 ? '1 device online' : '$count devices online';

  // TODO(l10n): lanSyncMergedToast
  static String _mergedToastFallback(int merged, int peers) =>
      'LAN sync complete · merged $merged updates from $peers devices';

  LanSyncController? _controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _controller = ref.read(lanSyncControllerProvider.notifier);
      _controller?.refreshStatus();
      _controller?.startPolling();
    });
  }

  @override
  void dispose() {
    _controller?.stopPolling();
    super.dispose();
  }

  Future<void> _onSyncNow() async {
    final report = await ref.read(lanSyncControllerProvider.notifier).syncNow();
    if (!mounted || report == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _mergedToastFallback(report.merged, report.peersContacted),
        ),
      ),
    );
  }

  static String _formatTimestamp(int? ms) {
    if (ms == null || ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}';
  }

  static IconData _platformIcon(String platform) {
    final normalized = platform.toLowerCase();
    if (normalized.contains('tv')) return Icons.tv_rounded;
    if (normalized.contains('android')) return Icons.phone_android_rounded;
    if (normalized.contains('ios')) return Icons.phone_iphone_rounded;
    if (normalized.contains('mac')) return Icons.laptop_mac_rounded;
    if (normalized.contains('win') || normalized.contains('linux')) {
      return Icons.computer_rounded;
    }
    return Icons.devices_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(lanSyncControllerProvider);
    final status = state.status;
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context);
    final lastSyncFormatted = _formatTimestamp(status.lastSyncMs);
    final lastSyncLabel = l10n.syncLastSync;
    final neverSyncedLabel = l10n.syncNeverSynced;

    return SettingsCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.wifi_tethering_rounded,
            title: _titleFallback,
            subtitle: _subtitleFallback,
            trailing: _PrivacyPill(
              key: const Key('lan_sync_privacy_pill'),
              label: _privacyFallback,
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          SettingsGroupContainer(
            children: [
              SwitchListTile.adaptive(
                key: const Key('lan_sync_toggle'),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.xs,
                ),
                value: status.enabled,
                onChanged: state.toggling
                    ? null
                    : (val) => ref
                          .read(lanSyncControllerProvider.notifier)
                          .setEnabled(val),
                title: Text(
                  _enableFallback,
                  style: textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: colors.onSurface,
                  ),
                ),
                secondary: SettingsIconBadge(
                  icon: status.running
                      ? Icons.radar_rounded
                      : Icons.wifi_tethering_off_rounded,
                  iconSize: 19,
                ),
              ),
            ],
          ),
          if (status.enabled) ...[
            const SizedBox(height: FiraSpacing.md),
            Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: status.peers.isNotEmpty
                        ? colors.success
                        : colors.onSurfaceVariant.withValues(alpha: 0.45),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    status.peers.isNotEmpty
                        ? _peersOnlineFallback(status.peerCount)
                        : _noPeersFallback,
                    key: status.peers.isNotEmpty
                        ? const Key('lan_sync_peers_online_label')
                        : const Key('lan_sync_no_peers'),
                    style: textTheme.bodySmall?.copyWith(
                      color: status.peers.isNotEmpty
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                      fontWeight: status.peers.isNotEmpty
                          ? FontWeight.w500
                          : FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
            if (status.peers.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.sm),
              Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                children: [
                  for (final peer in status.peers)
                    _PeerBadge(
                      key: Key('lan_sync_peer_badge_${peer.deviceId}'),
                      icon: _platformIcon(peer.platform),
                      name: peer.name,
                      host: peer.host,
                    ),
                ],
              ),
            ],
          ],
          const SizedBox(height: FiraSpacing.md),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const Key('lan_sync_sync_now_btn'),
                onPressed: (!status.enabled || state.syncing || state.toggling)
                    ? null
                    : _onSyncNow,
                icon: state.syncing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync_rounded, size: 18),
                label: Text(_syncNowFallback),
              ),
            ],
          ),
          if (state.lastError != null && state.lastError!.trim().isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.sm),
            Text(
              state.lastError!,
              key: const Key('lan_sync_error'),
              style: textTheme.bodySmall?.copyWith(color: colors.danger),
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          Divider(color: colors.hairlineBorder, height: 1),
          const SizedBox(height: FiraSpacing.sm),
          Text(
            '$lastSyncLabel: ${lastSyncFormatted.isEmpty ? neverSyncedLabel : lastSyncFormatted}',
            key: const Key('lan_sync_last_sync'),
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _PrivacyPill extends StatelessWidget {
  const _PrivacyPill({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.sm + 2,
        vertical: FiraSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        border: Border.all(
          color: colors.success.withValues(alpha: 0.32),
          width: 0.85,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.verified_user_outlined,
            size: 14,
            color: colors.success,
          ),
          const SizedBox(width: FiraSpacing.xs + 1),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: colors.success,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );
  }
}

class _PeerBadge extends StatelessWidget {
  const _PeerBadge({
    super.key,
    required this.icon,
    required this.name,
    required this.host,
  });

  final IconData icon;
  final String name;
  final String host;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.xs + 2,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        border: Border.all(color: colors.hairlineBorder, width: 0.85),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: colors.cinemaCyan),
          const SizedBox(width: FiraSpacing.xs + 2),
          Text(
            name,
            style: textTheme.labelMedium?.copyWith(
              color: colors.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: FiraSpacing.xs + 2),
          Text(
            host,
            style: textTheme.labelSmall?.copyWith(
              color: colors.onSurfaceVariant,
              fontFamily: 'monospace',
            ),
          ),
        ],
      ),
    );
  }
}
