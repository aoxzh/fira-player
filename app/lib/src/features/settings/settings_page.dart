// 2026 双栏分组设置页（桌面 >= 840px：左侧分类导航 + 右侧发丝线分组偏好面板；移动端：快捷导航栏 + 干净分组流）。

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../platform/desktop_tray/desktop_tray_controller.dart';
import '../../theme/theme.dart';
import '../../theme/theme_settings.dart';
import '../cast/connect_settings_card.dart';
import '../cast/dlna_receiver_card.dart';
import '../library/enrich_review_sheet.dart';
import '../library/library_health_page.dart';
import '../plugins/plugins_page.dart';
import 'about_section_card.dart';
import 'bluray_menu_settings_card.dart';
import 'desktop_tray_card.dart';
import 'media_integrations_card.dart';
import 'playback_engine_card.dart';
import 'scrobbler_settings_card.dart';
import 'settings_card_primitives.dart';
import 'sync_settings_card.dart';
import 'tv_external_player_card.dart';

enum _SettingsCategory { appearance, library, sync, playback, about }

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  _SettingsCategory _selectedCategory = _SettingsCategory.appearance;
  final Map<_SettingsCategory, GlobalKey> _sectionKeys = {
    for (final c in _SettingsCategory.values) c: GlobalKey(),
  };

  void _jumpTo(_SettingsCategory category) {
    setState(() => _selectedCategory = category);
    final ctx = _sectionKeys[category]?.currentContext;
    if (ctx != null) {
      final disableAnim = MediaQuery.disableAnimationsOf(ctx);
      Scrollable.ensureVisible(
        ctx,
        duration: disableAnim ? Duration.zero : FiraDurations.normal,
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _promptSecretDialog(
    BuildContext context, {
    required String title,
    required String hint,
    required bool hasExisting,
    required Future<void> Function(String? secret) onSave,
  }) async {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final controller = TextEditingController();
    final result = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isZh
                  ? '凭据仅加密写入本机系统钥匙串，永不回传前端或明文落盘。'
                  : 'Stored encrypted in the OS keychain and never echoed back.',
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
              child: Text(isZh ? '清除' : 'Clear'),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(isZh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(isZh ? '保存' : 'Save'),
          ),
        ],
      ),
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
                ? (isZh ? '已清除凭据' : 'Credential cleared')
                : (isZh ? '已安全保存到系统钥匙串' : 'Saved securely to keychain'),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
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
    final isTwoPane = MediaQuery.sizeOf(context).width >= 840;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    final categories = [
      (
        _SettingsCategory.appearance,
        Icons.palette_outlined,
        isZh ? '外观与 TV 模式' : 'Appearance & TV',
      ),
      (
        _SettingsCategory.library,
        Icons.video_library_outlined,
        isZh ? '片库与刮削源' : 'Library & Sources',
      ),
      (
        _SettingsCategory.sync,
        Icons.sync_rounded,
        isZh ? '同步与观影记录' : 'Sync & Scrobbler',
      ),
      (
        _SettingsCategory.playback,
        Icons.play_circle_outline_rounded,
        isZh ? '播放与解码引擎' : 'Playback & Engine',
      ),
      (
        _SettingsCategory.about,
        Icons.info_outline_rounded,
        isZh ? '更新与关于' : 'Updates & About',
      ),
    ];

    final rightPane = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        isTwoPane ? FiraSpacing.xl : gutter,
        FiraSpacing.xl,
        gutter,
        FiraSpacing.xxxl,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!isTwoPane) ...[
              Text(
                l10n.settingsTitle,
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (var i = 0; i < categories.length; i++) ...[
                      if (i > 0) const SizedBox(width: FiraSpacing.xs + 2),
                      ChoiceChip(
                        avatar: Icon(categories[i].$2, size: 16),
                        label: Text(categories[i].$3),
                        selected: _selectedCategory == categories[i].$1,
                        onSelected: (_) => _jumpTo(categories[i].$1),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: FiraSpacing.lg),
            ],

            // 1. Appearance, Language & TV Mode
            _SettingsSectionBlock(
              key: _sectionKeys[_SettingsCategory.appearance],
              title: l10n.settingsAppearance,
              icon: Icons.palette_outlined,
              tint: colors.accent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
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
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.settingsThemeOled),
                    value: oled,
                    onChanged: (v) =>
                        ref.read(oledBlackProvider.notifier).set(v),
                  ),
                  Divider(height: FiraSpacing.lg, color: colors.hairlineBorder),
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
                              locale.languageCode == entry.$1.languageCode &&
                              (locale.scriptCode == entry.$1.scriptCode ||
                                  (entry.$1.scriptCode == 'Hant' &&
                                      locale.countryCode == 'TW')),
                          onSelected: (_) =>
                              ref.read(localeProvider.notifier).set(entry.$1),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: FiraSpacing.md),
            const TvAndExternalPlayerSettingsCard(),
            const SizedBox(height: FiraSpacing.xl),

            // 2. Library & Sources (Metadata, Plugins, Integrations)
            _SettingsSectionBlock(
              key: _sectionKeys[_SettingsCategory.library],
              title: isZh ? '元数据刮削（免 Key 开箱可用）' : 'Metadata & Scraping (Zero-Key)',
              icon: Icons.auto_fix_high_rounded,
              tint: colors.cinemaCyan,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isZh
                        ? '无需 API Key 即可开箱自动刮削：本地 NFO 优先，串联 Apple iTunes、TVMaze、Bangumi、AniList 与 IMDb；填写个人 TMDB Key 可进一步增强。'
                        : 'Works out of the box with zero API keys via Apple iTunes, TVMaze, Bangumi, AniList & IMDb. Optional TMDB key adds richer artwork.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: FiraSpacing.sm),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      isZh ? '扫库后自动免 Key 联网刮削' : 'Auto-scrape metadata after scan',
                    ),
                    value: autoEnrich,
                    onChanged: (v) =>
                        ref.read(autoEnrichAfterScanProvider.notifier).set(v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      isZh
                          ? 'NAS 共享扫描索引（.fira/index）'
                          : 'NAS shared scan index (.fira/index)',
                    ),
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
                          title: isZh
                              ? '配置 TMDB Key（可选增强）'
                              : 'TMDB Key (Optional Boost)',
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
                              ? (isZh ? 'TMDB 已配置' : 'TMDB Configured')
                              : (isZh ? 'TMDB Key（可选）' : 'TMDB Key'),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _promptSecretDialog(
                          context,
                          title: isZh
                              ? '配置 Bangumi Token（可选）'
                              : 'Bangumi Token (Optional)',
                          hint: 'Access Token',
                          hasExisting: enrichStatus.hasBangumiToken,
                          onSave: (s) => core.setBangumiToken(s),
                        ),
                        icon: const Icon(Icons.vpn_key_outlined, size: 17),
                        label: Text(
                          enrichStatus.hasBangumiToken
                              ? (isZh ? 'Bangumi 已配置' : 'Bangumi Configured')
                              : (isZh ? 'Bangumi Token' : 'Bangumi Token'),
                        ),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => showEnrichReviewSheet(context),
                        icon: const Icon(Icons.fact_check_outlined, size: 17),
                        label: Text(
                          isZh
                              ? '待确认队列 ($pendingCount)'
                              : 'Review Queue ($pendingCount)',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: FiraSpacing.lg),
                  SettingsGroupContainer(
                    children: [
                      SettingsInteractiveRow(
                        key: const Key('settings_library_health_tile'),
                        icon: Icons.health_and_safety_outlined,
                        tint: colors.cinemaCyan,
                        title: l10n.healthTitle,
                        subtitle: isZh
                            ? '检查重复版本、缺失海报、未匹配元数据、失效文件与蓝光原盘 BDMV 索引'
                            : 'Inspect duplicate versions, missing posters, unmatched items, dead files & BDMV discs',
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const LibraryHealthPage(),
                          ),
                        ),
                      ),
                      SettingsInteractiveRow(
                        icon: Icons.extension_rounded,
                        tint: colors.flameGold,
                        title: l10n.pluginsTitle,
                        subtitle: l10n.pluginsNote,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const PluginsPage(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: FiraSpacing.md),
            const MediaIntegrationsCard(),
            const SizedBox(height: FiraSpacing.xl),

            // 3. Sync, Scrobbler, Connect & DLNA
            KeyedSubtree(
              key: _sectionKeys[_SettingsCategory.sync],
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SyncSettingsCard(),
                  SizedBox(height: FiraSpacing.md),
                  ScrobblerSettingsCard(),
                  SizedBox(height: FiraSpacing.md),
                  ConnectSettingsCard(),
                  SizedBox(height: FiraSpacing.md),
                  DlnaReceiverCard(),
                ],
              ),
            ),
            const SizedBox(height: FiraSpacing.xl),

            // 4. Playback & Engine
            KeyedSubtree(
              key: _sectionKeys[_SettingsCategory.playback],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const PlaybackEngineSettingsCard(),
                  const SizedBox(height: FiraSpacing.md),
                  const BlurayMenuSettingsCard(),
                  if (isDesktopTraySupported) ...[
                    const SizedBox(height: FiraSpacing.md),
                    const DesktopProductivityCard(),
                  ],
                  const SizedBox(height: FiraSpacing.md),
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
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                l10n.settingsEngineNote,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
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

            // 5. Updates & About (Redesigned Cinema Showcase)
            KeyedSubtree(
              key: _sectionKeys[_SettingsCategory.about],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: FiraSpacing.sm + 2),
                    child: Text(
                      isZh ? '关于与更新' : 'About & Updates',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const AboutSectionCard(),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (!isTwoPane) return rightPane;

    return Row(
      key: const Key('settings_two_pane_layout'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 240,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(color: colors.hairlineBorder, width: 0.75),
              ),
            ),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                FiraSpacing.lg,
                FiraSpacing.xl,
                FiraSpacing.md,
                FiraSpacing.xl,
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.only(
                    left: FiraSpacing.sm,
                    bottom: FiraSpacing.lg,
                  ),
                  child: Text(
                    l10n.settingsTitle,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                for (final c in categories)
                  _SettingsNavRailItem(
                    icon: c.$2,
                    label: c.$3,
                    selected: _selectedCategory == c.$1,
                    disableAnim: disableAnim,
                    onTap: () => _jumpTo(c.$1),
                  ),
              ],
            ),
          ),
        ),
        Expanded(child: rightPane),
      ],
    );
  }
}

