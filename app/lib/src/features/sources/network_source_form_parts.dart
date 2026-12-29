// Extracted reusable form sub-widgets from network_source_dialog.dart so the
// dialog stays well below the 1,000-line architecture guard ceiling.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';

/// LAN discovery trigger button + discovered service quick-fill chips.
class NetworkLanDiscoveryBar extends StatelessWidget {
  const NetworkLanDiscoveryBar({
    super.key,
    required this.busy,
    required this.discovering,
    required this.discovered,
    required this.onDiscover,
    required this.onSelectService,
  });

  final bool busy;
  final bool discovering;
  final List<FiraDiscoveredService> discovered;
  final VoidCallback onDiscover;
  final ValueChanged<FiraDiscoveredService> onSelectService;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: busy ? null : onDiscover,
              icon: discovering
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.radar_rounded, size: 18),
              label: Text(l10n.networkScanLan),
            ),
          ],
        ),
        if (discovered.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.xs),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final svc in discovered)
                ActionChip(
                  avatar: const Icon(Icons.storage_rounded, size: 16),
                  label: Text('${svc.name} (${svc.host})'),
                  onPressed: busy ? null : () => onSelectService(svc),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// SMB share name / NFS export field with remote enumeration button & chips.
class NetworkSharePickerSection extends StatelessWidget {
  const NetworkSharePickerSection({
    super.key,
    required this.kind,
    required this.controller,
    required this.busy,
    required this.listingShares,
    required this.shares,
    required this.onFetchShares,
    required this.onSelectShare,
  });

  final String kind;
  final TextEditingController controller;
  final bool busy;
  final bool listingShares;
  final List<FiraSourceShare> shares;
  final VoidCallback onFetchShares;
  final ValueChanged<FiraSourceShare> onSelectShare;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('network_source_share_field'),
                controller: controller,
                enabled: !busy,
                decoration: InputDecoration(
                  labelText: kind == 'smb'
                      ? l10n.networkSmbShareLabel
                      : l10n.networkNfsExportLabel,
                  hintText: kind == 'smb' ? 'media / video' : '/volume1/video',
                ),
              ),
            ),
            const SizedBox(width: FiraSpacing.sm),
            FilledButton.tonalIcon(
              onPressed: busy ? null : onFetchShares,
              icon: listingShares
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.manage_search_rounded, size: 18),
              label: Text(
                kind == 'smb'
                    ? l10n.networkFetchSharesBtn
                    : l10n.networkFetchExportsBtn,
              ),
            ),
          ],
        ),
        if (shares.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              for (final share in shares)
                ActionChip(
                  avatar: const Icon(Icons.folder_shared_rounded, size: 16),
                  label: Text(
                    share.comment.isEmpty
                        ? share.name
                        : '${share.name} (${share.comment})',
                  ),
                  onPressed: () => onSelectShare(share),
                ),
            ],
          ),
        ],
        const SizedBox(height: FiraSpacing.md),
      ],
    );
  }
}
