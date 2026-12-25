// Obsidian Cinema First-Run / Empty-Library Setup View:
// Flat neutral FiraSurfaceCard hero with a single accent primary CTA,
// 4 quick-start FiraSurfaceCards with bare neutral icons + monochrome tags,
// and a quiet tertiary utility row.

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';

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

  String _qsL10n(
    Locale locale, {
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) {
    return switch (locale.languageCode) {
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final adaptive = FiraAdaptiveInfo.of(context);
    final wide = adaptive.isExpandedOrLarger;
    final gutter = adaptive.horizontalGutter;
    final bottomClearance = adaptive.shellBottomClearanceFor(context);

    final cards = <_QuickStartSpec>[
      _QuickStartSpec(
        cardKey: const Key('home_quickstart_lan_nas'),
        icon: Icons.dns_rounded,
        badge: 'SMB · WebDAV · DLNA',
        title: _qsL10n(
          locale,
          en: 'Scan LAN NAS (SMB / WebDAV / DLNA)',
          zhHans: '扫描局域网 NAS',
          zhHant: '掃描區域網路 NAS',
          ja: 'LAN NAS をスキャン',
        ),
        subtitle: _qsL10n(
          locale,
          en: 'Auto-discover SMB shares, WebDAV drives & DLNA servers',
          zhHans: '自动发现群晖、威联通、SMB 共享与 WebDAV 网盘',
          zhHant: '自動探索 Synology、QNAP、SMB 共享與 WebDAV 雲碟',
          ja: 'SMB 共有・WebDAV・DLNA サーバーを自動検出',
        ),
        onTap: onOpenSources,
      ),
      _QuickStartSpec(
        cardKey: const Key('home_quickstart_media_server'),
        icon: Icons.cloud_sync_rounded,
        badge: 'Jellyfin · Emby · Plex',
        title: _qsL10n(
          locale,
          en: 'Connect Jellyfin / Emby / Plex',
          zhHans: '连接 Jellyfin / Emby / Plex',
          zhHant: '連線 Jellyfin / Emby / Plex',
          ja: 'Jellyfin / Emby / Plex に接続',
        ),
        subtitle: _qsL10n(
          locale,
          en: 'Direct-play poster wall, collections & watch history',
          zhHans: '直连媒体服务器，实时同步海报墙与观影进度',
          zhHant: '直連媒體伺服器，即時同步海報牆與觀影進度',
          ja: 'ポスターウォールと視聴履歴をリアルタイム同期',
        ),
        onTap: onOpenSources,
      ),
      _QuickStartSpec(
        cardKey: const Key('home_quickstart_local_folder'),
        icon: Icons.create_new_folder_outlined,
        badge: _qsL10n(
          locale,
          en: 'LOCAL',
          zhHans: '本地片库',
          zhHant: '本機片庫',
          ja: 'ローカル',
        ),
        title: _qsL10n(
          locale,
          en: 'Add Local Folder',
          zhHans: '添加本地文件夹',
          zhHant: '新增本機資料夾',
          ja: 'ローカルフォルダーを追加',
        ),
        subtitle: _qsL10n(
          locale,
          en: 'Scan local Movies, Videos & external drives in 1 tap',
          zhHans: '一键扫描本机视频目录、外置硬盘与离线影片',
          zhHant: '一鍵掃描本機影片目錄、外接硬碟與離線影片',
          ja: '動画フォルダーや外付けドライブをワンタップでスキャン',
        ),
        onTap: onAutoScanLocal,
      ),
      _QuickStartSpec(
        cardKey: const Key('home_quickstart_bluray_file'),
        icon: Icons.album_outlined,
        badge: 'BDMV · ISO · MKV',
        title: _qsL10n(
          locale,
          en: 'Open Blu-ray Disc / File',
          zhHans: '打开蓝光原盘 / 文件',
          zhHant: '開啟藍光原盤 / 檔案',
          ja: 'Blu-ray ディスク / ファイルを開く',
        ),
        subtitle: _qsL10n(
          locale,
          en: 'Play full Blu-ray BDMV/ISO disc menus or any video file',
          zhHans: '原盘蓝光导航菜单、ISO 镜像或任意本地视频即点即播',
          zhHant: '原盤藍光導覽選單、ISO 映像檔或任意本機影片即點即播',
          ja: 'Blu-ray BDMV/ISO メニューやローカル動画を直接再生',
        ),
        onTap: onOpenDisc,
      ),
    ];

    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          gutter,
          FiraSpacing.xl,
          gutter,
          bottomClearance,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              FiraEntrance(
                staggerIndex: 0,
                offset: const Offset(0, 12),
                beginScale: 0.98,
                child: SizedBox(
                  width: double.infinity,
                  child: FiraSurfaceCard(
                    key: const Key('home_cinema_setup_hero'),
                    padding: EdgeInsets.all(
                      wide ? FiraSpacing.xl : FiraSpacing.lg,
                    ),
                    child: Column(
                      children: [
                        FiraMascot(
                          pose: FiraMascotPose.happy,
                          size: wide ? 96 : 80,
                        ),
                        const SizedBox(height: FiraSpacing.md),
                        Text(
                          l10n.homeEmptyTitle,
                          textAlign: TextAlign.center,
                          style: textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w700,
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
                          onPressed: onOpenSources,
                          icon: const Icon(Icons.add_to_drive_rounded, size: 18),
                          label: Text(
                            l10n.actionAddSource,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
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
              if (onOpenAnime != null || onOpenIptv != null) ...[
                const SizedBox(height: FiraSpacing.md),
                Wrap(
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.sm,
                  alignment: WrapAlignment.center,
                  children: [
                    if (onOpenAnime != null)
                      FilledButton.tonalIcon(
                        key: const Key('home_quickstart_open_anime_btn'),
                        onPressed: onOpenAnime,
                        icon: const Icon(Icons.live_tv_rounded, size: 17),
                        label: Text(l10n.animeHubTitle),
                      ),
                    if (onOpenIptv != null)
                      FilledButton.tonalIcon(
                        key: const Key('home_quickstart_open_iptv_btn'),
                        onPressed: onOpenIptv,
                        icon: const Icon(Icons.tv_rounded, size: 17),
                        label: Text(l10n.iptvTitle),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: FiraSpacing.md),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                alignment: WrapAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: onOpenLocalVideo,
                    icon: const Icon(Icons.video_file_outlined, size: 16),
                    label: Text(l10n.actionOpenLocalFile),
                  ),
                  TextButton.icon(
                    key: const Key('home_open_disc_btn'),
                    onPressed: onOpenDisc,
                    icon: const Icon(Icons.album_outlined, size: 16),
                    label: Text(l10n.homeOpenDiscShort),
                  ),
                  TextButton.icon(
                    key: const Key('home_open_url_btn'),
                    onPressed: onOpenUrl,
                    icon: const Icon(Icons.link_rounded, size: 16),
                    label: Text(l10n.homeOpenUrlShort),
                  ),
                  TextButton.icon(
                    key: const Key('home_auto_scan_btn'),
                    onPressed: onAutoScanLocal,
                    icon: const Icon(Icons.radar_rounded, size: 16),
                    label: Text(
                      _qsL10n(
                        locale,
                        en: 'Auto-Scan Videos',
                        zhHans: '扫描本机视频',
                        zhHant: '掃描本機影片',
                        ja: '動画を自動スキャン',
                      ),
                    ),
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
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Key cardKey;
  final IconData icon;
  final String badge;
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
      pressedScale: 0.985,
      hoverScale: 1.0,
      borderRadius: BorderRadius.circular(FiraRadius.card),
      child: FiraSurfaceCard(
        key: spec.cardKey,
        onTap: spec.onTap,
        padding: const EdgeInsets.all(FiraSpacing.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                spec.icon,
                color: colors.onSurfaceVariant,
                size: 22,
              ),
            ),
            const SizedBox(width: FiraSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    spec.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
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
                  const SizedBox(height: FiraSpacing.sm),
                  FiraMetaTag(label: spec.badge),
                ],
              ),
            ),
            const SizedBox(width: FiraSpacing.xs),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: colors.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ],
        ),
      ),
    );
  }
}
