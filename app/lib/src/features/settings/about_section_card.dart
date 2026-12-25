// Museum-grade About / 关于 section card for Fira Player (焰狮影院).
//
// Features:
// - Responsive Cinema Brand Hero (radial-glow mark, title, tagline, clean metadata pills)
// - Structured Software Update row with inline animated status badge
// - Diagnostics & Logs group (View Diagnostics preview, Open Log Folder, Export Snapshot)
// - Collapsible Brand Icons & 8-Pose Flame Lion Mascot Gallery (PRD 4.5.2)
// - Open Source & Third-Party Licenses dialog + Project Links
//
// Strictly uses tokens from `tokens.dart` (zero hardcoded hex colors) and finite
// animations respecting `MediaQuery.disableAnimationsOf(context)`.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/external_url.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import 'about_brand_gallery.dart';
import 'app_update_dialog.dart';
import 'app_updater.dart';
import 'settings_card_primitives.dart';

const String _kFiraRepoUrl = 'https://github.com/aoxzh/fira-player';
const String _kFiraIssuesUrl = 'https://github.com/aoxzh/fira-player/issues';

typedef AboutUpdateChecker = Future<AppUpdateCheckResult> Function();

class AboutSectionCard extends ConsumerStatefulWidget {
  const AboutSectionCard({
    super.key,
    this.updateChecker,
    this.openUrl,
  });

  /// Optional test hook overriding [checkForFiraUpdate].
  final AboutUpdateChecker? updateChecker;

  /// Optional test hook overriding [openExternalUrl].
  final Future<bool> Function(String url)? openUrl;

  @override
  ConsumerState<AboutSectionCard> createState() => _AboutSectionCardState();
}

class _AboutSectionCardState extends ConsumerState<AboutSectionCard> {
  bool _checkingUpdate = false;
  AppUpdateCheckResult? _updateResult;
  bool _galleryExpanded = false;
  int _selectedIconIndex = 0;
  FiraMascotPose _selectedPose = FiraMascotPose.roaring;

