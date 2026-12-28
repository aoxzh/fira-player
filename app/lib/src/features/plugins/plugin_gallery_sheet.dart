// Opt-in First-Party Plugin API 1.0 Utility Gallery Sheet.
//
// Displays curated, compliant first-party plugins filtered strictly by
// DistributionChannel (`open_source` vs `app_store`). None are pre-installed;
// users explicitly opt in to install any item.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_plugin_rpc_ext.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'plugin_l10n.dart';

Future<void> showPluginGallerySheet(
  BuildContext context, {
  required String channel,
}) => showFiraAdaptiveSheet<void>(
  context: context,
  title: pluginText(
    context,
    en: 'First-Party Plugin Gallery',
    zhHans: '官方第一方插件画廊',
    zhHant: '官方第一方外掛畫廊',
    ja: '公式プラグインギャラリー',
  ),
  maxDialogWidth: 640,
  builder: (_) => PluginGallerySheetBody(channel: channel),
);

class PluginGallerySheetBody extends ConsumerStatefulWidget {
  const PluginGallerySheetBody({super.key, required this.channel});

  final String channel;

  @override
  ConsumerState<PluginGallerySheetBody> createState() =>
      _PluginGallerySheetBodyState();
}

class _PluginGallerySheetBodyState
    extends ConsumerState<PluginGallerySheetBody> {
  String? _installingId;
  String? _feedback;

  Future<void> _install(FiraPluginGalleryItem item) async {
    if (_installingId != null) return;
    setState(() {
      _installingId = item.id;
      _feedback = null;
    });
    try {
      final info = await ref
          .read(firaCoreProvider)
          .pluginInstallBuiltin(item.id, channel: widget.channel);
      ref.invalidate(pluginsProvider);
      ref.invalidate(channelPluginsProvider(widget.channel));
      ref.invalidate(pluginGalleryProvider(widget.channel));
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        setState(() {
          _feedback = pluginText(
            context,
            en: 'Installed ${info.name} v${info.version}',
            zhHans: '已安装 ${info.name} v${info.version}',
            zhHant: '已安裝 ${info.name} v${info.version}',
            ja: '${info.name} v${info.version} をインストールしました',
          );
        });
      }
    } catch (e) {
      if (mounted) setState(() => _feedback = '$e');
    } finally {
      if (mounted) setState(() => _installingId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final galleryAsync = ref.watch(pluginGalleryProvider(widget.channel));

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.channel == 'app_store'
                ? pluginText(
                    context,
                    en: 'Showing App Store compliant utility plugins only (metadata, subtitle & danmaku providers). Zero bundled streams.',
                    zhHans: '当前为应用商店合规渠道，仅展示元数据、字幕与弹幕等工具型插件，不含任何第三方片源。',
                    zhHant: '目前為應用程式商店合規通路，僅顯示中繼資料、字幕與彈幕等工具型外掛，不含任何第三方片源。',
                    ja: 'アプリストア準拠のユーティリティプラグイン（メタデータ・字幕・弾幕）のみ表示しています。',
                  )
                : pluginText(
                    context,
                    en: 'All gallery plugins are opt-in (default not installed), sandboxed to explicit domains, and contain zero copyrighted streams.',
                    zhHans: '以下第一方插件默认均未预装，所有网络与外部进程权限均受沙箱严格限制，零内置版权片源。',
                    zhHant: '以下第一方外掛預設皆未預裝，所有網路與外部程序權限均受沙箱嚴格限制，零內建版權片源。',
                    ja: 'すべてのギャラリープラグインは任意インストール（初期未導入）で、厳格なドメイン許可リストで保護されています。',
                  ),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          if (_feedback != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            FiraSurfaceCard(
              padding: const EdgeInsets.all(FiraSpacing.sm),
              child: Text(
                _feedback!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.md),
          galleryAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: FiraSpacing.xl),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Text('$e', style: TextStyle(color: colors.danger)),
            data: (items) {
              if (items.isEmpty) {
                return Text(
                  pluginText(
                    context,
                    en: 'No gallery plugins available for this channel.',
                    zhHans: '当前渠道暂无可用画廊插件。',
                    zhHant: '目前通路暫無可用畫廊外掛。',
                    ja: 'このチャネルで利用可能なプラグインはありません。',
                  ),
                );
              }
              return Column(
                children: [
                  for (final item in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
                      child: FiraSurfaceCard(
                        key: Key('plugin_gallery_card_${item.id}'),
                        padding: const EdgeInsets.all(FiraSpacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: FiraSpacing.xs,
                                        runSpacing: FiraSpacing.xs,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            item.name,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleSmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                ),
                                          ),
                                          FiraMetaTag(
                                            label: item.runtime.toUpperCase(),
                                          ),
                                          if (item.desktopOnly)
                                            const FiraMetaTag(label: 'DESKTOP'),
                                          if (item.appStoreSafe)
                                            const FiraMetaTag(
                                              label: 'STORE SAFE',
                                              tone: FiraMetaTagTone.success,
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: FiraSpacing.xs),
                                      Text(
                                        item.description,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                              height: 1.35,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: FiraSpacing.sm),
                                if (item.installed)
                                  FiraMetaTag(
                                    label: pluginText(
                                      context,
                                      en: 'Installed',
                                      zhHans: '已安装',
                                      zhHant: '已安裝',
                                      ja: '導入済',
                                    ),
                                    tone: FiraMetaTagTone.success,
                                  )
                                else
                                  FilledButton(
                                    key: Key('plugin_gallery_install_${item.id}'),
                                    onPressed: _installingId != null
                                        ? null
                                        : () => unawaited(_install(item)),
                                    child: _installingId == item.id
                                        ? const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : Text(
                                            pluginText(
                                              context,
                                              en: 'Install',
                                              zhHans: '安装',
                                              zhHant: '安裝',
                                              ja: '導入',
                                            ),
                                          ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: FiraSpacing.xs),
                            Wrap(
                              spacing: FiraSpacing.xs,
                              runSpacing: FiraSpacing.xs,
                              children: [
                                for (final cap in item.capabilities)
                                  FiraMetaTag(label: cap),
                                for (final d in item.domains)
                                  FiraMetaTag(label: d),
                                for (final p in item.processes)
                                  FiraMetaTag(
                                    label: 'process:$p',
                                    tone: FiraMetaTagTone.accent,
                                  ),
                              ],
                            ),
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
