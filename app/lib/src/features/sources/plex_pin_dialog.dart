// Plex PIN / 网页扫码授权向导（移植自 Lekis plex_pin_dialog）：
// 向 plex.tv 申请 4 位短码，展示授权链接与一键浏览器打开按钮，每 2.5 秒自动轮询；
// 授权成功后 token 仅写入系统钥匙串（Dart 侧只拿 credentialRef），并拉取账号下的
// Plex Media Server 列表，点选一台即可回填地址与凭据引用。

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/external_url.dart';
import '../../theme/theme.dart';

/// Plex PIN 授权后选定的服务器。
class PlexServerSelection {
  const PlexServerSelection({
    required this.name,
    required this.url,
    required this.credentialRef,
  });

  final String name;
  final String url;
  final String credentialRef;
}

/// 打开 Plex PIN 授权对话框；成功返回选中服务器，取消返回 null。
Future<PlexServerSelection?> showPlexPinDialog(BuildContext context) {
  return showDialog<PlexServerSelection>(
    context: context,
    builder: (_) => const _PlexPinDialog(),
  );
}

class _PlexPinDialog extends ConsumerStatefulWidget {
  const _PlexPinDialog();

  @override
  ConsumerState<_PlexPinDialog> createState() => _PlexPinDialogState();
}

class _PlexPinDialogState extends ConsumerState<_PlexPinDialog> {
  FiraPlexPin? _pin;
  String? _accountCredRef;
  List<FiraPlexResource> _servers = const [];
  String? _error;
  bool _loading = true;
  bool _polling = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_startPin());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _startPin() async {
    _timer?.cancel();
    setState(() {
      _loading = true;
      _error = null;
      _pin = null;
      _accountCredRef = null;
      _servers = const [];
    });
    try {
      final pin = await ref.read(firaCoreProvider).plexCreatePin();
      if (!mounted) return;
      setState(() {
        _pin = pin;
        _loading = false;
      });
      _timer = Timer.periodic(
        const Duration(milliseconds: 2500),
        (_) => unawaited(_poll()),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _poll() async {
    final pin = _pin;
    if (pin == null || _polling || _accountCredRef != null || !mounted) return;
    _polling = true;
    try {
      final status = await ref
          .read(firaCoreProvider)
          .plexPollPin(pinId: pin.id, clientIdentifier: pin.clientIdentifier);
      if (!mounted) return;
      final credRef = status.credentialRef;
      if (status.authorized && credRef != null && credRef.isNotEmpty) {
        _timer?.cancel();
        setState(() {
          _accountCredRef = credRef;
          _loading = true;
        });
        await _discover(credRef, pin.clientIdentifier);
      } else if (status.authorized &&
          (status.credentialRef == null || status.credentialRef!.isEmpty)) {
        _timer?.cancel();
        setState(() {
          _loading = false;
          _error = 'Plex authorization did not return a credential';
        });
      } else if (status.expiresIn <= 0) {
        _timer?.cancel();
        setState(() {
          _pin = null;
          _error = AppLocalizations.of(context).plexPinExpired;
        });
      }
    } catch (_) {
      // 网络短暂抖动不中断轮询。
    } finally {
      _polling = false;
    }
  }

  Future<void> _discover(String credRef, String clientIdentifier) async {
    try {
      final servers = await ref
          .read(firaCoreProvider)
          .plexDiscoverResources(
            credentialRef: credRef,
            clientIdentifier: clientIdentifier,
          );
      if (!mounted) return;
      setState(() {
        _servers = servers;
        _loading = false;
        if (servers.isEmpty) {
          _error = AppLocalizations.of(context).plexPinNoServers;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  Future<void> _copy(String text, AppLocalizations l10n) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(l10n.commonCopied)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final pin = _pin;

    return AlertDialog(
      title: Text(l10n.plexPinTitle),
      content: SizedBox(
        width: 460,
        child: _loading
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
              )
            : _error != null && _servers.isEmpty
            ? Text(_error!, style: TextStyle(color: colors.danger))
            : _servers.isNotEmpty
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l10n.plexPinChooseServer),
                  const SizedBox(height: FiraSpacing.md),
                  for (final srv in _servers)
                    for (final conn in srv.connections)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.dns_outlined),
                        title: Text(srv.name),
                        subtitle: Text(
                          conn,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => Navigator.of(context).pop(
                          PlexServerSelection(
                            name: srv.name,
                            url: conn,
                            credentialRef: srv.credentialRef,
                          ),
                        ),
                      ),
                ],
              )
            : pin == null
            ? const SizedBox.shrink()
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l10n.plexPinHint),
                  const SizedBox(height: FiraSpacing.lg),
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    decoration: BoxDecoration(
                      color: colors.surfaceVariant,
                      borderRadius: BorderRadius.circular(FiraRadius.md),
                    ),
                    alignment: Alignment.center,
                    child: SelectableText(
                      pin.code.split('').join('  '),
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.md),
                  Wrap(
                    spacing: FiraSpacing.sm,
                    runSpacing: FiraSpacing.sm,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: () =>
                            unawaited(openExternalUrl(pin.authUrl)),
                        icon: const Icon(Icons.open_in_browser_rounded),
                        label: Text(l10n.plexPinOpen),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => unawaited(_copy(pin.code, l10n)),
                        icon: const Icon(Icons.copy_rounded),
                        label: Text(l10n.plexPinCopyCode),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => unawaited(_copy(pin.authUrl, l10n)),
                        icon: const Icon(Icons.link_rounded),
                        label: Text(l10n.plexPinCopyLink),
                      ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.md),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: FiraSpacing.sm),
                      Flexible(
                        child: Text(
                          l10n.plexPinWaiting,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
      ),
      actions: [
        if (_error != null)
          TextButton(
            onPressed: _startPin,
            child: Text(l10n.plexPinRetry),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.serverCancel),
        ),
      ],
    );
  }
}
