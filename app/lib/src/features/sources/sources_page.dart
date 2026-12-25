// 媒体源管理页：本地文件夹、SMB / WebDAV / NFS / SFTP、Jellyfin / Emby / Plex 直连与扫库管理。
// 2026 Liquid Glass + 平板/折叠屏 FiraTwoPane 自适应双栏与 1–2 列响应式卡片网格。

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import '../settings/settings_card_primitives.dart';
import 'bluray_folder_opener.dart';
import 'direct_server_browser_page.dart';
import 'dlna_browser_dialog.dart';
import 'local_media_scanner.dart';
import 'network_failover_card.dart';
import 'network_source_dialog.dart';
import 'open_url_dialog.dart';
import 'remote_folder_picker.dart';
import 'server_source_dialog.dart';
import 'source_speed_test_dialog.dart';

class SourcesPage extends ConsumerStatefulWidget {
  const SourcesPage({super.key});

  @override
  ConsumerState<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends ConsumerState<SourcesPage> {
  bool _discovering = false;
  bool _autoEnriching = false;
  bool _scanningAll = false;
  List<FiraDiscoveredService> _discovered = const [];
  final Set<int> _scanningIds = {};

  Future<void> _addLocalFolder() async {
    final l10n = AppLocalizations.of(context);
    // LocalVfs 需要真实文件系统目录路径，暂保留 getDirectoryPath（与 moonmusic 一致）。
    // ignore: deprecated_member_use
    final folder = await FilePicker.getDirectoryPath();
    if (folder == null || folder.trim().isEmpty) return;
    final name =
        folder.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).lastOrNull ??
        'Local Folder';
    try {
      final id = await ref
          .read(firaCoreProvider)
          .addSource(kind: 'local', name: name, address: folder);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (id != null && mounted) await _scanSource(id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.sourcesAddFolderFailed('$e'))),
        );
      }
    }
  }

  Future<void> _openBlurayFolder() => showOpticalDiscPickerAndOpen(context);

  Future<void> _discoverLan() async {
    setState(() => _discovering = true);
    try {
      final found = await ref.read(firaCoreProvider).discoverLan();
      if (!mounted) return;
      setState(() => _discovered = found);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _discovering = false);
    }
  }

  Future<void> _scanSource(int sourceId) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _scanningIds.add(sourceId));
    try {
      final (added, updated) = await ref.read(firaCoreProvider).scanSource(sourceId);
      unawaited(
        AppDiagnosticLog.instance.info(
          'Sources',
          'Scanned source #$sourceId (+$added / ~$updated)',
        ),
      );
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        final msg = (added == 0 && updated == 0)
            ? l10n.sourcesScanNoNewVideos
            : l10n.sourcesScanSummary(added, updated);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
      if (mounted && (added > 0 || updated > 0) && ref.read(autoEnrichAfterScanProvider)) {
        await _runAutoEnrich();
      }
    } catch (e) {
      unawaited(AppDiagnosticLog.instance.error('Sources', 'Scan #$sourceId failed', e));
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.sourcesScanFailed('$e'))),
        );
      }
    } finally {
      if (mounted) setState(() => _scanningIds.remove(sourceId));
    }
  }

  Future<void> _runAutoEnrich() async {
    if (_autoEnriching) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _autoEnriching = true);
    try {
      final stats = await ref.read(firaCoreProvider).enrichLibrary();
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted && stats.processed > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.sourcesAutoEnrichSummary(stats.autoApplied, stats.pendingReview)),
          ),
        );
      }
    } catch (_) {
    } finally {
      if (mounted) setState(() => _autoEnriching = false);
    }
  }

  Future<void> _openNetworkDialog({FiraDiscoveredService? prefill, FiraSource? existing}) async {
    var shouldScan = true;
    final savedId = await showNetworkSourceDialog(
      context,
      prefill: prefill,
      existing: existing,
      onScanImmediatelyChanged: (v) => shouldScan = v,
    );
    if (savedId == null || !mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    if (shouldScan) await _scanSource(savedId);
  }

  Future<void> _scanAllSources(List<FiraSource> sources) async {
    if (_scanningAll || sources.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _scanningAll = true);
    var totalAdded = 0;
    var totalUpdated = 0;
    var failed = 0;
    try {
      final core = ref.read(firaCoreProvider);
      for (final src in sources.where((s) => s.enabled && s.scanMode != 'direct')) {
        if (!mounted) break;
        setState(() => _scanningIds.add(src.id));
        try {
          final (added, updated) = await core.scanSource(src.id);
          totalAdded += added;
          totalUpdated += updated;
        } catch (e) {
          failed++;
          unawaited(AppDiagnosticLog.instance.error('Sources', 'Batch scan #${src.id} failed', e));
        } finally {
          if (mounted) setState(() => _scanningIds.remove(src.id));
        }
      }
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        final msg = failed > 0
            ? l10n.sourcesScanAllWithErrors(totalAdded, totalUpdated, failed)
            : l10n.sourcesScanAllSummary(totalAdded, totalUpdated);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
      }
      if (mounted && (totalAdded > 0 || totalUpdated > 0) && ref.read(autoEnrichAfterScanProvider)) {
        await _runAutoEnrich();
      }
    } finally {
      if (mounted) setState(() => _scanningAll = false);
    }
  }

  Future<void> _confirmAndDeleteSource(FiraSource src) async {
    final colors = context.firaColors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final l10n = AppLocalizations.of(ctx);
        return AlertDialog(
          key: const Key('sources_delete_confirm_dialog'),
          title: Text(l10n.sourcesDeleteDialogTitle),
          content: Text(l10n.sourcesDeleteDialogBody(src.name)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(l10n.serverCancel),
            ),
            FilledButton(
              key: const Key('sources_delete_confirm_btn'),
              style: FilledButton.styleFrom(backgroundColor: colors.danger),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(l10n.sourcesDeleteConfirmBtn),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    await ref.read(firaCoreProvider).deleteSource(src.id);
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  Future<void> _openServerDialog({FiraSource? existing}) async {
    var directMode = existing?.scanMode == 'direct';
    final savedId = await showServerSourceDialog(
      context,
      existing: existing,
      onDirectModeChanged: (v) => directMode = v,
    );
    if (savedId == null || !mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    if (!directMode) await _scanSource(savedId);
  }

  void _openDirectBrowser(FiraSource src) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => DirectServerBrowserPage(source: src)),
    );
  }

  Future<void> _changeScanMode(FiraSource src, String mode) async {
    if (src.scanMode == mode) return;
    try {
      await ref.read(firaCoreProvider).setSourceScanMode(src.id, mode);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final label = sourceScanModeLabel(mode, l10n);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(l10n.sourcesScanModeChanged(src.name, label))),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Widget _buildHeader(BuildContext context, AppLocalizations l10n) {
    final colors = context.firaColors;
    return Wrap(
      spacing: FiraSpacing.sm,
      runSpacing: FiraSpacing.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          l10n.sourcesTitle,
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (_autoEnriching)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: FiraSpacing.xs),
              Text(
                l10n.sourcesAutoEnrichingLabel,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.flameGold),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildCoreUnavailableBanner(BuildContext context, AppLocalizations l10n, String err) {
    final colors = context.firaColors;
    return SettingsCardSurface(
      key: const Key('sources_core_unavailable_banner'),
      margin: const EdgeInsets.only(bottom: FiraSpacing.md),
      borderColor: colors.danger.withValues(alpha: 0.45),
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsIconBadge(icon: Icons.error_outline_rounded, tint: colors.danger, size: 34, iconSize: 18),
          const SizedBox(width: FiraSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.sourcesCoreUnavailableTitle,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: colors.danger,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  err,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAddSourcePanel(BuildContext context, AppLocalizations l10n, List<FiraSource> sources) {
    final colors = context.firaColors;
    final compactBtn = ButtonStyle(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
    );
    return FiraGlassSurface(
      key: const Key('sources_add_panel'),
      tier: FiraGlassTier.panel,
      borderRadius: BorderRadius.circular(FiraRadius.lg),
      padding: const EdgeInsets.all(FiraSpacing.sm + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SettingsIconBadge(icon: Icons.add_circle_outline_rounded, tint: colors.accent, size: 28, iconSize: 15),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(
                child: Text(
                  l10n.actionAddSource,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              PopupMenuButton<String>(
                key: const Key('sources_add_menu_btn'),
                tooltip: l10n.actionAddSource,
                onSelected: (choice) {
                  switch (choice) {
                    case 'server':
                      unawaited(_openServerDialog());
                    case 'network':
                      unawaited(_openNetworkDialog());
                    case 'local':
                      unawaited(_addLocalFolder());
                    case 'url':
                      unawaited(showOpenUrlPlaybackDialog(context));
                    case 'bluray':
                      unawaited(_openBlurayFolder());
                    case 'dlna':
                      unawaited(showDlnaBrowserDialog(context));
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'server', child: Text(l10n.sourcesMediaServer)),
                  PopupMenuItem(value: 'network', child: Text(l10n.sourcesNetworkShare)),
                  PopupMenuItem(value: 'local', child: Text(l10n.sourcesLocalFolder)),
                  PopupMenuItem(value: 'url', child: Text(l10n.sourcesOpenUrlBtn)),
                  PopupMenuItem(value: 'bluray', child: Text(l10n.sourcesOpenDiscBtn)),
                  PopupMenuItem(value: 'dlna', child: Text(l10n.sourcesBrowseDlnaBtn)),
                ],
                child: TechBadge(
                  label: l10n.sourcesQuickMenuBadge,
                  tone: TechBadgeTone.cyan,
                  icon: Icons.expand_more_rounded,
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs + 2,
            children: [
              FilledButton.icon(
                key: const Key('sources_add_server_btn'),
                style: compactBtn,
                onPressed: () => _openServerDialog(),
                icon: const Icon(Icons.video_library_outlined, size: 16),
                label: Text(l10n.sourcesMediaServer),
              ),
              FilledButton.tonalIcon(
                style: compactBtn,
                onPressed: () => _openNetworkDialog(),
                icon: const Icon(Icons.dns_outlined, size: 16),
                label: Text(l10n.sourcesNetworkShare),
              ),
              FilledButton.tonalIcon(
                style: compactBtn,
                onPressed: _addLocalFolder,
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: Text(l10n.sourcesLocalFolder),
              ),
              FilledButton.tonalIcon(
                key: const Key('sources_auto_local_scan_btn'),
                style: compactBtn,
                onPressed: () => showAutoLocalScanDialog(context, ref),
                icon: const Icon(Icons.video_library_outlined, size: 16),
                label: Text(l10n.sourcesAutoScanLocalBtn),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Divider(height: 1, color: colors.hairlineBorder),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs + 2,
            runSpacing: FiraSpacing.xs + 2,
            children: [
              OutlinedButton.icon(
                key: const Key('sources_open_url_btn'),
                style: compactBtn,
                onPressed: () => showOpenUrlPlaybackDialog(context),
                icon: const Icon(Icons.link_rounded, size: 15),
                label: Text(l10n.sourcesOpenUrlBtn),
              ),
              OutlinedButton.icon(
                key: const Key('sources_open_bluray_btn'),
                style: compactBtn,
                onPressed: _openBlurayFolder,
                icon: const Icon(Icons.album_outlined, size: 15),
                label: Text(l10n.sourcesOpenDiscBtn),
              ),
              OutlinedButton.icon(
                key: const Key('sources_dlna_browse_btn'),
                style: compactBtn,
                onPressed: () => showDlnaBrowserDialog(context),
                icon: const Icon(Icons.connected_tv_rounded, size: 15),
                label: Text(l10n.sourcesBrowseDlnaBtn),
              ),
              OutlinedButton.icon(
                style: compactBtn,
                onPressed: _discovering ? null : _discoverLan,
                icon: const Icon(Icons.radar_rounded, size: 15),
                label: Text(l10n.actionDiscoverLan),
              ),
              if (sources.isNotEmpty)
                FilledButton.tonalIcon(
                  key: const Key('sources_scan_all_btn'),
                  style: compactBtn,
                  onPressed: _scanningAll ? null : () => _scanAllSources(sources),
                  icon: _scanningAll
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync_rounded, size: 15),
                  label: Text(l10n.sourcesScanAllBtn),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDiscoveredSection(BuildContext context, AppLocalizations l10n) {
    final colors = context.firaColors;
    if (_discovering) {
      return const Padding(
        padding: EdgeInsets.only(top: FiraSpacing.lg),
        child: Center(child: FiraMascot(pose: FiraMascotPose.flying, size: 88)),
      );
    }
    if (_discovered.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: FiraSpacing.lg),
      child: FiraGlassSurface(
        tier: FiraGlassTier.panel,
        borderRadius: BorderRadius.circular(FiraRadius.lg),
        padding: const EdgeInsets.all(FiraSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsCardHeader(
              icon: Icons.radar_rounded,
              tint: colors.accent,
              title: l10n.sourcesDiscoveredLanTitle,
              trailing: TechBadge(label: '${_discovered.length}', tone: TechBadgeTone.flame),
            ),
            const SizedBox(height: FiraSpacing.sm),
            for (var i = 0; i < _discovered.length; i++) ...[
              if (i > 0) Divider(height: 1, color: colors.hairlineBorder),
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: SettingsIconBadge(icon: Icons.storage_rounded, tint: colors.accent, size: 34, iconSize: 17),
                  title: Text(_discovered[i].name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${_discovered[i].kind.toUpperCase()} · ${_discovered[i].host}:${_discovered[i].port}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: (_discovered[i].kind.toLowerCase().contains('dlna') ||
                          _discovered[i].kind.toLowerCase().contains('upnp'))
                      ? FilledButton.tonal(
                          onPressed: () => showDlnaBrowserDialog(
                            context,
                            initialDescriptionUrl:
                                'http://${_discovered[i].host}:${_discovered[i].port}${_discovered[i].path ?? ''}',
                          ),
                          child: Text(l10n.sourcesBrowseDlnaBtn),
                        )
                      : FilledButton.tonal(
                          onPressed: () => _openNetworkDialog(prefill: _discovered[i]),
                          child: Text(l10n.actionAddSource),
                        ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSourceCard(BuildContext context, FiraSource src, AppLocalizations l10n) {
    return _SourceItemCard(
      src: src,
      l10n: l10n,
      scanning: _scanningIds.contains(src.id),
      onBrowseDirect: isMediaServerKind(src.kind) ? () => _openDirectBrowser(src) : null,
      onBrowse: () => showSavedSourceBrowser(context, source: src),
      onSpeedTest: () => showSourceSpeedTestDialog(context, source: src),
      onChangeScanMode: (mode) => _changeScanMode(src, mode),
      onEdit: () => isMediaServerKind(src.kind)
          ? _openServerDialog(existing: src)
          : _openNetworkDialog(existing: src),
      onScan: () => _scanSource(src.id),
      onDelete: () => _confirmAndDeleteSource(src),
    );
  }

  Widget _buildSavedSourcesContent(
    BuildContext context,
    AppLocalizations l10n,
    AsyncValue<List<FiraSource>> sourcesAsync,
  ) {
    return sourcesAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: FiraSpacing.xl),
        child: Center(child: FiraMascot(pose: FiraMascotPose.flying, size: 96)),
      ),
      error: (e, _) => FiraEmptyState(
        pose: FiraMascotPose.shocked,
        title: l10n.sourcesTitle,
        body: e.toString(),
      ),
      data: (sources) {
        if (sources.isEmpty) {
          return FiraEmptyState(
            pose: FiraMascotPose.happy,
            title: l10n.sourcesEmpty,
            body: l10n.homeEmptyBody,
          );
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
            // Responsive 1–2 column grid targeting maxCrossAxisExtent ~520dp
            // so cards never stretch 1,100px wide on tablets/desktop.
            if (width < 720) {
              return Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [for (final src in sources) _buildSourceCard(context, src, l10n)],
                  ),
                ),
              );
            }
            return Column(
              key: const Key('sources_responsive_grid'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < sources.length; i += 2)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _buildSourceCard(context, sources[i], l10n)),
                      const SizedBox(width: FiraSpacing.md),
                      Expanded(
                        child: i + 1 < sources.length
                            ? _buildSourceCard(context, sources[i + 1], l10n)
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final sourcesAsync = ref.watch(sourcesProvider);
    final sourcesList = sourcesAsync.asData?.value ?? const <FiraSource>[];
    final coreStatus = ref.watch(firaCoreStatusProvider).asData?.value;
    final coreUnavailableErr = (coreStatus != null && !coreStatus.$1)
        ? (coreStatus.$2 ?? 'Native bridge unavailable')
        : null;

    final leftContent = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (coreUnavailableErr != null) _buildCoreUnavailableBanner(context, l10n, coreUnavailableErr),
        _buildHeader(context, l10n),
        const SizedBox(height: FiraSpacing.sm),
        _buildAddSourcePanel(context, l10n, sourcesList),
        _buildDiscoveredSection(context, l10n),
        const SizedBox(height: FiraSpacing.md),
        const NetworkFailoverCard(),
      ],
    );
    final rightContent = _buildSavedSourcesContent(context, l10n, sourcesAsync);

    return FiraTwoPane(
      key: const Key('sources_two_pane'),
      proportion: 0.40,
      minTwoPaneWidth: 840.0,
      paneGap: FiraSpacing.lg,
      forceTwoPaneOnVerticalHinge: true,
      padding: adaptive.shouldUseTwoPane
          ? EdgeInsets.fromLTRB(gutter, FiraSpacing.lg, gutter, 0)
          : EdgeInsets.zero,
      startPane: SingleChildScrollView(
        key: const Key('sources_left_pane'),
        padding: const EdgeInsets.only(bottom: FiraSpacing.xxl),
        child: leftContent,
      ),
      endPane: SingleChildScrollView(
        key: const Key('sources_right_pane'),
        padding: const EdgeInsets.only(bottom: FiraSpacing.xxl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: FiraSpacing.md),
              child: Row(
                children: [
                  Text(
                    l10n.sourcesSavedSourcesHeading,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(width: FiraSpacing.sm),
                  TechBadge(label: '${sourcesList.length}', tone: TechBadgeTone.cyan),
                ],
              ),
            ),
            rightContent,
          ],
        ),
      ),
      compactBuilder: (context, _, _) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.md, gutter, FiraSpacing.xxl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [leftContent, rightContent],
        ),
      ),
    );
  }
}

/// Human-readable label for a source scan mode (`'direct'`, `'all'`, `'selected'`, `'on_demand'`).
String sourceScanModeLabel(String mode, [AppLocalizations? l10n]) =>
    switch (mode) {
      'direct' => l10n?.sourcesScanModeDirect ?? 'Direct Mode',
      'selected' => l10n?.sourcesScanModeSelected ?? 'Selected Folders',
      'on_demand' => l10n?.sourcesScanModeBrowseOnly ?? 'Browse Only',
      _ => l10n?.sourcesScanModeAll ?? 'Scan All',
    };

/// Whether a source kind supports built-in network throughput speed testing.
bool supportsSourceSpeedTest(String kind) => kind != 'local';

class _SourceItemCard extends StatefulWidget {
  const _SourceItemCard({
    required this.src,
    required this.l10n,
    required this.scanning,
    required this.onBrowseDirect,
    required this.onBrowse,
    required this.onSpeedTest,
    required this.onChangeScanMode,
    required this.onEdit,
    required this.onScan,
    required this.onDelete,
  });

  final FiraSource src;
  final AppLocalizations l10n;
  final bool scanning;
  final VoidCallback? onBrowseDirect;
  final VoidCallback onBrowse;
  final VoidCallback onSpeedTest;
  final ValueChanged<String> onChangeScanMode;
  final VoidCallback onEdit;
  final VoidCallback onScan;
  final Future<void> Function() onDelete;

  @override
  State<_SourceItemCard> createState() => _SourceItemCardState();
}

class _SourceItemCardState extends State<_SourceItemCard> {
  bool _hovered = false;

  static String _formatLastScanned(int? rawTs, AppLocalizations l10n) {
    if (rawTs == null || rawTs <= 0) return l10n.sourcesNeverScanned;
    final ms = rawTs < 100000000000 ? rawTs * 1000 : rawTs;
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return l10n.sourcesLastScanned(
      '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final src = widget.src;
    final l10n = widget.l10n;
    final isServer = isMediaServerKind(src.kind);
    final isDirect = src.scanMode == 'direct';
    final hasError = src.lastScanError != null && src.lastScanError!.trim().isNotEmpty;
    final rootDisplay = src.rootPath.length > 24
        ? '/…${src.rootPath.substring(src.rootPath.length - 20)}'
        : '/${src.rootPath}';
    final iconData = src.kind == 'local'
        ? Icons.folder_rounded
        : isServer
        ? Icons.video_library_rounded
        : Icons.cloud_queue_rounded;
    final tint = hasError
        ? colors.danger
        : src.kind == 'local'
        ? colors.flameGold
        : colors.cinemaCyan;
    final scanModes = isServer
        ? const ['direct', 'all', 'selected', 'on_demand']
        : const ['all', 'selected', 'on_demand'];

    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.md),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: FiraGlassSurface(
          tier: FiraGlassTier.panel,
          borderRadius: BorderRadius.circular(FiraRadius.lg),
          tintColor: hasError
              ? colors.danger.withValues(alpha: 0.08)
              : isDirect
              ? colors.cinemaCyan.withValues(alpha: 0.07)
              : (_hovered ? colors.accent.withValues(alpha: 0.05) : null),
          padding: const EdgeInsets.all(FiraSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SettingsIconBadge(icon: iconData, tint: tint, size: 40, iconSize: 20),
                  const SizedBox(width: FiraSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: FiraSpacing.xs + 2,
                          runSpacing: FiraSpacing.xs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              src.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            TechBadge(label: src.kind.toUpperCase(), tone: TechBadgeTone.cyan),
                            PopupMenuButton<String>(
                              key: Key('source_scan_mode_${src.id}'),
                              tooltip: l10n.sourcesChangeScanModeTooltip,
                              onSelected: widget.onChangeScanMode,
                              itemBuilder: (_) => [
                                for (final mode in scanModes)
                                  PopupMenuItem<String>(
                                    value: mode,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          src.scanMode == mode
                                              ? Icons.radio_button_checked_rounded
                                              : Icons.radio_button_off_rounded,
                                          size: 16,
                                          color: mode == 'direct' ? colors.cinemaCyan : null,
                                        ),
                                        const SizedBox(width: 8),
                                        Text(sourceScanModeLabel(mode, l10n)),
                                      ],
                                    ),
                                  ),
                              ],
                              child: isDirect
                                  ? Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: colors.cinemaCyan.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(FiraRadius.xs),
                                        border: Border.all(
                                          color: colors.cinemaCyan.withValues(alpha: 0.42),
                                          width: 0.85,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(Icons.bolt_rounded, size: 12, color: colors.cinemaCyan),
                                          const SizedBox(width: 3),
                                          Text(
                                            sourceScanModeLabel(src.scanMode, l10n),
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              height: 1.15,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.4,
                                              color: colors.cinemaCyan,
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  : TechBadge(
                                      label: sourceScanModeLabel(src.scanMode, l10n),
                                      tone: src.scanMode == 'on_demand'
                                          ? TechBadgeTone.neutral
                                          : src.scanMode == 'selected'
                                          ? TechBadgeTone.gold
                                          : TechBadgeTone.cyan,
                                    ),
                            ),
                            if (src.rootPath.isNotEmpty)
                              TechBadge(label: rootDisplay, tone: TechBadgeTone.gold),
                            if (widget.scanning)
                              TechBadge(label: l10n.sourcesScanningBadge, tone: TechBadgeTone.flame),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          src.addresses.join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isDirect
                              ? l10n.sourcesDirectModeHint
                              : _formatLastScanned(src.lastScannedAt, l10n),
                          key: Key('source_last_scanned_${src.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                        ),
                        if (hasError)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              l10n.sourcesLastScanError(src.lastScanError!.trim()),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.danger),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.sm),
              Divider(height: 1, color: colors.hairlineBorder),
              const SizedBox(height: FiraSpacing.xs + 2),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  spacing: FiraSpacing.xs,
                  runSpacing: FiraSpacing.xs,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (widget.onBrowseDirect != null)
                      FilledButton.tonalIcon(
                        key: Key('source_browse_direct_${src.id}'),
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.cinemaCyan.withValues(alpha: 0.16),
                          foregroundColor: colors.cinemaCyan,
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        ),
                        onPressed: widget.onBrowseDirect,
                        icon: const Icon(Icons.bolt_rounded, size: 16),
                        label: Text(l10n.sourcesBrowseDirectBtn),
                      )
                    else
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        ),
                        onPressed: widget.onBrowse,
                        icon: const Icon(Icons.folder_open_outlined, size: 16),
                        label: Text(l10n.sourcesActionBrowsePlay),
                      ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (supportsSourceSpeedTest(src.kind))
                          IconButton(
                            key: Key('source_speed_test_${src.id}'),
                            tooltip: l10n.sourcesSpeedTest,
                            padding: const EdgeInsets.all(6),
                            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                            onPressed: widget.onSpeedTest,
                            icon: const Icon(Icons.speed_rounded, size: 19),
                          ),
                        if (src.kind != 'local')
                          IconButton(
                            tooltip: l10n.sourcesActionEdit,
                            padding: const EdgeInsets.all(6),
                            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                            onPressed: widget.onEdit,
                            icon: const Icon(Icons.edit_outlined, size: 19),
                          ),
                        IconButton(
                          tooltip: l10n.actionScan,
                          padding: const EdgeInsets.all(6),
                          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                          onPressed: widget.scanning ? null : widget.onScan,
                          icon: widget.scanning
                              ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.refresh_rounded, size: 19),
                        ),
                        IconButton(
                          tooltip: l10n.sourcesActionDelete,
                          padding: const EdgeInsets.all(6),
                          constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                          onPressed: () => unawaited(widget.onDelete()),
                          icon: Icon(Icons.delete_outline_rounded, size: 19, color: colors.danger),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
