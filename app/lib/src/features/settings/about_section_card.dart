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

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/external_url.dart';
import '../../shared/locale_text.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import 'about_brand_gallery.dart';
import 'app_update_dialog.dart';
import 'app_updater.dart';
import 'report_problem_sheet.dart';
import 'settings_card_primitives.dart';

const String _kFiraAuthorHandle = '@aoxzh';
const String _kFiraAuthorXUrl = 'https://x.com/aoxzh';
const String _kFiraWebsiteUrl = 'https://fira.aoxzh.org';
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

  Future<void> _handleOpenLogFolder() async {
    final l10n = AppLocalizations.of(context);
    final ok = await AppDiagnosticLog.instance.openLogFolder();
    final dir = await AppDiagnosticLog.instance.getLogDir();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? l10n.aboutOpenedLogFolder(dir?.path ?? '')
              : l10n.aboutLogFolderPath(dir?.path ?? l10n.aboutUnavailable),
        ),
      ),
    );
  }

  Future<void> _handleExportLogs() async {
    final l10n = AppLocalizations.of(context);
    final exported = await AppDiagnosticLog.instance.exportDiagnosticSnapshot(
      appVersion: kFiraAppVersion,
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          exported != null
              ? l10n.aboutExportedDiagnostics(exported)
              : l10n.aboutExportDiagnosticsFailed,
        ),
      ),
    );
  }

  Future<void> _openLink(String url) async {
    final launcher = widget.openUrl ?? openExternalUrl;
    final launched = await launcher(url);
    if (!launched) {
      try {
        await Clipboard.setData(ClipboardData(text: url));
      } catch (_) {}
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(l10n.aboutLinkCopiedFallback)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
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
            title: l10n.aboutBrandTitle,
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
                SettingsSubLabel(l10n.aboutSectionSoftwareUpdates),
                SettingsGroupContainer(
                  children: [
                    SettingsInteractiveRow(
                      key: const Key('about_check_update_row'),
                      icon: Icons.system_update_alt_rounded,
                      title: l10n.updaterCheck,
                      subtitle: _updateSubtitle(l10n),
                      badge: AnimatedSwitcher(
                        duration: disableAnim
                            ? Duration.zero
                            : FiraDurations.fast,
                        child: _buildUpdateStatusPill(l10n),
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
                SettingsSubLabel(l10n.aboutSectionDiagnostics),
                SettingsGroupContainer(
                  children: [
                    SettingsInteractiveRow(
                      key: const Key('about_view_logs_row'),
                      icon: Icons.terminal_rounded,
                      title: l10n.aboutViewLogsTitle,
                      subtitle: core.proxyPort != null
                          ? l10n.aboutViewLogsSubtitleProxy(core.proxyPort!)
                          : l10n.aboutViewLogsSubtitleDefault,
                      badge: core.proxyPort != null
                          ? FiraMetaTag(label: 'PROXY :${core.proxyPort}')
                          : null,
                      onTap: () => showAboutDiagnosticsModal(
                        context,
                        proxyPort: core.proxyPort,
                      ),
                    ),
                    SettingsInteractiveRow(
                      key: const Key('settings_open_logs_btn'),
                      icon: Icons.folder_open_rounded,
                      title: l10n.aboutOpenLogsTitle,
                      subtitle: l10n.aboutOpenLogsSubtitle,
                      onTap: _handleOpenLogFolder,
                    ),
                    SettingsInteractiveRow(
                      key: const Key('settings_export_logs_btn'),
                      icon: Icons.bug_report_outlined,
                      title: l10n.aboutExportLogsTitle,
                      subtitle: l10n.aboutExportLogsSubtitle,
                      onTap: _handleExportLogs,
                    ),
                    SettingsInteractiveRow(
                      key: const Key('about_report_problem_row'),
                      icon: Icons.archive_outlined,
                      title: FiraLocaleText.of(
                        context,
                        en: 'Report a Problem (Redacted ZIP)',
                        zhHans: '报告问题（脱敏诊断包 / Issue）',
                        zhHant: '回報問題（去識別化診斷包 / Issue）',
                        ja: '問題を報告（匿名化 ZIP / Issue）',
                      ),
                      subtitle: FiraLocaleText.of(
                        context,
                        en: 'Build a redacted PKZIP bundle or prefilled GitHub issue.',
                        zhHans: '生成已脱敏的 PKZIP 诊断包或预填 GitHub Issue。',
                        zhHant: '產生已去識別化的 PKZIP 診斷包或預填 GitHub Issue。',
                        ja: '匿名化 PKZIP パックまたは入力済み GitHub Issue を作成します。',
                      ),
                      onTap: () => showReportProblemSheet(
                        context,
                        proxyPort: core.proxyPort,
                        openUrl: widget.openUrl,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.lg),

                // 4. Brand Showcase & Legal
                SettingsSubLabel(l10n.aboutSectionBrandLegal),
                SettingsGroupContainer(
                  children: [
                    SettingsInteractiveRow(
                      key: const Key('about_brand_gallery_toggle'),
                      icon: Icons.auto_awesome_rounded,
                      title: l10n.aboutBrandGalleryTitle,
                      subtitle: l10n.aboutBrandGallerySubtitle,
                      badge: FiraMetaTag(label: l10n.aboutBrandGalleryBadge),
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
                      title: l10n.aboutLicensesTitle,
                      subtitle: l10n.aboutLicensesSubtitle,
                      onTap: () => showAboutLicensesModal(context),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.lg),

                // 5. Project Links
                SettingsSubLabel(l10n.aboutSectionProjectLinks),
                SettingsGroupContainer(
                  children: [
                    SettingsInteractiveRow(
                      key: const Key('about_follow_author_x_row'),
                      icon: Icons.person_outline_rounded,
                      title: l10n.aboutFollowAuthorXTitle,
                      subtitle: '$_kFiraAuthorHandle · $_kFiraAuthorXUrl',
                      trailing: Icon(
                        Icons.open_in_new_rounded,
                        size: 18,
                        color: colors.onSurfaceVariant,
                      ),
                      onTap: () => _openLink(_kFiraAuthorXUrl),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.sm),
                Wrap(
                  key: const Key('about_links_row'),
                  spacing: FiraSpacing.sm,
                  runSpacing: FiraSpacing.sm,
                  children: [
                    _AboutLinkChip(
                      icon: Icons.language_rounded,
                      label: l10n.aboutLinkWebsite,
                      onTap: () => _openLink(_kFiraWebsiteUrl),
                    ),
                    _AboutLinkChip(
                      icon: Icons.code_rounded,
                      label: l10n.aboutLinkGithubRepo,
                      onTap: () => _openLink(_kFiraRepoUrl),
                    ),
                    _AboutLinkChip(
                      icon: Icons.new_releases_outlined,
                      label: l10n.aboutLinkReleaseNotes,
                      onTap: () => _openLink(kFiraReleasesPageUrl),
                    ),
                    _AboutLinkChip(
                      icon: Icons.feedback_outlined,
                      label: l10n.aboutLinkReportIssue,
                      onTap: () => _openLink(_kFiraIssuesUrl),
                    ),
                  ],
                ),
                const SizedBox(height: FiraSpacing.lg),

                // 6. Clean Footer Legal Caption
                Divider(height: 1, color: colors.hairlineBorder),
                const SizedBox(height: FiraSpacing.md),
                Text(
                  l10n.aboutFooterCaption(kFiraAppVersion),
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

  String _updateSubtitle(AppLocalizations l10n) {
    if (_checkingUpdate) return l10n.updaterChecking;
    return switch (_updateResult) {
      AppUpdateUpToDate(:final currentVersion) =>
        '${l10n.updaterUpToDate} (v$currentVersion)',
      AppUpdateAvailable(:final info) =>
        '${l10n.updaterAvailable}: v${info.version}',
      AppUpdateError(:final message) => message,
      null => l10n.aboutUpdateInstalledHint(kFiraAppVersion),
    };
  }

  Widget _buildUpdateStatusPill(AppLocalizations l10n) {
    if (_checkingUpdate) {
      return FiraMetaTag(
        key: const ValueKey('status_checking'),
        label: l10n.aboutUpdatePillChecking,
      );
    }
    return switch (_updateResult) {
      AppUpdateUpToDate() => FiraMetaTag(
        key: const ValueKey('status_uptodate'),
        label: l10n.aboutUpdatePillUpToDate,
        tone: FiraMetaTagTone.success,
      ),
      AppUpdateAvailable(:final info) => FiraMetaTag(
        key: ValueKey('status_avail_${info.version}'),
        label: 'v${info.version}',
        tone: FiraMetaTagTone.accent,
      ),
      AppUpdateError() => FiraMetaTag(
        key: const ValueKey('status_error'),
        label: l10n.aboutUpdatePillRetry,
        tone: FiraMetaTagTone.danger,
      ),
      null => const FiraMetaTag(
        key: ValueKey('status_idle'),
        label: 'v$kFiraAppVersion',
      ),
    };
  }
}

/// Responsive Cinema Brand Hero header with calm obsidian framing.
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

    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceElevated,
        border: Border(
          bottom: BorderSide(color: colors.hairlineBorder, width: 0.75),
        ),
      ),
      padding: const EdgeInsets.all(FiraSpacing.lg),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 420;
          final badge = _BrandMarkFrame(size: isCompact ? 62 : 70);
          final pills = Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs + 2,
            alignment: isCompact ? WrapAlignment.center : WrapAlignment.start,
            children: const [
              FiraMetaTag(label: 'v$kFiraAppVersion'),
              FiraMetaTag(label: 'MPL-2.0'),
              FiraMetaTag(label: 'LGPL LIBMPV'),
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

/// Calm flat obsidian frame for the brand mark (zero neon glow/shadow).
class _BrandMarkFrame extends StatelessWidget {
  const _BrandMarkFrame({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.card),
        border: Border.all(
          color: colors.hairlineBorder,
          width: 1,
        ),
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
        borderRadius: BorderRadius.circular(FiraRadius.control),
        child: AnimatedContainer(
          duration: disableAnim ? Duration.zero : FiraDurations.fast,
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(
            horizontal: FiraSpacing.md,
            vertical: FiraSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: _hovered
                ? colors.surfaceVariant
                : colors.surfaceVariant.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(FiraRadius.control),
            border: Border.all(
              color: _hovered
                  ? colors.onSurfaceVariant.withValues(alpha: 0.35)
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
                color: _hovered ? colors.onSurface : colors.onSurfaceVariant,
              ),
              const SizedBox(width: FiraSpacing.xs + 2),
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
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