class _SettingsNavRailItem extends StatefulWidget {
  const _SettingsNavRailItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.disableAnim,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool disableAnim;
  final VoidCallback onTap;

  @override
  State<_SettingsNavRailItem> createState() => _SettingsNavRailItemState();
}

class _SettingsNavRailItemState extends State<_SettingsNavRailItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final duration = widget.disableAnim ? Duration.zero : FiraDurations.fast;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(FiraRadius.md),
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: 10,
            ),
            decoration: BoxDecoration(
              color: widget.selected
                  ? colors.surfaceVariant
                  : _hovered
                  ? colors.surfaceVariant.withValues(alpha: 0.45)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(FiraRadius.md),
              border: Border.all(
                color: widget.selected
                    ? colors.hairlineBorder
                    : Colors.transparent,
                width: 0.75,
              ),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  width: 3,
                  height: widget.selected ? 16 : 0,
                  margin: const EdgeInsets.only(right: FiraSpacing.sm),
                  decoration: BoxDecoration(
                    color: colors.accent,
                    borderRadius: BorderRadius.circular(FiraRadius.pill),
                  ),
                ),
                Icon(
                  widget.icon,
                  size: 18,
                  color: widget.selected
                      ? colors.accent
                      : colors.onSurfaceVariant,
                ),
                const SizedBox(width: FiraSpacing.sm + 2),
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontWeight: widget.selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: widget.selected
                          ? colors.onSurface
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SettingsSectionBlock extends StatelessWidget {
  const _SettingsSectionBlock({
    super.key,
    required this.title,
    required this.child,
    this.icon,
    this.tint,
  });

  final String title;
  final Widget child;
  final IconData? icon;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: FiraSpacing.sm + 2),
          child: Row(
            children: [
              if (icon != null) ...[
                SettingsIconBadge(
                  icon: icon!,
                  tint: tint ?? colors.accent,
                  size: 28,
                  iconSize: 15,
                ),
                const SizedBox(width: FiraSpacing.sm),
              ],
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        SettingsCardSurface(child: child),
      ],
    );
  }
}
