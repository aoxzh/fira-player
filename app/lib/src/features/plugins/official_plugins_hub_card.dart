// Obsidian Cinema Official Modular Plugins Hub Card & NSFW Plugin Configuration Sheet.
//
// Presents Fira Player's 3 Official Modular Plugins (ALL strictly OFF by default):
// 1. Online Anime (Kazumi JSON rule engine)
// 2. IPTV Live TV (M3U/M3U8 playlists & XMLTV EPG)
// 3. NSFW Online Metadata & Private Vault (Peach-Mitao + MHTI) — hidden in `app_store` channel.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../shell/app_shell.dart';
import '../../shell/glass_sidebar.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_motion.dart';
import '../anime/online_anime_page.dart';
import '../discover/discover_page.dart';
import '../iptv/iptv_page.dart';
import '../library/nsfw_vault_page.dart';
import '../nsfw/nsfw_online_store.dart';
import '../podcasts/podcasts_page.dart';
import 'nsfw_disclaimer_dialog.dart';
import 'plugin_l10n.dart';
import 'shader_studio_sheet.dart';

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
    final l10n = AppLocalizations.of(context);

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
      if (!nextEnabled) {
        await ref.read(nsfwOnlineSearchHistoryProvider.notifier).clearAll();
        await ref.read(nsfwOnlineSecretsProvider.notifier).clearAll();
      }
      _snack(
        nextEnabled
            ? l10n.officialPluginNsfwEnabledSnack
            : l10n.officialPluginNsfwDisabledSnack,
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _nsfwBusy = false);
    }
  }

  Future<void> _openNsfwConfigSheet() async {
    final l10n = AppLocalizations.of(context);
    await showFiraAdaptiveSheet<void>(
      context: context,
      title: l10n.nsfwConfigSheetTitle,
      maxDialogWidth: 560,
      builder: (_) => const _NsfwPluginConfigSheetBody(),
    );
  }

  Future<void> _openPrivateVault() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const NsfwVaultPage()),
    );
  }

  void _jumpToShellTab(int tabIndex, Widget fallbackPage) {
    final shellActive = ref.read(firaShellActiveProvider);
    if (shellActive && Navigator.of(context).canPop()) {
      ref.read(firaShellRequestedTabProvider.notifier).requestTab(tabIndex);
      Navigator.of(context).pop();
      return;
    }
    unawaited(
      Navigator.of(context).push(
        FiraCinemaPageRoute<void>(builder: (_) => fallbackPage),
      ),
    );
  }

  void _jumpToNsfwTab() {
    ref
        .read(firaShellRequestedTabProvider.notifier)
        .requestTab(FiraNavDestination.nsfwIndex);
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final onlineAnimeEnabled = ref.watch(officialOnlineAnimePluginProvider);
    final iptvEnabled = ref.watch(officialIptvPluginProvider);
    final podcastsEnabled = ref.watch(officialPodcastsPluginProvider);
    final discoverEnabled = ref.watch(officialDiscoverPluginProvider);
    final shaderStudioEnabled = ref.watch(officialShaderStudioPluginProvider);
    final nsfwConfig = ref.watch(officialNsfwPluginConfigProvider);
    final shellActive = ref.watch(firaShellActiveProvider);
    final isOpenSource = widget.channel != 'app_store';
    final showNsfwRow = isOpenSource;

    return Column(
      key: const Key('official_plugins_hub_card'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FiraSectionHeader(
          title: l10n.officialPluginsHeaderTitle,
          subtitle: l10n.officialPluginsHeaderSubtitle,
        ),
        const SizedBox(height: FiraSpacing.sm),
        FiraGroupedList(
          children: [
            if (isOpenSource)
              _OfficialPluginRow(
                key: const Key('official_plugin_online_anime_row'),
                icon: Icons.live_tv_outlined,
                title: l10n.officialPluginOnlineAnimeTitle,
                subtitle: l10n.officialPluginOnlineAnimeDesc,
                tags: const [],
                trailing: Switch(
                  key: const Key('official_plugin_online_anime_switch'),
                  value: onlineAnimeEnabled,
                  onChanged: widget.busy
                      ? null
                      : (v) => ref
                          .read(officialOnlineAnimePluginProvider.notifier)
                          .setEnabled(v),
                ),
                footer: onlineAnimeEnabled
                    ? FilledButton.tonalIcon(
                        key: const Key('official_plugin_online_anime_open_btn'),
                        onPressed: () => _jumpToShellTab(
                          FiraNavDestination.onlineAnimeIndex,
                          const OnlineAnimePage(),
                        ),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: Text(l10n.navAnime),
                      )
                    : null,
              ),
            _OfficialPluginRow(
              icon: Icons.tv_outlined,
              title: l10n.officialPluginIptvTitle,
              subtitle: l10n.officialPluginIptvDesc,
              tags: const [],
              trailing: Switch(
                key: const Key('official_plugin_iptv_switch'),
                value: iptvEnabled,
                onChanged: widget.busy
                    ? null
                    : (v) => ref
                        .read(officialIptvPluginProvider.notifier)
                        .setEnabled(v),
              ),
              footer: iptvEnabled
                  ? FilledButton.tonalIcon(
                      key: const Key('official_plugin_iptv_open_btn'),
                      onPressed: () => _jumpToShellTab(
                        FiraNavDestination.iptvIndex,
                        const IptvPage(),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text(l10n.navIptv),
                    )
                  : null,
            ),
            _OfficialPluginRow(
              key: const Key('official_plugin_podcasts_row'),
              icon: Icons.podcasts_rounded,
              title: pluginText(
                context,
                en: 'Video Podcasts & RSS/OPML Feeds',
                zhHans: '视频播客与 RSS/OPML 订阅',
                zhHant: '影片播客與 RSS/OPML 訂閱',
                ja: 'ビデオポッドキャスト & RSS/OPML',
              ),
              subtitle: pluginText(
                context,
                en: 'Subscribe to RSS 2.0 / Atom / MediaRSS video feeds and import/export OPML 2.0. Zero bundled feeds.',
                zhHans: '支持 RSS 2.0 / Atom / MediaRSS 视频订阅源与 OPML 2.0 导入导出，零内置第三方内容。',
                zhHant: '支援 RSS 2.0 / Atom / MediaRSS 影片訂閱源與 OPML 2.0 匯入匯出，零內建第三方內容。',
                ja: 'RSS 2.0 / Atom / MediaRSS フィードと OPML 2.0 に対応（バンドルなし）。',
              ),
              tags: const [],
              trailing: Switch(
                key: const Key('official_plugin_podcasts_switch'),
                value: podcastsEnabled,
                onChanged: widget.busy
                    ? null
                    : (v) => ref
                        .read(officialPodcastsPluginProvider.notifier)
                        .setEnabled(v),
              ),
              footer: podcastsEnabled
                  ? FilledButton.tonalIcon(
                      key: const Key('official_plugin_podcasts_open_btn'),
                      onPressed: () => Navigator.of(context).push(
                        FiraCinemaPageRoute<void>(
                          builder: (_) => const PodcastsPage(),
                        ),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text(
                        pluginText(
                          context,
                          en: 'Open Podcasts',
                          zhHans: '打开视频播客',
                          zhHant: '開啟影片播客',
                          ja: 'ポッドキャストを開く',
                        ),
                      ),
                    )
                  : null,
            ),
            _OfficialPluginRow(
              key: const Key('official_plugin_discover_row'),
              icon: Icons.local_movies_outlined,
              title: pluginText(
                context,
                en: 'Cinema Discovery & Trailers Hub',
                zhHans: '影院发现与官方预告片中心',
                zhHant: '影院探索與官方預告片中心',
                ja: 'シネマ発見 & 公式予告編ハブ',
              ),
              subtitle: pluginText(
                context,
                en: 'Browse TMDB trending & upcoming movies with local library match badges and official trailers (metadata only).',
                zhHans: '基于个人 TMDB 密钥浏览热门与即将上映片单，自动标注本地片库已有影片并查看官方预告片。',
                zhHant: '基於個人 TMDB 金鑰瀏覽熱門與即將上映片單，自動標註本機片庫已有影片並查看官方預告片。',
                ja: '個人の TMDB キーでトレンド・公開予定・公式予告編を閲覧し、ローカル所持作品を強調表示します。',
              ),
              tags: const [],
              trailing: Switch(
                key: const Key('official_plugin_discover_switch'),
                value: discoverEnabled,
                onChanged: widget.busy
                    ? null
                    : (v) => ref
                        .read(officialDiscoverPluginProvider.notifier)
                        .setEnabled(v),
              ),
              footer: discoverEnabled
                  ? FilledButton.tonalIcon(
                      key: const Key('official_plugin_discover_open_btn'),
                      onPressed: () => Navigator.of(context).push(
                        FiraCinemaPageRoute<void>(
                          builder: (_) => const DiscoverPage(),
                        ),
                      ),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text(
                        pluginText(
                          context,
                          en: 'Open Discovery Hub',
                          zhHans: '打开影院发现',
                          zhHant: '開啟影院探索',
                          ja: 'シネマ発見を開く',
                        ),
                      ),
                    )
                  : null,
            ),
            _OfficialPluginRow(
              key: const Key('official_plugin_shader_studio_row'),
              icon: Icons.auto_fix_high_outlined,
              title: pluginText(
                context,
                en: 'Custom GLSL Shader Studio',
                zhHans: '自定义 GLSL 着色器工坊',
                zhHant: '自訂 GLSL 著色器工坊',
                ja: 'カスタム GLSL シェーダースタジオ',
              ),
              subtitle: pluginText(
                context,
                en: 'Import .glsl shader packs (FSRCNNX / KrigBilateral / LUTs) and chain custom libmpv post-processing shaders.',
                zhHans: '导入自定义 .glsl 着色器包并编排 libmpv 实时画质增强链，保留 4K 帧率自动旁路保护。',
                zhHant: '匯入自訂 .glsl 著色器套件並編排 libmpv 即時畫質增強鏈，保留 4K 幀率自動旁路保護。',
                ja: 'カスタム .glsl シェーダーパックをインポートして libmpv チェーンを管理します。',
              ),
              tags: const [],
              trailing: Switch(
                key: const Key('official_plugin_shader_studio_switch'),
                value: shaderStudioEnabled,
                onChanged: widget.busy
                    ? null
                    : (v) => ref
                        .read(officialShaderStudioPluginProvider.notifier)
                        .setEnabled(v),
              ),
              footer: shaderStudioEnabled
                  ? FilledButton.tonalIcon(
                      key: const Key('official_plugin_shader_studio_open_btn'),
                      onPressed: () => unawaited(showShaderStudioSheet(context)),
                      icon: const Icon(Icons.tune_rounded, size: 16),
                      label: Text(
                        pluginText(
                          context,
                          en: 'Open Shader Studio',
                          zhHans: '打开着色器工坊',
                          zhHant: '開啟著色器工坊',
                          ja: 'シェーダースタジオを開く',
                        ),
                      ),
                    )
                  : null,
            ),
            if (showNsfwRow)
              _OfficialPluginRow(
                key: const Key('official_plugin_nsfw_row'),
                icon: Icons.lock_outline_rounded,
                title: l10n.officialPluginNsfwTitle,
                subtitle: l10n.officialPluginNsfwDesc,
                tags: const [FiraMetaTag(label: '18+')],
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
                          if (shellActive && Navigator.of(context).canPop())
                            FilledButton.tonalIcon(
                              key: const Key('official_plugin_nsfw_go_tab_btn'),
                              onPressed: _jumpToNsfwTab,
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                size: 16,
                              ),
                              label: Text(l10n.officialPluginOpenNsfwTab),
                            ),
                          OutlinedButton.icon(
                            key: const Key('official_plugin_nsfw_config_btn'),
                            onPressed: _openNsfwConfigSheet,
                            icon: const Icon(Icons.tune_rounded, size: 16),
                            label: Text(l10n.officialPluginConfigure),
                          ),
                          OutlinedButton.icon(
                            key: const Key('official_plugin_nsfw_open_vault_btn'),
                            onPressed: _openPrivateVault,
                            icon: const Icon(Icons.lock_open_rounded, size: 16),
                            label: Text(l10n.officialPluginOpenVault),
                          ),
                          if (nsfwConfig.hasVaultPin)
                            FiraMetaTag(label: l10n.officialPluginTagPin),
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
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: colors.onSurface,
                      ),
                    ),
                    if (tags.isNotEmpty) ...[
                      const SizedBox(height: FiraSpacing.xs),
                      Wrap(
                        spacing: FiraSpacing.xs + 2,
                        runSpacing: FiraSpacing.xs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: tags,
                      ),
                    ],
                    const SizedBox(height: FiraSpacing.xs),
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
    final l10n = AppLocalizations.of(context);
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
        setState(() => _statusMessage = l10n.nsfwConfigSavedMsg);
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearEndpointToken() async {
    final l10n = AppLocalizations.of(context);
    setState(() => _saving = true);
    try {
      await ref
          .read(officialNsfwPluginConfigProvider.notifier)
          .setCustomEndpointToken(null);
      if (mounted) {
        setState(() => _statusMessage = l10n.nsfwConfigTokenClearedMsg);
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
    final l10n = AppLocalizations.of(context);
    final cleaned = pin?.trim();
    if (cleaned != null && cleaned.isNotEmpty && cleaned.length < 4) {
      setState(() => _statusMessage = l10n.nsfwConfigPinMinCharsError);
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
              ? l10n.nsfwConfigPinUpdatedMsg
              : l10n.nsfwConfigPinClearedMsg,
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
    final l10n = AppLocalizations.of(context);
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
                    l10n.nsfwConfigLocalFirstNote,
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
          FiraSectionHeader(title: l10n.nsfwConfigOnlineSourcesHeader),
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
                                l10n.nsfwConfigTmdbR18Title,
                                style: textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                l10n.nsfwConfigTmdbR18Subtitle,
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
                                ? l10n.nsfwConfigTesting
                                : l10n.nsfwConfigTestR18Btn,
                          ),
                        ),
                        if (_probeResult != null)
                          FiraMetaTag(
                            label: _probeResult!.adultResultsVisible
                                ? l10n.nsfwConfigR18VisibleCount(
                                    _probeResult!.resultCount,
                                  )
                                : l10n.nsfwConfigR18NotVisible,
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
                            l10n.nsfwConfigCustomBackendTitle,
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (cfg.hasCustomEndpointToken)
                          FiraMetaTag(
                            label: l10n.nsfwConfigTokenSavedTag,
                            tone: FiraMetaTagTone.success,
                          ),
                      ],
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    TextField(
                      key: const Key('nsfw_config_endpoint_url_field'),
                      controller: _endpointUrlCtrl,
                      decoration: InputDecoration(
                        labelText: l10n.nsfwConfigBackendUrlLabel,
                        hintText: 'https://metatube.example.internal',
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.sm),
                    TextField(
                      key: const Key('nsfw_config_endpoint_token_field'),
                      controller: _tokenCtrl,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: l10n.nsfwConfigTokenLabel,
                        hintText: cfg.hasCustomEndpointToken
                            ? l10n.nsfwConfigTokenHintReplace
                            : l10n.nsfwConfigTokenHintOptional,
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
                            l10n.nsfwConfigClearTokenBtn,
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
          FiraSectionHeader(title: l10n.nsfwConfigArtworkPrivacyHeader),
          const SizedBox(height: FiraSpacing.xs),
          FiraGroupedList(
            children: [
              FiraListRow(
                icon: Icons.crop_portrait_rounded,
                title: l10n.nsfwConfigAutoCropTitle,
                subtitle: l10n.nsfwConfigAutoCropSubtitle,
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
                title: l10n.nsfwConfigBlurTitle,
                subtitle: l10n.nsfwConfigBlurSubtitle,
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
            title: l10n.nsfwConfigPinLockHeader,
            trailing: FiraMetaTag(
              label: cfg.hasVaultPin
                  ? l10n.nsfwConfigPinActiveTag
                  : l10n.nsfwConfigPinNoneTag,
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
                        ? l10n.nsfwConfigNewPinLabel
                        : l10n.nsfwConfigSetPinLabel,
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
                            ? l10n.nsfwConfigChangePinBtn
                            : l10n.nsfwConfigSetPinBtn,
                      ),
                    ),
                    if (cfg.hasVaultPin)
                      TextButton(
                        key: const Key('nsfw_config_clear_pin_btn'),
                        onPressed: _pinBusy ? null : () => _setPin(null),
                        child: Text(
                          l10n.nsfwConfigClearPinBtn,
                          style: TextStyle(color: colors.danger),
                        ),
                      ),
                    OutlinedButton.icon(
                      key: const Key('nsfw_config_clear_online_data_btn'),
                      onPressed: _saving
                          ? null
                          : () async {
                              final locale = Localizations.localeOf(context);
                              await ref
                                  .read(
                                    nsfwOnlineSearchHistoryProvider.notifier,
                                  )
                                  .clearAll();
                              await ref
                                  .read(nsfwOnlineHistoryProvider.notifier)
                                  .clearHistory(includeFavorites: false);
                              if (!mounted) return;
                              setState(
                                () => _statusMessage = _pick4Locale(
                                  locale,
                                  en: 'Cleared isolated search & watch history',
                                  zhHans: '已清除隔离的私密搜索与观看历史',
                                  zhHant: '已清除隔離的私密搜尋與觀看歷史',
                                  ja: '隔離された検索・視聴履歴を消去しました',
                                ),
                              );
                            },
                      icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                      label: Text(
                        _pick4Locale(
                          Localizations.localeOf(context),
                          en: 'Clear Private History',
                          zhHans: '清空私密历史',
                          zhHant: '清除私密歷史',
                          ja: 'プライベート履歴を削除',
                        ),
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
              _saving ? l10n.nsfwConfigSaving : l10n.nsfwConfigSaveSettingsBtn,
            ),
          ),
        ],
      ),
    );
  }

  static String _pick4Locale(
    Locale locale, {
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) => switch (locale.languageCode.toLowerCase()) {
    'ja' => ja,
    'zh' =>
      (locale.scriptCode == 'Hant' ||
              locale.countryCode == 'TW' ||
              locale.countryCode == 'HK')
          ? zhHant
          : zhHans,
    _ => en,
  };
}
