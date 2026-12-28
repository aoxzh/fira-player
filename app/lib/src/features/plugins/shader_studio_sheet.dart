// Official Modular Plugin: Custom GLSL Shader Studio
// (`dev.fira.plugin.official-shader-studio`, default OFF, App Store SAFE).
//
// Imports validated `.glsl` shader packs (`PluginKind::Shader`, `runtime: "none"`,
// <= 512 KiB/file), displays `//!DESC`/`//!HOOK` metadata, and manages an ordered
// custom `libmpv` shader chain with sub-4K auto-bypass protection.

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_plugin_rpc_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../player/anime4k_shaders.dart';
import 'plugin_l10n.dart';

/// Opens the Custom GLSL Shader Studio adaptive sheet (callable from Plugins Hub
/// or Player Video DSP drawer).
Future<void> showShaderStudioSheet(BuildContext context) =>
    showFiraAdaptiveSheet<void>(
      context: context,
      title: pluginText(
        context,
        en: 'Custom GLSL Shader Studio',
        zhHans: '自定义 GLSL 着色器工坊',
        zhHant: '自訂 GLSL 著色器工坊',
        ja: 'カスタム GLSL シェーダースタジオ',
      ),
      maxDialogWidth: 620,
      builder: (_) => const ShaderStudioSheetBody(),
    );

class ShaderStudioSheetBody extends ConsumerStatefulWidget {
  const ShaderStudioSheetBody({super.key});

  @override
  ConsumerState<ShaderStudioSheetBody> createState() =>
      _ShaderStudioSheetBodyState();
}

class _ShaderStudioSheetBodyState extends ConsumerState<ShaderStudioSheetBody> {
  bool _busy = false;
  String? _status;

