// Guided Source Editor & JSON Import dialogs for `NsfwSourcesSheet`.
//
// Supports all 5 pluggable adapters including `Iwara-Compatible API`
// (`iwara_api`) with optional Account Sign-In (username/email + password ->
// Bearer + Refresh token stored strictly in `source_secrets.json`) and
// inline Test Connection.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'nsfw_l10n.dart';
import 'nsfw_online_store.dart';

/// Dialog for creating or editing an [NsfwSourceConfig] + local [NsfwSourceSecret].
class NsfwSourceEditorDialog extends ConsumerStatefulWidget {
  const NsfwSourceEditorDialog({
    super.key,
    this.existing,
    this.existingSecret,
  });

  final NsfwSourceConfig? existing;
  final NsfwSourceSecret? existingSecret;

  @override
  ConsumerState<NsfwSourceEditorDialog> createState() =>
      _NsfwSourceEditorDialogState();
}

class _NsfwSourceEditorDialogState
    extends ConsumerState<NsfwSourceEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _baseUrlCtrl;
  late final TextEditingController _tokenCtrl;
  late final TextEditingController _refreshTokenCtrl;
  late final TextEditingController _cookieCtrl;
  late final TextEditingController _iwaraUserCtrl;
  late final TextEditingController _iwaraPassCtrl;
  late final TextEditingController _listUrlCtrl;
  late final TextEditingController _searchUrlCtrl;
  late final TextEditingController _detailUrlCtrl;
  late final TextEditingController _fieldMapCtrl;
  late NsfwSourceAdapterType _adapterType;
  late bool _allowLan;
  bool _signingIn = false;
  bool _testing = false;
  String? _statusMessage;
  bool _statusIsOk = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    final sec = widget.existingSecret;
    _adapterType = ex?.adapterType ?? NsfwSourceAdapterType.maccmsJson;
    _allowLan =
        ex?.allowLan ?? (_adapterType == NsfwSourceAdapterType.peachServer);
    _nameCtrl = TextEditingController(text: ex?.name ?? '');
    _baseUrlCtrl = TextEditingController(text: ex?.baseUrl ?? '');
    _tokenCtrl = TextEditingController(text: sec?.token ?? '');
    _refreshTokenCtrl = TextEditingController(text: sec?.refreshToken ?? '');
    _cookieCtrl = TextEditingController(text: sec?.cookie ?? '');
    _iwaraUserCtrl = TextEditingController();
    _iwaraPassCtrl = TextEditingController();
    _listUrlCtrl = TextEditingController(text: ex?.listUrl ?? '');
    _searchUrlCtrl = TextEditingController(text: ex?.searchUrl ?? '');
    _detailUrlCtrl = TextEditingController(text: ex?.detailUrl ?? '');
    _fieldMapCtrl = TextEditingController(
      text: ex != null && ex.fieldMap.isNotEmpty
          ? const JsonEncoder.withIndent('  ').convert(ex.fieldMap)
          : '',
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _baseUrlCtrl.dispose();
    _tokenCtrl.dispose();
    _refreshTokenCtrl.dispose();
    _cookieCtrl.dispose();
    _iwaraUserCtrl.dispose();
    _iwaraPassCtrl.dispose();
    _listUrlCtrl.dispose();
    _searchUrlCtrl.dispose();
    _detailUrlCtrl.dispose();
    _fieldMapCtrl.dispose();
    super.dispose();
  }

  (NsfwSourceConfig, NsfwSourceSecret)? _buildDraft({bool requireName = true}) {
    final name = _nameCtrl.text.trim();
    final baseUrl = _baseUrlCtrl.text.trim();
    if ((requireName && name.isEmpty) || baseUrl.isEmpty) {
      setState(() => _error = 'Name and Base URL are required.');
      return null;
    }
    try {
      NsfwSsrfGuard.parseAndValidate(baseUrl, allowLan: _allowLan);
    } on NsfwSourceFailure catch (f) {
      setState(() => _error = f.message);
      return null;
    }

    final fieldMap = <String, String>{};
    final rawMap = _fieldMapCtrl.text.trim();
    if (rawMap.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMap);
        if (decoded is! Map) {
          setState(() => _error = 'Field map must be a JSON object.');
          return null;
        }
        for (final e in decoded.entries) {
          fieldMap[e.key.toString()] = e.value.toString();
        }
      } catch (e) {
        setState(() => _error = 'Invalid fieldMap JSON: $e');
        return null;
      }
    }

    final effectiveName = name.isNotEmpty ? name : 'Source';
    final id =
        widget.existing?.id ?? NsfwSourceConfig.generateSourceId(effectiveName);
    final cfg = NsfwSourceConfig(
      id: id,
      name: effectiveName,
      adapterType: _adapterType,
      baseUrl: baseUrl,
      enabled: widget.existing?.enabled ?? true,
      allowLan: _allowLan,
      listUrl: _listUrlCtrl.text.trim().isEmpty
          ? null
          : _listUrlCtrl.text.trim(),
      searchUrl: _searchUrlCtrl.text.trim().isEmpty
          ? null
          : _searchUrlCtrl.text.trim(),
      detailUrl: _detailUrlCtrl.text.trim().isEmpty
          ? null
          : _detailUrlCtrl.text.trim(),
      fieldMap: fieldMap,
    );

    final token = _tokenCtrl.text.trim();
    final refreshToken = _refreshTokenCtrl.text.trim();
    final cookie = _cookieCtrl.text.trim();
    final secret = NsfwSourceSecret(
      sourceId: id,
      token: token.isEmpty ? null : token,
      refreshToken: refreshToken.isEmpty ? null : refreshToken,
      cookie: cookie.isEmpty ? null : cookie,
      tokenHeaderName: _adapterType == NsfwSourceAdapterType.iwaraApi
          ? 'Authorization'
          : 'X-Token',
    );
    return (cfg, secret);
  }

  Future<void> _signInIwara() async {
    final draft = _buildDraft(requireName: false);
    if (draft == null) return;
    final user = _iwaraUserCtrl.text.trim();
    final pass = _iwaraPassCtrl.text;
    if (user.isEmpty || pass.isEmpty) {
      setState(() => _error = 'Username/Email and Password are required.');
      return;
    }
    setState(() {
      _signingIn = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      final secret = await ref
          .read(nsfwSourceEngineProvider)
          .iwaraAdapter
          .loginWithCredentials(
            draft.$1,
            credential: user,
            password: pass,
          );
      if (!mounted) return;
      _tokenCtrl.text = secret.token ?? '';
      _refreshTokenCtrl.text = secret.refreshToken ?? '';
      _iwaraPassCtrl.clear();
      setState(() {
        _signingIn = false;
        _statusIsOk = true;
        _statusMessage = NsfwL10n.of(context).iwaraSignInOk;
      });
    } on NsfwSourceFailure catch (f) {
      if (!mounted) return;
      setState(() {
        _signingIn = false;
        _error = f.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _signingIn = false;
        _error = '$e';
      });
    }
  }

  Future<void> _testDraftConnection() async {
    final draft = _buildDraft(requireName: false);
    if (draft == null) return;
    setState(() {
      _testing = true;
      _error = null;
      _statusMessage = null;
    });
    try {
      final res = await ref
          .read(nsfwSourceEngineProvider)
          .testConnection(
            draft.$1,
            secret: draft.$2.isEmpty ? null : draft.$2,
          );
      if (!mounted) return;
      final nl = NsfwL10n.of(context);
      setState(() {
        _testing = false;
        _statusIsOk = res.ok;
        _statusMessage = res.ok
            ? nl.connectionOk(
                res.latencyMs,
                res.categoryCount,
                res.sampleItemCount,
              )
            : (res.failure?.message ?? res.message ?? nl.statusError);
      });
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _submit() {
    final draft = _buildDraft(requireName: true);
    if (draft == null) return;
    Navigator.of(context).pop(draft);
  }

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final isIwara = _adapterType == NsfwSourceAdapterType.iwaraApi;

    return FiraAdaptiveDialog(
      title: Text(widget.existing == null ? nl.addSource : nl.editSource),
      maxWidth: 560,
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<NsfwSourceAdapterType>(
              key: const Key('nsfw_editor_adapter_dropdown'),
              initialValue: _adapterType,
              decoration: InputDecoration(labelText: nl.fieldAdapterType),
              items: [
                for (final t in NsfwSourceAdapterType.values)
                  DropdownMenuItem(
                    key: Key('nsfw_editor_adapter_opt_${t.wireValue}'),
                    value: t,
                    child: Text(nl.adapterLabel(t)),
                  ),
              ],
              onChanged: (next) {
                if (next == null) return;
                setState(() {
                  _adapterType = next;
                  if (widget.existing == null) {
                    _allowLan = next == NsfwSourceAdapterType.peachServer;
                  }
                });
              },
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              key: const Key('nsfw_editor_name_input'),
              controller: _nameCtrl,
              decoration: InputDecoration(
                labelText: nl.fieldSourceName,
                hintText: isIwara ? 'My Iwara API' : 'My Peach Server',
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              key: const Key('nsfw_editor_url_input'),
              controller: _baseUrlCtrl,
              decoration: InputDecoration(
                labelText: nl.fieldBaseUrl,
                hintText: switch (_adapterType) {
                  NsfwSourceAdapterType.maccmsJson =>
                    'https://api.example.invalid/api.php/provide/vod/',
                  NsfwSourceAdapterType.peachServer =>
                    'http://192.168.1.50:8000',
                  NsfwSourceAdapterType.customJson =>
                    'https://catalog.example.invalid',
                  NsfwSourceAdapterType.directFeed =>
                    'https://feed.example.invalid/playlist.m3u',
                  NsfwSourceAdapterType.iwaraApi =>
                    'https://api.example.invalid',
                },
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile.adaptive(
                key: const Key('nsfw_editor_allow_lan_switch'),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  nl.fieldAllowLan,
                  style: textTheme.bodySmall,
                ),
                value: _allowLan,
                onChanged: (v) => setState(() => _allowLan = v),
              ),
            ),
            if (isIwara) ...[
              const SizedBox(height: FiraSpacing.xs),
              FiraSurfaceCard(
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      nl.iwaraAccountSignIn,
                      style: textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    TextField(
                      key: const Key('nsfw_editor_iwara_user_input'),
                      controller: _iwaraUserCtrl,
                      decoration: InputDecoration(
                        labelText: nl.iwaraUsernameOrEmail,
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    TextField(
                      key: const Key('nsfw_editor_iwara_pass_input'),
                      controller: _iwaraPassCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: nl.iwaraPassword,
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        key: const Key('nsfw_editor_iwara_signin_btn'),
                        onPressed: _signingIn
                            ? null
                            : () => unawaited(_signInIwara()),
                        icon: _signingIn
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.login_rounded, size: 16),
                        label: Text(
                          _signingIn ? nl.iwaraSigningIn : nl.iwaraSignInBtn,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_adapterType == NsfwSourceAdapterType.customJson) ...[
              const SizedBox(height: FiraSpacing.xs),
              TextField(
                key: const Key('nsfw_editor_list_url_input'),
                controller: _listUrlCtrl,
                decoration: InputDecoration(
                  labelText: nl.fieldListUrl,
                  hintText: '/api/list?page={page}&cat={category}',
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                key: const Key('nsfw_editor_search_url_input'),
                controller: _searchUrlCtrl,
                decoration: InputDecoration(
                  labelText: nl.fieldSearchUrl,
                  hintText: '/api/search?q={query}&page={page}',
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                key: const Key('nsfw_editor_detail_url_input'),
                controller: _detailUrlCtrl,
                decoration: InputDecoration(
                  labelText: nl.fieldDetailUrl,
                  hintText: '/api/work/{id}',
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                key: const Key('nsfw_editor_fieldmap_input'),
                controller: _fieldMapCtrl,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: nl.fieldMapJson,
                  hintText:
                      '{"items":"data.list","title":"name","streamUrl":"play.url"}',
                ),
              ),
            ],
            const SizedBox(height: FiraSpacing.sm),
            TextField(
              key: const Key('nsfw_editor_token_input'),
              controller: _tokenCtrl,
              obscureText: true,
              decoration: InputDecoration(
                labelText: isIwara ? nl.iwaraBearerTokenField : nl.fieldToken,
              ),
            ),
            if (isIwara) ...[
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                key: const Key('nsfw_editor_refresh_token_input'),
                controller: _refreshTokenCtrl,
                obscureText: true,
                decoration: InputDecoration(labelText: nl.fieldRefreshToken),
              ),
            ] else ...[
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                key: const Key('nsfw_editor_cookie_input'),
                controller: _cookieCtrl,
                obscureText: true,
                decoration: InputDecoration(labelText: nl.fieldCookie),
              ),
            ],
            if (_statusMessage != null) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                _statusMessage!,
                key: const Key('nsfw_editor_status_text'),
                style: textTheme.bodySmall?.copyWith(
                  color: _statusIsOk ? colors.success : colors.danger,
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                _error!,
                key: const Key('nsfw_editor_error_text'),
                style: textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton.icon(
          key: const Key('nsfw_editor_test_btn'),
          onPressed: _testing ? null : () => unawaited(_testDraftConnection()),
          icon: _testing
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.radar_rounded, size: 16),
          label: Text(_testing ? nl.testing : nl.testConnection),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(nl.cancel),
        ),
        FilledButton(
          key: const Key('nsfw_editor_save_btn'),
          onPressed: _submit,
          child: Text(nl.save),
        ),
      ],
    );
  }
}

/// Dialog for importing one or more NSFW sources from JSON with live validation.
class NsfwSourceJsonImportDialog extends ConsumerStatefulWidget {
  const NsfwSourceJsonImportDialog({super.key, this.initialText = ''});

  final String initialText;

  @override
  ConsumerState<NsfwSourceJsonImportDialog> createState() =>
      _NsfwSourceJsonImportDialogState();
}

class _NsfwSourceJsonImportDialogState
    extends ConsumerState<NsfwSourceJsonImportDialog> {
  late final TextEditingController _ctrl;
  List<NsfwSourceConfig> _preview = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialText);
    _reparse(widget.initialText);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _reparse(String raw) {
    if (raw.trim().isEmpty) {
      setState(() {
        _preview = const [];
        _error = null;
      });
      return;
    }
    try {
      final parsed = parseNsfwSourcesJson(raw);
      setState(() {
        _preview = parsed;
        _error = null;
      });
    } catch (e) {
      setState(() {
        _preview = const [];
        _error = '$e';
      });
    }
  }

  Future<void> _confirm() async {
    final count = await ref
        .read(nsfwOnlineSourcesProvider.notifier)
        .importFromJsonString(_ctrl.text);
    if (mounted) Navigator.of(context).pop(count);
  }

  @override
  Widget build(BuildContext context) {
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return FiraAdaptiveDialog(
      title: Text(nl.importJson),
      maxWidth: 540,
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('nsfw_source_json_input'),
              controller: _ctrl,
              maxLines: 6,
              onChanged: _reparse,
              decoration: const InputDecoration(
                hintText:
                    '{"name":"My Source","adapterType":"iwara_api","baseUrl":"https://api.example.invalid"}',
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            if (_preview.isNotEmpty)
              FiraSurfaceCard(
                key: const Key('nsfw_source_json_valid_preview'),
                padding: const EdgeInsets.all(FiraSpacing.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final s in _preview.take(4))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            Icon(
                              Icons.check_circle_outline_rounded,
                              size: 16,
                              color: colors.success,
                            ),
                            const SizedBox(width: FiraSpacing.xs),
                            Expanded(
                              child: Text(
                                '${s.name} · ${nl.adapterLabel(s.adapterType)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              )
            else if (_error != null)
              FiraSurfaceCard(
                key: const Key('nsfw_source_json_error_preview'),
                padding: const EdgeInsets.all(FiraSpacing.sm),
                child: Text(
                  '${nl.invalidJsonPreview}\n$_error',
                  style: textTheme.bodySmall?.copyWith(color: colors.danger),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(nl.cancel),
        ),
        FilledButton(
          key: const Key('nsfw_source_json_confirm_btn'),
          onPressed: _preview.isNotEmpty ? () => unawaited(_confirm()) : null,
          child: Text(nl.importJson),
        ),
      ],
    );
  }
}
