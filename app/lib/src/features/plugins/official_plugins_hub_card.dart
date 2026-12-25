// Obsidian Cinema Official Modular Plugins Hub Card & NSFW Plugin Configuration Sheet.
//
// Presents Fira Player's 3 Official Modular Plugins (ALL strictly OFF by default):
// 1. Online Anime (Kazumi JSON rule engine)
// 2. IPTV Live TV (M3U/M3U8 playlists & XMLTV EPG)
// 3. NSFW Online Metadata & Private Vault (Peach-Mitao + MHTI) — hidden in `app_store` channel.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'nsfw_disclaimer_dialog.dart';

/// Top section of `PluginsPage` listing the 3 Official Modular Plugins.
class OfficialPluginsHubCard extends ConsumerStatefulWidget {
  const OfficialPluginsHubCard({
    super.key,
    required this.channel,
    this.busy = false,
  });

  /// Active distribution channel: `'open_source'` or `'app_store'`.
  final String channel;
  final bool busy;

  @override
  ConsumerState<OfficialPluginsHubCard> createState() =>
      _OfficialPluginsHubCardState();
}

class _OfficialPluginsHubCardState
    extends ConsumerState<OfficialPluginsHubCard> {
  bool _nsfwBusy = false;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _toggleNsfw(bool nextEnabled) async {
    if (_nsfwBusy || widget.busy) return;
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');

    if (nextEnabled) {
      final accepted = await showNsfwDisclaimerDialog(context);
      if (!accepted || !mounted) return;
    }

    setState(() => _nsfwBusy = true);
    try {
      await ref
          .read(officialNsfwPluginConfigProvider.notifier)
          .setEnabled(
            nextEnabled,
            disclaimerAcceptedVersion: nextEnabled
                ? kOfficialNsfwDisclaimerVersion
                : null,
          );
      _snack(
        nextEnabled
            ? (zh
                ? '已启用官方 NSFW 元数据与私密库插件'
                : 'Official NSFW Metadata & Private Vault enabled')
            : (zh
                ? '已停用官方 NSFW 插件并锁定私密库'
                : 'Official NSFW plugin disabled and Private Vault locked'),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _nsfwBusy = false);
    }
  }

  Future<void> _openNsfwConfigSheet() async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    await showFiraAdaptiveSheet<void>(
      context: context,
      title: zh
          ? 'NSFW 元数据与私密库配置'
          : 'NSFW Metadata & Private Vault Settings',
      maxDialogWidth: 560,
      builder: (_) => const _NsfwPluginConfigSheetBody(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final onlineAnimeEnabled = ref.watch(officialOnlineAnimePluginProvider);
    final iptvEnabled = ref.watch(officialIptvPluginProvider);
    final nsfwConfig = ref.watch(officialNsfwPluginConfigProvider);
    final showNsfwRow = widget.channel != 'app_store';

    return Column(
      key: const Key('official_plugins_hub_card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FiraSectionHeader(
          title: zh ? '官方模块化插件' : 'Official Modular Plugins',
          subtitle: zh
              ? '默认全部关闭 · 保持纯净本地与 NAS 影院核心'
              : 'All OFF by default · Pure Local & NAS Cinema Core',
        ),
        const SizedBox(height: FiraSpacing.sm),
        FiraGroupedList(
          children: [
            _OfficialPluginRow(
              icon: Icons.live_tv_outlined,
              title: zh ? '在线番剧（Kazumi 规则）' : 'Online Anime (Kazumi Rules)',
              subtitle: zh
                  ? '解锁在线番剧标签页与用户自备 Kazumi JSON 规则引擎（零内置片源）。'
                  : 'Unlocks Online Anime tab & user-supplied Kazumi JSON rule engine (zero bundled streaming sources).',
              tags: [
                FiraMetaTag(label: zh ? '官方' : 'OFFICIAL'),
                FiraMetaTag(
                  label: onlineAnimeEnabled
                      ? (zh ? '已启用' : 'ON')
                      : (zh ? '默认关闭' : 'OFF'),
                  tone: onlineAnimeEnabled
                      ? FiraMetaTagTone.success
                      : FiraMetaTagTone.neutral,
                ),
              ],
              trailing: Switch(
                key: const Key('official_plugin_online_anime_switch'),
                value: onlineAnimeEnabled,
                onChanged: widget.busy
                    ? null
                    : (v) => ref
                        .read(officialOnlineAnimePluginProvider.notifier)
                        .setEnabled(v),
              ),
            ),
            _OfficialPluginRow(
              icon: Icons.tv_outlined,
              title: zh ? 'IPTV 直播电视' : 'IPTV Live TV',
              subtitle: zh
                  ? '解锁直播标签页，支持用户自备 M3U/M3U8 列表与 XMLTV 节目单（零内置频道）。'
                  : 'Unlocks Live TV tab for user-supplied M3U/M3U8 playlists & XMLTV EPG (zero bundled channels).',
              tags: [
                FiraMetaTag(label: zh ? '官方' : 'OFFICIAL'),
                FiraMetaTag(
                  label: iptvEnabled
                      ? (zh ? '已启用' : 'ON')
                      : (zh ? '默认关闭' : 'OFF'),
                  tone: iptvEnabled
                      ? FiraMetaTagTone.success
                      : FiraMetaTagTone.neutral,
                ),
              ],
              trailing: Switch(
                key: const Key('official_plugin_iptv_switch'),
                value: iptvEnabled,
                onChanged: widget.busy
                    ? null
                    : (v) => ref
                        .read(officialIptvPluginProvider.notifier)
                        .setEnabled(v),
              ),
            ),
            if (showNsfwRow)
              _OfficialPluginRow(
                key: const Key('official_plugin_nsfw_row'),
                icon: Icons.lock_outline_rounded,
                title: zh
                    ? 'NSFW 在线元数据与私密库（Peach + MHTI）'
                    : 'NSFW Online Metadata & Private Vault (Peach-Mitao + MHTI)',
                subtitle: zh
                    ? '解锁番号/里番元数据、可选 TMDB R18 / 自定义后端、封面裁剪与私密库隔离（零内置内容）。'
                    : 'Unlocks Peach/MHTI parsing, opt-in TMDB R18 or custom backend, cover crop & Private Vault (zero bundled content).',
                tags: [
                  const FiraMetaTag(label: '18+'),
                  FiraMetaTag(label: zh ? '官方' : 'OFFICIAL'),
                  FiraMetaTag(
                    label: nsfwConfig.enabled
                        ? (zh ? '已启用' : 'ON')
                        : (zh ? '默认关闭' : 'OFF'),
                    tone: nsfwConfig.enabled
                        ? FiraMetaTagTone.success
                        : FiraMetaTagTone.neutral,
                  ),
                ],
                trailing: Switch(
                  key: const Key('official_plugin_nsfw_switch'),
                  value: nsfwConfig.enabled,
                  onChanged: (widget.busy || _nsfwBusy) ? null : _toggleNsfw,
                ),
                footer: nsfwConfig.enabled
                    ? Wrap(
                        spacing: FiraSpacing.sm,
                        runSpacing: FiraSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('official_plugin_nsfw_config_btn'),
                            onPressed: _openNsfwConfigSheet,
                            icon: const Icon(Icons.tune_rounded, size: 16),
                            label: Text(zh ? '配置' : 'Configure'),
                          ),
                          if (nsfwConfig.tmdbR18Enabled)
                            const FiraMetaTag(label: 'TMDB R18'),
                          if (nsfwConfig.blurThumbnails)
                            FiraMetaTag(label: zh ? '缩略图模糊' : 'BLUR'),
                          if (nsfwConfig.hasVaultPin)
                            FiraMetaTag(label: zh ? 'PIN 锁' : 'PIN'),
                        ],
                      )
                    : null,
              ),
          ],
        ),
      ],
    );
  }
}

