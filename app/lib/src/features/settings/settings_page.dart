// 2026 铰链感知 Master-Detail 设置页（>= 720dp 或垂直铰链折叠屏：FiraTwoPane 左侧 Liquid Glass 分类轨 + 右侧 <= 760dp 聚焦偏好面板；窄屏：快捷分类条 + 干净单列流）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../platform/desktop_tray/desktop_tray_controller.dart';
import '../../theme/theme.dart';
import '../../theme/theme_settings.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_motion.dart';
import '../cast/connect_settings_card.dart';
import '../cast/dlna_receiver_card.dart';
import '../library/enrich_review_sheet.dart';
import '../library/library_health_page.dart';
import '../player/player_shortcuts_sheet.dart';
import '../plugins/plugins_page.dart';
import '../sources/lan_push_payload_router.dart';
import 'about_section_card.dart';
import 'bluray_menu_settings_card.dart';
import 'desktop_tray_card.dart';
import 'family_profiles_card.dart';
import 'lan_sync_card.dart';
import 'media_integrations_card.dart';
import 'playback_engine_card.dart';
import 'poster_card_appearance_card.dart';
import 'scraper_providers_section.dart';
import 'scrobbler_settings_card.dart';
import 'settings_backup_card.dart';
import 'settings_card_primitives.dart';
import 'settings_search_index.dart';
import 'storage_cache_card.dart';
import 'sync_settings_card.dart';
import 'tv_external_player_card.dart';

