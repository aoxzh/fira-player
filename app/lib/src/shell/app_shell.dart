// 响应式主外壳：宽屏左侧边栏（248dp）、中屏 NavigationRail、手机底部导航栏。

import 'package:material_ui/material_ui.dart';

import '../features/home/home_page.dart';
import '../features/library/library_page.dart';
import '../features/search/search_page.dart';
import '../features/settings/settings_page.dart';
import '../features/sources/sources_page.dart';
import '../l10n/generated/app_localizations.dart';
import '../layout/window_size.dart';
import '../theme/theme.dart';
import '../widgets/fira_mascot.dart';

class FiraAppShell extends StatefulWidget {
  const FiraAppShell({super.key});

  @override
  State<FiraAppShell> createState() => _FiraAppShellState();
}

class _FiraAppShellState extends State<FiraAppShell> {
  int _index = 0;

  void _goTo(int idx) => setState(() => _index = idx);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final widthClass = context.widthClass;
    final colors = context.firaColors;

    final destinations = [
      (Icons.home_outlined, Icons.home_rounded, l10n.navHome),
      (
        Icons.video_library_outlined,
        Icons.video_library_rounded,
        l10n.navLibrary,
      ),
      (Icons.search_rounded, Icons.search_rounded, l10n.navSearch),
      (Icons.dns_outlined, Icons.dns_rounded, l10n.navSources),
      (Icons.settings_outlined, Icons.settings_rounded, l10n.navSettings),
    ];

    final body = IndexedStack(
      index: _index,
      children: [
        HomePage(onOpenSources: () => _goTo(3)),
        LibraryPage(onOpenSources: () => _goTo(3)),
        const SearchPage(),
        const SourcesPage(),
        const SettingsPage(),
      ],
    );

    if (widthClass >= WindowWidthClass.expanded) {
      return Scaffold(
        body: Row(
          children: [
            SizedBox(
              width: FiraSizes.desktopSidebarWidth,
              child: Material(
                color: Theme.of(context).colorScheme.surface,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: Border(right: BorderSide(color: colors.outline)),
                  ),
                  child: SafeArea(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            FiraSpacing.lg,
                            FiraSpacing.xl,
                            FiraSpacing.lg,
                            FiraSpacing.lg,
                          ),
                          child: Row(
                            children: [
                              const FiraBrandMark(size: 38),
                              const SizedBox(width: FiraSpacing.md),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      l10n.appTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    Text(
                                      'Fira Player',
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
                        for (int i = 0; i < destinations.length; i++)
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: FiraSpacing.md,
                              vertical: 2,
                            ),
                            child: ListTile(
                              dense: true,
                              selected: _index == i,
                              selectedTileColor: colors.accentSoft,
                              selectedColor: colors.accent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  FiraRadius.md,
                                ),
                              ),
                              leading: Icon(
                                _index == i
                                    ? destinations[i].$2
                                    : destinations[i].$1,
                              ),
                              title: Text(
                                destinations[i].$3,
                                style: TextStyle(
                                  fontWeight: _index == i
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                              onTap: () => _goTo(i),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(child: SafeArea(child: body)),
          ],
        ),
      );
    }

    if (widthClass == WindowWidthClass.medium) {
      return Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: _goTo,
              labelType: NavigationRailLabelType.all,
              leading: const Padding(
                padding: EdgeInsets.symmetric(vertical: FiraSpacing.md),
                child: FiraBrandMark(size: 34),
              ),
              destinations: [
                for (final d in destinations)
                  NavigationRailDestination(
                    icon: Icon(d.$1),
                    selectedIcon: Icon(d.$2),
                    label: Text(d.$3),
                  ),
              ],
            ),
            VerticalDivider(width: 1, color: colors.outline),
            Expanded(child: SafeArea(child: body)),
          ],
        ),
      );
    }

    return Scaffold(
      body: SafeArea(child: body),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _goTo,
        destinations: [
          for (final d in destinations)
            NavigationDestination(
              icon: Icon(d.$1),
              selectedIcon: Icon(d.$2),
              label: d.$3,
            ),
        ],
      ),
    );
  }
}