  Future<void> _handleCheckUpdate() async {
    if (_checkingUpdate) return;
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _checkingUpdate = true);
    try {
      final checker = widget.updateChecker ?? checkForFiraUpdate;
      final res = await checker();
      if (!mounted) return;
      setState(() {
        _checkingUpdate = false;
        _updateResult = res;
      });
      switch (res) {
        case AppUpdateAvailable(:final info):
          await showAppUpdateDialog(
            context,
            info: info,
            allowSkipVersion: false,
          );
        case AppUpdateUpToDate(:final currentVersion):
          messenger?.showSnackBar(
            SnackBar(
              content: Text('${l10n.updaterUpToDate} (v$currentVersion)'),
            ),
          );
        case AppUpdateError(:final message):
          messenger?.showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checkingUpdate = false;
        _updateResult = AppUpdateError('$e');
      });
      messenger?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _handleOpenLogFolder(bool isZh) async {
    final ok = await AppDiagnosticLog.instance.openLogFolder();
    final dir = await AppDiagnosticLog.instance.getLogDir();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? (isZh
                    ? '已打开日志目录：${dir?.path ?? ""}'
                    : 'Opened log folder: ${dir?.path ?? ""}')
              : (isZh
                    ? '日志目录：${dir?.path ?? "不可用"}'
                    : 'Log folder: ${dir?.path ?? "unavailable"}'),
        ),
      ),
    );
  }

  Future<void> _handleExportLogs(bool isZh) async {
    final exported = await AppDiagnosticLog.instance.exportDiagnosticSnapshot(
      appVersion: kFiraAppVersion,
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          exported != null
              ? (isZh
                    ? '已导出诊断日志：$exported'
                    : 'Exported diagnostics: $exported')
              : (isZh ? '导出诊断日志失败' : 'Failed to export diagnostics'),
        ),
      ),
    );
  }

  Future<void> _openLink(String url) async {
    final launcher = widget.openUrl ?? openExternalUrl;
    await launcher(url);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final core = ref.watch(firaCoreProvider);
    final disableAnim = MediaQuery.disableAnimationsOf(context);

    return SettingsCardSurface(
      key: const Key('about_section_card'),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Cinema Brand Hero Banner
          _AboutBrandHero(
            title: isZh
                ? 'Fira Player · ${l10n.appTitle}'
                : '${l10n.appTitle} · 焰狮影院',
            tagline: l10n.appSubtitle,
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(
              FiraSpacing.lg,
              FiraSpacing.md,
              FiraSpacing.lg,
              FiraSpacing.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 2. Software Updates
                SettingsSubLabel(isZh ? '软件更新' : 'SOFTWARE UPDATES'),
                SettingsGroupContainer(
                  children: [
                    SettingsInteractiveRow(
                      key: const Key('about_check_update_row'),
                      icon: Icons.system_update_alt_rounded,
                      tint: colors.flameGold,
                      title: l10n.updaterCheck,
                      subtitle: _updateSubtitle(l10n, isZh),
                      badge: AnimatedSwitcher(
                        duration: disableAnim
                            ? Duration.zero
                            : FiraDurations.fast,
                        child: _buildUpdateStatusPill(isZh),
                      ),
                      trailing: _checkingUpdate
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              Icons.refresh_rounded,
                              size: 18,
                              color: colors.onSurfaceVariant,
                            ),
                      onTap: _checkingUpdate ? null : _handleCheckUpdate,
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.lg),

                // 3. Diagnostics & Logs
                SettingsSubLabel(isZh ? '诊断与日志' : 'DIAGNOSTICS & LOGS'),
                SettingsGroupContainer(
                  children: [
                    SettingsInteractiveRow(
                      key: const Key('about_view_logs_row'),
                      icon: Icons.terminal_rounded,
                      tint: colors.cinemaCyan,
                      title: isZh ? '查看运行诊断日志' : 'View Diagnostic Logs',
                      subtitle: core.proxyPort != null
                          ? (isZh
                                ? '预览最近运行日志 · 本地代理 127.0.0.1:${core.proxyPort}'
                                : 'Inspect recent runtime logs · Proxy 127.0.0.1:${core.proxyPort}')
                          : (isZh
                                ? '预览最近 fira-app.log 与 fira-core.log 运行摘要'
                                : 'Inspect recent fira-app.log and fira-core.log output'),
                      badge: core.proxyPort != null
                          ? TechBadge(
                              label: 'PROXY :${core.proxyPort}',
                              tone: TechBadgeTone.cyan,
                            )
                          : null,
                      onTap: () => showAboutDiagnosticsModal(
                        context,
                        isZh: isZh,
                        proxyPort: core.proxyPort,
                      ),
                    ),
                    SettingsInteractiveRow(
                      key: const Key('settings_open_logs_btn'),
                      icon: Icons.folder_open_rounded,
                      tint: colors.cinemaCyan,
                      title: isZh ? '打开日志目录' : 'Open Log Folder',
                      subtitle: isZh
                          ? '在系统文件管理器中定位本机日志文件夹'
                          : 'Reveal local log directory in file manager',
                      onTap: () => _handleOpenLogFolder(isZh),
                    ),
                    SettingsInteractiveRow(
                      key: const Key('settings_export_logs_btn'),
                      icon: Icons.bug_report_outlined,
                      tint: colors.accent,
                      title: isZh ? '导出诊断日志' : 'Export Diagnostics',
                      subtitle: isZh
                          ? '打包系统信息与最近日志快照用于问题反馈'
                          : 'Bundle environment info and recent logs for troubleshooting',
                      onTap: () => _handleExportLogs(isZh),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.lg),

                // 4. Brand Showcase & Legal
                SettingsSubLabel(isZh ? '品牌与开源许可' : 'BRAND & LEGAL'),
                SettingsGroupContainer(
                  children: [
                    SettingsInteractiveRow(
                      key: const Key('about_brand_gallery_toggle'),
                      icon: Icons.auto_awesome_rounded,
                      tint: colors.accent,
                      title: isZh
                          ? '品牌图标与烈焰小狮画廊'
                          : 'Brand Icons & Mascot Gallery',
                      subtitle: isZh
                          ? '浏览 3 款应用徽标与 8 态烈焰小狮情绪插画（PRD 4.5.2）'
                          : 'Preview 3 app icon styles & 8 Flame Lion mascot moods',
                      badge: TechBadge(
                        label: isZh ? '3 图标 · 8 态' : '3 ICONS · 8 POSES',
                        tone: TechBadgeTone.flame,
                      ),
                      trailing: AnimatedRotation(
                        turns: _galleryExpanded ? 0.5 : 0.0,
                        duration: disableAnim
                            ? Duration.zero
                            : FiraDurations.fast,
                        curve: Curves.easeOutCubic,
                        child: Icon(
                          Icons.expand_more_rounded,
                          size: 20,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      onTap: () => setState(
                        () => _galleryExpanded = !_galleryExpanded,
                      ),
                    ),
                    AnimatedSize(
                      duration: disableAnim
                          ? Duration.zero
                          : FiraDurations.normal,
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: _galleryExpanded
                          ? AboutBrandGalleryDrawer(
                              isZh: isZh,
                              selectedIconIndex: _selectedIconIndex,
                              selectedPose: _selectedPose,
                              onSelectIcon: (idx) =>
                                  setState(() => _selectedIconIndex = idx),
                              onSelectPose: (pose) =>
                                  setState(() => _selectedPose = pose),
                            )
                          : const SizedBox.shrink(),
                    ),
                    SettingsInteractiveRow(
                      key: const Key('about_licenses_row'),
                      icon: Icons.balance_rounded,
                      tint: colors.flameGold,
                      title: isZh
                          ? '开源许可与第三方声明'
                          : 'Open Source & Third-Party Licenses',
                      subtitle: isZh
                          ? 'MPL-2.0 · LGPLv2.1+ libmpv · 独立 BD-J OpenJDK 21 LTS'
                          : 'MPL-2.0 · LGPLv2.1+ libmpv · Isolated BD-J OpenJDK 21 LTS',
                      onTap: () => showAboutLicensesModal(context, isZh: isZh),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.lg),

                // 5. Project Links
                SettingsSubLabel(isZh ? '项目链接' : 'PROJECT LINKS'),
                Wrap(
                  key: const Key('about_links_row'),
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.sm,
                  children: [
                    _AboutLinkChip(
                      icon: Icons.code_rounded,
                      label: isZh ? 'GitHub 仓库' : 'GitHub Repo',
                      onTap: () => _openLink(_kFiraRepoUrl),
                    ),
                    _AboutLinkChip(
                      icon: Icons.new_releases_outlined,
                      label: isZh ? '版本发布日志' : 'Release Notes',
                      onTap: () => _openLink(kFiraReleasesPageUrl),
                    ),
                    _AboutLinkChip(
                      icon: Icons.feedback_outlined,
                      label: isZh ? '问题反馈 (Issues)' : 'Report Issue',
                      onTap: () => _openLink(_kFiraIssuesUrl),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.lg),

                // 6. Clean Footer Legal Caption
                Divider(height: 1, color: colors.hairlineBorder),
                const SizedBox(height: FiraSpacing.md),
                Text(
                  isZh
                      ? 'Fira Player v$kFiraAppVersion · MPL-2.0 开源许可 · Flutter + Rust + LGPL libmpv 驱动'
                      : 'Fira Player v$kFiraAppVersion · Licensed under MPL-2.0 · Powered by Flutter, Rust & LGPL libmpv',
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _updateSubtitle(AppLocalizations l10n, bool isZh) {
    if (_checkingUpdate) return l10n.updaterChecking;
    return switch (_updateResult) {
      AppUpdateUpToDate(:final currentVersion) =>
        '${l10n.updaterUpToDate} (v$currentVersion)',
      AppUpdateAvailable(:final info) =>
        '${l10n.updaterAvailable}: v${info.version}',
      AppUpdateError(:final message) => message,
      null =>
        isZh
            ? '当前版本 v$kFiraAppVersion · 检查 GitHub Releases 新版本'
            : 'Installed v$kFiraAppVersion · Check GitHub Releases',
    };
  }

  Widget _buildUpdateStatusPill(bool isZh) {
    if (_checkingUpdate) {
      return TechBadge(
        key: const ValueKey('status_checking'),
        label: isZh ? '检查中' : 'CHECKING',
        tone: TechBadgeTone.cyan,
      );
    }
    return switch (_updateResult) {
      AppUpdateUpToDate() => TechBadge(
        key: const ValueKey('status_uptodate'),
        label: isZh ? '已是最新' : 'UP TO DATE',
        tone: TechBadgeTone.cyan,
      ),
      AppUpdateAvailable(:final info) => TechBadge(
        key: ValueKey('status_avail_${info.version}'),
        label: 'v${info.version}',
        tone: TechBadgeTone.flame,
      ),
      AppUpdateError() => TechBadge(
        key: const ValueKey('status_error'),
        label: isZh ? '重试' : 'RETRY',
        tone: TechBadgeTone.gold,
      ),
      null => const TechBadge(
        key: ValueKey('status_idle'),
        label: 'v$kFiraAppVersion',
        tone: TechBadgeTone.neutral,
      ),
    };
  }
}

/// Responsive Cinema Brand Hero banner with radial-glow framing for the brand mark.
class _AboutBrandHero extends StatelessWidget {
  const _AboutBrandHero({
    required this.title,
    required this.tagline,
  });

  final String title;
  final String tagline;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.accent.withValues(alpha: isDark ? 0.14 : 0.09),
            colors.flameGold.withValues(alpha: isDark ? 0.05 : 0.04),
            colors.surfaceElevated,
          ],
          stops: const [0.0, 0.45, 1.0],
        ),
        border: Border(
          bottom: BorderSide(color: colors.hairlineBorder, width: 0.75),
        ),
      ),
      padding: const EdgeInsets.all(FiraSpacing.lg),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 420;
          final badge = _GlowBrandMarkBadge(size: isCompact ? 62 : 70);
          final pills = Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs + 2,
            alignment: isCompact ? WrapAlignment.center : WrapAlignment.start,
            children: const [
              TechBadge(
                label: 'v$kFiraAppVersion',
                tone: TechBadgeTone.flame,
              ),
              TechBadge(label: 'MPL-2.0'),
              TechBadge(
                label: 'LGPL LIBMPV',
                tone: TechBadgeTone.cyan,
              ),
            ],
          );

          if (isCompact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                badge,
                const SizedBox(height: FiraSpacing.md),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  tagline,
                  textAlign: TextAlign.center,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: FiraSpacing.md),
                pills,
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              badge,
              const SizedBox(width: FiraSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.xs),
                    Text(
                      tagline,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: FiraSpacing.md),
                    pills,
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Flaming-lion brand mark framed in a subtle radial-glow squircle badge.
class _GlowBrandMarkBadge extends StatelessWidget {
  const _GlowBrandMarkBadge({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(FiraRadius.lg),
        gradient: RadialGradient(
          colors: [
            colors.accent.withValues(alpha: isDark ? 0.34 : 0.22),
            colors.flameGold.withValues(alpha: isDark ? 0.14 : 0.08),
            colors.surfaceVariant.withValues(alpha: 0.75),
          ],
          radius: 0.85,
        ),
        border: Border.all(
          color: colors.accent.withValues(alpha: 0.32),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: colors.accent.withValues(alpha: isDark ? 0.22 : 0.12),
            blurRadius: 18,
            spreadRadius: 1,
          ),
        ],
      ),
      padding: const EdgeInsets.all(FiraSpacing.sm),
      child: Center(child: FiraBrandMark(size: size - 16)),
    );
  }
}

class _AboutLinkChip extends StatefulWidget {
  const _AboutLinkChip({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  State<_AboutLinkChip> createState() => _AboutLinkChipState();
}

class _AboutLinkChipState extends State<_AboutLinkChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(FiraRadius.pill),
        child: AnimatedContainer(
          duration: disableAnim ? Duration.zero : FiraDurations.fast,
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.md,
            vertical: FiraSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: _hovered
                ? colors.accent.withValues(alpha: 0.12)
                : colors.surfaceVariant.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(FiraRadius.pill),
            border: Border.all(
              color: _hovered
                  ? colors.accent.withValues(alpha: 0.4)
                  : colors.hairlineBorder,
              width: 0.75,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.icon,
                size: 15,
                color: _hovered ? colors.accent : colors.onSurfaceVariant,
              ),
              const SizedBox(width: FiraSpacing.xs + 2),
              Text(
                widget.label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: _hovered ? colors.accent : colors.onSurface,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.open_in_new_rounded,
                size: 12,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
