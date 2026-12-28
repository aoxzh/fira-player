// Extracted shell navigation destination builders for FiraAppShell so
// app_shell.dart stays safely under the <=1,000-line architecture guard.

import 'package:material_ui/material_ui.dart';

import '../l10n/generated/app_localizations.dart';
import 'floating_nav_bar.dart';
import 'glass_sidebar.dart';

/// Computes the ordered tab indices shown in the compact mobile floating bar.
List<int> buildActiveMobileBarIndices({
  required bool onlineAnimeEnabled,
  required bool iptvEnabled,
  required bool podcastsEnabled,
  required bool discoverEnabled,
  required bool nsfwEnabled,
}) => <int>[
  FiraNavDestination.homeIndex,
  FiraNavDestination.libraryIndex,
  if (onlineAnimeEnabled) FiraNavDestination.onlineAnimeIndex,
  if (iptvEnabled) FiraNavDestination.iptvIndex,
  if (podcastsEnabled) FiraNavDestination.podcastsIndex,
  if (discoverEnabled) FiraNavDestination.discoverIndex,
  if (nsfwEnabled) FiraNavDestination.nsfwIndex,
  FiraNavDestination.settingsIndex,
];

/// Builds primary desktop/tablet sidebar & rail destinations.
List<FiraNavDestination> buildPrimaryShellDestinations({
  required AppLocalizations l10n,
  required bool onlineAnimeEnabled,
  required bool iptvEnabled,
  required bool podcastsEnabled,
  required bool discoverEnabled,
  required bool nsfwEnabled,
}) => <FiraNavDestination>[
  FiraNavDestination(
    index: FiraNavDestination.homeIndex,
    icon: Icons.explore_outlined,
    selectedIcon: Icons.explore_rounded,
    label: l10n.navHome,
  ),
  FiraNavDestination(
    index: FiraNavDestination.libraryIndex,
    icon: Icons.video_library_outlined,
    selectedIcon: Icons.video_library_rounded,
    label: l10n.navLibrary,
  ),
  if (onlineAnimeEnabled) FiraNavDestination.onlineAnime(label: l10n.navAnime),
  if (iptvEnabled) FiraNavDestination.iptv(label: l10n.navIptv),
  if (podcastsEnabled) FiraNavDestination.podcasts(label: l10n.navPodcasts),
  if (discoverEnabled) FiraNavDestination.discover(label: l10n.navDiscover),
  if (nsfwEnabled) FiraNavDestination.nsfw(label: l10n.navNsfw),
  FiraNavDestination(
    index: FiraNavDestination.searchIndex,
    icon: Icons.search_rounded,
    selectedIcon: Icons.search_rounded,
    label: l10n.navSearch,
  ),
];

/// Builds full TV navigation rail destinations (primary + Sources + Settings).
List<FiraNavDestination> buildAllTvShellDestinations({
  required List<FiraNavDestination> primaryDestinations,
  required AppLocalizations l10n,
}) => <FiraNavDestination>[
  ...primaryDestinations,
  FiraNavDestination(
    index: FiraNavDestination.sourcesIndex,
    icon: Icons.dns_outlined,
    selectedIcon: Icons.dns_rounded,
    label: l10n.navSources,
  ),
  FiraNavDestination(
    index: FiraNavDestination.settingsIndex,
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings_rounded,
    label: l10n.navSettings,
  ),
];

/// Builds compact mobile floating glass capsule destinations.
List<FiraFloatingNavDestination> buildMobileFloatingDestinations({
  required AppLocalizations l10n,
  required bool onlineAnimeEnabled,
  required bool iptvEnabled,
  required bool podcastsEnabled,
  required bool discoverEnabled,
  required bool nsfwEnabled,
}) => <FiraFloatingNavDestination>[
  FiraFloatingNavDestination(
    icon: Icons.explore_outlined,
    selectedIcon: Icons.explore_rounded,
    label: l10n.navHome,
  ),
  FiraFloatingNavDestination(
    icon: Icons.video_library_outlined,
    selectedIcon: Icons.video_library_rounded,
    label: l10n.navLibrary,
  ),
  if (onlineAnimeEnabled)
    FiraFloatingNavDestination(
      icon: Icons.live_tv_outlined,
      selectedIcon: Icons.live_tv_rounded,
      label: l10n.navAnime,
      itemKey: const Key('nav_dest_online_anime'),
    ),
  if (iptvEnabled)
    FiraFloatingNavDestination(
      icon: Icons.tv_outlined,
      selectedIcon: Icons.tv_rounded,
      label: l10n.navIptv,
      itemKey: const Key('nav_dest_iptv'),
    ),
  if (podcastsEnabled)
    FiraFloatingNavDestination(
      icon: Icons.podcasts_outlined,
      selectedIcon: Icons.podcasts_rounded,
      label: l10n.navPodcasts,
      itemKey: const Key('nav_dest_podcasts'),
    ),
  if (discoverEnabled)
    FiraFloatingNavDestination(
      icon: Icons.local_movies_outlined,
      selectedIcon: Icons.local_movies_rounded,
      label: l10n.navDiscover,
      itemKey: const Key('nav_dest_discover'),
    ),
  if (nsfwEnabled)
    FiraFloatingNavDestination(
      icon: Icons.lock_outline_rounded,
      selectedIcon: Icons.lock_open_rounded,
      label: l10n.navNsfw,
      itemKey: const Key('nav_dest_nsfw'),
    ),
  FiraFloatingNavDestination(
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings_rounded,
    label: l10n.navSettings,
  ),
];
