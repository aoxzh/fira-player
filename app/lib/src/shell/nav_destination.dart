import 'package:material_ui/material_ui.dart';

/// 侧栏与导航轨目的地项。
@immutable
class FiraNavDestination {
  const FiraNavDestination({
    required this.index,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.itemKey,
  });

  static const int homeIndex = 0;
  static const int libraryIndex = 1;
  static const int onlineAnimeIndex = 2;
  static const int iptvIndex = 3;
  static const int searchIndex = 4;
  static const int sourcesIndex = 5;
  static const int settingsIndex = 6;
  static const int nsfwIndex = 7;
  static const int podcastsIndex = 8;
  static const int discoverIndex = 9;

  /// Optional Official Online Anime (Kazumi) plugin destination.
  factory FiraNavDestination.onlineAnime({required String label}) =>
      FiraNavDestination(
        index: onlineAnimeIndex,
        icon: Icons.live_tv_outlined,
        selectedIcon: Icons.live_tv_rounded,
        label: label,
        itemKey: const Key('nav_dest_online_anime'),
      );

  /// Optional Official IPTV Live TV plugin destination.
  factory FiraNavDestination.iptv({required String label}) =>
      FiraNavDestination(
        index: iptvIndex,
        icon: Icons.tv_outlined,
        selectedIcon: Icons.tv_rounded,
        label: label,
        itemKey: const Key('nav_dest_iptv'),
      );

  /// Optional Official Video Podcasts & RSS/OPML plugin destination.
  factory FiraNavDestination.podcasts({required String label}) =>
      FiraNavDestination(
        index: podcastsIndex,
        icon: Icons.podcasts_outlined,
        selectedIcon: Icons.podcasts_rounded,
        label: label,
        itemKey: const Key('nav_dest_podcasts'),
      );

  /// Optional Official Cinema Discovery & Trailers Hub plugin destination.
  factory FiraNavDestination.discover({required String label}) =>
      FiraNavDestination(
        index: discoverIndex,
        icon: Icons.local_movies_outlined,
        selectedIcon: Icons.local_movies_rounded,
        label: label,
        itemKey: const Key('nav_dest_discover'),
      );

  /// Optional Official NSFW Online & Private Vault plugin destination.
  factory FiraNavDestination.nsfw({required String label}) =>
      FiraNavDestination(
        index: nsfwIndex,
        icon: Icons.lock_outline_rounded,
        selectedIcon: Icons.lock_open_rounded,
        label: label,
        itemKey: const Key('nav_dest_nsfw'),
      );

  final int index;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final Key? itemKey;
}
