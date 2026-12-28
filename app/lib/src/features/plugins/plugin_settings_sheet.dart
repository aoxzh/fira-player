// Dynamic Plugin Settings, Trust Verification & Desktop Process Permission Sheet.
//
// - Displays pinned trust level (`official` vs `self_signed` vs `unsigned`).
// - Displays declared network allowlist and explicit desktop process grant toggles.
// - Renders dynamic forms for `manifest.settings` (`string`/`password`/`boolean`/`select`),
//   routing `password` values exclusively to Rust OS Keychain without echoing plaintext.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_plugin_rpc_ext.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'plugin_l10n.dart';

Future<void> showPluginSettingsSheet(
  BuildContext context, {
  required FiraPluginInfo plugin,
}) => showFiraAdaptiveSheet<void>(
  context: context,
  title: '${plugin.name} · ${pluginText(context, en: "Settings & Permissions", zhHans: "设置与权限", zhHant: "設定與權限", ja: "設定と権限")}',
  maxDialogWidth: 580,
  builder: (_) => PluginSettingsSheetBody(plugin: plugin),
);

class PluginSettingsSheetBody extends ConsumerStatefulWidget {
  const PluginSettingsSheetBody({super.key, required this.plugin});

  final FiraPluginInfo plugin;

  @override
  ConsumerState<PluginSettingsSheetBody> createState() =>
      _PluginSettingsSheetBodyState();
}

