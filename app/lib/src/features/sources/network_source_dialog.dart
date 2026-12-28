// 网络媒体源添加与编辑表单（复用 Lekis：SMB 共享枚举点选、远端目录逐级浏览、连接测试与备用地址）。

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'remote_folder_picker.dart';
import 'saved_nas_preset_helper.dart';
import 'tls_certificate_guard.dart';

export 'saved_nas_preset_helper.dart'
    show
        buildEncodedSmbAddress,
        dedupeSavedNetworkHostTemplates,
        extractSavedNetworkHostLabel,
        parseExistingNetworkAddress,
        parseNetworkHostInput,
        parseNetworkHostOrigin,
        suggestFolderSourceName;

/// 弹窗结果：保存成功返回源 ID，取消返回 `null`。
///
/// 若提供 [onScanImmediatelyChanged]，会在保存前回调用户是否勾选了「保存后立即扫描」。
Future<int?> showNetworkSourceDialog(
  BuildContext context, {
  FiraDiscoveredService? prefill,
  FiraSource? existing,
  FiraSource? template,
  ValueChanged<bool>? onScanImmediatelyChanged,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _NetworkSourceDialog(
      prefill: prefill,
      existing: existing,
      template: template,
      onScanImmediatelyChanged: onScanImmediatelyChanged,
    ),
  );
}

class _NetworkSourceDialog extends ConsumerStatefulWidget {
  const _NetworkSourceDialog({
    this.prefill,
    this.existing,
    this.template,
    this.onScanImmediatelyChanged,
  });

  final FiraDiscoveredService? prefill;
  final FiraSource? existing;
  final FiraSource? template;
  final ValueChanged<bool>? onScanImmediatelyChanged;

  @override
  ConsumerState<_NetworkSourceDialog> createState() =>
      _NetworkSourceDialogState();
}

class _NetworkSourceDialogState extends ConsumerState<_NetworkSourceDialog> {
  late String _kind;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _shareCtrl;
  late final TextEditingController _rootPathCtrl;
  late final TextEditingController _userCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _backupAddrCtrl;

  bool _guest = false;
  bool _replacePassword = false;
  bool _scanImmediately = true;
  bool _allowInsecureTls = false;
  String? _reusedCredRef;
  int? _reusedTemplateId;
  String? _reusedTemplateHostBase;
  String? _reusedTemplateUsername;
  String _scanMode = 'all';
  bool _listingShares = false;
  bool _discoveringLan = false;
  bool _testing = false;
  bool _saving = false;
  List<FiraSourceShare> _shares = const [];
  List<FiraDiscoveredService> _discovered = const [];
  String? _statusMessage;
  bool _statusOk = false;

  bool get _isEdit => widget.existing != null;
  bool get _hasSavedCred =>
      (widget.existing?.hasSavedCredential ?? false) ||
      (_reusedCredRef != null && _reusedCredRef!.trim().isNotEmpty);

  void _clearReusedTemplate() {
    _reusedCredRef = null;
    _reusedTemplateId = null;
    _reusedTemplateHostBase = null;
    _reusedTemplateUsername = null;
  }

  void _applySavedTemplate(FiraSource tpl, {bool fromInit = false}) {
    final parsed = _parseExistingAddress(
      tpl.kind,
      tpl.addresses.isNotEmpty ? tpl.addresses.first : '',
    );
    final hostBase = parseNetworkHostOrigin(tpl.kind, parsed.$1);
    final guest =
        tpl.kind == 'smb' &&
        (tpl.username == null || tpl.username!.isEmpty) &&
        !tpl.hasSavedCredential;
    final backups = tpl.addresses.length > 1
        ? tpl.addresses.skip(1).join('\n')
        : '';
    void assign() {
      _kind = tpl.kind;
      _allowInsecureTls = tpl.allowInsecureTls;
      _reusedCredRef = tpl.credentialRef;
      _reusedTemplateId = tpl.id;
      _reusedTemplateHostBase = hostBase;
      _reusedTemplateUsername = (tpl.username ?? '').trim();
      _replacePassword = false;
      _guest = guest;
      _shares = const [];
      _statusMessage = null;
      _hostCtrl.text = parsed.$1;
      _shareCtrl.text = parsed.$2;
      _userCtrl.text = tpl.username ?? '';
      _passCtrl.clear();
      _backupAddrCtrl.text = backups;
    }

    if (fromInit) {
      assign();
    } else {
      setState(assign);
    }
  }

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final prefill = widget.prefill;

