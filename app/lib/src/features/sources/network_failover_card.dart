// 媒体源页 · Home / Away 网络故障转移卡片（优先内网或外出公网 / Tailscale 地址）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

class NetworkFailoverCard extends ConsumerStatefulWidget {
  const NetworkFailoverCard({super.key});

  @override
  ConsumerState<NetworkFailoverCard> createState() =>
      _NetworkFailoverCardState();
}

class _NetworkFailoverCardState extends ConsumerState<NetworkFailoverCard> {
  final TextEditingController _ssidsCtrl = TextEditingController();
  bool _hydrated = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _ssidsCtrl.dispose();
    super.dispose();
  }

  Future<void> _save({required bool manualAway, String? ssids}) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(firaCoreProvider)
          .networkSetPreferences(
            homeSsids: ssids ?? _ssidsCtrl.text.trim(),
            manualAway: manualAway,
          );
      ref.read(libraryRefreshTickProvider.notifier).bump();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final statusAsync = ref.watch(networkStatusProvider);
    final status =
        statusAsync.asData?.value ??
        const FiraNetworkStatus(
          isAway: false,
          manualAway: false,
          homeSsids: '',
        );

    if (!_hydrated && statusAsync.hasValue) {
      _hydrated = true;
      _ssidsCtrl.text = status.homeSsids;
    }

    return Card(
      margin: const EdgeInsets.only(bottom: FiraSpacing.lg),
      child: Padding(
        padding: const EdgeInsets.all(FiraSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(
                  status.isAway
                      ? Icons.public_rounded
                      : Icons.home_work_rounded,
                  color: status.isAway ? colors.flameGold : colors.cinemaCyan,
                  size: 20,
                ),
                Text(
                  l10n.networkFailoverTitle,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                TechBadge(
                  label: status.isAway
                      ? l10n.networkFailoverAway
                      : l10n.networkFailoverHome,
                  tone: status.isAway
                      ? TechBadgeTone.gold
                      : TechBadgeTone.cyan,
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(l10n.networkManualAway),
              value: status.manualAway,
              onChanged: _saving
                  ? null
                  : (v) => _save(manualAway: v),
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ssidsCtrl,
                    enabled: !_saving,
                    decoration: InputDecoration(
                      labelText: l10n.networkHomeSsids,
                      hintText: l10n.networkHomeSsidsHint,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: FiraSpacing.sm),
                FilledButton.tonal(
                  onPressed: _saving
                      ? null
                      : () => _save(manualAway: status.manualAway),
                  child: Text(l10n.connectSave),
                ),
              ],
            ),
            if (_error != null && _error!.isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.xs),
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
    );
  }
}