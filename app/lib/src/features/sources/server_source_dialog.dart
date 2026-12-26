// 媒体服务器源（Jellyfin / Emby / Plex）登录与配置对话框：
// - Jellyfin / Emby：用户名密码经核心换取 AccessToken，仅把 credentialRef 写入源配置；
// - Plex：支持 Lekis 风格 PIN 网页授权自动发现服务器，或手动粘贴 X-Plex-Token；
// - 密码/token 永不回传 UI 或明文落盘，统一加密保存在系统钥匙串。

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'plex_pin_dialog.dart';
import 'tls_certificate_guard.dart';

/// 打开媒体服务器添加/编辑对话框；保存成功返回源 ID。
Future<int?> showServerSourceDialog(
  BuildContext context, {
  FiraSource? existing,
  ValueChanged<bool>? onDirectModeChanged,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _ServerSourceDialog(
      existing: existing,
      onDirectModeChanged: onDirectModeChanged,
    ),
  );
}

class _ServerSourceDialog extends ConsumerStatefulWidget {
  const _ServerSourceDialog({
    this.existing,
    this.onDirectModeChanged,
  });

  final FiraSource? existing;
  final ValueChanged<bool>? onDirectModeChanged;

  @override
  ConsumerState<_ServerSourceDialog> createState() =>
      _ServerSourceDialogState();
}

class _ServerSourceDialogState extends ConsumerState<_ServerSourceDialog> {
  late String _kind;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _addrCtrl;
  final List<TextEditingController> _extraAddrCtrls = [];
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _tokenCtrl;

  String? _credRef;
  bool _credSaved = false;
  bool _needFreshLogin = false;
  bool _directMode = false;
  bool _allowInsecureTls = false;
  bool _testing = false;
  bool _saving = false;
  bool _signingIn = false;
  String? _statusMessage;
  bool _statusOk = false;