enum _SettingsCategory { appearance, library, sync, playback, about }

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.mobileProfileAction});

  /// Optional compact mobile profile switcher rendered in the single-pane header.
  final Widget? mobileProfileAction;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final ValueNotifier<_SettingsCategory> _selectedCategory =
      ValueNotifier<_SettingsCategory>(_SettingsCategory.appearance);
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _detailScrollController = ScrollController();
  String _searchQuery = '';
  bool _programmaticJump = false;
  final Map<_SettingsCategory, GlobalKey> _sectionKeys = {
    for (final c in _SettingsCategory.values) c: GlobalKey(),
  };

  @override
  void initState() {
    super.initState();
    _detailScrollController.addListener(_onDetailScroll);
  }

  @override
  void dispose() {
    _detailScrollController
      ..removeListener(_onDetailScroll)
      ..dispose();
    _selectedCategory.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() => _searchQuery = '');
  }

  void _onDetailScroll() {
    if (_programmaticJump || _searchQuery.isNotEmpty || !mounted) return;
    if (_detailScrollController.positions.length == 1) {
      final pos = _detailScrollController.position;
      if (pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent - 8) {
        if (_selectedCategory.value != _SettingsCategory.about) {
          _selectedCategory.value = _SettingsCategory.about;
        }
        return;
      }
    }
    final scrollBox = context.findRenderObject() as RenderBox?;
    if (scrollBox == null || !scrollBox.attached) return;
    final topAnchorY = scrollBox.localToGlobal(Offset.zero).dy + 96.0;
    _SettingsCategory? best;
    var bestDy = double.negativeInfinity;
    for (final cat in _SettingsCategory.values) {
      final ctx = _sectionKeys[cat]?.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.attached) continue;
      final dy = box.localToGlobal(Offset.zero).dy;
      if (dy <= topAnchorY && dy > bestDy) {
        bestDy = dy;
        best = cat;
      }
    }
    final resolved = best ?? _SettingsCategory.appearance;
    if (resolved != _selectedCategory.value) {
      _selectedCategory.value = resolved;
    }
  }

  void _jumpTo(_SettingsCategory category) {
    final wasFiltering = _searchQuery.isNotEmpty;
    if (wasFiltering) {
      _searchCtrl.clear();
      setState(() => _searchQuery = '');
    }
    _selectedCategory.value = category;

    void performScroll() {
      if (!mounted) return;
      final ctx = _sectionKeys[category]?.currentContext;
      if (ctx == null) return;
      _programmaticJump = true;
      final disableAnim = MediaQuery.disableAnimationsOf(ctx);
      Scrollable.ensureVisible(
        ctx,
        duration: disableAnim ? Duration.zero : FiraDurations.normal,
        curve: Curves.easeOutCubic,
      ).whenComplete(() {
        _programmaticJump = false;
      });
    }

    if (wasFiltering) {
      WidgetsBinding.instance.addPostFrameCallback((_) => performScroll());
    } else {
      performScroll();
    }
  }

  Future<void> _promptSecretDialog(
    BuildContext context, {
    required String title,
    required String hint,
    required bool hasExisting,
    required Future<void> Function(String? secret) onSave,
  }) async {
    final l10n = AppLocalizations.of(context);
    final controller = TextEditingController();
    final result = await showFiraAdaptiveDialog<String?>(
      context: context,
      builder: (ctx) {
        final dialogL10n = AppLocalizations.of(ctx);
        return FiraAdaptiveDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dialogL10n.settingsSecretKeychainNote,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: FiraSpacing.md),
              TextField(
                controller: controller,
                obscureText: true,
                decoration: InputDecoration(
                  hintText: hint,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            if (hasExisting)
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(''),
                child: Text(dialogL10n.commonClear),
              ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(dialogL10n.serverCancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
              child: Text(dialogL10n.commonSave),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (result == null) return;
    await onSave(result.isEmpty ? null : result);
    ref.read(libraryRefreshTickProvider.notifier).bump();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.isEmpty
                ? l10n.integrationsCredentialCleared
                : l10n.integrationsSavedToKeychain,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final themeMode = ref.watch(themeModeProvider);
    final oled = ref.watch(oledBlackProvider);
    final locale = ref.watch(localeProvider);
    final core = ref.watch(firaCoreProvider);
    final enrichStatus =
        ref.watch(enrichConfigStatusProvider).value ??
        const FiraEnrichConfigStatus();
    final pendingCount =
        ref.watch(enrichCandidatesProvider).value?.length ?? 0;
    final autoEnrich = ref.watch(autoEnrichAfterScanProvider);
    final adaptive = FiraAdaptiveInfo.of(context);
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final gutter = adaptive.horizontalGutter;
    final bottomClearance = adaptive.shellBottomClearanceFor(context);

    final categories = [
      (
        _SettingsCategory.appearance,
        Icons.palette_outlined,
        l10n.settingsCatAppearance,
      ),
      (
        _SettingsCategory.library,
        Icons.video_library_outlined,
        l10n.settingsCatLibrary,
      ),
      (
        _SettingsCategory.sync,
        Icons.sync_rounded,
        l10n.settingsCatSync,
      ),
      (
        _SettingsCategory.playback,
        Icons.play_circle_outline_rounded,
        l10n.settingsCatPlayback,
      ),
      (
        _SettingsCategory.about,
        Icons.info_outline_rounded,
        l10n.settingsCatAbout,
      ),
    ];

    final uiLocale = Localizations.localeOf(context);
    final langCode = uiLocale.toLanguageTag();
    final query = _searchQuery.trim();
    final isFiltering = query.isNotEmpty;

    bool showSection(SettingsFilterSection sec, [String extraTitle = '']) =>
        matchesSettingsFilter(
          section: sec,
          query: query,
          extraTitle: extraTitle,
        );

    final showAppearance = showSection(
      SettingsFilterSection.appearance,
      '${l10n.settingsAppearance} ${l10n.settingsThemeOled} ${l10n.settingsLanguage} Poster Card Wall Badge Rating 海报 卡片 角标 评分 ポスター バッジ',
    );
    final showFamilyProfiles = showSection(
      SettingsFilterSection.familyProfiles,
      'Family Profiles Kids Mode Parental Controls PIN 家庭档案 家庭檔案 儿童模式 兒童模式 家长控制 家長控制 ファミリー プロフィール キッズ',
    );
    final showTvExternal = showSection(SettingsFilterSection.tvExternal);
    final showMetadata = showSection(
      SettingsFilterSection.metadata,
      '${l10n.settingsMetadataTitle} ${l10n.healthTitle} ${l10n.pluginsTitle}',
    );
    final showIntegrations = showSection(SettingsFilterSection.integrations);
    final showSync = showSection(
      SettingsFilterSection.sync,
      l10n.settingsCatSync,
    );
    final showScrobbler = showSection(SettingsFilterSection.scrobbler);
    final showConnect = showSection(SettingsFilterSection.connect);
    final showDlna = showSection(SettingsFilterSection.dlna);
    final showPlaybackEngine = showSection(
      SettingsFilterSection.playbackEngine,
      '${l10n.engineCardTitle} ${l10n.settingsCatPlayback}',
    );
    final showKeyboardShortcuts = showSection(
      SettingsFilterSection.keyboardShortcuts,
      'Keyboard Shortcuts Hotkeys 快捷键 快捷鍵 キーボード ショートカット',
    );
    final showStorageCache = showSection(SettingsFilterSection.storageCache);
    final showBackupRestore = showSection(
      SettingsFilterSection.backupRestore,
      'Settings Backup Restore Export Import JSON 设置备份 設定備份 恢复 還原 バックアップ 復元',
    );
    final showBluray = showSection(SettingsFilterSection.bluray);
    final showDesktopTray =
        isDesktopTraySupported &&
        showSection(SettingsFilterSection.desktopTray);
    final showEngineInfo = showSection(
      SettingsFilterSection.engineInfo,
      l10n.settingsEngine,
    );
    final showAbout = showSection(
      SettingsFilterSection.about,
      '${l10n.settingsAboutSectionHeading} ${l10n.settingsCatAbout}',
    );

    final visibleSectionCount = [
      showAppearance,
      showFamilyProfiles,
      showTvExternal,
      showMetadata,
      showIntegrations,
      showSync,
      showScrobbler,
      showConnect,
      showDlna,
      showPlaybackEngine,
      showKeyboardShortcuts,
      showStorageCache,
      showBackupRestore,
      showBluray,
      showDesktopTray,
      showEngineInfo,
      showAbout,
    ].where((v) => v).length;

    final showSyncGroup = showSync || showScrobbler || showConnect || showDlna;
    final showPlaybackGroup =
        showPlaybackEngine ||
        showKeyboardShortcuts ||
        showStorageCache ||
        showBackupRestore ||
        showBluray ||
        showDesktopTray ||
        showEngineInfo;

    Widget buildQuickSearchBar() => Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('settings_quick_search_field'),
            controller: _searchCtrl,
            onChanged: (v) => setState(() => _searchQuery = v),
            decoration: InputDecoration(
              hintText: settingsQuickSearchHint(langCode),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 19,
                color: isFiltering ? colors.accent : colors.onSurfaceVariant,
              ),
              suffixIcon: isFiltering
                  ? IconButton(
                      key: const Key('settings_quick_search_clear_btn'),
                      tooltip: settingsQuickSearchResetLabel(langCode),
                      onPressed: _clearSearch,
                      icon: const Icon(Icons.close_rounded, size: 18),
                    )
                  : null,
            ),
          ),
          if (isFiltering) ...[
            const SizedBox(height: FiraSpacing.xs + 2),
            Row(
              children: [
                FiraMetaTag(
                  label: settingsQuickSearchCountLabel(
                    langCode,
                    visibleSectionCount,
                  ),
                  tone: visibleSectionCount > 0
                      ? FiraMetaTagTone.accent
                      : FiraMetaTagTone.neutral,
                ),
                const Spacer(),
                TextButton(
                  onPressed: _clearSearch,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(settingsQuickSearchResetLabel(langCode)),
                ),
              ],
            ),
          ],
        ],
      ),
    );

    final oledAvailable =
        themeMode != ThemeMode.light &&
        Theme.of(context).brightness == Brightness.dark;

    Widget buildDetailScroll({required bool twoPane}) => SingleChildScrollView(
      key: const Key('settings_detail_scroll_view'),
      controller: _detailScrollController,
      padding: EdgeInsets.fromLTRB(
        twoPane ? FiraSpacing.lg : gutter,
        FiraSpacing.xl,
        twoPane ? gutter : gutter,
        twoPane ? FiraSpacing.xxxl : bottomClearance,
      ),
      child: Align(
        alignment: Alignment.topLeft,
        child: ConstrainedBox(
          key: const Key('settings_detail_panel_constraint'),
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!twoPane) ...[
                FiraPageHeader(
                  title: l10n.settingsTitle,
                  actions: [
                    if (widget.mobileProfileAction != null)
                      widget.mobileProfileAction!,
                  ],
                ),
                const SizedBox(height: FiraSpacing.md),
              ],
              buildQuickSearchBar(),
              if (!twoPane && !isFiltering) ...[
                ValueListenableBuilder<_SettingsCategory>(
                  valueListenable: _selectedCategory,
                  builder: (_, selectedCat, _) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < categories.length; i++) ...[
                          if (i > 0)
                            const SizedBox(width: FiraSpacing.xs + 2),
                          ChoiceChip(
                            avatar: Icon(categories[i].$2, size: 16),
                            label: Text(categories[i].$3),
                            selected: selectedCat == categories[i].$1,
                            onSelected: (_) => _jumpTo(categories[i].$1),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: FiraSpacing.lg),
              ],

              if (isFiltering && visibleSectionCount == 0)
                FiraSurfaceCard(
                  key: const Key('settings_quick_search_empty'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.xl,
                    vertical: FiraSpacing.xl + 4,
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.manage_search_rounded,
                          size: 34,
                          color: colors.onSurfaceVariant,
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        Text(
                          settingsQuickSearchEmptyTitle(langCode, query),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: FiraSpacing.xs),
                        Text(
                          settingsQuickSearchEmptyBody(langCode),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant),
                        ),
                        const SizedBox(height: FiraSpacing.md),
                        OutlinedButton.icon(
                          onPressed: _clearSearch,
                          icon: const Icon(Icons.close_rounded, size: 16),
                          label: Text(settingsQuickSearchResetLabel(langCode)),
                        ),
                      ],
                    ),
                  ),
                ),

              // 1. Appearance, Language & TV Mode
              if (showAppearance) ...[
                KeyedSubtree(
                  key: _sectionKeys[_SettingsCategory.appearance],
                  child: SettingsCardSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SettingsCardHeader(
                          icon: Icons.palette_outlined,
                          title: l10n.settingsAppearance,
                        ),
                        const SizedBox(height: FiraSpacing.md),
                        SegmentedButton<ThemeMode>(
                          segments: [
                            ButtonSegment(
                              value: ThemeMode.dark,
                              label: Text(l10n.settingsThemeDark),
                            ),
                            ButtonSegment(
                              value: ThemeMode.light,
                              label: Text(l10n.settingsThemeLight),
                            ),
                            ButtonSegment(
                              value: ThemeMode.system,
                              label: Text(l10n.settingsThemeSystem),
                            ),
                          ],
                          selected: {themeMode},
                          onSelectionChanged: (set) =>
                              ref.read(themeModeProvider.notifier).set(set.first),
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        SwitchListTile(
                          key: const Key('settings_oled_switch'),
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            l10n.settingsThemeOled,
                            style: oledAvailable
                                ? null
                                : TextStyle(
                                    color: colors.onSurfaceVariant.withValues(
                                      alpha: 0.65,
                                    ),
                                  ),
                          ),
                          subtitle: oledAvailable
                              ? null
                              : Text(
                                  l10n.settingsThemeOledDarkOnlyHint,
                                  key: const Key('settings_oled_light_hint'),
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: colors.onSurfaceVariant,
                                      ),
                                ),
                          value: oledAvailable && oled,
                          onChanged: oledAvailable
                              ? (v) =>
                                    ref.read(oledBlackProvider.notifier).set(v)
                              : null,
                        ),
                        Divider(
                          height: FiraSpacing.lg,
                          color: colors.hairlineBorder,
                        ),
                        SettingsSubLabel(l10n.settingsLanguage),
                        Wrap(
                          spacing: FiraSpacing.sm,
                          runSpacing: FiraSpacing.sm,
                          children: [
                            for (final entry in const [
                              (Locale('zh'), '简体中文'),
                              (kTraditionalChineseLocale, '繁體中文'),
                              (Locale('en'), 'English'),
                              (Locale('ja'), '日本語'),
                            ])
                              ChoiceChip(
                                label: Text(entry.$2),
                                selected:
                                    locale.languageCode ==
                                        entry.$1.languageCode &&
                                    (locale.scriptCode == entry.$1.scriptCode ||
                                        (entry.$1.scriptCode == 'Hant' &&
                                            locale.countryCode == 'TW')),
                                onSelected: (_) => ref
                                    .read(localeProvider.notifier)
                                    .set(entry.$1),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),
                const PosterCardAppearanceCard(),
                const SizedBox(height: FiraSpacing.md),
              ],
              if (showFamilyProfiles) ...[
                const FamilyProfilesSettingsCard(),
                const SizedBox(height: FiraSpacing.md),
              ],
              if (showTvExternal) ...[
                const TvAndExternalPlayerSettingsCard(),
                const SizedBox(height: FiraSpacing.xl),
              ],

              // 2. Library & Sources (Metadata, Plugins, Integrations)
              if (showMetadata) ...[
                KeyedSubtree(
                  key: _sectionKeys[_SettingsCategory.library],
                  child: SettingsCardSurface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SettingsCardHeader(
                          icon: Icons.auto_fix_high_rounded,
                          title: l10n.settingsMetadataTitle,
                          subtitle: l10n.settingsMetadataDesc,
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l10n.settingsAutoEnrichToggle),
                          value: autoEnrich,
                          onChanged: (v) => ref
                              .read(autoEnrichAfterScanProvider.notifier)
                              .set(v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(l10n.settingsSharedScanIndexToggle),
                          value: ref.watch(sharedScanIndexProvider),
                          onChanged: (v) =>
                              ref.read(sharedScanIndexProvider.notifier).set(v),
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        Wrap(
                          spacing: FiraSpacing.sm,
                          runSpacing: FiraSpacing.sm,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => _promptSecretDialog(
                                context,
                                title: l10n.settingsTmdbDialogTitle,
                                hint: 'v3 API Key / v4 Bearer Token',
                                hasExisting: enrichStatus.hasTmdbKey,
                                onSave: (s) => core.setTmdbApiKey(s),
                              ),
                              icon: Icon(
                                enrichStatus.hasTmdbKey
                                    ? Icons.verified_user_rounded
                                    : Icons.key_rounded,
                                size: 17,
                              ),
                              label: Text(
                                enrichStatus.hasTmdbKey
                                    ? l10n.settingsTmdbConfigured
                                    : l10n.settingsTmdbKeyBtn,
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => _promptSecretDialog(
                                context,
                                title: l10n.settingsBangumiDialogTitle,
                                hint: 'Access Token',
                                hasExisting: enrichStatus.hasBangumiToken,
                                onSave: (s) => core.setBangumiToken(s),
                              ),
                              icon: const Icon(Icons.vpn_key_outlined, size: 17),
                              label: Text(
                                enrichStatus.hasBangumiToken
                                    ? l10n.settingsBangumiConfigured
                                    : l10n.settingsBangumiTokenBtn,
                              ),
                            ),
                            if (pendingCount > 0)
                              FilledButton.icon(
                                key: const Key('settings_review_queue_btn'),
                                onPressed: () => showEnrichReviewSheet(context),
                                icon: const Icon(
                                  Icons.fact_check_outlined,
                                  size: 17,
                                ),
                                label: Text(
                                  l10n.settingsReviewQueueBtn(pendingCount),
                                ),
                              )
                            else
                              OutlinedButton.icon(
                                key: const Key('settings_review_queue_btn'),
                                onPressed: () => showEnrichReviewSheet(context),
                                icon: const Icon(
                                  Icons.fact_check_outlined,
                                  size: 17,
                                ),
                                label: Text(
                                  l10n.settingsReviewQueueBtn(pendingCount),
                                ),
                              ),
                          ],
                        ),
                        const ScraperProvidersSection(),
                        const SizedBox(height: FiraSpacing.lg),
                        SettingsGroupContainer(
                          children: [
                            SettingsInteractiveRow(
                              key: const Key('settings_library_health_tile'),
                              icon: Icons.health_and_safety_outlined,
                              title: l10n.healthTitle,
                              subtitle: l10n.settingsLibraryHealthSubtitle,
                              onTap: () => Navigator.of(context).push(
                                FiraCinemaPageRoute<void>(
                                  builder: (_) => const LibraryHealthPage(),
                                ),
                              ),
                            ),
                            SettingsInteractiveRow(
                              icon: Icons.extension_rounded,
                              title: l10n.pluginsTitle,
                              subtitle: l10n.pluginsNote,
                              onTap: () => Navigator.of(context).push(
                                FiraCinemaPageRoute<void>(
                                  builder: (_) => const PluginsPage(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),
              ],
              if (showIntegrations) ...[
                const MediaIntegrationsCard(),
                const SizedBox(height: FiraSpacing.xl),
              ],

              // 3. Sync, Scrobbler, Connect & DLNA
              if (showSyncGroup) ...[
                KeyedSubtree(
                  key: _sectionKeys[_SettingsCategory.sync],
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showSync) ...[
                        const SyncSettingsCard(),
                        const SizedBox(height: FiraSpacing.md),
                        const LanSyncCard(),
                        const SizedBox(height: FiraSpacing.md),
                      ],
                      if (showScrobbler) ...[
                        const ScrobblerSettingsCard(),
                        const SizedBox(height: FiraSpacing.md),
                      ],
                      if (showConnect) ...[
                        const ConnectSettingsCard(),
                        const SizedBox(height: FiraSpacing.md),
                        const LanPushSettingsEntryCard(),
                        const SizedBox(height: FiraSpacing.md),
                      ],
                      if (showDlna) const DlnaReceiverCard(),
                    ],
                  ),
                ),
                const SizedBox(height: FiraSpacing.xl),
              ],

              // 4. Playback & Engine
              if (showPlaybackGroup) ...[
                KeyedSubtree(
                  key: _sectionKeys[_SettingsCategory.playback],
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showPlaybackEngine) ...[
                        const PlaybackEngineSettingsCard(),
                        const SizedBox(height: FiraSpacing.md),
                      ],
                      if (showKeyboardShortcuts) ...[
                        SettingsCardSurface(
                          key: const Key('settings_keyboard_shortcuts_card'),
                          padding: EdgeInsets.zero,
                          child: SettingsInteractiveRow(
                            key: const Key('settings_keyboard_shortcuts_row'),
                            icon: Icons.keyboard_rounded,
                            title: _settingsLocaleText(
                              Localizations.localeOf(context),
                              en: 'Keyboard Shortcuts',
                              zhHans: '键盘快捷键',
                              zhHant: '鍵盤快捷鍵',
                              ja: 'キーボードショートカット',
                            ),
                            subtitle: _settingsLocaleText(
                              Localizations.localeOf(context),
                              en: 'View desktop playback, track switching, Anime4K shader, and disc menu hotkeys (? / F1).',
                              zhHans: '查看桌面播放控制、音轨/字幕切换、Anime4K 着色器与蓝光菜单快捷键（? / F1）。',
                              zhHant: '檢視桌面播放控制、音軌/字幕切換、Anime4K 著色器與藍光選單快捷鍵（? / F1）。',
                              ja: 'デスクトップ再生・トラック切替・Anime4K・ディスクメニューのショートカット一覧を表示（? / F1）。',
                            ),
                            badge: const FiraMetaTag(
                              label: '? / F1',
                              tone: FiraMetaTagTone.neutral,
                            ),
                            onTap: () => showPlayerShortcutsDialog(context),
                          ),
                        ),
                        const SizedBox(height: FiraSpacing.md),
                      ],
                      if (showStorageCache) ...[
                        const StorageCacheSettingsCard(),
                        const SizedBox(height: FiraSpacing.md),
                      ],
                      if (showBackupRestore) ...[
                        const SettingsBackupCard(),
                        const SizedBox(height: FiraSpacing.md),
                      ],
                      if (showBluray) ...[
                        const BlurayMenuSettingsCard(),
                        const SizedBox(height: FiraSpacing.md),
                      ],
                      if (showDesktopTray) ...[
                        const DesktopProductivityCard(),
                        const SizedBox(height: FiraSpacing.md),
                      ],
                      if (showEngineInfo)
                        SettingsCardSurface(
                          padding: const EdgeInsets.symmetric(
                            horizontal: FiraSpacing.lg,
                            vertical: FiraSpacing.md,
                          ),
                          child: Row(
                            children: [
                              SettingsIconBadge(
                                icon: Icons.memory_rounded,
                                tint: colors.onSurfaceVariant,
                                size: 34,
                                iconSize: 17,
                              ),
                              const SizedBox(width: FiraSpacing.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      l10n.settingsEngine,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      l10n.settingsEngineNote,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: colors.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: FiraSpacing.xl),
              ],

              // 5. Updates & About (Redesigned Cinema Showcase)
              if (showAbout)
                KeyedSubtree(
                  key: _sectionKeys[_SettingsCategory.about],
                  child: const AboutSectionCard(),
                ),
            ],
          ),
        ),
      ),
    );

    final railProportion = switch (adaptive.widthClass) {
      WindowWidthClass.extraLarge => 0.19,
      WindowWidthClass.large => 0.22,
      WindowWidthClass.expanded => 0.27,
      WindowWidthClass.medium || WindowWidthClass.compact => 0.34,
    };

    final leftGlassRail = Padding(
      key: const Key('settings_two_pane_layout'),
      padding: EdgeInsets.fromLTRB(
        FiraSpacing.md,
        FiraSpacing.lg,
        0,
        FiraSpacing.lg + MediaQuery.paddingOf(context).bottom,
      ),
      child: FiraGlassSurface(
        key: const Key('settings_glass_rail'),
        tier: FiraGlassTier.panel,
        enableDesktopBlur: true,
        borderRadius: BorderRadius.circular(FiraRadius.panel),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            FiraSpacing.md,
            FiraSpacing.lg,
            FiraSpacing.md,
            FiraSpacing.lg,
          ),
          children: [
            Padding(
              padding: const EdgeInsets.only(
                left: FiraSpacing.sm,
                bottom: FiraSpacing.md + 2,
              ),
              child: Text(
                l10n.settingsTitle,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ValueListenableBuilder<_SettingsCategory>(
              valueListenable: _selectedCategory,
              builder: (_, selectedCat, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final c in categories)
                    SettingsNavRailItem(
                      key: Key('settings_nav_${c.$1.name}'),
                      icon: c.$2,
                      label: c.$3,
                      selected: selectedCat == c.$1,
                      disableAnim: disableAnim,
                      onTap: () => _jumpTo(c.$1),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return FiraTwoPane(
      proportion: railProportion,
      minTwoPaneWidth: 720.0,
      forceTwoPaneOnVerticalHinge: true,
      paneGap: adaptive.hasVerticalHinge ? 16.0 : 12.0,
      startPane: leftGlassRail,
      endPane: buildDetailScroll(twoPane: true),
      compactBuilder: (_, _, _) => buildDetailScroll(twoPane: false),
    );
  }
}

String _settingsLocaleText(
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