  Future<void> _importGlslFiles() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['glsl'],
    );
    if (picked.isEmpty || !mounted) return;
    setState(() {
      _busy = true;
      _status = null;
    });
    try {
      final files = <({String name, String content})>[];
      for (final f in picked) {
        final p = f.path;
        if (p == null) continue;
        final content = await File(p).readAsString();
        files.add((name: f.name, content: content));
      }
      if (files.isEmpty) return;
      final defaultName = files.length == 1
          ? files.first.name.replaceAll(RegExp(r'\.glsl$', caseSensitive: false), '')
          : 'Custom Shader Pack (${files.length})';
      final pack = await ref
          .read(firaCoreProvider)
          .pluginInstallShaderPack(name: defaultName, files: files);
      ref.invalidate(installedShaderPacksProvider);
      ref.invalidate(pluginsProvider);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        setState(() => _status = '${pack.name} (${pack.files.length} GLSL)');
      }
    } catch (e) {
      if (mounted) setState(() => _status = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pasteGlslSnippet() async {
    final input = await showDialog<({String name, String fileName, String code})>(
      context: context,
      builder: (_) => const _PasteGlslShaderDialog(),
    );
    if (input != null && mounted) {
      setState(() {
        _busy = true;
        _status = null;
      });
      try {
        final pack = await ref
            .read(firaCoreProvider)
            .pluginInstallShaderPack(
              name: input.name,
              files: [(name: input.fileName, content: input.code)],
            );
        ref.invalidate(installedShaderPacksProvider);
        ref.invalidate(pluginsProvider);
        ref.read(libraryRefreshTickProvider.notifier).bump();
        if (mounted) {
          setState(() => _status = '${pack.name} (${pack.files.length} GLSL)');
        }
      } catch (e) {
        if (mounted) setState(() => _status = '$e');
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final packsAsync = ref.watch(installedShaderPacksProvider);
    final chain = ref.watch(customShaderChainProvider);

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            children: [
              FilledButton.icon(
                key: const Key('shader_import_file_btn'),
                onPressed: _busy ? null : () => unawaited(_importGlslFiles()),
                icon: const Icon(Icons.upload_file_rounded, size: 17),
                label: Text(
                  pluginText(
                    context,
                    en: 'Import .glsl Files',
                    zhHans: '导入 .glsl 着色器',
                    zhHant: '匯入 .glsl 著色器',
                    ja: '.glsl をインポート',
                  ),
                ),
              ),
              OutlinedButton.icon(
                key: const Key('shader_paste_btn'),
                onPressed: _busy ? null : () => unawaited(_pasteGlslSnippet()),
                icon: const Icon(Icons.code_rounded, size: 17),
                label: Text(
                  pluginText(
                    context,
                    en: 'Paste GLSL',
                    zhHans: '粘贴 GLSL',
                    zhHant: '貼上 GLSL',
                    ja: 'GLSL を貼り付け',
                  ),
                ),
              ),
            ],
          ),
          if (_status != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Text(
              _status!,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          FiraSectionHeader(
            title: pluginText(
              context,
              en: 'Active Custom Shader Chain (${chain.shaderPaths.length})',
              zhHans: '当前生效着色器链（${chain.shaderPaths.length}）',
              zhHant: '目前生效著色器鏈（${chain.shaderPaths.length}）',
              ja: '有効なシェーダーチェーン（${chain.shaderPaths.length}）',
            ),
          ),
          const SizedBox(height: FiraSpacing.xs),
          SwitchListTile(
            key: const Key('shader_sub4k_guard_switch'),
            contentPadding: EdgeInsets.zero,
            value: chain.onlySub4k,
            onChanged: (v) => unawaited(
              ref.read(customShaderChainProvider.notifier).setOnlySub4k(v),
            ),
            title: Text(
              pluginText(
                context,
                en: 'Auto-bypass on 4K+ video (protect 4K60 frame pacing)',
                zhHans: '4K 及以上影片自动旁路（保护 4K60 帧率）',
                zhHant: '4K 及以上影片自動旁路（保護 4K60 幀率）',
                ja: '4K 以上の動画では自動バイパス（4K60 フレーム維持）',
              ),
            ),
          ),
          if (chain.shaderPaths.isEmpty)
            Text(
              pluginText(
                context,
                en: 'No custom shaders active in chain. Add any .glsl file below.',
                zhHans: '当前未启用自定义着色器链，请从下方已安装包中添加。',
                zhHant: '目前未啟用自訂著色器鏈，請從下方已安裝套件中新增。',
                ja: 'カスタムチェーンは空です。下のインストール済みパックから追加してください。',
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            )
          else
            Column(
              children: [
                for (var i = 0; i < chain.shaderPaths.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
                    child: FiraSurfaceCard(
                      key: Key('shader_chain_row_$i'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.sm,
                        vertical: FiraSpacing.xs,
                      ),
                      child: Row(
                        children: [
                          FiraMetaTag(label: '#${i + 1}'),
                          const SizedBox(width: FiraSpacing.sm),
                          Expanded(
                            child: Text(
                              chain.shaderPaths[i]
                                  .split(RegExp(r'[/\\]'))
                                  .last,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Move Up',
                            onPressed: i == 0
                                ? null
                                : () => unawaited(
                                    ref
                                        .read(customShaderChainProvider.notifier)
                                        .moveShader(i, -1),
                                  ),
                            icon: const Icon(Icons.arrow_upward_rounded, size: 16),
                          ),
                          IconButton(
                            tooltip: 'Move Down',
                            onPressed: i == chain.shaderPaths.length - 1
                                ? null
                                : () => unawaited(
                                    ref
                                        .read(customShaderChainProvider.notifier)
                                        .moveShader(i, 1),
                                  ),
                            icon: const Icon(
                              Icons.arrow_downward_rounded,
                              size: 16,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Remove',
                            onPressed: () => unawaited(
                              ref
                                  .read(customShaderChainProvider.notifier)
                                  .removeShader(chain.shaderPaths[i]),
                            ),
                            icon: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: colors.danger,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    key: const Key('shader_clear_chain_btn'),
                    onPressed: () => unawaited(
                      ref.read(customShaderChainProvider.notifier).clearChain(),
                    ),
                    child: Text(
                      pluginText(
                        context,
                        en: 'Clear Chain',
                        zhHans: '清空着色器链',
                        zhHant: '清空著色器鏈',
                        ja: 'チェーンをクリア',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          const SizedBox(height: FiraSpacing.md),
          FiraSectionHeader(
            title: pluginText(
              context,
              en: 'Installed Shader Packs',
              zhHans: '已安装的 GLSL 着色器包',
              zhHant: '已安裝的 GLSL 著色器套件',
              ja: 'インストール済みシェーダーパック',
            ),
          ),
          const SizedBox(height: FiraSpacing.xs),
          packsAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: FiraSpacing.md),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Text('$e', style: TextStyle(color: colors.danger)),
            data: (packs) {
              if (packs.isEmpty) {
                return Text(
                  pluginText(
                    context,
                    en: 'No custom GLSL shader packs installed yet (Pure GLSL text, zero network or code execution).',
                    zhHans: '尚未安装自定义 GLSL 着色器包（纯文本着色器，零网络与代码执行权限）。',
                    zhHant: '尚未安裝自訂 GLSL 著色器套件（純文字著色器，零網路與程式碼執行權限）。',
                    ja: 'カスタム GLSL シェーダーパックはまだありません。',
                  ),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                );
              }
              return Column(
                children: [
                  for (final pack in packs)
                    Padding(
                      padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                      child: FiraSurfaceCard(
                        key: Key('shader_pack_card_${pack.pluginId}'),
                        padding: const EdgeInsets.all(FiraSpacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${pack.name} v${pack.version}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                ),
                                IconButton(
                                  tooltip: AppLocalizations.of(context).pluginsUninstall,
                                  onPressed: _busy
                                      ? null
                                      : () async {
                                          for (final f in pack.files) {
                                            await ref
                                                .read(
                                                  customShaderChainProvider
                                                      .notifier,
                                                )
                                                .removeShader(f.path);
                                          }
                                          await ref
                                              .read(firaCoreProvider)
                                              .pluginUninstall(pack.pluginId);
                                          ref.invalidate(
                                            installedShaderPacksProvider,
                                          );
                                          ref.invalidate(pluginsProvider);
                                        },
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    size: 18,
                                    color: colors.danger,
                                  ),
                                ),
                              ],
                            ),
                            for (final file in pack.files) ...[
                              const SizedBox(height: FiraSpacing.xs),
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          file.desc ?? file.name,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w500,
                                              ),
                                        ),
                                        Wrap(
                                          spacing: FiraSpacing.xs,
                                          children: [
                                            Text(
                                              '${file.name} · ${(file.sizeBytes / 1024).toStringAsFixed(1)} KiB',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .labelSmall
                                                  ?.copyWith(
                                                    color:
                                                        colors.onSurfaceVariant,
                                                  ),
                                            ),
                                            for (final h in file.hooks)
                                              FiraMetaTag(label: 'HOOK:$h'),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  OutlinedButton(
                                    key: Key('shader_add_chain_${file.name}'),
                                    onPressed:
                                        chain.shaderPaths.contains(file.path)
                                        ? null
                                        : () => unawaited(
                                            ref
                                                .read(
                                                  customShaderChainProvider
                                                      .notifier,
                                                )
                                                .addShader(file.path),
                                          ),
                                    child: Text(
                                      chain.shaderPaths.contains(file.path)
                                          ? pluginText(
                                              context,
                                              en: 'Added',
                                              zhHans: '已添加',
                                              zhHant: '已新增',
                                              ja: '追加済',
                                            )
                                          : pluginText(
                                              context,
                                              en: 'Add',
                                              zhHans: '加入链',
                                              zhHant: '加入鏈',
                                              ja: '追加',
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PasteGlslShaderDialog extends StatefulWidget {
  const _PasteGlslShaderDialog();

  @override
  State<_PasteGlslShaderDialog> createState() => _PasteGlslShaderDialogState();
}

class _PasteGlslShaderDialogState extends State<_PasteGlslShaderDialog> {
  final TextEditingController _nameCtrl =
      TextEditingController(text: 'Custom Cinema Shader');
  final TextEditingController _fileCtrl =
      TextEditingController(text: 'custom_filter.glsl');
  final TextEditingController _codeCtrl = TextEditingController(
    text:
        '//!DESC Custom Cinema Contrast Boost\n//!HOOK MAIN\n//!BIND HOOKED\nvec4 hook() { return HOOKED_tex(HOOKED_pos); }\n',
  );

  @override
  void dispose() {
    _nameCtrl.dispose();
    _fileCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('shader_paste_dialog'),
      title: Text(
        pluginText(
          context,
          en: 'Create GLSL Shader Pack',
          zhHans: '粘贴创建 GLSL 着色器',
          zhHant: '貼上建立 GLSL 著色器',
          ja: 'GLSL シェーダーを作成',
        ),
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('shader_pack_name_input'),
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Pack Name',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                key: const Key('shader_file_name_input'),
                controller: _fileCtrl,
                decoration: const InputDecoration(
                  labelText: 'Filename (.glsl)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                key: const Key('shader_glsl_code_input'),
                controller: _codeCtrl,
                minLines: 5,
                maxLines: 10,
                decoration: const InputDecoration(
                  labelText: 'GLSL Source (<= 512 KiB)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppLocalizations.of(context).connectCancel),
        ),
        FilledButton(
          key: const Key('shader_paste_confirm_btn'),
          onPressed: () => Navigator.of(context).pop((
            name: _nameCtrl.text,
            fileName: _fileCtrl.text,
            code: _codeCtrl.text,
          )),
          child: Text(AppLocalizations.of(context).connectAdd),
        ),
      ],
    );
  }
}