  bool get _isEdit => widget.existing != null;
  bool get _isPlex => _kind == 'plex';
  bool get _isJellyfin => _kind == 'jellyfin' || _kind == 'emby';
  bool get _busy => _saving || _testing || _signingIn;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _kind = isMediaServerKind(existing.kind) ? existing.kind : 'jellyfin';
      _nameCtrl = TextEditingController(text: existing.name);
      _addrCtrl = TextEditingController(
        text: existing.addresses.isNotEmpty ? existing.addresses.first : '',
      );
      if (existing.addresses.length > 1) {
        for (final extra in existing.addresses.skip(1)) {
          _extraAddrCtrls.add(TextEditingController(text: extra));
        }
      } else {
        _extraAddrCtrls.add(TextEditingController());
      }
      _userCtrl = TextEditingController(text: existing.username ?? '');
      _credRef = existing.credentialRef;
      _credSaved = existing.hasSavedCredential;
      _directMode = existing.scanMode == 'direct';
      _allowInsecureTls = existing.allowInsecureTls;
    } else {
      _kind = 'jellyfin';
      _nameCtrl = TextEditingController();
      _addrCtrl = TextEditingController();
      _extraAddrCtrls.add(TextEditingController());
      _userCtrl = TextEditingController();
      _directMode = false;
    }
    _passCtrl = TextEditingController();
    _tokenCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _addrCtrl.dispose();
    for (final c in _extraAddrCtrls) {
      c.dispose();
    }
    _userCtrl.dispose();
    _passCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  static String _normalizeUrl(String rawInput) {
    final raw = rawInput.trim();
    if (raw.isEmpty) return '';
    if (raw.startsWith('http://') || raw.startsWith('https://')) return raw;
    return 'http://$raw';
  }

  String _normalizeAddress() => _normalizeUrl(_addrCtrl.text);

  List<String> _normalizedExtraAddresses(String primary) {
    final seen = <String>{if (primary.isNotEmpty) primary};
    final extras = <String>[];
    for (final ctrl in _extraAddrCtrls) {
      final normalized = _normalizeUrl(ctrl.text);
      if (normalized.isNotEmpty && seen.add(normalized)) {
        extras.add(normalized);
      }
    }
    return extras;
  }

  String? get _username {
    if (_isPlex) return null;
    final u = _userCtrl.text.trim();
    return u.isEmpty ? null : u;
  }

  Future<void> _signInJellyfin(AppLocalizations l10n) async {
    final addr = _normalizeAddress();
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    if (addr.isEmpty || user.isEmpty || pass.isEmpty) {
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.serverSignInRequired;
      });
      return;
    }
    setState(() {
      _signingIn = true;
      _statusMessage = null;
    });
    try {
      final credRef = await ref
          .read(firaCoreProvider)
          .loginServer(
            kind: _kind,
            address: addr,
            username: user,
            password: pass,
            allowInsecureTls: _allowInsecureTls,
          );
      if (!mounted) return;
      setState(() {
        _signingIn = false;
        _credRef = credRef;
        _credSaved = true;
        _needFreshLogin = false;
        _passCtrl.clear();
        _statusOk = true;
        _statusMessage = l10n.serverSignedIn;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _signingIn = false;
        _statusOk = false;
        _statusMessage = '$e';
      });
      if (!_allowInsecureTls && isTlsCertificateError(e)) {
        final confirmed = await showInsecureTlsConfirmDialog(
          context,
          endpointLabel: addr,
          errorDetail: '$e',
        );
        if (confirmed && mounted) {
          setState(() => _allowInsecureTls = true);
          await _signInJellyfin(l10n);
        }
      }
    }
  }

  Future<void> _signInPlex(AppLocalizations l10n) async {
    final picked = await showPlexPinDialog(context);
    if (picked == null || !mounted) return;
    setState(() {
      _credRef = picked.credentialRef;
      _credSaved = true;
      _needFreshLogin = false;
      _addrCtrl.text = picked.url;
      if (_nameCtrl.text.trim().isEmpty) {
        _nameCtrl.text = picked.name;
      }
      _statusOk = true;
      _statusMessage = '${l10n.serverSignedIn} (${picked.name})';
    });
  }

  Future<void> _testConnection(AppLocalizations l10n) async {
    final addr = _normalizeAddress();
    if (addr.isEmpty) {
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.serverAddressRequired;
      });
      return;
    }
    String? password;
    String? credRef;
    if (_isPlex) {
      if (_tokenCtrl.text.trim().isNotEmpty) {
        password = _tokenCtrl.text.trim();
      } else {
        credRef = _credRef;
      }
    } else if (_passCtrl.text.isNotEmpty && (_needFreshLogin || _credRef == null)) {
      password = _passCtrl.text;
    } else {
      credRef = _credRef;
    }
    if (password == null && (credRef == null || credRef.isEmpty)) {
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.serverSignInRequired;
      });
      return;
    }
    setState(() {
      _testing = true;
      _statusMessage = null;
    });
    try {
      await ref
          .read(firaCoreProvider)
          .testSource(
            kind: _kind,
            address: addr,
            username: _username,
            password: password,
            credentialRef: credRef,
            allowInsecureTls: _allowInsecureTls,
          );
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusOk = true;
        _statusMessage = l10n.serverTestOk;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusOk = false;
        _statusMessage = '$e';
      });
      if (!_allowInsecureTls && isTlsCertificateError(e)) {
        final confirmed = await showInsecureTlsConfirmDialog(
          context,
          endpointLabel: addr,
          errorDetail: '$e',
        );
        if (confirmed && mounted) {
          setState(() => _allowInsecureTls = true);
          await _testConnection(l10n);
        }
      }
    }
  }

  Future<String?> _resolveCredential(
    AppLocalizations l10n,
    FiraCoreService core,
  ) async {
    if (_isPlex) {
      final token = _tokenCtrl.text.trim();
      if (token.isNotEmpty) {
        return core.storeCredential(token);
      }
      if (_credRef != null && _credRef!.isNotEmpty) return _credRef;
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.serverSignInRequired;
      });
      return null;
    }
    if (_credRef != null && _credRef!.isNotEmpty && !_needFreshLogin) {
      return _credRef;
    }
    final addr = _normalizeAddress();
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    if (addr.isEmpty || user.isEmpty || pass.isEmpty) {
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.serverSignInRequired;
      });
      return null;
    }
    setState(() => _signingIn = true);
    try {
      final credRef = await core.loginServer(
        kind: _kind,
        address: addr,
        username: user,
        password: pass,
        allowInsecureTls: _allowInsecureTls,
      );
      if (mounted) {
        setState(() {
          _signingIn = false;
          _credRef = credRef;
          _credSaved = true;
          _needFreshLogin = false;
          _passCtrl.clear();
        });
      }
      return credRef;
    } catch (e) {
      if (mounted) {
        setState(() {
          _signingIn = false;
          _statusOk = false;
          _statusMessage = '$e';
        });
        if (!_allowInsecureTls && isTlsCertificateError(e)) {
          final confirmed = await showInsecureTlsConfirmDialog(
            context,
            endpointLabel: addr,
            errorDetail: '$e',
          );
          if (confirmed && mounted) {
            setState(() => _allowInsecureTls = true);
            return _resolveCredential(l10n, core);
          }
        }
      }
      return null;
    }
  }

  Future<void> _save(AppLocalizations l10n) async {
    final addr = _normalizeAddress();
    if (addr.isEmpty || !addr.startsWith('http')) {
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.serverAddressRequired;
      });
      return;
    }
    setState(() {
      _saving = true;
      _statusMessage = null;
    });
    final core = ref.read(firaCoreProvider);
    try {
      final credRef = await _resolveCredential(l10n, core);
      if (credRef == null || credRef.isEmpty) {
        if (mounted) setState(() => _saving = false);
        return;
      }
      final name = _nameCtrl.text.trim().isEmpty
          ? (_isPlex ? 'Plex' : _kind.toUpperCase())
          : _nameCtrl.text.trim();
      final extras = _normalizedExtraAddresses(addr);
      int? resultId;
      if (_isEdit) {
        final existing = widget.existing!;
        await core.updateSource(
          sourceId: existing.id,
          kind: _kind,
          name: name,
          addresses: [addr, ...extras],
          username: _username,
          existingCredentialRef: credRef,
          allowInsecureTls: _allowInsecureTls,
        );
        resultId = existing.id;
        final oldRef = existing.credentialRef;
        if (oldRef != null && oldRef.isNotEmpty && oldRef != credRef) {
          await core.deleteCredential(oldRef);
        }
      } else {
        resultId = await core.addSource(
          kind: _kind,
          name: name,
          address: addr,
          extraAddresses: extras,
          username: _username,
          credentialRef: credRef,
          allowInsecureTls: _allowInsecureTls,
        );
      }
      if (resultId != null) {
        if (_directMode) {
          await core.setSourceScanMode(resultId, 'direct');
        } else if (_isEdit && widget.existing!.scanMode == 'direct') {
          await core.setSourceScanMode(resultId, 'all');
        }
      }
      widget.onDirectModeChanged?.call(_directMode);
      if (mounted) Navigator.of(context).pop(resultId);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _statusOk = false;
        _statusMessage = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;

    return AlertDialog(
      title: Text(
        _isEdit ? l10n.serverDialogTitleEdit : l10n.serverDialogTitleAdd,
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_isEdit) ...[
                DropdownButtonFormField<String>(
                  initialValue: _kind,
                  decoration: InputDecoration(labelText: l10n.serverKind),
                  items: const [
                    DropdownMenuItem(value: 'jellyfin', child: Text('Jellyfin')),
                    DropdownMenuItem(value: 'emby', child: Text('Emby')),
                    DropdownMenuItem(value: 'plex', child: Text('Plex')),
                  ],
                  onChanged: _busy
                      ? null
                      : (v) {
                          if (v == null) return;
                          setState(() {
                            _kind = v;
                            _credRef = null;
                            _credSaved = false;
                            _needFreshLogin = false;
                            _passCtrl.clear();
                            _tokenCtrl.clear();
                            _statusMessage = null;
                          });
                        },
                ),
                const SizedBox(height: FiraSpacing.md),
              ],
              TextField(
                key: const Key('server_primary_address'),
                controller: _addrCtrl,
                enabled: !_busy,
                decoration: InputDecoration(
                  labelText: l10n.serverAddress,
                  hintText: l10n.serverAddressHint,
                ),
              ),
              const SizedBox(height: FiraSpacing.xs),
              for (var i = 0; i < _extraAddrCtrls.length; i++) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: Key('server_remote_address_$i'),
                        controller: _extraAddrCtrls[i],
                        enabled: !_busy,
                        decoration: InputDecoration(
                          labelText: i == 0
                              ? l10n.serverRemoteUrlLabel
                              : l10n.serverBackupUrlLabel(i + 1),
                          hintText: 'https://media.example.com',
                          isDense: true,
                        ),
                      ),
                    ),
                    if (_extraAddrCtrls.length > 1)
                      IconButton(
                        key: Key('server_remove_address_$i'),
                        tooltip: l10n.serverRemoveUrlTooltip,
                        onPressed: _busy
                            ? null
                            : () => setState(() {
                                final removed = _extraAddrCtrls.removeAt(i);
                                removed.dispose();
                              }),
                        icon: const Icon(Icons.remove_circle_outline, size: 18),
                      ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.xs),
              ],
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('server_add_address_btn'),
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () => _extraAddrCtrls.add(TextEditingController()),
                        ),
                  icon: const Icon(Icons.add_link_rounded, size: 18),
                  label: Text(l10n.serverAddUrlBtn),
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              if (_isPlex) ...[
                if (_credSaved && !_needFreshLogin)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.lock_outline_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                    title: Text(
                      l10n.serverCredSaved,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    trailing: TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _credRef = null;
                              _needFreshLogin = true;
                              _statusMessage = null;
                            }),
                      child: Text(l10n.serverReplaceCred),
                    ),
                  )
                else ...[
                  FilledButton.tonalIcon(
                    onPressed: _busy
                        ? null
                        : () => unawaited(_signInPlex(l10n)),
                    icon: const Icon(Icons.key_rounded, size: 18),
                    label: Text(l10n.serverPlexPin),
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  TextField(
                    controller: _tokenCtrl,
                    enabled: !_busy,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: l10n.serverPlexToken,
                      hintText: l10n.serverPlexTokenHint,
                    ),
                  ),
                ],
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  l10n.serverSavedCredNote,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (_isJellyfin) ...[
                TextField(
                  controller: _userCtrl,
                  enabled: !_busy,
                  decoration: InputDecoration(labelText: l10n.serverUsername),
                ),
                const SizedBox(height: FiraSpacing.sm),
                if (_credSaved && !_needFreshLogin)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.lock_outline_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                    title: Text(
                      l10n.serverCredSaved,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    trailing: TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _credRef = null;
                              _needFreshLogin = true;
                              _statusMessage = null;
                            }),
                      child: Text(l10n.serverReplaceCred),
                    ),
                  )
                else ...[
                  TextField(
                    controller: _passCtrl,
                    enabled: !_busy,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: l10n.serverPassword,
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.xs),
                  Text(
                    l10n.serverNoCredNote,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
              const SizedBox(height: FiraSpacing.md),
              TextField(
                controller: _nameCtrl,
                enabled: !_busy,
                decoration: InputDecoration(labelText: l10n.serverName),
              ),
              const SizedBox(height: FiraSpacing.md),
              FiraSurfaceCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.xs,
                ),
                selected: _directMode,
                child: Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile(
                    key: const Key('server_direct_mode_switch'),
                    contentPadding: EdgeInsets.zero,
                    value: _directMode,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _directMode = v),
                    title: Text(
                      l10n.serverDirectModeTitle,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      l10n.serverDirectModeSubtitle,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              InsecureTlsToggleCard(
                switchKey: const Key('server_allow_insecure_tls_switch'),
                value: _allowInsecureTls,
                enabled: !_busy,
                endpointLabel: _normalizeAddress(),
                onChanged: (v) => setState(() => _allowInsecureTls = v),
              ),
              if (_isJellyfin) ...[
                const SizedBox(height: FiraSpacing.sm),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => unawaited(_signInJellyfin(l10n)),
                    icon: _signingIn
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.login_rounded, size: 18),
                    label: Text(l10n.serverSignIn),
                  ),
                ),
              ],
              if (_statusMessage != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  _statusMessage!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: _statusOk ? colors.success : colors.danger,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.serverCancel),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => unawaited(_testConnection(l10n)),
          icon: _testing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.wifi_tethering_rounded, size: 18),
          label: Text(l10n.serverTest),
        ),
        FilledButton(
          onPressed: _busy ? null : () => unawaited(_save(l10n)),
          child: Text(
            _isEdit
                ? l10n.serverSave
                : (_directMode ? l10n.serverAddBrowse : l10n.serverAddScan),
          ),
        ),
      ],
    );
  }
}
