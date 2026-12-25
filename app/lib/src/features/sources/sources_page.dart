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
import '../library/library_state.dart';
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
  final Set<int> _deletingIds = {};
  final Set<int> _deletedIds = {};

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
    if (_deletingIds.contains(sourceId) || _deletedIds.contains(sourceId)) {
      return;
    }
    final l10n = AppLocalizations.of(context);
    setState(() => _scanningIds.add(sourceId));
    try {
      final (added, updated) = await ref.read(firaCoreProvider).scanSource(sourceId);
      if (_deletedIds.contains(sourceId)) return;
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
      if (mounted &&
          !_deletedIds.contains(sourceId) &&
          (added > 0 || updated > 0) &&
          ref.read(autoEnrichAfterScanProvider)) {
        await _runAutoEnrich();
      }
    } catch (e) {
      if (_deletedIds.contains(sourceId)) return;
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
        if (_deletingIds.contains(src.id) || _deletedIds.contains(src.id)) {
          continue;
        }
        setState(() => _scanningIds.add(src.id));
        try {
          final (added, updated) = await core.scanSource(src.id);
          if (_deletedIds.contains(src.id)) continue;
          totalAdded += added;
          totalUpdated += updated;
        } catch (e) {
          if (_deletedIds.contains(src.id)) continue;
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
    if (_deletingIds.contains(src.id)) return;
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
    setState(() {
      _deletingIds.add(src.id);
      _deletedIds.add(src.id);
      _scanningIds.remove(src.id);
    });
    try {
      await ref.read(firaCoreProvider).deleteSource(src.id);
      unawaited(
        AppDiagnosticLog.instance.info(
          'Sources',
          'Deleted source #${src.id} (${src.name})',
        ),
      );
      if (mounted) {
        invalidateAllLibraryProviders(ref);
      }
    } catch (e) {
      _deletedIds.remove(src.id);
      unawaited(
        AppDiagnosticLog.instance.error('Sources', 'Delete #${src.id} failed', e),
      );
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text('$e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _deletingIds.remove(src.id));
      }
    }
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

  Widget _buildHeader(BuildContext context, AppLocalizations l10n) => FiraPageHeader(
    title: l10n.sourcesTitle,
    actions: [
      if (_autoEnriching)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: FiraSpacing.xs),
            Text(l10n.sourcesAutoEnrichingLabel, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.firaColors.onSurfaceVariant)),
          ],
        ),
    ],
  );

  Widget _buildCoreUnavailableBanner(BuildContext context, AppLocalizations l10n, String err) {
    final colors = context.firaColors;
    return FiraSurfaceCard(
      key: const Key('sources_core_unavailable_banner'),
      margin: const EdgeInsets.only(bottom: FiraSpacing.md),
      isError: true,
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, color: colors.danger, size: 20),
          const SizedBox(width: FiraSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.sourcesCoreUnavailableTitle, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: colors.danger, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(err, maxLines: 3, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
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
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
    );
    final quietBtn = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: colors.onSurfaceVariant,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    );
    return FiraSurfaceCard(
      key: const Key('sources_add_panel'),
      padding: const EdgeInsets.all(FiraSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.actionAddSource,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              PopupMenuButton<String>(
                key: const Key('sources_add_menu_btn'),
                tooltip: l10n.actionAddSource,
                padding: EdgeInsets.zero,
                icon: Icon(Icons.more_horiz_rounded, size: 18, color: colors.onSurfaceVariant),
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
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.sm,
            children: [
              FilledButton.icon(
                key: const Key('sources_add_server_btn'),
                style: compactBtn,
                onPressed: () => _openServerDialog(),
                icon: const Icon(Icons.video_library_outlined, size: 16),
                label: Text(l10n.sourcesMediaServer),
              ),
              OutlinedButton.icon(
                style: compactBtn,
                onPressed: () => _openNetworkDialog(),
                icon: const Icon(Icons.dns_outlined, size: 16),
                label: Text(l10n.sourcesNetworkShare),
              ),
              OutlinedButton.icon(
                style: compactBtn,
                onPressed: _addLocalFolder,
                icon: const Icon(Icons.folder_open_rounded, size: 16),
                label: Text(l10n.sourcesLocalFolder),
              ),
              OutlinedButton.icon(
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
          const SizedBox(height: FiraSpacing.xs + 2),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              TextButton.icon(
                key: const Key('sources_open_url_btn'),
                style: quietBtn,
                onPressed: () => showOpenUrlPlaybackDialog(context),
                icon: const Icon(Icons.link_rounded, size: 15),
                label: Text(l10n.sourcesOpenUrlBtn),
              ),
              TextButton.icon(
                key: const Key('sources_open_bluray_btn'),
                style: quietBtn,
                onPressed: _openBlurayFolder,
                icon: const Icon(Icons.album_outlined, size: 15),
                label: Text(l10n.sourcesOpenDiscBtn),
              ),
              TextButton.icon(
                key: const Key('sources_dlna_browse_btn'),
                style: quietBtn,
                onPressed: () => showDlnaBrowserDialog(context),
                icon: const Icon(Icons.connected_tv_rounded, size: 15),
                label: Text(l10n.sourcesBrowseDlnaBtn),
              ),
              TextButton.icon(
                style: quietBtn,
                onPressed: _discovering ? null : _discoverLan,
                icon: const Icon(Icons.radar_rounded, size: 15),
                label: Text(l10n.actionDiscoverLan),
              ),
              if (sources.isNotEmpty)
                TextButton.icon(
                  key: const Key('sources_scan_all_btn'),
                  style: quietBtn,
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
      child: FiraSurfaceCard(
        padding: const EdgeInsets.all(FiraSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FiraSectionHeader(
              title: l10n.sourcesDiscoveredLanTitle,
              count: _discovered.length,
            ),
            const SizedBox(height: FiraSpacing.sm),
            for (var i = 0; i < _discovered.length; i++) ...[
              if (i > 0) Divider(height: 1, color: colors.hairlineBorder),
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.storage_rounded, size: 20, color: colors.onSurfaceVariant),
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
      deleting: _deletingIds.contains(src.id),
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
              child: FiraSectionHeader(
                title: l10n.sourcesSavedSourcesHeading,
                count: sourcesList.length,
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

class _SourceItemCard extends StatelessWidget {
  const _SourceItemCard({
    required this.src,
    required this.l10n,
    required this.scanning,
    this.deleting = false,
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
  final bool deleting;
  final VoidCallback? onBrowseDirect;
  final VoidCallback onBrowse;
  final VoidCallback onSpeedTest;
  final ValueChanged<String> onChangeScanMode;
  final VoidCallback onEdit;
  final VoidCallback onScan;
  final Future<void> Function() onDelete;

  static String _formatLastScanned(int? rawTs, AppLocalizations l10n) {
    if (rawTs == null || rawTs <= 0) return l10n.sourcesNeverScanned;
    final dt = DateTime.fromMillisecondsSinceEpoch(
      rawTs < 100000000000 ? rawTs * 1000 : rawTs,
    );
    String two(int n) => n.toString().padLeft(2, '0');
    return l10n.sourcesLastScanned(
      '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}',
    );
  }

  Widget _actionIcon({
    Key? key,
    required String tooltip,
    required VoidCallback? onPressed,
    required Widget icon,
  }) => IconButton(
    key: key,
    tooltip: tooltip,
    padding: const EdgeInsets.all(5),
    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
    onPressed: onPressed,
    icon: icon,
  );

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final isServer = isMediaServerKind(src.kind);
    final isDirect = src.scanMode == 'direct';
    final hasError =
        src.lastScanError != null && src.lastScanError!.trim().isNotEmpty;
    final rootDisplay = src.rootPath.length > 24
        ? '/…${src.rootPath.substring(src.rootPath.length - 20)}'
        : '/${src.rootPath}';
    final (protoLabel, protoIcon, protoColor) = resolveFiraProtocolVisual(
      src.kind,
      colors,
      isDark,
    );
    final badgeTint = hasError ? colors.danger : protoColor;
    final scanModes = isServer
        ? const ['direct', 'all', 'selected', 'on_demand']
        : const ['all', 'selected', 'on_demand'];
    final (statusLabel, statusTone, statusIcon) = scanning
        ? (l10n.sourcesScanningBadge, FiraMetaTagTone.accent, Icons.sync_rounded)
        : hasError
        ? (isZh ? '扫描异常' : 'Error', FiraMetaTagTone.danger, Icons.error_outline_rounded)
        : isDirect
        ? (isZh ? '直连就绪' : 'Direct', FiraMetaTagTone.success, Icons.bolt_rounded)
        : (src.lastScannedAt != null && src.lastScannedAt! > 0)
        ? (isZh ? '已就绪' : 'Ready', FiraMetaTagTone.success, Icons.check_circle_outline_rounded)
        : (isZh ? '待扫描' : 'Pending', FiraMetaTagTone.neutral, Icons.schedule_rounded);
    final endpointCount = src.addresses.length > 1
        ? (isZh ? '${src.addresses.length} 线路' : '${src.addresses.length} endpoints')
        : null;

    return FiraSurfaceCard(
      margin: const EdgeInsets.only(bottom: FiraSpacing.md),
      padding: const EdgeInsets.all(FiraSpacing.md),
      isError: hasError,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: badgeTint.withValues(alpha: isDark ? 0.14 : 0.10),
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                  border: Border.all(
                    color: badgeTint.withValues(alpha: isDark ? 0.30 : 0.25),
                    width: 0.75,
                  ),
                ),
                child: Icon(protoIcon, size: 18, color: badgeTint),
              ),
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
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        FiraProtocolBadge(
                          key: Key('source_protocol_badge_${src.id}'),
                          label: protoLabel,
                          color: protoColor,
                        ),
                        FiraMetaTag(
                          key: Key('source_status_pill_${src.id}'),
                          label: statusLabel,
                          icon: statusIcon,
                          tone: statusTone,
                        ),
                        PopupMenuButton<String>(
                          key: Key('source_scan_mode_${src.id}'),
                          tooltip: l10n.sourcesChangeScanModeTooltip,
                          onSelected: onChangeScanMode,
                          itemBuilder: (_) => [
                            for (final mode in scanModes)
                              PopupMenuItem<String>(
                                value: mode,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(src.scanMode == mode ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, size: 16, color: src.scanMode == mode ? colors.accent : colors.onSurfaceVariant),
                                    const SizedBox(width: 8),
                                    Text(sourceScanModeLabel(mode, l10n)),
                                  ],
                                ),
                              ),
                          ],
                          child: FiraMetaTag(label: sourceScanModeLabel(src.scanMode, l10n), icon: isDirect ? Icons.bolt_rounded : null),
                        ),
                        if (src.rootPath.isNotEmpty) FiraMetaTag(label: rootDisplay),
                        if (endpointCount != null) FiraMetaTag(label: endpointCount),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      src.addresses.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isDirect
                          ? l10n.sourcesDirectModeHint
                          : _formatLastScanned(src.lastScannedAt, l10n),
                      key: Key('source_last_scanned_${src.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                    if (hasError)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          l10n.sourcesLastScanError(src.lastScanError!.trim()),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colors.danger),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Divider(height: 1, color: colors.hairlineBorder),
          const SizedBox(height: FiraSpacing.xs),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (onBrowseDirect != null)
                  FilledButton.tonalIcon(
                    key: Key('source_browse_direct_${src.id}'),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    ),
                    onPressed: deleting ? null : onBrowseDirect,
                    icon: const Icon(Icons.bolt_rounded, size: 15),
                    label: Text(l10n.sourcesBrowseDirectBtn),
                  )
                else
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    ),
                    onPressed: deleting ? null : onBrowse,
                    icon: const Icon(Icons.folder_open_outlined, size: 15),
                    label: Text(l10n.sourcesActionBrowsePlay),
                  ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (supportsSourceSpeedTest(src.kind))
                      _actionIcon(
                        key: Key('source_speed_test_${src.id}'),
                        tooltip: l10n.sourcesSpeedTest,
                        onPressed: deleting ? null : onSpeedTest,
                        icon: const Icon(Icons.speed_rounded, size: 18),
                      ),
                    if (src.kind != 'local')
                      _actionIcon(
                        tooltip: l10n.sourcesActionEdit,
                        onPressed: deleting ? null : onEdit,
                        icon: const Icon(Icons.edit_outlined, size: 18),
                      ),
                    _actionIcon(
                      tooltip: l10n.actionScan,
                      onPressed: (scanning || deleting) ? null : onScan,
                      icon: scanning
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded, size: 18),
                    ),
                    _actionIcon(
                      key: Key('source_delete_${src.id}'),
                      tooltip: l10n.sourcesActionDelete,
                      onPressed: deleting ? null : () => unawaited(onDelete()),
                      icon: deleting
                          ? SizedBox(key: Key('source_deleting_indicator_${src.id}'), width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: colors.danger))
                          : Icon(Icons.delete_outline_rounded, size: 18, color: colors.danger),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
