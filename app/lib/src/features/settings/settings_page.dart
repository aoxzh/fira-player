// 设置页：焰夜/OLED/暖象牙主题切换、四语切换与 LGPL libmpv 播放内核状态。

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../theme/theme_settings.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final themeMode = ref.watch(themeModeProvider);
    final oled = ref.watch(oledBlackProvider);
    final locale = ref.watch(localeProvider);
    final core = ref.watch(firaCoreProvider);

    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.xl,
        gutter,
        FiraSpacing.xxl,
      ),
      children: [
        Text(
          l10n.settingsTitle,
          style: Theme.of(
            context,
          ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: FiraSpacing.lg),

        // 品牌卡片
        Card(
          child: Padding(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            child: Row(
              children: [
                const FiraBrandMark(size: 64),
                const SizedBox(width: FiraSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${l10n.appTitle} · Fira Player',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n.appSubtitle,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      Wrap(
                        spacing: FiraSpacing.xs,
                        runSpacing: FiraSpacing.xs,
                        children: [
                          const TechBadge(
                            label: 'MPL-2.0',
                            tone: TechBadgeTone.flame,
                          ),
                          const TechBadge(
                            label: 'LGPL LIBMPV',
                            tone: TechBadgeTone.cyan,
                          ),
                          if (core.proxyPort != null)
                            TechBadge(
                              label: 'PROXY 127.0.0.1:${core.proxyPort}',
                              tone: TechBadgeTone.gold,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const FiraMascot(pose: FiraMascotPose.roaring, size: 76),
              ],
            ),
          ),
        ),
        const SizedBox(height: FiraSpacing.lg),

        // 外观主题
        Card(
          child: Padding(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.settingsAppearance,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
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
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.settingsThemeOled),
                  value: oled,
                  onChanged: (v) =>
                      ref.read(oledBlackProvider.notifier).set(v),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: FiraSpacing.md),

        // 四语切换
        Card(
          child: Padding(
            padding: const EdgeInsets.all(FiraSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.settingsLanguage,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),
                Wrap(
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.sm,
                  children: [
                    for (final entry in const [
                      (Locale('zh'), '简体中文'),
                      (Locale('zh', 'TW'), '繁體中文'),
                      (Locale('en'), 'English'),
                      (Locale('ja'), '日本語'),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2),
                        selected:
                            locale.languageCode == entry.$1.languageCode &&
                            locale.countryCode == entry.$1.countryCode,
                        onSelected: (_) =>
                            ref.read(localeProvider.notifier).set(entry.$1),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: FiraSpacing.md),

        // 播放引擎说明
        Card(
          child: ListTile(
            leading: Icon(Icons.memory_rounded, color: colors.cinemaCyan),
            title: Text(l10n.settingsEngine),
            subtitle: Text(l10n.settingsEngineNote),
          ),
        ),
      ],
    );
  }
}
