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
import '../plugins/plugin_l10n.dart' show pluginText;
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
    this.allowCommunitySource = false,
  });

  final String url;
  final int expiresAtMs;
  final int? port;
  final bool allowIptv;
  final bool allowCommunitySource;

  factory LanPushSession.fromJson(Map<String, dynamic> json) => LanPushSession(
    url: (json['url'] ?? '').toString(),
    expiresAtMs: (json['expires_at_ms'] as num?)?.toInt() ?? 0,
    port: (json['port'] as num?)?.toInt(),
    allowIptv: json['allow_iptv'] == true,
    allowCommunitySource: json['allow_community_source'] == true,
  );
}

/// Opens the ephemeral QR-code LAN phone push or diagnostics export modal.
Future<void> showLanPushQrDialog(
  BuildContext context, {
  required FiraCoreService core,
  LanPushDialogMode mode = LanPushDialogMode.push,
  String? diagnosticsMarkdown,
  bool? allowIptv,
  bool allowCommunitySource = false,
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
      allowCommunitySource: allowCommunitySource,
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
    this.allowCommunitySource = false,
    this.onPayloadReceived,
    this.pollInterval = const Duration(milliseconds: 1200),
    this.nowProvider,
  });

  final FiraCoreService core;
  final LanPushDialogMode mode;
  final String? diagnosticsMarkdown;
  final bool allowIptv;
  final bool allowCommunitySource;
  final ValueChanged<LanPushPayload>? onPayloadReceived;
  final Duration pollInterval;
  final DateTime Function()? nowProvider;

  @override
  State<LanPushQrDialog> createState() => _LanPushQrDialogState();
}

class _LanPushQrDialogState extends State<LanPushQrDialog> {
  LanPushSession? _session;
  String? _errorText;
  bool _loading = true;
  bool _expired = false;
  int _remainingSeconds = 0;
  bool _polling = false;
  bool _stopped = false;
  Timer? _pollTimer;
  Timer? _expiryTimer;
  final List<LanPushPayload> _received = <LanPushPayload>[];

  DateTime _now() => (widget.nowProvider ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    unawaited(_startSession());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _expiryTimer?.cancel();
    _expiryTimer = null;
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

  String _sanitizeStartError(Object e) {
    final raw = '$e'.trim();
    final firstLine = raw.split('\n').first.trim();
    final stripped = firstLine.replaceFirst(
      RegExp(r'^(?:StateError|Bad state|FormatException|Exception):\s*'),
      '',
    );
    return stripped.length > 160 ? '${stripped.substring(0, 160)}…' : stripped;
  }

  void _updateCountdown(LanPushSession session) {
    if (session.expiresAtMs <= 0) {
      _remainingSeconds = 0;
      return;
    }
    final remainingMs = session.expiresAtMs - _now().millisecondsSinceEpoch;
    if (remainingMs <= 0) {
      _handleExpired();
      return;
    }
    final nextSec = (remainingMs / 1000).ceil();
    if (mounted && nextSec != _remainingSeconds) {
      setState(() => _remainingSeconds = nextSec);
    }
  }

  void _handleExpired() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    if (!_stopped) {
      _stopped = true;
      unawaited(_stopSessionSilently());
    }
    if (mounted) {
      setState(() {
        _expired = true;
        _remainingSeconds = 0;
      });
    }
  }