class _PluginSettingsSheetBodyState
    extends ConsumerState<PluginSettingsSheetBody> {
  FiraPluginSettingsSnapshot? _snapshot;
  bool _loading = true;
  bool _saving = false;
  String? _status;
  final Map<String, TextEditingController> _textCtrls = {};
  final Map<String, bool> _boolValues = {};
  final Map<String, String> _selectValues = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_load());
    });
  }

  @override
  void dispose() {
    for (final c in _textCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _syncControllers(FiraPluginSettingsSnapshot snap) {
    for (final field in snap.settings) {
      if (field.type == 'boolean') {
        _boolValues[field.key] =
            field.value == true || field.defaultValue == true;
      } else if (field.type == 'select') {
        final cur =
            field.value?.toString() ??
            field.defaultValue?.toString() ??
            (field.options.isNotEmpty ? field.options.first : '');
        _selectValues[field.key] = cur;
      } else {
        final ctrl = _textCtrls.putIfAbsent(
          field.key,
          () => TextEditingController(),
        );
        if (!field.isPassword) {
          ctrl.text =
              field.value?.toString() ?? field.defaultValue?.toString() ?? '';
        } else {
          ctrl.clear();
        }
      }
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _status = null;
    });
    try {
      final snap = await ref
          .read(firaCoreProvider)
          .pluginGetSettings(widget.plugin.id);
      if (!mounted) return;
      _syncControllers(snap);
      setState(() {
        _snapshot = snap;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _status = '$e';
          _loading = false;
        });
      }
    }
  }

  Future<void> _saveSettings() async {
    final snap = _snapshot;
    if (snap == null || _saving) return;
    setState(() {
      _saving = true;
      _status = null;
    });
    try {
      final values = <String, Object?>{};
      for (final field in snap.settings) {
        if (field.type == 'boolean') {
          values[field.key] = _boolValues[field.key] ?? false;
        } else if (field.type == 'select') {
          values[field.key] = _selectValues[field.key] ?? '';
        } else if (field.isPassword) {
          final raw = _textCtrls[field.key]?.text.trim() ?? '';
          if (raw.isNotEmpty) {
            values[field.key] = raw;
          }
        } else {
          values[field.key] = _textCtrls[field.key]?.text.trim() ?? '';
        }
      }
      final next = await ref
          .read(firaCoreProvider)
          .pluginUpdateSettings(widget.plugin.id, values);
      if (!mounted) return;
      _syncControllers(next);
      setState(() {
        _snapshot = next;
        _status = pluginText(
          context,
          en: 'Plugin settings saved.',
          zhHans: '插件设置已保存。',
          zhHant: '外掛設定已儲存。',
          ja: 'プラグイン設定を保存しました。',
        );
      });
    } catch (e) {
      if (mounted) setState(() => _status = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearSecret(String key) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _status = null;
    });
    try {
      final next = await ref
          .read(firaCoreProvider)
          .pluginUpdateSettings(widget.plugin.id, const {}, clearKeys: [key]);
      if (!mounted) return;
      _syncControllers(next);
      setState(() {
        _snapshot = next;
        _status = pluginText(
          context,
          en: 'Secret cleared from OS keychain.',
          zhHans: '已从系统钥匙串清除该密钥。',
          zhHant: '已從系統鑰匙圈清除該金鑰。',
          ja: 'OS キーチェーンからシークレットを削除しました。',
        );
      });
    } catch (e) {
      if (mounted) setState(() => _status = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleProcessGrant(String program, bool granted) async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _status = null;
    });
    try {
      final next = await ref
          .read(firaCoreProvider)
          .pluginSetProcessGrant(
            widget.plugin.id,
            program: program,
            granted: granted,
          );
      if (!mounted) return;
      setState(() {
        _snapshot = next;
        _status = granted
            ? pluginText(
                context,
                en: 'Granted desktop process permission: $program',
                zhHans: '已授予桌面外部进程权限：$program',
                zhHant: '已授予桌面外部程序權限：$program',
                ja: 'デスクトップ外部プロセスを許可しました: $program',
              )
            : pluginText(
                context,
                en: 'Revoked desktop process permission: $program',
                zhHans: '已撤销桌面外部进程权限：$program',
                zhHant: '已撤銷桌面外部程序權限：$program',
                ja: 'デスクトップ外部プロセス権限を取り消しました: $program',
              );
      });
    } catch (e) {
      if (mounted) setState(() => _status = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: FiraSpacing.xl),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final snap = _snapshot;
    if (snap == null) {
      return Text(
        _status ?? 'Unavailable',
        style: TextStyle(color: colors.danger),
      );
    }

    final trustLabel = switch (snap.trustLevel) {
      'official' => pluginText(
        context,
        en: 'Official Verified (Pinned Ed25519)',
        zhHans: '官方固定公钥已验签',
        zhHant: '官方固定公鑰已驗簽',
        ja: '公式署名検証済み',
      ),
      'self_signed' => pluginText(
        context,
        en: 'Self-Signed (Unverified Publisher)',
        zhHans: '自签名（非官方受信任发布者）',
        zhHant: '自簽名（非官方受信任發布者）',
        ja: '自己署名（未検証の発行元）',
      ),
      _ => pluginText(
        context,
        en: 'Unsigned Local / Community Plugin',
        zhHans: '未签名本地 / 社区插件',
        zhHant: '未簽名本機 / 社群外掛',
        ja: '未署名プラグイン',
      ),
    };
    final trustTone = switch (snap.trustLevel) {
      'official' => FiraMetaTagTone.success,
      'self_signed' => FiraMetaTagTone.danger,
      _ => FiraMetaTagTone.neutral,
    };

    return SingleChildScrollView(
      key: Key('plugin_settings_sheet_${snap.pluginId}'),
      padding: const EdgeInsets.only(bottom: FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FiraSurfaceCard(
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    FiraMetaTag(
                      key: const Key('plugin_trust_level_tag'),
                      label: trustLabel,
                      tone: trustTone,
                    ),
                    FiraMetaTag(label: snap.runtime.toUpperCase()),
                    FiraMetaTag(label: 'v${snap.version}'),
                  ],
                ),
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  snap.domains.isEmpty
                      ? pluginText(
                          context,
                          en: 'Network access: None (Offline sandbox)',
                          zhHans: '网络权限：无（离线沙箱）',
                          zhHant: '網路權限：無（離線沙箱）',
                          ja: 'ネットワーク権限: なし（オフライン）',
                        )
                      : '${pluginText(context, en: "Allowed network domains", zhHans: "网络白名单域名", zhHant: "網路白名單網域", ja: "許可ドメイン")}: ${snap.domains.join(", ")}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (snap.declaredProcesses.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.md),
            FiraSectionHeader(
              title: pluginText(
                context,
                en: 'Desktop External Process Permissions',
                zhHans: '桌面端外部程序权限（默认拒绝）',
                zhHant: '桌面端外部程式權限（預設拒絕）',
                ja: 'デスクトップ外部プロセス権限（既定拒否）',
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            FiraGroupedList(
              children: [
                for (final prog in snap.declaredProcesses)
                  Material(
                    color: Colors.transparent,
                    child: SwitchListTile(
                      key: Key('plugin_process_grant_switch_$prog'),
                      value: snap.grantedProcesses.contains(prog),
                      onChanged: _saving
                          ? null
                          : (v) => unawaited(_toggleProcessGrant(prog, v)),
                      title: Text(prog),
                      subtitle: Text(
                        pluginText(
                          context,
                          en: 'Allows this plugin to run local "$prog" binary without a shell.',
                          zhHans: '允许该插件无 Shell 直接调用本机 PATH 中的 "$prog" 程序。',
                          zhHant: '允許該外掛無 Shell 直接呼叫本機 PATH 中的 "$prog" 程式。',
                          ja: 'シェルを介さずローカルの "$prog" 実行を許可します。',
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (snap.settings.isNotEmpty) ...[
            const SizedBox(height: FiraSpacing.md),
            FiraSectionHeader(
              title: pluginText(
                context,
                en: 'Plugin Configuration',
                zhHans: '插件配置项',
                zhHant: '外掛設定項',
                ja: 'プラグイン設定',
              ),
            ),
            const SizedBox(height: FiraSpacing.sm),
            for (final field in snap.settings) ...[
              _buildSettingField(context, field, colors),
              const SizedBox(height: FiraSpacing.sm),
            ],
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                key: const Key('plugin_settings_save_btn'),
                onPressed: _saving ? null : () => unawaited(_saveSettings()),
                icon: const Icon(Icons.save_rounded, size: 17),
                label: Text(
                  pluginText(
                    context,
                    en: 'Save Settings',
                    zhHans: '保存设置',
                    zhHant: '儲存設定',
                    ja: '設定を保存',
                  ),
                ),
              ),
            ),
          ],
          if (_status != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Text(
              _status!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSettingField(
    BuildContext context,
    FiraPluginSettingField field,
    FiraColors colors,
  ) {
    if (field.type == 'boolean') {
      return SwitchListTile(
        key: Key('plugin_setting_bool_${field.key}'),
        contentPadding: EdgeInsets.zero,
        value: _boolValues[field.key] ?? false,
        onChanged: _saving
            ? null
            : (v) => setState(() => _boolValues[field.key] = v),
        title: Text(field.label),
        subtitle: field.help != null ? Text(field.help!) : null,
      );
    }
    if (field.type == 'select' && field.options.isNotEmpty) {
      final current = _selectValues[field.key];
      final safeVal = field.options.contains(current)
          ? current
          : field.options.first;
      return DropdownButtonFormField<String>(
        key: Key('plugin_setting_select_${field.key}'),
        initialValue: safeVal,
        decoration: InputDecoration(
          labelText: field.label,
          helperText: field.help,
          border: const OutlineInputBorder(),
        ),
        items: [
          for (final opt in field.options)
            DropdownMenuItem(value: opt, child: Text(opt)),
        ],
        onChanged: _saving
            ? null
            : (v) {
                if (v != null) setState(() => _selectValues[field.key] = v);
              },
      );
    }
    final ctrl = _textCtrls.putIfAbsent(
      field.key,
      () => TextEditingController(),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: Key('plugin_setting_input_${field.key}'),
          controller: ctrl,
          obscureText: field.isPassword,
          enabled: !_saving,
          decoration: InputDecoration(
            labelText: field.label,
            helperText: field.help,
            hintText: field.isPassword && field.hasSecret
                ? pluginText(
                    context,
                    en: 'Saved in OS keychain (enter new value to replace)',
                    zhHans: '已保存在系统钥匙串（留空则保持不变）',
                    zhHant: '已儲存在系統鑰匙圈（留空則維持不變）',
                    ja: 'OS キーチェーンに保存済み（新しい値で上書き）',
                  )
                : null,
            border: const OutlineInputBorder(),
          ),
        ),
        if (field.isPassword && field.hasSecret)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _saving ? null : () => unawaited(_clearSecret(field.key)),
              child: Text(
                pluginText(
                  context,
                  en: 'Clear Saved Key',
                  zhHans: '清除已保存密钥',
                  zhHant: '清除已儲存金鑰',
                  ja: '保存済みキーを削除',
                ),
                style: TextStyle(color: colors.danger),
              ),
            ),
          ),
      ],
    );
  }
}
