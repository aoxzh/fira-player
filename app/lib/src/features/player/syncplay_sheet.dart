// Clean-room MPL-2.0 SyncPlay ("一起看" / Watch Together) modal sheet.
// All colors strictly sourced from `tokens.dart` (zero raw hex literals).

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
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
  FiraCoreService? core,
  ValueChanged<String>? onServerUrlSaved,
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
        core: core,
        onServerUrlSaved: onServerUrlSaved,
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
    this.core,
    this.onServerUrlSaved,
  });

  final SyncPlayController controller;
  final String mediaId;
  final String title;
  final String initialServerUrl;
  final FiraCoreService? core;
  final ValueChanged<String>? onServerUrlSaved;

  @override
  State<SyncPlaySheet> createState() => _SyncPlaySheetState();
}

class _SyncPlaySheetState extends State<SyncPlaySheet> {
  late final TextEditingController _serverCtrl;
  final TextEditingController _codeCtrl = TextEditingController();

  static String _copiedCodeToast(Locale locale, String code) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => '已複製房間代碼：$code',
      'zh' => '已复制房间号：$code',
      'ja' => 'ルームコードをコピーしました：$code',
      _ => 'Room code copied: $code',
    };
  }

  static String _reconnectingLabel(Locale locale, int attempt, int maxAttempts) {
    final isHant =
        locale.scriptCode == 'Hant' ||
        locale.countryCode == 'TW' ||
        locale.countryCode == 'HK';
    return switch (locale.languageCode) {
      'zh' when isHant => '連線中斷，正在重新連線 ($attempt/$maxAttempts)…',
      'zh' => '连接中断，正在自动重连 ($attempt/$maxAttempts)…',
      'ja' => '接続が切れました。再接続中 ($attempt/$maxAttempts)…',
      _ => 'Connection lost, reconnecting ($attempt/$maxAttempts)…',
    };
  }

  @override
  void initState() {
    super.initState();
    _serverCtrl = TextEditingController(
      text: widget.controller.serverUrl.isNotEmpty
          ? widget.controller.serverUrl
          : widget.initialServerUrl,
    );
    if (_serverCtrl.text.trim().isEmpty && widget.core != null) {
      unawaited(_hydrateSavedServerUrl());
    }
  }

  Future<void> _hydrateSavedServerUrl() async {
    final saved = await SyncPlayController.loadSavedServerUrl(widget.core!);
    if (!mounted || saved.isEmpty || _serverCtrl.text.trim().isNotEmpty) return;
    _serverCtrl.text = saved;
  }

  void _persistServerUrlIfNonEmpty() {
    final url = _serverCtrl.text.trim();
    if (url.isEmpty) return;
    widget.onServerUrlSaved?.call(url);
    if (widget.core != null) {
      unawaited(SyncPlayController.saveServerUrl(widget.core!, url));
    }
  }

  Future<void> _copyRoomCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(_copiedCodeToast(Localizations.localeOf(context), code)),
      ),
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
                if ((c.isConnected || c.isReconnecting) && c.roomCode != null) ...[
                  if (c.isReconnecting) ...[
                    Container(
                      key: const Key('syncplay_reconnecting_banner'),
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: FiraSpacing.sm),
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.md,
                        vertical: FiraSpacing.sm,
                      ),
                      decoration: BoxDecoration(
                        color: colors.flameGold.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(FiraRadius.md),
                        border: Border.all(
                          color: colors.flameGold.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.flameGold,
                            ),
                          ),
                          const SizedBox(width: FiraSpacing.sm),
                          Expanded(
                            child: Text(
                              _reconnectingLabel(
                                Localizations.localeOf(context),
                                c.reconnectAttempt,
                                c.maxReconnectAttempts,
                              ),
                              style: TextStyle(
                                color: colors.onSurface,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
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
                          key: const Key('syncplay_copy_code_btn'),
                          onPressed: () => unawaited(_copyRoomCode(c.roomCode!)),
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
                    key: const Key('syncplay_server_url_field'),
                    controller: _serverCtrl,
                    decoration: InputDecoration(
                      labelText: l10n.syncPlayServerHint,
                      prefixIcon: const Icon(Icons.dns_outlined),
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  TextField(
                    key: const Key('syncplay_room_code_field'),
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
                              : () {
                                  _persistServerUrlIfNonEmpty();
                                  unawaited(
                                    c.createAndJoinRoom(
                                      serverBaseUrl: _serverCtrl.text,
                                      mediaId: widget.mediaId,
                                      title: widget.title,
                                    ),
                                  );
                                },
                          icon: const Icon(Icons.add_circle_outline_rounded),
                          label: Text(l10n.syncPlayCreateRoom),
                        ),
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () {
                                  _persistServerUrlIfNonEmpty();
                                  unawaited(
                                    c.joinRoom(
                                      serverBaseUrl: _serverCtrl.text,
                                      roomCode: _codeCtrl.text,
                                    ),
                                  );
                                },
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
