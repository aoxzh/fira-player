// 设置页 · 本机 DLNA MediaRenderer 接收端卡片（允许手机或其他 App 投屏到本机播放）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';

class DlnaReceiverCard extends ConsumerStatefulWidget {
  const DlnaReceiverCard({super.key});

  @override
  ConsumerState<DlnaReceiverCard> createState() => _DlnaReceiverCardState();
}

class _DlnaReceiverCardState extends ConsumerState<DlnaReceiverCard> {
  final TextEditingController _nameCtrl = TextEditingController();
  bool _hydrated = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _toggle(bool enable, String fallbackName) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      if (enable) {
        final name = _nameCtrl.text.trim().isEmpty
            ? fallbackName
            : _nameCtrl.text.trim();
        await core.dlnaReceiverStart(friendlyName: name);
      } else {
        await core.dlnaReceiverStop();
      }
      ref.invalidate(dlnaReceiverStatusProvider);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final statusAsync = ref.watch(dlnaReceiverStatusProvider);
    final status =
        statusAsync.asData?.value ??
        const FiraDlnaReceiverStatus(
          running: false,
          friendlyName: 'Fira Player',
          port: 0,
          udn: '',
        );

    if (!_hydrated && statusAsync.hasValue && status.friendlyName.isNotEmpty) {
      _hydrated = true;
      _nameCtrl.text = status.friendlyName;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(FiraSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(Icons.tv_rounded, color: colors.flameGold),
                Text(
                  l10n.dlnaReceiverTitle,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                TechBadge(
                  label: status.running
                      ? '${l10n.dlnaReceiverRunningOn}: ${status.port}'
                      : l10n.dlnaReceiverStopped,
                  tone: status.running
                      ? TechBadgeTone.cyan
                      : TechBadgeTone.neutral,
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              l10n.dlnaReceiverNote,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: FiraSpacing.sm),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.dlnaReceiverEnable),
              value: status.running,
              onChanged: _busy
                  ? null
                  : (v) => _toggle(v, status.friendlyName),
            ),
            TextField(
              controller: _nameCtrl,
              enabled: !_busy && !status.running,
              maxLength: 40,
              decoration: InputDecoration(
                labelText: l10n.dlnaReceiverNameLabel,
                counterText: '',
                border: const OutlineInputBorder(),
              ),
            ),
            if (status.running && status.locationUrl != null) ...[
              const SizedBox(height: FiraSpacing.xs),
              SelectableText(
                status.locationUrl!,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFamily: 'monospace',
                ),
              ),
            ],
            if (_error != null && _error!.trim().isNotEmpty) ...[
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