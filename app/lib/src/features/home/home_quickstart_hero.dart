// Infuse-style First-Run / Empty-Library Cinema Setup Hero with 1-tap
// Quick-Start cards (LAN NAS, Jellyfin/Emby/Plex, Local Folder, Blu-ray / File).

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
import '../../widgets/tech_badge.dart';

/// Welcoming Cinema Setup Hero shown on Home when the library is empty.
class HomeQuickStartHero extends StatelessWidget {
  const HomeQuickStartHero({
    super.key,
    required this.onOpenSources,
    required this.onAutoScanLocal,
    required this.onOpenLocalVideo,
    required this.onOpenDisc,
    required this.onOpenUrl,
    this.onOpenAnime,
    this.onOpenIptv,
  });

  final VoidCallback onOpenSources;
  final VoidCallback onAutoScanLocal;
  final VoidCallback onOpenLocalVideo;
  final VoidCallback onOpenDisc;
  final VoidCallback onOpenUrl;
  final VoidCallback? onOpenAnime;
  final VoidCallback? onOpenIptv;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final wide = context.widthClass >= WindowWidthClass.expanded;
    final gutter = wide
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;

    final cards = <_QuickStartSpec>[
      _QuickStartSpec(
        cardKey: const Key('home_quickstart_lan_nas'),
        icon: Icons.dns_rounded,
        accentColor: colors.cinemaCyan,
        badge: 'SMB · WebDAV · DLNA',
        badgeTone: TechBadgeTone.cyan,
        title: zh ? '扫描局域网 NAS' : 'Scan LAN NAS (SMB / WebDAV / DLNA)',
        subtitle: zh
            ? '自动发现群晖、威联通、SMB 共享与 WebDAV 网盘'
            : 'Auto-discover SMB shares, WebDAV drives & DLNA servers',
        onTap: onOpenSources,
      ),
      _QuickStartSpec(
        cardKey: const Key('home_quickstart_media_server'),
        icon: Icons.cloud_sync_rounded,
        accentColor: colors.flameGold,
        badge: 'Jellyfin · Emby · Plex',
        badgeTone: TechBadgeTone.gold,
        title: zh
            ? '连接 Jellyfin / Emby / Plex'
            : 'Connect Jellyfin / Emby / Plex',
        subtitle: zh
            ? '直连媒体服务器，实时同步海报墙与观影进度'
            : 'Direct-play poster wall, collections & watch history',
        onTap: onOpenSources,
      ),
      _QuickStartSpec(
        cardKey: const Key('home_quickstart_local_folder'),
        icon: Icons.create_new_folder_outlined,
        accentColor: colors.accent,
        badge: zh ? '本地片库' : 'LOCAL',
        badgeTone: TechBadgeTone.flame,
        title: zh ? '添加本地文件夹' : 'Add Local Folder',
        subtitle: zh
            ? '一键扫描本机视频目录、外置硬盘与离线影片'
            : 'Scan local Movies, Videos & external drives in 1 tap',
        onTap: onAutoScanLocal,
      ),
      _QuickStartSpec(
        cardKey: const Key('home_quickstart_bluray_file'),
        icon: Icons.album_outlined,
        accentColor: colors.cinemaCyan,
        badge: 'BDMV · ISO · MKV',
        badgeTone: TechBadgeTone.neutral,
        title: zh ? '打开蓝光原盘 / 文件' : 'Open Blu-ray Disc / File',
        subtitle: zh
            ? '原盘蓝光导航菜单、ISO 镜像或任意本地视频即点即播'
            : 'Play full Blu-ray BDMV/ISO disc menus or any video file',
        onTap: onOpenDisc,
      ),
    ];

