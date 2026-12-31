// Adaptive configuration sheet for the optional NSFW Online Metadata & Private
// Vault official plugin (extracted from `official_plugins_hub_card.dart`).

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../nsfw/nsfw_online_store.dart';
import 'plugin_l10n.dart';

Future<void> showNsfwPluginConfigSheet(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  return showFiraAdaptiveSheet<void>(
    context: context,
    title: l10n.nsfwConfigSheetTitle,
    maxDialogWidth: 560,
    builder: (_) => const NsfwPluginConfigSheetBody(),
  );
}

class NsfwPluginConfigSheetBody extends ConsumerStatefulWidget {
  const NsfwPluginConfigSheetBody({super.key});

  @override
  ConsumerState<NsfwPluginConfigSheetBody> createState() =>
      _NsfwPluginConfigSheetBodyState();
}

class _NsfwPluginConfigSheetBodyState
    extends ConsumerState<NsfwPluginConfigSheetBody> {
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
                                () => _statusMessage = pluginL10nText(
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
                        pluginText(
                          context,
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
}
