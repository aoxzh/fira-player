// Clean-room MPL-2.0 SyncPlay ("一起看" / Watch Together) modal sheet.
// All colors strictly sourced from `tokens.dart` (zero raw hex literals).

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'syncplay_client.dart';

export 'syncplay_client.dart';

/// Modal sheet for creating or joining a SyncPlay room directly inside the player.
Future<void> showSyncPlaySheet(
  BuildContext context, {
  required SyncPlayController controller,
  required String mediaId,
  required String title,
  String initialServerUrl = '',
}) {
  return showFiraAdaptiveSheet<void>(
    context: context,
    preferSideSheetOnWide: true,
    isScrollControlled: true,
    builder: (_) => Material(
      type: MaterialType.transparency,
      child: SyncPlaySheet(
        controller: controller,
        mediaId: mediaId,
        title: title,
        initialServerUrl: initialServerUrl,
      ),
    ),
  );
}

class SyncPlaySheet extends StatefulWidget {
  const SyncPlaySheet({
    super.key,
    required this.controller,
    required this.mediaId,
    required this.title,
    this.initialServerUrl = '',
  });

  final SyncPlayController controller;
  final String mediaId;
  final String title;
  final String initialServerUrl;

  @override
  State<SyncPlaySheet> createState() => _SyncPlaySheetState();
}

class _SyncPlaySheetState extends State<SyncPlaySheet> {
  late final TextEditingController _serverCtrl;
  final TextEditingController _codeCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _serverCtrl = TextEditingController(
      text: widget.controller.serverUrl.isNotEmpty
          ? widget.controller.serverUrl
          : widget.initialServerUrl,
    );
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          FiraSpacing.lg,
          FiraSpacing.lg,
          FiraSpacing.lg,
          MediaQuery.viewInsetsOf(context).bottom + FiraSpacing.lg,
        ),
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (_, _) {
            final c = widget.controller;
            final busy = c.status == SyncPlayConnectionStatus.connecting;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.groups_rounded, color: colors.cinemaCyan),
                    const SizedBox(width: FiraSpacing.sm),
                    Expanded(
                      child: Text(
                        l10n.syncPlayTitle,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
                if (c.isConnected && c.roomCode != null) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.surfaceElevated,
                      borderRadius: BorderRadius.circular(FiraRadius.md),
                      border: Border.all(color: colors.outline),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                c.roomCode!,
                                style: Theme.of(context).textTheme.headlineSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 3,
                                      color: colors.cinemaCyan,
                                    ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                l10n.syncPlayParticipants(c.participants),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => Clipboard.setData(
                            ClipboardData(text: c.roomCode!),
                          ),
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: Text(l10n.syncPlayCopyCode),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.md),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: () => unawaited(c.leaveRoom()),
                      icon: const Icon(Icons.exit_to_app_rounded),
                      label: Text(l10n.syncPlayLeaveRoom),
                    ),
                  ),
                ] else ...[
                  TextField(
                    controller: _serverCtrl,
                    decoration: InputDecoration(
                      labelText: l10n.syncPlayServerHint,
                      prefixIcon: const Icon(Icons.dns_outlined),
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  TextField(
                    controller: _codeCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: l10n.syncPlayRoomCodeHint,
                      prefixIcon: const Icon(Icons.meeting_room_outlined),
                    ),
                  ),
                  if (c.error != null) ...[
                    const SizedBox(height: FiraSpacing.sm),
                    Text(
                      c.error!,
                      style: TextStyle(color: colors.danger, fontSize: 12),
                    ),
                  ],
                  const SizedBox(height: FiraSpacing.md),
                  if (busy) const LinearProgressIndicator(),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: busy
                              ? null
                              : () => unawaited(
                                  c.createAndJoinRoom(
                                    serverBaseUrl: _serverCtrl.text,
                                    mediaId: widget.mediaId,
                                    title: widget.title,
                                  ),
                                ),
                          icon: const Icon(Icons.add_circle_outline_rounded),
                          label: Text(l10n.syncPlayCreateRoom),
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () => unawaited(
                                  c.joinRoom(
                                    serverBaseUrl: _serverCtrl.text,
                                    roomCode: _codeCtrl.text,
                                  ),
                                ),
                          icon: const Icon(Icons.login_rounded),
                          label: Text(l10n.syncPlayJoinRoom),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
