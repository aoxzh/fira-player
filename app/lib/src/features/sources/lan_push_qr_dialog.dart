// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// Ephemeral QR-Code LAN Phone Push & Diagnostics Export modal.
// Uses existing pure-Dart `FiraQrCodeView` (zero new pub dependencies).
// Ties `lan_push:start` / `lan_push:stop` strictly to dialog mount/dispose.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../anime/community_sources_consent.dart' show kFiraIsAppStoreBuild;
import '../library/media_share_sheet.dart' show FiraQrCodeView;
import '../settings/settings_card_primitives.dart' show SettingsIconBadge;

/// Zero-FRB RPC constants matching `core/crates/fira-core/src/lan_push.rs`.
const String kFiraCmdLanPushStart = '__fira_cmd__:lan_push:start';
const String kFiraCmdLanPushStop = '__fira_cmd__:lan_push:stop';
const String kFiraCmdResultLanPushStart = '__fira_cmd_result__:lan_push:start';
const String kFiraQueryLanPushPoll = '__fira_query__:lan_push:poll';

/// Operating mode of [LanPushQrDialog].
enum LanPushDialogMode {
  push,
  diagnostics,
}

/// Validated payload received from a phone browser over LAN push.
@immutable
class LanPushPayload {
  const LanPushPayload({
    required this.id,
    required this.kind,
    required this.value,
    this.fileName,
  });

  final int id;
  final String kind;
  final String value;
  final String? fileName;

  factory LanPushPayload.fromJson(Map<String, dynamic> json) => LanPushPayload(
    id: (json['id'] as num?)?.toInt() ?? 0,
    kind: (json['kind'] ?? '').toString(),
    value: (json['value'] ?? '').toString(),
    fileName: json['file_name']?.toString(),
  );
}

/// Session descriptor returned by `lan_push:start`.
@immutable
class LanPushSession {
  const LanPushSession({
    required this.url,
    required this.expiresAtMs,
    this.port,
    this.allowIptv = false,
  });

  final String url;
  final int expiresAtMs;
  final int? port;
  final bool allowIptv;

  factory LanPushSession.fromJson(Map<String, dynamic> json) => LanPushSession(
    url: (json['url'] ?? '').toString(),
    expiresAtMs: (json['expires_at_ms'] as num?)?.toInt() ?? 0,
    port: (json['port'] as num?)?.toInt(),
    allowIptv: json['allow_iptv'] == true,
  );
}

/// Opens the ephemeral QR-code LAN phone push or diagnostics export modal.
Future<void> showLanPushQrDialog(
  BuildContext context, {
  required FiraCoreService core,
  LanPushDialogMode mode = LanPushDialogMode.push,
  String? diagnosticsMarkdown,
  bool? allowIptv,
  ValueChanged<LanPushPayload>? onPayloadReceived,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => LanPushQrDialog(
      core: core,
      mode: mode,
      diagnosticsMarkdown: diagnosticsMarkdown,
      allowIptv: allowIptv ?? !kFiraIsAppStoreBuild,
      onPayloadReceived: onPayloadReceived,
    ),
  );
}

/// Dialog widget managing the ephemeral `lan_push` HTTP listener lifecycle.
class LanPushQrDialog extends StatefulWidget {
  const LanPushQrDialog({
    super.key,
    required this.core,
    this.mode = LanPushDialogMode.push,
    this.diagnosticsMarkdown,
    this.allowIptv = !kFiraIsAppStoreBuild,
    this.onPayloadReceived,
    this.pollInterval = const Duration(milliseconds: 1200),
  });

  final FiraCoreService core;
  final LanPushDialogMode mode;
  final String? diagnosticsMarkdown;
  final bool allowIptv;
  final ValueChanged<LanPushPayload>? onPayloadReceived;
  final Duration pollInterval;

  @override
  State<LanPushQrDialog> createState() => _LanPushQrDialogState();
}

class _LanPushQrDialogState extends State<LanPushQrDialog> {
  LanPushSession? _session;
  String? _errorText;
  bool _loading = true;
  bool _polling = false;
  bool _stopped = false;
  Timer? _pollTimer;
  final List<LanPushPayload> _received = <LanPushPayload>[];

  @override
  void initState() {
    super.initState();
    unawaited(_startSession());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (!_stopped) {
      _stopped = true;
      unawaited(_stopSessionSilently());
    }
    super.dispose();
  }

  Future<void> _stopSessionSilently() async {
    try {
      await widget.core.setSetting(kFiraCmdLanPushStop, '{}');
    } catch (_) {
      // Listener teardown must never throw from dispose().
    }
  }

  Future<void> _startSession() async {
    setState(() {
      _loading = true;
      _errorText = null;
      _session = null;
    });
    _stopped = false;
    try {
      final startPayload = jsonEncode({
        'mode': widget.mode == LanPushDialogMode.diagnostics
            ? 'diagnostics'
            : 'push',
        'allow_iptv': widget.mode == LanPushDialogMode.push && widget.allowIptv,
        if (widget.diagnosticsMarkdown != null)
          'diagnostics_markdown': widget.diagnosticsMarkdown,
      });
      await widget.core.setSetting(kFiraCmdLanPushStart, startPayload);
      final raw = await widget.core.getSetting(kFiraCmdResultLanPushStart);
      if (!mounted) {
        unawaited(_stopSessionSilently());
        return;
      }
      if (raw == null || raw.trim().isEmpty) {
        throw StateError('LAN push server returned no session URL');
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw StateError('Malformed LAN push session payload');
      }
      final session = LanPushSession.fromJson(decoded);
      if (session.url.trim().isEmpty) {
        throw StateError('Empty LAN push session URL');
      }
      setState(() {
        _session = session;
        _loading = false;
      });
      if (widget.mode == LanPushDialogMode.push) {
        _pollTimer?.cancel();
        _pollTimer = Timer.periodic(
          widget.pollInterval,
          (_) => unawaited(_pollOnce()),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorText = e.toString();
      });
    }
  }

