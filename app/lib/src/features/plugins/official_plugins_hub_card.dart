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
import '../../l10n/generated/app_localizations.dart';
import '../../shell/app_shell.dart';
import '../../shell/glass_sidebar.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../library/nsfw_vault_page.dart';
import '../nsfw/nsfw_online_store.dart';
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
    final nsfwConfig = ref.watch(officialNsfwPluginConfigProvider);
    final shellActive = ref.watch(firaShellActiveProvider);
    final showNsfwRow = widget.channel != 'app_store';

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
            _OfficialPluginRow(
              icon: Icons.live_tv_outlined,
              title: l10n.officialPluginOnlineAnimeTitle,
              subtitle: l10n.officialPluginOnlineAnimeDesc,
              tags: [
                FiraMetaTag(label: l10n.officialPluginTagOfficial),
                FiraMetaTag(
                  label: onlineAnimeEnabled
                      ? l10n.officialPluginStatusOn
                      : l10n.officialPluginStatusOff,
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
              title: l10n.officialPluginIptvTitle,
              subtitle: l10n.officialPluginIptvDesc,
              tags: [
                FiraMetaTag(label: l10n.officialPluginTagOfficial),
                FiraMetaTag(
                  label: iptvEnabled
                      ? l10n.officialPluginStatusOn
                      : l10n.officialPluginStatusOff,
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
                title: l10n.officialPluginNsfwTitle,
                subtitle: l10n.officialPluginNsfwDesc,
                tags: [
                  const FiraMetaTag(label: '18+'),
                  FiraMetaTag(label: l10n.officialPluginTagOfficial),
                  FiraMetaTag(
                    label: nsfwConfig.enabled
                        ? l10n.officialPluginStatusOn
                        : l10n.officialPluginStatusOff,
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
                          FiraMetaTag(
                            label: l10n.officialPluginNsfwTabActiveTag,
                            tone: FiraMetaTagTone.success,
                          ),
                          if (nsfwConfig.tmdbR18Enabled)
                            const FiraMetaTag(label: 'TMDB R18'),
                          if (nsfwConfig.blurThumbnails)
                            FiraMetaTag(label: l10n.officialPluginTagBlur),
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
                              final zh = Localizations.localeOf(
                                context,
                              ).languageCode.startsWith('zh');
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
                                () => _statusMessage = zh
                                    ? '已清除隔离的私密搜索与观看历史'
                                    : 'Cleared isolated search & watch history',
                              );
                            },
                      icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                      label: Text(
                        Localizations.localeOf(
                              context,
                            ).languageCode.startsWith('zh')
                            ? '清空私密历史'
                            : 'Clear Private History',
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
}