class _OfficialPluginRow extends StatelessWidget {
  const _OfficialPluginRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tags,
    required this.trailing,
    this.footer,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> tags;
  final Widget trailing;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: FiraSpacing.md,
        vertical: FiraSpacing.sm + 2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: colors.onSurfaceVariant),
              const SizedBox(width: FiraSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: FiraSpacing.xs + 2,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: colors.onSurface,
                          ),
                        ),
                        ...tags,
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              trailing,
            ],
          ),
          if (footer != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Padding(
              padding: const EdgeInsets.only(left: 20 + FiraSpacing.md),
              child: footer!,
            ),
          ],
        ],
      ),
    );
  }
}

class _NsfwPluginConfigSheetBody extends ConsumerStatefulWidget {
  const _NsfwPluginConfigSheetBody();

  @override
  ConsumerState<_NsfwPluginConfigSheetBody> createState() =>
      _NsfwPluginConfigSheetBodyState();
}

class _NsfwPluginConfigSheetBodyState
    extends ConsumerState<_NsfwPluginConfigSheetBody> {
  late bool _tmdbR18;
  late bool _autoCropPoster;
  late bool _blurThumbnails;
  late final TextEditingController _endpointUrlCtrl;
  final TextEditingController _tokenCtrl = TextEditingController();
  final TextEditingController _pinCtrl = TextEditingController();

  bool _saving = false;
  bool _testingR18 = false;
  bool _pinBusy = false;
  FiraTmdbR18ProbeResult? _probeResult;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    final cfg = ref.read(officialNsfwPluginConfigProvider);
    _tmdbR18 = cfg.tmdbR18Enabled;
    _autoCropPoster = cfg.autoCropPoster;
    _blurThumbnails = cfg.blurThumbnails;
    _endpointUrlCtrl = TextEditingController(text: cfg.customEndpointUrl ?? '');
  }

  @override
  void dispose() {
    _endpointUrlCtrl.dispose();
    _tokenCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveSettings() async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() {
      _saving = true;
      _statusMessage = null;
    });
    try {
      final rawUrl = _endpointUrlCtrl.text.trim();
      final notifier = ref.read(officialNsfwPluginConfigProvider.notifier);
      await notifier.updateConfig(
        tmdbR18: _tmdbR18,
        customEndpointUrl: rawUrl.isEmpty ? null : rawUrl,
        autoCropPoster: _autoCropPoster,
        blurThumbnails: _blurThumbnails,
      );
      final rawToken = _tokenCtrl.text.trim();
      if (rawToken.isNotEmpty) {
        await notifier.setCustomEndpointToken(rawToken);
        _tokenCtrl.clear();
      }
      if (mounted) {
        setState(
          () => _statusMessage = zh ? '配置已保存' : 'Configuration saved',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearEndpointToken() async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() => _saving = true);
    try {
      await ref
          .read(officialNsfwPluginConfigProvider.notifier)
          .setCustomEndpointToken(null);
      if (mounted) {
        setState(
          () => _statusMessage =
              zh ? '已清除后端 Keychain 令牌' : 'Custom endpoint token cleared',
        );
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _testTmdbR18() async {
    setState(() {
      _testingR18 = true;
      _probeResult = null;
      _statusMessage = null;
    });
    try {
      final res = await ref.read(firaCoreProvider).testTmdbR18Visibility();
      if (mounted) setState(() => _probeResult = res);
    } catch (e) {
      if (mounted) setState(() => _statusMessage = '$e');
    } finally {
      if (mounted) setState(() => _testingR18 = false);
    }
  }

  Future<void> _setPin(String? pin) async {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final cleaned = pin?.trim();
    if (cleaned != null && cleaned.isNotEmpty && cleaned.length < 4) {
      setState(
        () => _statusMessage = zh
            ? 'PIN 至少需要 4 位字符或数字'
            : 'Vault PIN must be at least 4 characters',
      );
      return;
    }
    setState(() {
      _pinBusy = true;
      _statusMessage = null;
    });
    try {
      final hasPin = await ref
          .read(officialNsfwPluginConfigProvider.notifier)
          .setVaultPin(cleaned);
      _pinCtrl.clear();
      if (mounted) {
        setState(
          () => _statusMessage = hasPin
              ? (zh ? '私密库 PIN 已更新' : 'Vault PIN updated')
              : (zh ? '私密库 PIN 已清除' : 'Vault PIN cleared'),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = '$e');
    } finally {
      if (mounted) setState(() => _pinBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final cfg = ref.watch(officialNsfwPluginConfigProvider);

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FiraSurfaceCard(
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    zh
                        ? '本地优先：即使不启用 TMDB R18 或自定义在线后端，您本地与 NAS 目录中自备的 .nfo 侧车文件与本地封面图片仍可完整离线识别。'
                        : 'Local-first: Your own local and NAS .nfo sidecar files and local covers work cleanly offline even without enabling TMDB R18 or any custom online scraper.',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          FiraSectionHeader(
            title: zh ? '在线元数据来源（可选）' : 'Online Metadata Sources (Optional)',
          ),
          const SizedBox(height: FiraSpacing.xs),
          FiraGroupedList(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                zh
                                    ? 'TMDB R18 查询（include_adult=true）'
                                    : 'TMDB R18 Lookup (include_adult=true)',
                                style: textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                zh
                                    ? '允许在刮削里番/成人向条目时向 TMDB 请求 R18 结果。'
                                    : 'Opt in to TMDB adult results when matching OVA or adult titles.',
                                style: textTheme.bodySmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          key: const Key('nsfw_config_tmdb_r18_switch'),
                          value: _tmdbR18,
                          onChanged: _saving
                              ? null
                              : (v) => setState(() => _tmdbR18 = v),
                        ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Wrap(
                      spacing: FiraSpacing.sm,
                      runSpacing: FiraSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          key: const Key('nsfw_config_test_r18_btn'),
                          onPressed: _testingR18 ? null : _testTmdbR18,
                          icon: const Icon(Icons.radar_rounded, size: 16),
                          label: Text(
                            _testingR18
                                ? (zh ? '检测中…' : 'Testing…')
                                : (zh
                                    ? '测试 R18 可见性'
                                    : 'Test R18 Visibility'),
                          ),
                        ),
                        if (_probeResult != null)
                          FiraMetaTag(
                            label: _probeResult!.adultResultsVisible
                                ? (zh
                                    ? 'R18 可用 (${_probeResult!.resultCount})'
                                    : 'R18 VISIBLE (${_probeResult!.resultCount})')
                                : (zh ? 'R18 不可见' : 'NOT VISIBLE'),
                            tone: _probeResult!.adultResultsVisible
                                ? FiraMetaTagTone.success
                                : FiraMetaTagTone.danger,
                          ),
                      ],
                    ),
                    if (_probeResult != null &&
                        _probeResult!.message.isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Text(
                        _probeResult!.message,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(FiraSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            zh
                                ? '自定义 MetaTube / MHTI 兼容后端'
                                : 'Custom MetaTube / MHTI Backend',
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (cfg.hasCustomEndpointToken)
                          FiraMetaTag(
                            label: zh ? '已存令牌' : 'TOKEN SAVED',
                            tone: FiraMetaTagTone.success,
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    TextField(
                      key: const Key('nsfw_config_endpoint_url_field'),
                      controller: _endpointUrlCtrl,
                      decoration: InputDecoration(
                        labelText: zh ? '后端基础地址（URL）' : 'Backend Base URL',
                        hintText: 'https://metatube.example.internal',
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    TextField(
                      key: const Key('nsfw_config_endpoint_token_field'),
                      controller: _tokenCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: zh
                            ? 'Bearer 令牌（存入系统钥匙串，可选）'
                            : 'Bearer Token (Keychain, Optional)',
                        hintText: cfg.hasCustomEndpointToken
                            ? (zh ? '输入新令牌以覆盖' : 'Enter new token to replace')
                            : (zh ? '留空表示无鉴权' : 'Leave empty if not required'),
                      ),
                    ),
                    if (cfg.hasCustomEndpointToken) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          key: const Key('nsfw_config_clear_token_btn'),
                          onPressed: _saving ? null : _clearEndpointToken,
                          child: Text(
                            zh ? '清除已存令牌' : 'Clear Saved Token',
                            style: TextStyle(color: colors.danger),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          FiraSectionHeader(
            title: zh ? '海报裁剪与隐私保护' : 'Artwork & Discreet Privacy',
          ),
          const SizedBox(height: FiraSpacing.xs),
          FiraGroupedList(
            children: [
              FiraListRow(
                icon: Icons.crop_portrait_rounded,
                title: zh
                    ? '自动右半封面裁剪（47.2%）'
                    : 'Auto Right-Half Poster Crop (47.2%)',
                subtitle: zh
                    ? '自动从横版封面右侧 47.2% 裁剪 2:3 竖版海报。'
                    : 'Crop 2:3 portrait posters from the right 47.2% of landscape covers.',
                trailing: Switch(
                  key: const Key('nsfw_config_auto_crop_switch'),
                  value: _autoCropPoster,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _autoCropPoster = v),
                ),
              ),
              FiraListRow(
                icon: Icons.blur_on_rounded,
                title: zh ? '隐私模糊模式' : 'Discreet Blur Mode',
                subtitle: zh
                    ? '进入私密库时默认对海报与背景缩略图应用高斯模糊。'
                    : 'Blur posters and fanart thumbnails by default inside Private Vault.',
                trailing: Switch(
                  key: const Key('nsfw_config_blur_switch'),
                  value: _blurThumbnails,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _blurThumbnails = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.md),
          FiraSectionHeader(
            title: zh ? '私密库 PIN 锁' : 'Private Vault PIN Lock',
            trailing: FiraMetaTag(
              label: cfg.hasVaultPin
                  ? (zh ? '已设置' : 'PIN ACTIVE')
                  : (zh ? '未设置' : 'NO PIN'),
              tone: cfg.hasVaultPin
                  ? FiraMetaTagTone.success
                  : FiraMetaTagTone.neutral,
            ),
          ),
          const SizedBox(height: FiraSpacing.xs),
          FiraSurfaceCard(
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('nsfw_config_pin_field'),
                  controller: _pinCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: cfg.hasVaultPin
                        ? (zh ? '新 PIN（至少 4 位）' : 'New Vault PIN (4+ chars)')
                        : (zh ? '设置 PIN（至少 4 位）' : 'Set Vault PIN (4+ chars)'),
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                Wrap(
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.xs,
                  children: [
                    OutlinedButton(
                      key: const Key('nsfw_config_set_pin_btn'),
                      onPressed: _pinBusy
                          ? null
                          : () => _setPin(_pinCtrl.text),
                      child: Text(
                        cfg.hasVaultPin
                            ? (zh ? '修改 PIN' : 'Change PIN')
                            : (zh ? '设置 PIN' : 'Set PIN'),
                      ),
                    ),
                    if (cfg.hasVaultPin)
                      TextButton(
                        key: const Key('nsfw_config_clear_pin_btn'),
                        onPressed: _pinBusy ? null : () => _setPin(null),
                        child: Text(
                          zh ? '清除 PIN' : 'Clear PIN',
                          style: TextStyle(color: colors.danger),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            Text(
              _statusMessage!,
              key: const Key('nsfw_config_status_msg'),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.lg),
          FilledButton(
            key: const Key('nsfw_config_save_btn'),
            onPressed: _saving ? null : _saveSettings,
            child: Text(
              _saving
                  ? (zh ? '保存中…' : 'Saving…')
                  : (zh ? '保存配置' : 'Save Settings'),
            ),
          ),
        ],
      ),
    );
  }
}