  Future<void> _pollOnce() async {
    if (_polling || _stopped || !mounted) return;
    _polling = true;
    try {
      final raw = await widget.core.getSetting(kFiraQueryLanPushPoll);
      if (!mounted || raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List || decoded.isEmpty) return;
      final incoming = decoded
          .whereType<Map<String, dynamic>>()
          .map(LanPushPayload.fromJson)
          .toList(growable: false);
      if (incoming.isEmpty) return;
      setState(() {
        _received.addAll(incoming);
      });
      for (final item in incoming) {
        widget.onPayloadReceived?.call(item);
      }
      if (mounted) {
        final firstKind = _kindLabel(incoming.last.kind);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            // TODO(l10n): lanPushReceivedToast
            content: Text('Received from phone: $firstKind'),
          ),
        );
      }
    } catch (_) {
      // Transient poll errors are ignored while dialog stays open.
    } finally {
      _polling = false;
    }
  }

  String _kindLabel(String kind) => switch (kind) {
    'stream_url' => 'Stream URL',
    'iptv_url' => 'IPTV URL',
    'iptv_text' => 'IPTV Playlist',
    'subtitle_file' => 'Subtitle',
    'server_url' => 'Server URL',
    'tmdb_key' => 'TMDB Key',
    _ => kind,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final isDiagnostics = widget.mode == LanPushDialogMode.diagnostics;

    // TODO(l10n): lanPushTitle / crashBlackboxQrExport
    final title = isDiagnostics
        ? 'Scan QR to Export to Phone'
        : 'Send from Phone (LAN QR)';
    // TODO(l10n): lanPushSubtitle / lanPushScanHint
    final subtitle = isDiagnostics
        ? 'Open this link on a phone on the same Wi-Fi to view and copy the sanitized Markdown report.'
        : 'Scan with your phone camera on the same Wi-Fi to send URLs, subtitles, server addresses, or a TMDB key.';

    return Dialog(
      key: const Key('lan_push_qr_dialog'),
      backgroundColor: colors.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FiraRadius.card),
        side: BorderSide(color: colors.hairlineBorder, width: 0.75),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(FiraSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  SettingsIconBadge(
                    icon: isDiagnostics
                        ? Icons.health_and_safety_outlined
                        : Icons.qr_code_2_rounded,
                    tint: colors.onSurfaceVariant,
                    size: 28,
                    iconSize: 20,
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      title,
                      style: textTheme.titleMedium?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        subtitle,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.md),
                      Center(
                        child: _loading
                            ? const Padding(
                                padding: EdgeInsets.symmetric(
                                  vertical: FiraSpacing.xxl,
                                ),
                                child: CircularProgressIndicator(),
                              )
                            : _errorText != null
                            ? Container(
                                key: const Key('lan_push_error_box'),
                                width: double.infinity,
                                padding: const EdgeInsets.all(FiraSpacing.md),
                                decoration: BoxDecoration(
                                  color: colors.surfaceVariant,
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.control,
                                  ),
                                  border: Border.all(
                                    color: colors.danger,
                                    width: 0.75,
                                  ),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _errorText!,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colors.danger,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: FiraSpacing.sm),
                                    OutlinedButton.icon(
                                      onPressed: _startSession,
                                      icon: const Icon(
                                        Icons.refresh_rounded,
                                        size: 16,
                                      ),
                                      // TODO(l10n): lanPushRetry
                                      label: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  FiraQrCodeView(
                                    key: const Key('lan_push_qr_code'),
                                    data: _session!.url,
                                    dimension: 204,
                                  ),
                                  const SizedBox(height: FiraSpacing.md),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: FiraSpacing.md,
                                      vertical: FiraSpacing.sm,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.surfaceVariant,
                                      borderRadius: BorderRadius.circular(
                                        FiraRadius.control,
                                      ),
                                      border: Border.all(
                                        color: colors.hairlineBorder,
                                        width: 0.75,
                                      ),
                                    ),
                                    child: SelectableText(
                                      _session!.url,
                                      maxLines: 2,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colors.onSurfaceVariant,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                      if (_received.isNotEmpty) ...[
                        const SizedBox(height: FiraSpacing.md),
                        Wrap(
                          spacing: FiraSpacing.xs,
                          runSpacing: FiraSpacing.xs,
                          children: [
                            for (final item in _received.take(6))
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: FiraSpacing.sm,
                                  vertical: FiraSpacing.xs,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.surfaceVariant,
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.pill,
                                  ),
                                  border: Border.all(
                                    color: colors.success,
                                    width: 0.75,
                                  ),
                                ),
                                child: Text(
                                  item.fileName != null
                                      ? '${_kindLabel(item.kind)}: ${item.fileName}'
                                      : _kindLabel(item.kind),
                                  style: textTheme.labelSmall?.copyWith(
                                    color: colors.success,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: FiraSpacing.md),
                      Text(
                        // TODO(l10n): lanPushSecurityNote
                        'One-time 192-bit token on local Wi-Fi only. Port closes immediately when this dialog closes.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (_session != null)
                    TextButton.icon(
                      key: const Key('lan_push_copy_url_btn'),
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: _session!.url),
                        );
                        if (context.mounted) {
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                            SnackBar(content: Text(l10n.commonCopied)),
                          );
                        }
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: Text(l10n.commonCopy),
                    ),
                  const SizedBox(width: FiraSpacing.sm),
                  FilledButton(
                    key: const Key('lan_push_close_btn'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.connectClose),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