    if (existing != null) {
      _kind = existing.kind;
      _scanMode = existing.scanMode;
      _scanImmediately = existing.scanMode != 'on_demand';
      _allowInsecureTls = existing.allowInsecureTls;
      _nameCtrl = TextEditingController(text: existing.name);
      final parsed = _parseExistingAddress(
        existing.kind,
        existing.addresses.isNotEmpty ? existing.addresses.first : '',
      );
      _hostCtrl = TextEditingController(text: parsed.$1);
      _shareCtrl = TextEditingController(text: parsed.$2);
      _rootPathCtrl = TextEditingController(text: existing.rootPath);
      _userCtrl = TextEditingController(text: existing.username ?? '');
      _passCtrl = TextEditingController();
      _guest =
          existing.kind == 'smb' &&
          (existing.username == null || existing.username!.isEmpty) &&
          !existing.hasSavedCredential;
      _backupAddrCtrl = TextEditingController(
        text: existing.addresses.length > 1
            ? existing.addresses.skip(1).join('\n')
            : '',
      );
    } else if (prefill != null) {
      _kind = prefill.kind == 'webdav' || prefill.kind == 'webdavs'
          ? 'webdav'
          : 'smb';
      _nameCtrl = TextEditingController(text: prefill.name);
      if (_kind == 'webdav') {
        final scheme = prefill.kind == 'webdavs' ? 'https' : 'http';
        _hostCtrl = TextEditingController(
          text: '$scheme://${prefill.host}:${prefill.port}${prefill.path ?? "/"}',
        );
      } else {
        _hostCtrl = TextEditingController(text: prefill.host);
      }
      _shareCtrl = TextEditingController();
      _rootPathCtrl = TextEditingController();
      _userCtrl = TextEditingController();
      _passCtrl = TextEditingController();
      _backupAddrCtrl = TextEditingController();
    } else {
      _kind = 'smb';
      _nameCtrl = TextEditingController();
      _hostCtrl = TextEditingController();
      _shareCtrl = TextEditingController();
      _rootPathCtrl = TextEditingController();
      _userCtrl = TextEditingController();
      _passCtrl = TextEditingController();
      _backupAddrCtrl = TextEditingController();
      if (widget.template != null) {
        _applySavedTemplate(widget.template!, fromInit: true);
      }
    }
  }

  /// 从已保存的 URL 解析出 `(hostOrUrl, shareOrExport)`，便于回填表单。
  (String, String) _parseExistingAddress(String kind, String addr) =>
      parseExistingNetworkAddress(kind, addr);

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _shareCtrl.dispose();
    _rootPathCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _backupAddrCtrl.dispose();
    super.dispose();
  }

  ({String base, String share, String extraPath}) get _parsedHost =>
      parseNetworkHostInput(_kind, _hostCtrl.text, _shareCtrl.text);

  /// 实际生效的子目录：优先用户填写的根目录，其次是 UNC / URL 中共享后面的路径。
  String get _effectiveRootPath {
    final typed = normalizeRemotePath(_rootPathCtrl.text);
    if (typed.isNotEmpty) return typed;
    return normalizeRemotePath(_parsedHost.extraPath);
  }

  String get _effectiveShare =>
      (_kind == 'smb' || _kind == 'nfs') ? _parsedHost.share : _shareCtrl.text.trim();

  String _hostOnlyUrl() {
    final raw = _hostCtrl.text.trim();
    if (raw.isEmpty) return '';
    if (_kind == 'smb' || _kind == 'nfs') return _parsedHost.base;
    if (raw.contains('://')) return raw;
    return switch (_kind) {
      'sftp' => 'sftp://$raw',
      'webdav' || 'openlist' => 'http://$raw',
      _ => raw,
    };
  }

  String _fullAddress() {
    final rawHost = _hostCtrl.text.trim();
    if (rawHost.isEmpty) return '';
    if (_kind == 'smb') {
      final p = _parsedHost;
      if (p.base.isEmpty) return '';
      return buildEncodedSmbAddress(p.base, p.share);
    }
    if (_kind == 'nfs') {
      final p = _parsedHost;
      if (p.base.isEmpty) return '';
      return '${p.base}${p.share}';
    }
    if (_kind == 'sftp' && !rawHost.contains('://')) {
      return 'sftp://$rawHost';
    }
    if ((_kind == 'webdav' || _kind == 'openlist') && !rawHost.contains('://')) {
      return 'http://$rawHost';
    }
    return rawHost;
  }

  String? get _effectiveUsername {
    if (_kind == 'smb' && _guest) return null;
    final u = _userCtrl.text.trim();
    return u.isEmpty ? null : u;
  }

  String? get _effectivePassword {
    if (_kind == 'smb' && _guest) return null;
    if (_hasSavedCred && !_replacePassword) return null;
    return _passCtrl.text.isEmpty ? null : _passCtrl.text;
  }

  String? get _effectiveCredRef {
    if (_kind == 'smb' && _guest) return null;
    if (_hasSavedCred && !_replacePassword) {
      return widget.existing?.credentialRef ?? _reusedCredRef;
    }
    return null;
  }

  Future<void> _fetchShares() async {
    final l10n = AppLocalizations.of(context);
    final hostUrl = _hostOnlyUrl();
    if (hostUrl.isEmpty) {
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.networkHostRequired;
      });
      return;
    }
    setState(() {
      _listingShares = true;
      _statusMessage = null;
    });
    try {
      final shares = await ref
          .read(firaCoreProvider)
          .listShares(
            kind: _kind,
            address: hostUrl,
            username: _effectiveUsername,
            password: _effectivePassword,
            credentialRef: _effectiveCredRef,
          );
      if (!mounted) return;
      setState(() {
        _shares = shares;
        _listingShares = false;
        _statusOk = shares.isNotEmpty;
        _statusMessage = shares.isEmpty
            ? l10n.networkNoSharesReturned
            : l10n.networkSharesFound(shares.length);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _listingShares = false;
        _statusOk = false;
        _statusMessage = '$e';
      });
    }
  }

  Future<void> _browseRemoteFolder() async {
    final l10n = AppLocalizations.of(context);
    final addr = _fullAddress();
    if (addr.isEmpty ||
        ((_kind == 'smb' || _kind == 'nfs') &&
            _effectiveShare.isEmpty)) {
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.networkShareRequiredBeforeBrowse;
      });
      return;
    }
    final picked = await showRemoteFolderPicker(
      context,
      initialPath: _effectiveRootPath,
      load: (path) => ref
          .read(firaCoreProvider)
          .browseSource(
            kind: _kind,
            address: addr,
            path: path,
            username: _effectiveUsername,
            password: _effectivePassword,
            credentialRef: _effectiveCredRef,
            allowInsecureTls: _allowInsecureTls,
          ),
    );
    if (picked != null && mounted) {
      setState(() {
        _rootPathCtrl.text = picked;
        if (_nameCtrl.text.trim().isEmpty && picked.trim().isNotEmpty) {
          _nameCtrl.text = suggestFolderSourceName(picked);
        }
      });
    }
  }

  Future<void> _testConnection() async {
    final l10n = AppLocalizations.of(context);
    final addr = _fullAddress();
    if (addr.isEmpty) {
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.networkAddressRequired;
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
            rootPath: _effectiveRootPath,
            username: _effectiveUsername,
            password: _effectivePassword,
            credentialRef: _effectiveCredRef,
            allowInsecureTls: _allowInsecureTls,
          );
      if (!mounted) return;
      setState(() {
        _testing = false;
        _statusOk = true;
        _statusMessage = l10n.networkTestSuccess;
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
          await _testConnection();
        }
      }
    }
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final addr = _fullAddress();
    if (addr.isEmpty) {
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.networkServerAddressRequired;
      });
      return;
    }
    if ((_kind == 'smb' || _kind == 'nfs') && _effectiveShare.isEmpty) {
      setState(() {
        _statusOk = false;
        _statusMessage = l10n.networkShareRequiredBeforeSave;
      });
      return;
    }
    setState(() => _saving = true);
    try {
      final core = ref.read(firaCoreProvider);
      final rootPath = _effectiveRootPath;
      final name = _nameCtrl.text.trim().isEmpty
          ? suggestFolderSourceName(
              rootPath,
              share: _effectiveShare.isNotEmpty
                  ? '${Uri.tryParse(_hostOnlyUrl())?.host ?? _hostCtrl.text.trim()} / $_effectiveShare'
                  : '',
              fallback: addr,
            )
          : _nameCtrl.text.trim();
      final backups = _backupAddrCtrl.text
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();

      int? resultId;
      if (_isEdit) {
        final existing = widget.existing!;
        await core.updateSource(
          sourceId: existing.id,
          kind: _kind,
          name: name,
          addresses: [addr, ...backups],
          rootPath: rootPath,
          username: _effectiveUsername,
          existingCredentialRef: existing.credentialRef,
          newPassword: _effectivePassword,
          clearPassword: _kind == 'smb' && _guest,
          allowInsecureTls: _allowInsecureTls,
        );
        resultId = existing.id;
      } else {
        resultId = await core.addSource(
          kind: _kind,
          name: name,
          address: addr,
          extraAddresses: backups,
          rootPath: rootPath,
          username: _effectiveUsername,
          password: _effectivePassword,
          credentialRef: _effectiveCredRef,
          allowInsecureTls: _allowInsecureTls,
        );
      }
      if (resultId != null &&
          _scanMode != (widget.existing?.scanMode ?? 'all')) {
        await core.setSourceScanMode(resultId, _scanMode);
      }
      if (mounted) {
        widget.onScanImmediatelyChanged?.call(_scanImmediately);
        Navigator.of(context).pop(resultId);
      }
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
    final busy = _saving || _testing || _listingShares || _discoveringLan;

    final dialogWidth =
        (MediaQuery.sizeOf(context).width - 48).clamp(260.0, 480.0);

    return AlertDialog(
      title: Text(
        _isEdit ? l10n.networkDialogEditTitle : l10n.networkDialogAddTitle,
      ),
      content: SizedBox(
        width: dialogWidth,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_isEdit) ...[
                SavedNasHostChipsBar(
                  templates: dedupeSavedNetworkHostTemplates(
                    ref.watch(sourcesProvider).asData?.value ?? const [],
                  ),
                  busy: busy,
                  selectedSourceId: _reusedTemplateId,
                  onSelectTemplate: _applySavedTemplate,
                ),
                Row(
                  children: [
                    OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              setState(() {
                                _discoveringLan = true;
                                _statusMessage = null;
                              });
                              try {
                                final found = await ref
                                    .read(firaCoreProvider)
                                    .discoverLan();
                                if (!mounted) return;
                                setState(() {
                                  _discovered = found;
                                  _discoveringLan = false;
                                  if (found.isEmpty) {
                                    _statusOk = false;
                                    _statusMessage = l10n.networkScanNone;
                                  }
                                });
                              } catch (e) {
                                if (!mounted) return;
                                setState(() {
                                  _discoveringLan = false;
                                  _statusOk = false;
                                  _statusMessage = '$e';
                                });
                              }
                            },
                      icon: _discoveringLan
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
                if (_discovered.isNotEmpty) ...[
                  const SizedBox(height: FiraSpacing.xs),
                  Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    children: [
                      for (final svc in _discovered)
                        ActionChip(
                          avatar: const Icon(Icons.storage_rounded, size: 16),
                          label: Text('${svc.name} (${svc.host})'),
                          onPressed: busy
                              ? null
                              : () {
                                  final nextKind =
                                      svc.kind == 'webdav' ||
                                          svc.kind == 'webdavs'
                                      ? 'webdav'
                                      : 'smb';
                                  setState(() {
                                    _clearReusedTemplate();
                                    _kind = nextKind;
                                    _nameCtrl.text = svc.name;
                                    if (nextKind == 'webdav') {
                                      final scheme = svc.kind == 'webdavs'
                                          ? 'https'
                                          : 'http';
                                      _hostCtrl.text =
                                          '$scheme://${svc.host}:${svc.port}${svc.path ?? "/"}';
                                    } else {
                                      _hostCtrl.text = svc.host;
                                    }
                                    _shares = const [];
                                  });
                                },
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: FiraSpacing.sm),
                DropdownButtonFormField<String>(
                  initialValue: _kind,
                  decoration: InputDecoration(
                    labelText: l10n.networkProtocolLabel,
                  ),
                  items: const [
                    DropdownMenuItem(value: 'smb', child: Text('SMB 2 / 3 (NAS)')),
                    DropdownMenuItem(
                      value: 'openlist',
                      child: Text('OpenList / Alist'),
                    ),
                    DropdownMenuItem(
                      value: 'webdav',
                      child: Text('WebDAV (HTTP/HTTPS)'),
                    ),
                    DropdownMenuItem(value: 'nfs', child: Text('NFS v3')),
                    DropdownMenuItem(value: 'sftp', child: Text('SFTP (SSH)')),
                  ],
                  onChanged: busy
                      ? null
                      : (v) {
                          if (v != null) {
                            setState(() {
                              if (v != _kind) {
                                _clearReusedTemplate();
                              }
                              _kind = v;
                              _shares = const [];
                              _statusMessage = null;
                              if (!supportsTlsCertificateOption(
                                v,
                                _hostCtrl.text,
                              )) {
                                _allowInsecureTls = false;
                              }
                            });
                          }
                        },
                ),
                const SizedBox(height: FiraSpacing.md),
              ],
              TextField(
                key: const Key('network_source_host_field'),
                controller: _hostCtrl,
                enabled: !busy,
                onChanged: (value) {
                  if (_reusedTemplateHostBase == null) return;
                  final currentBase = parseNetworkHostOrigin(_kind, value);
                  if (currentBase != _reusedTemplateHostBase) {
                    setState(_clearReusedTemplate);
                  }
                },
                decoration: InputDecoration(
                  labelText: _kind == 'smb' || _kind == 'nfs'
                      ? l10n.networkServerHostLabel
                      : l10n.networkServerUrlLabel,
                  hintText: switch (_kind) {
                    'smb' => l10n.networkSmbHostHint,
                    'openlist' => 'https://alist.example.invalid:5244',
                    'nfs' => '192.168.1.10',
                    'sftp' => 'sftp://192.168.1.10:22/media',
                    _ => 'https://nas.local:5244/dav',
                  },
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),

              // 账号密码区放在 SMB 共享选择之前（枚举共享本身需要先登录）
              if (_kind == 'smb')
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.networkGuestAccess),
                  value: _guest,
                  onChanged: busy
                      ? null
                      : (v) => setState(() {
                          _guest = v;
                          if (v) _passCtrl.clear();
                        }),
                ),
              if (_kind != 'nfs' && !(_kind == 'smb' && _guest)) ...[
                TextField(
                  key: const Key('network_source_username_field'),
                  controller: _userCtrl,
                  enabled: !busy,
                  onChanged: (value) {
                    if (_reusedTemplateUsername == null) return;
                    if (value.trim() != _reusedTemplateUsername) {
                      setState(_clearReusedTemplate);
                    }
                  },
                  decoration: InputDecoration(
                    labelText: l10n.networkUsernameOptional,
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                if (_hasSavedCred && !_replacePassword)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.lock_outline_rounded, color: colors.accent),
                    title: Text(
                      l10n.networkPasswordSavedInKeychain,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    trailing: TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() => _replacePassword = true),
                      child: Text(l10n.networkReplacePasswordBtn),
                    ),
                  )
                else
                  TextField(
                    controller: _passCtrl,
                    enabled: !busy,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: _hasSavedCred
                          ? l10n.networkNewPasswordLabel
                          : _kind == 'openlist'
                          ? l10n.networkOpenlistPasswordLabel
                          : l10n.networkPasswordKeychainLabel,
                    ),
                  ),
                const SizedBox(height: FiraSpacing.md),
              ],

              // SMB 共享名 / NFS 导出点选
              if (_kind == 'smb' || _kind == 'nfs') ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('network_source_share_field'),
                        controller: _shareCtrl,
                        enabled: !busy,
                        decoration: InputDecoration(
                          labelText: _kind == 'smb'
                              ? l10n.networkSmbShareLabel
                              : l10n.networkNfsExportLabel,
                          hintText: _kind == 'smb' ? 'media / video' : '/volume1/video',
                        ),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    FilledButton.tonalIcon(
                      onPressed: busy ? null : _fetchShares,
                      icon: _listingShares
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.manage_search_rounded, size: 18),
                      label: Text(
                        _kind == 'smb'
                            ? l10n.networkFetchSharesBtn
                            : l10n.networkFetchExportsBtn,
                      ),
                    ),
                  ],
                ),
                if (_shares.isNotEmpty) ...[
                  const SizedBox(height: FiraSpacing.sm),
                  Wrap(
                    spacing: FiraSpacing.xs,
                    runSpacing: FiraSpacing.xs,
                    children: [
                      for (final share in _shares)
                        ActionChip(
                          avatar: const Icon(Icons.folder_shared_rounded, size: 16),
                          label: Text(
                            share.comment.isEmpty
                                ? share.name
                                : '${share.name} (${share.comment})',
                          ),
                          onPressed: () => setState(() {
                            _shareCtrl.text = share.name;
                            if (_nameCtrl.text.trim().isEmpty) {
                              _nameCtrl.text = share.name;
                            }
                          }),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: FiraSpacing.md),
              ],

              // 远端目录逐级浏览（SMB / WebDAV / NFS / SFTP 全支持！）
              if (_kind != 'local') ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _rootPathCtrl,
                        enabled: !busy,
                        decoration: InputDecoration(
                          labelText: l10n.networkSubfolderLabel,
                          hintText: 'Movies/4K',
                        ),
                      ),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    OutlinedButton.icon(
                      onPressed: busy ? null : _browseRemoteFolder,
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: Text(l10n.networkBrowseFoldersBtn),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.sm),
              ],

              TextField(
                controller: _nameCtrl,
                enabled: !busy,
                decoration: InputDecoration(
                  labelText: l10n.networkDisplayNameLabel,
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),

              DropdownButtonFormField<String>(
                key: const Key('network_source_scan_mode_dropdown'),
                initialValue: const {'all', 'selected', 'on_demand'}.contains(
                      _scanMode,
                    )
                    ? _scanMode
                    : 'all',
                decoration: InputDecoration(
                  labelText: l10n.sourcesScanModeLabel,
                  isDense: true,
                ),
                items: [
                  DropdownMenuItem(
                    value: 'all',
                    child: Text(l10n.sourcesScanModeAll),
                  ),
                  DropdownMenuItem(
                    value: 'selected',
                    child: Text(l10n.sourcesScanModeSelected),
                  ),
                  DropdownMenuItem(
                    value: 'on_demand',
                    child: Text(l10n.sourcesScanModeBrowseOnlyLong),
                  ),
                ],
                onChanged: busy
                    ? null
                    : (v) {
                        if (v == null) return;
                        setState(() {
                          _scanMode = v;
                          _scanImmediately = v != 'on_demand';
                        });
                      },
              ),
              const SizedBox(height: FiraSpacing.xs),

              CheckboxListTile(
                key: const Key('network_source_scan_now_toggle'),
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(l10n.networkScanNowTitle),
                subtitle: Text(l10n.networkScanNowSubtitle),
                value: _scanImmediately,
                onChanged: busy
                    ? null
                    : (v) => setState(() => _scanImmediately = v ?? true),
              ),

              if (supportsTlsCertificateOption(_kind, _hostCtrl.text)) ...[
                const SizedBox(height: FiraSpacing.xs),
                InsecureTlsToggleCard(
                  switchKey: const Key('network_allow_insecure_tls_switch'),
                  value: _allowInsecureTls,
                  enabled: !busy,
                  endpointLabel: _fullAddress(),
                  onChanged: (v) => setState(() => _allowInsecureTls = v),
                ),
              ],

              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  l10n.networkBackupUrlsTitle,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                children: [
                  TextField(
                    controller: _backupAddrCtrl,
                    enabled: !busy,
                    minLines: 2,
                    maxLines: 3,
                    decoration: InputDecoration(
                      hintText: l10n.networkBackupUrlsHint,
                    ),
                  ),
                ],
              ),

              if (_statusMessage != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  _statusMessage!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: _statusOk ? colors.cinemaCyan : colors.danger,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.serverCancel),
        ),
        if (_kind != 'local')
          OutlinedButton.icon(
            onPressed: busy ? null : _testConnection,
            icon: _testing
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.wifi_tethering_rounded, size: 18),
            label: Text(l10n.networkTestBtn),
          ),
        FilledButton(
          onPressed: busy ? null : _save,
          child: Text(
            _isEdit
                ? (_scanImmediately
                      ? l10n.networkSaveAndScanBtn
                      : l10n.networkSaveOnlyEditBtn)
                : (_scanImmediately
                      ? l10n.networkAddAndScanBtn
                      : l10n.networkSaveOnlyAddBtn),
          ),
        ),
      ],
    );
  }
}