    return Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: gutter,
          vertical: FiraSpacing.xl,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              FiraEntrance(
                staggerIndex: 0,
                offset: const Offset(0, 12),
                beginScale: 0.96,
                child: Container(
                  key: const Key('home_cinema_setup_hero'),
                  width: double.infinity,
                  padding: EdgeInsets.all(
                    wide ? FiraSpacing.xl : FiraSpacing.lg,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceElevated,
                    borderRadius: BorderRadius.circular(FiraRadius.xl),
                    border: Border.all(color: colors.outline),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        colors.accentSoft.withValues(alpha: 0.28),
                        colors.surfaceElevated,
                      ],
                    ),
                  ),
                  child: Column(
                    children: [
                      Stack(
                        alignment: Alignment.center,
                        children: [
                          IgnorePointer(
                            child: Container(
                              width: 112,
                              height: 112,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(
                                  colors: [
                                    colors.accentSoft.withValues(alpha: 0.7),
                                    colors.accentSoft.withValues(alpha: 0.0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          FiraMascot(
                            pose: FiraMascotPose.happy,
                            size: wide ? 104 : 88,
                          ),
                        ],
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      TechBadge(
                        label: zh ? '影院初始化向导' : 'CINEMA SETUP',
                        tone: TechBadgeTone.flame,
                      ),
                      const SizedBox(height: FiraSpacing.sm),
                      Text(
                        l10n.homeEmptyTitle,
                        textAlign: TextAlign.center,
                        style: textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xs),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 520),
                        child: Text(
                          l10n.homeEmptyBody,
                          textAlign: TextAlign.center,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.5,
                          ),
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.lg),
                      FilledButton.icon(
                        key: const Key('home_quickstart_add_source_cta'),
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.cinemaWhiteButton,
                          foregroundColor: colors.cinemaWhiteInk,
                          padding: const EdgeInsets.symmetric(
                            horizontal: FiraSpacing.xl,
                            vertical: FiraSpacing.md,
                          ),
                        ),
                        onPressed: onOpenSources,
                        icon: const Icon(Icons.add_to_drive_rounded),
                        label: Text(
                          l10n.actionAddSource,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.lg),
              LayoutBuilder(
                builder: (context, constraints) {
                  final twoCols = constraints.maxWidth >= 560;
                  final cardWidth = twoCols
                      ? (constraints.maxWidth - FiraSpacing.md) / 2
                      : constraints.maxWidth;
                  return Wrap(
                    spacing: FiraSpacing.md,
                    runSpacing: FiraSpacing.md,
                    children: [
                      for (var i = 0; i < cards.length; i++)
                        SizedBox(
                          width: cardWidth,
                          child: FiraEntrance(
                            staggerIndex: i + 1,
                            offset: const Offset(0, 10),
                            child: _QuickStartCard(spec: cards[i]),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: FiraSpacing.lg),
              Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                alignment: WrapAlignment.center,
                children: [
                  if (onOpenAnime != null)
                    OutlinedButton.icon(
                      onPressed: onOpenAnime,
                      icon: const Icon(Icons.live_tv_rounded, size: 18),
                      label: Text(l10n.animeHubTitle),
                    ),
                  if (onOpenIptv != null)
                    OutlinedButton.icon(
                      onPressed: onOpenIptv,
                      icon: const Icon(Icons.tv_rounded, size: 18),
                      label: Text(l10n.iptvTitle),
                    ),
                  OutlinedButton.icon(
                    onPressed: onOpenLocalVideo,
                    icon: const Icon(Icons.video_file_outlined, size: 18),
                    label: Text(l10n.actionOpenLocalFile),
                  ),
                  OutlinedButton.icon(
                    key: const Key('home_open_disc_btn'),
                    onPressed: onOpenDisc,
                    icon: const Icon(Icons.album_outlined, size: 18),
                    label: Text(
                      zh ? '打开光盘 (蓝光 / ISO)' : 'Open Disc (BD / ISO)',
                    ),
                  ),
                  OutlinedButton.icon(
                    key: const Key('home_open_url_btn'),
                    onPressed: onOpenUrl,
                    icon: const Icon(Icons.link_rounded, size: 18),
                    label: Text(zh ? '粘贴链接播放' : 'Open URL'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('home_auto_scan_btn'),
                    onPressed: onAutoScanLocal,
                    icon: const Icon(Icons.radar_rounded, size: 18),
                    label: Text(zh ? '一键扫描本机视频' : 'Auto-Scan Videos'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickStartSpec {
  const _QuickStartSpec({
    required this.cardKey,
    required this.icon,
    required this.accentColor,
    required this.badge,
    required this.badgeTone,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Key cardKey;
  final IconData icon;
  final Color accentColor;
  final String badge;
  final TechBadgeTone badgeTone;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
}

class _QuickStartCard extends StatelessWidget {
  const _QuickStartCard({required this.spec});

  final _QuickStartSpec spec;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return FiraPressScale(
      pressedScale: 0.98,
      hoverScale: 1.0,
      borderRadius: BorderRadius.circular(FiraRadius.lg),
      child: Material(
        color: colors.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FiraRadius.lg),
          side: BorderSide(color: colors.outline),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: spec.cardKey,
          onTap: spec.onTap,
          child: Padding(
            padding: const EdgeInsets.all(FiraSpacing.md + 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: spec.accentColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(FiraRadius.md),
                    border: Border.all(
                      color: spec.accentColor.withValues(alpha: 0.30),
                    ),
                  ),
                  child: Icon(spec.icon, color: spec.accentColor, size: 22),
                ),
                const SizedBox(width: FiraSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TechBadge(label: spec.badge, tone: spec.badgeTone),
                      const SizedBox(height: FiraSpacing.xs + 2),
                      Text(
                        spec.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: FiraSpacing.xxs),
                      Text(
                        spec.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: FiraSpacing.xs),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