  String _formatCountdown(int seconds) {
    final mins = seconds ~/ 60;
    final secs = seconds % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  Future<void> _startSession() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    setState(() {
      _loading = true;
      _errorText = null;
      _expired = false;
      _remainingSeconds = 0;
      _session = null;
    });
    _stopped = false;
    try {
      final startPayload = jsonEncode({
        'mode': widget.mode == LanPushDialogMode.diagnostics
            ? 'diagnostics'
            : 'push',
        'allow_iptv': widget.mode == LanPushDialogMode.push && widget.allowIptv,
        'allow_community_source':
            widget.mode == LanPushDialogMode.push &&
            widget.allowCommunitySource,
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
      final initialRemMs = session.expiresAtMs > 0
          ? session.expiresAtMs - _now().millisecondsSinceEpoch
          : 0;
      if (session.expiresAtMs > 0 && initialRemMs <= 0) {
        setState(() {
          _session = session;
          _loading = false;
        });
        _handleExpired();
        return;
      }
      setState(() {
        _session = session;
        _loading = false;
        _remainingSeconds = session.expiresAtMs > 0
            ? (initialRemMs / 1000).ceil()
            : 0;
      });
      if (session.expiresAtMs > 0) {
        _expiryTimer = Timer.periodic(
          const Duration(seconds: 1),
          (_) => _updateCountdown(session),
        );
      }
      if (widget.mode == LanPushDialogMode.push) {
        _pollTimer = Timer.periodic(
          widget.pollInterval,
          (_) => unawaited(_pollOnce()),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorText = _sanitizeStartError(e);
      });
    }
  }

  Future<void> _pollOnce() async {
    if (_polling || _stopped || _expired || !mounted) return;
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
        final firstKind = _kindLabel(context, incoming.last.kind);
        final optL10n = Localizations.of<AppLocalizations>(
          context,
          AppLocalizations,
        );
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              optL10n?.lanPushReceivedToast(firstKind) ??
                  'Received from phone: $firstKind',
            ),
          ),
        );
      }
    } catch (_) {
      // Transient poll errors are ignored while dialog stays open.
    } finally {
      _polling = false;
    }
  }

  String _kindLabel(BuildContext context, String kind) => switch (kind) {
    // TODO(l10n-051): migrate lanPushKind* labels to ARB
    'stream_url' => pluginText(
      context,
      en: 'Stream URL',
      zhHans: '流媒体链接',
      zhHant: '串流連結',
      ja: 'ストリーム URL',
    ),
    'iptv_url' => pluginText(
      context,
      en: 'IPTV URL',
      zhHans: 'IPTV 链接',
      zhHant: 'IPTV 連結',
      ja: 'IPTV URL',
    ),
    'iptv_text' => pluginText(
      context,
      en: 'IPTV Playlist',
      zhHans: 'IPTV 播放列表',
      zhHant: 'IPTV 播放清單',
      ja: 'IPTV プレイリスト',
    ),
    'community_source' => pluginText(
      context,
      en: 'Community Source',
      zhHans: '社区源',
      zhHant: '社群來源',
      ja: 'コミュニティソース',
    ),
    'subtitle_file' => pluginText(
      context,
      en: 'Subtitle',
      zhHans: '字幕文件',
      zhHant: '字幕檔案',
      ja: '字幕',
    ),
    'server_url' => pluginText(
      context,
      en: 'Server URL',
      zhHans: '服务器地址',
      zhHant: '伺服器位址',
      ja: 'サーバー URL',
    ),
    'tmdb_key' => pluginText(
      context,
      en: 'TMDB Key',
      zhHans: 'TMDB 密钥',
      zhHant: 'TMDB 金鑰',
      ja: 'TMDB キー',
    ),
    _ => kind,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final isDiagnostics = widget.mode == LanPushDialogMode.diagnostics;

    final title = isDiagnostics
        ? l10n.crashBlackboxQrTitle
        : l10n.lanPushTitle;
    final subtitle = isDiagnostics
        ? l10n.lanPushScanHint
        : l10n.lanPushSubtitle;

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
                                      label: Text(l10n.lanPushRetry),
                                    ),
                                  ],
                                ),
                              )
                            : _expired
                            ? Container(
                                key: const Key('lan_push_expired_box'),
                                width: double.infinity,
                                padding: const EdgeInsets.all(FiraSpacing.md),
                                decoration: BoxDecoration(
                                  color: colors.surfaceVariant,
                                  borderRadius: BorderRadius.circular(
                                    FiraRadius.control,
                                  ),
                                  border: Border.all(
                                    color: colors.warning,
                                    width: 0.75,
                                  ),
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.timer_off_outlined,
                                      size: 28,
                                      color: colors.warning,
                                    ),
                                    const SizedBox(height: FiraSpacing.xs),
                                    Text(
                                      // TODO(l10n-051): migrate lanPushSessionExpired to ARB
                                      pluginText(
                                        context,
                                        en: 'QR session expired for security.',
                                        zhHans: '安全起见，二维码会话已过期。',
                                        zhHant: '基於安全考量，QR Code 工作階段已過期。',
                                        ja: 'セキュリティのため QR セッションの有効期限が切れました。',
                                      ),
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colors.onSurface,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: FiraSpacing.sm),
                                    FilledButton.icon(
                                      key: const Key('lan_push_regenerate_btn'),
                                      onPressed: _startSession,
                                      icon: const Icon(
                                        Icons.refresh_rounded,
                                        size: 16,
                                      ),
                                      label: Text(
                                        // TODO(l10n-051): migrate lanPushRegenerateBtn to ARB
                                        pluginText(
                                          context,
                                          en: 'Regenerate QR',
                                          zhHans: '重新生成二维码',
                                          zhHant: '重新產生 QR Code',
                                          ja: 'QR を再生成',
                                        ),
                                      ),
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
                                  if (_remainingSeconds > 0) ...[
                                    const SizedBox(height: FiraSpacing.xs),
                                    Row(
                                      key: const Key('lan_push_expiry_countdown'),
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.schedule_rounded,
                                          size: 14,
                                          color: _remainingSeconds <= 60
                                              ? colors.warning
                                              : colors.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: FiraSpacing.xxs),
                                        Text(
                                          // TODO(l10n-051): migrate lanPushExpiresIn to ARB
                                          pluginText(
                                            context,
                                            en: 'Expires in ${_formatCountdown(_remainingSeconds)}',
                                            zhHans: '剩余有效时间 ${_formatCountdown(_remainingSeconds)}',
                                            zhHant: '剩餘有效時間 ${_formatCountdown(_remainingSeconds)}',
                                            ja: '有効期限まで ${_formatCountdown(_remainingSeconds)}',
                                          ),
                                          style: textTheme.labelSmall?.copyWith(
                                            color: _remainingSeconds <= 60
                                                ? colors.warning
                                                : colors.onSurfaceVariant,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                  const SizedBox(height: FiraSpacing.sm),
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
                                      ? '${_kindLabel(context, item.kind)}: ${item.fileName}'
                                      : _kindLabel(context, item.kind),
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
                        l10n.lanPushSecurityNote,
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
                  if (_session != null && !_expired)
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
