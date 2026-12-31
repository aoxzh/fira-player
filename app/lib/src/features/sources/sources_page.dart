// 媒体源管理页：本地文件夹、SMB / WebDAV / NFS / SFTP、Jellyfin / Emby / Plex 直连与扫库管理。
// 严格遵循 design/UI_DESIGN_SPEC.md Section 5.5：
// - 顶栏唯一 FiraPageHeader：+ 添加媒体源（打开分组向导 Sheet）+ 全部扫描（次按钮）+ ••• 溢出菜单；
// - _SourceItemCard 严格遵守 <= 2 徽章（协议 + 状态）、纯文本元信息行、1 主操作 + 扫描图标 + ••• 菜单。

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
import '../../bridge/fira_official_plugins_provider.dart';
import '../../bridge/task_progress_provider.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/adaptive_layout.dart';
import '../../platform/lan_discovery_lock.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/fira_motion.dart';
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
import 'source_diagnostics_panel.dart';
import 'source_item_card.dart';
import 'source_speed_test_dialog.dart';

export 'source_item_card.dart'
    show showSourceScanErrorDialog, sourceScanModeLabel, supportsSourceSpeedTest;

class SourcesPage extends ConsumerStatefulWidget {
  const SourcesPage({super.key});

  @override
  ConsumerState<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends ConsumerState<SourcesPage> {
  bool _discovering = false;
  bool _autoEnriching = false;
  bool _scanningAll = false;
  bool _scanAllCancelled = false;
  List<FiraDiscoveredService> _discovered = const [];
  final Set<int> _scanningIds = {};
  final Set<int> _cancelledScanIds = {};
  final Set<int> _deletingIds = {};
  final Set<int> _deletedIds = {};
  final Map<int, bool> _nsfwSourceFlags = {};

  static bool _isCancelledError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('cancel');
  }

  Future<void> _cancelScan({int? sourceId}) async {
    final l10n = AppLocalizations.of(context);
    if (sourceId == null || _scanningAll) {
      _scanAllCancelled = true;
    }
    if (sourceId != null) {
      _cancelledScanIds.add(sourceId);
    }
    await ref
        .read(firaTaskProgressProvider.notifier)
        .cancelScan(sourceId: sourceId);
    _snack(l10n.sourcesScanCancelledSnack);
  }

  void _snack(String msg) {
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  Future<void> _addLocalFolder() async {
    final l10n = AppLocalizations.of(context);
    // ignore: deprecated_member_use
    final folder = await FilePicker.getDirectoryPath();
    if (folder == null || folder.trim().isEmpty) return;
    final name =
        folder.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).lastOrNull ?? 'Local Folder';
    try {
      final id = await ref
          .read(firaCoreProvider)
          .addSource(kind: 'local', name: name, address: folder);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (id != null && mounted) await _scanSource(id, sourceName: name);
    } catch (e) {
      _snack(l10n.sourcesAddFolderFailed('$e'));
    }
  }

  Future<void> _openBlurayFolder() => showOpticalDiscPickerAndOpen(context);

  Future<void> _discoverLan() async {
    setState(() => _discovering = true);
    try {
      final found = await withLanMulticastLock(
        () => ref.read(firaCoreProvider).discoverLan(),
      );
      if (mounted) setState(() => _discovered = found);
    } catch (_) {
    } finally {
      if (mounted) setState(() => _discovering = false);
    }
  }

  Future<void> _scanSource(int sourceId, {String? sourceName, bool force = false}) async {
    if (_deletingIds.contains(sourceId) || _deletedIds.contains(sourceId)) return;
    _cancelledScanIds.remove(sourceId);
    final l10n = AppLocalizations.of(context);
    final resolvedName = sourceName ??
        ref.read(sourcesProvider).asData?.value.where((s) => s.id == sourceId).map((s) => s.name).firstOrNull ?? '';
    final progress = ref.read(firaTaskProgressProvider.notifier);
    progress.startScan(
      sourceId: sourceId,
      sourceName: resolvedName,
      onCancel: () => _cancelledScanIds.add(sourceId),
      onRetry: () => unawaited(_scanSource(sourceId, sourceName: resolvedName, force: force)),
    );
    setState(() => _scanningIds.add(sourceId));
    try {
      final core = ref.read(firaCoreProvider);
      final (added, updated) = force
          ? await core.rescanSource(sourceId, force: true)
          : await core.scanSource(sourceId);
      if (_deletedIds.contains(sourceId)) { progress.clearScan(); return; }
      if (_cancelledScanIds.remove(sourceId)) {
        progress.finishScan(
          sourceId: sourceId,
          sourceName: resolvedName,
          added: added,
          updated: updated,
          cancelled: true,
        );
        ref.read(libraryRefreshTickProvider.notifier).bump();
        return;
      }
      progress.finishScan(sourceId: sourceId, sourceName: resolvedName, added: added, updated: updated);
      unawaited(AppDiagnosticLog.instance.info('Sources', '${force ? 'Force-rescanned' : 'Scanned'} source #$sourceId (+$added / ~$updated)'));
      if (force && mounted) {
        invalidateAllLibraryProviders(ref);
      } else {
        ref.read(libraryRefreshTickProvider.notifier).bump();
      }
      _snack((added == 0 && updated == 0) ? l10n.sourcesScanNoNewVideos : l10n.sourcesScanSummary(added, updated));
      if (mounted && !_deletedIds.contains(sourceId) && (added > 0 || updated > 0) && ref.read(autoEnrichAfterScanProvider)) {
        await _runAutoEnrich();
      }
    } catch (e) {
      if (_deletedIds.contains(sourceId)) { progress.clearScan(); return; }
      if (_cancelledScanIds.remove(sourceId) || _isCancelledError(e)) {
        progress.finishScan(sourceId: sourceId, sourceName: resolvedName, cancelled: true);
        ref.read(libraryRefreshTickProvider.notifier).bump();
        return;
      }
      progress.finishScan(sourceId: sourceId, sourceName: resolvedName, error: '$e');
      unawaited(AppDiagnosticLog.instance.error('Sources', 'Scan #$sourceId failed', e));
      ref.read(libraryRefreshTickProvider.notifier).bump();
      _snack(l10n.sourcesScanFailed('$e'));
    } finally {
      if (mounted) setState(() => _scanningIds.remove(sourceId));
    }
  }

  Future<void> _runAutoEnrich() async {
    if (_autoEnriching) return;
    final l10n = AppLocalizations.of(context);
    final progress = ref.read(firaTaskProgressProvider.notifier);
    progress.startEnrich(onRetry: () => unawaited(_runAutoEnrich()));
    setState(() => _autoEnriching = true);
    try {
      final stats = await ref.read(firaCoreProvider).enrichLibrary();
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (stats.processed > 0) {
        progress.finishEnrich(done: stats.processed, total: stats.processed, matched: stats.autoApplied, pendingReview: stats.pendingReview, failed: stats.noMatch);
        _snack(l10n.sourcesAutoEnrichSummary(stats.autoApplied, stats.pendingReview));
      } else {
        progress.clearEnrich();
      }
    } catch (e) {
      if (_isCancelledError(e)) {
        progress.finishEnrich(cancelled: true);
      } else {
        progress.finishEnrich(error: '$e');
      }
    } finally {
      if (mounted) setState(() => _autoEnriching = false);
    }
  }

  Future<void> _openNetworkDialog({FiraDiscoveredService? prefill, FiraSource? existing, FiraSource? template}) async {
    var shouldScan = true;
    final savedId = await showNetworkSourceDialog(
      context, prefill: prefill, existing: existing, template: template, onScanImmediatelyChanged: (v) => shouldScan = v,
    );
    if (savedId == null || !mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    if (shouldScan) await _scanSource(savedId, sourceName: existing?.name ?? prefill?.name);
  }

  Future<void> _scanAllSources(List<FiraSource> sources, {bool force = false}) async {
    if (_scanningAll || sources.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    final eligible = sources.where((s) => s.enabled && s.scanMode != 'direct').toList();
    if (eligible.isEmpty) return;
    final progress = ref.read(firaTaskProgressProvider.notifier);
    _scanAllCancelled = false;
    setState(() => _scanningAll = true);
    var totalAdded = 0, totalUpdated = 0, failed = 0, completed = 0;
    try {
      final core = ref.read(firaCoreProvider);
      for (var i = 0; i < eligible.length; i++) {
        if (_scanAllCancelled || !mounted) break;
        final src = eligible[i];
        if (_deletingIds.contains(src.id) || _deletedIds.contains(src.id)) continue;
        _cancelledScanIds.remove(src.id);
        progress.startScan(
          sourceId: src.id,
          sourceName: src.name,
          sourceIndex: i + 1,
          sourceTotal: eligible.length,
          onCancel: () => _scanAllCancelled = true,
          onRetry: () => unawaited(_scanAllSources(sources, force: force)),
        );
        setState(() => _scanningIds.add(src.id));
        try {
          final (added, updated) = force
              ? await core.rescanSource(src.id, force: true)
              : await core.scanSource(src.id);
          if (_deletedIds.contains(src.id)) continue;
          totalAdded += added;
          totalUpdated += updated;
          completed++;
          if (_scanAllCancelled || _cancelledScanIds.remove(src.id)) {
            _scanAllCancelled = true;
            break;
          }
        } catch (e) {
          if (_deletedIds.contains(src.id)) continue;
          if (_scanAllCancelled || _cancelledScanIds.remove(src.id) || _isCancelledError(e)) {
            _scanAllCancelled = true;
            break;
          }
          failed++;
          unawaited(AppDiagnosticLog.instance.error('Sources', 'Batch scan #${src.id} failed', e));
        } finally {
          if (mounted) setState(() => _scanningIds.remove(src.id));
        }
      }
      if (_scanAllCancelled) {
        progress.finishScan(
          done: completed,
          total: eligible.length,
          added: totalAdded,
          updated: totalUpdated,
          cancelled: true,
        );
        ref.read(libraryRefreshTickProvider.notifier).bump();
        return;
      }
      progress.finishScan(
        done: eligible.length, total: eligible.length, added: totalAdded, updated: totalUpdated,
        error: failed > 0 && totalAdded == 0 && totalUpdated == 0 ? '$failed failed' : null,
      );
      if (force && mounted) {
        invalidateAllLibraryProviders(ref);
      } else {
        ref.read(libraryRefreshTickProvider.notifier).bump();
      }
      _snack(failed > 0 ? l10n.sourcesScanAllWithErrors(totalAdded, totalUpdated, failed) : l10n.sourcesScanAllSummary(totalAdded, totalUpdated));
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
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(l10n.serverCancel)),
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
      unawaited(AppDiagnosticLog.instance.info('Sources', 'Deleted source #${src.id} (${src.name})'));
      if (mounted) invalidateAllLibraryProviders(ref);
    } catch (e) {
      _deletedIds.remove(src.id);
      unawaited(AppDiagnosticLog.instance.error('Sources', 'Delete #${src.id} failed', e));
      _snack('$e');
    } finally {
      if (mounted) setState(() => _deletingIds.remove(src.id));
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
    if (!directMode) await _scanSource(savedId, sourceName: existing?.name);
  }

  void _openDirectBrowser(FiraSource src) => Navigator.of(context).push(
    FiraCinemaPageRoute<void>(
      builder: (_) => DirectServerBrowserPage(source: src),
    ),
  );

  Future<void> _changeScanMode(FiraSource src, String mode) async {
    if (src.scanMode == mode) return;
    try {
      await ref.read(firaCoreProvider).setSourceScanMode(src.id, mode);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _snack(l10n.sourcesScanModeChanged(src.name, sourceScanModeLabel(mode, l10n)));
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _showScanModeDialog(FiraSource src) async {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final scanModes = isMediaServerKind(src.kind)
        ? const ['direct', 'all', 'selected', 'on_demand']
        : const ['all', 'selected', 'on_demand'];
    final picked = await showFiraAdaptiveDialog<String>(
      context: context,
      builder: (ctx) => FiraAdaptiveDialog(
        key: Key('source_scan_mode_dialog_${src.id}'),
        title: Text(l10n.sourcesChangeScanModeTooltip),
        content: Material(
          type: MaterialType.transparency,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final mode in scanModes)
                ListTile(
                  key: Key('source_scan_mode_opt_${src.id}_$mode'),
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    src.scanMode == mode ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    color: src.scanMode == mode ? colors.accent : colors.onSurfaceVariant,
                  ),
                  title: Text(sourceScanModeLabel(mode, l10n)),
                  onTap: () => Navigator.of(ctx).pop(mode),
                ),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(l10n.serverCancel))],
      ),
    );
    if (picked != null && mounted) await _changeScanMode(src, picked);
  }

  Future<void> _toggleSourceNsfw(FiraSource src) async {
    final l = Localizations.localeOf(context);
    final core = ref.read(firaCoreProvider);
    var current = _nsfwSourceFlags[src.id];
    if (current == null) {
      try {
        current = await core.getSourceNsfw(src.id);
      } catch (_) {
        current = false;
      }
    }
    final next = !current;
    try {
      await core.setSourceNsfw(src.id, next);
      if (!mounted) return;
      setState(() => _nsfwSourceFlags[src.id] = next);
      invalidateAllLibraryProviders(ref);
      _snack(
        next
            ? sourceLoc4(l, 'Marked "${src.name}" as private NSFW source', '已将“${src.name}”标记为私密 NSFW 媒体源', '已將「${src.name}」標記為私密 NSFW 媒體來源', '「${src.name}」をプライベート NSFW ソースに設定しました')
            : sourceLoc4(l, 'Removed "${src.name}" from private NSFW sources', '已取消“${src.name}”的私密 NSFW 标记', '已取消「${src.name}」的私密 NSFW 標記', '「${src.name}」のプライベート NSFW 設定を解除しました'),
      );
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _showAddSourceSheet() async {
    final l10n = AppLocalizations.of(context);
    final l = Localizations.localeOf(context);
    Widget group(String title, List<Widget> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FiraSectionHeader(title: title),
        const SizedBox(height: FiraSpacing.xs),
        FiraGroupedList(children: rows),
        const SizedBox(height: FiraSpacing.md),
      ],
    );
    final choice = await showFiraAdaptiveSheet<String>(
      context: context,
      title: l10n.actionAddSource,
      maxDialogWidth: 520,
      builder: (ctx) => SingleChildScrollView(
        key: const Key('sources_add_sheet'),
        padding: const EdgeInsets.only(bottom: FiraSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            group(sourceLoc4(l, 'Media Servers', '媒体服务器', '媒體伺服器', 'メディアサーバー'), [
              FiraListRow(
                key: const Key('sources_add_server_btn'),
                icon: Icons.video_library_outlined,
                title: l10n.sourcesMediaServer,
                subtitle: 'Jellyfin · Emby · Plex',
                onTap: () => Navigator.of(ctx).pop('server'),
              ),
            ]),
            group(sourceLoc4(l, 'NAS & Network Protocols', 'NAS 与网络协议', 'NAS 與網路協定', 'NAS・ネットワークプロトコル'), [
              FiraListRow(
                key: const Key('sources_add_network_btn'),
                icon: Icons.dns_outlined,
                title: l10n.sourcesNetworkShare,
                subtitle: 'SMB · WebDAV · NFS · SFTP · OpenList',
                onTap: () => Navigator.of(ctx).pop('network'),
              ),
            ]),
            group(sourceLoc4(l, 'Local Storage', '本地存储', '本機儲存', 'ローカルストレージ'), [
              FiraListRow(
                key: const Key('sources_add_local_btn'),
                icon: Icons.folder_open_rounded,
                title: l10n.sourcesLocalFolder,
                onTap: () => Navigator.of(ctx).pop('local'),
              ),
              FiraListRow(
                key: const Key('sources_auto_local_scan_btn'),
                icon: Icons.auto_awesome_outlined,
                title: l10n.sourcesAutoScanLocalBtn,
                onTap: () => Navigator.of(ctx).pop('auto_local'),
              ),
            ]),
            group(sourceLoc4(l, 'Quick Tools', '快捷工具', '快速工具', 'クイックツール'), [
              FiraListRow(icon: Icons.radar_rounded, title: l10n.actionDiscoverLan, onTap: () => Navigator.of(ctx).pop('discover')),
              FiraListRow(icon: Icons.connected_tv_rounded, title: l10n.sourcesBrowseDlnaBtn, onTap: () => Navigator.of(ctx).pop('dlna')),
              FiraListRow(icon: Icons.link_rounded, title: l10n.sourcesOpenUrlBtn, onTap: () => Navigator.of(ctx).pop('url')),
              FiraListRow(icon: Icons.album_outlined, title: l10n.sourcesOpenDiscBtn, onTap: () => Navigator.of(ctx).pop('bluray')),
            ]),
          ],
        ),
      ),
    );
    if (choice != null && mounted) _dispatchSourceAction(choice);
  }

  Future<void> _showNetworkFailoverSheet() async {
    final l = Localizations.localeOf(context);
    await showFiraAdaptiveSheet<void>(
      context: context,
      title: sourceLoc4(l, 'Network Failover', '内外网自动切换', '內外網自動切換', 'ネットワークフェイルオーバー'),
      maxDialogWidth: 520,
      builder: (_) => const SingleChildScrollView(
        padding: EdgeInsets.only(bottom: FiraSpacing.md),
        child: NetworkFailoverCard(),
      ),
    );
  }

  void _dispatchSourceAction(String choice) {
    switch (choice) {
      case 'server': unawaited(_openServerDialog());
      case 'network': unawaited(_openNetworkDialog());
      case 'local': unawaited(_addLocalFolder());
      case 'auto_local': unawaited(showAutoLocalScanDialog(context, ref));
      case 'discover': unawaited(_discoverLan());
      case 'dlna': unawaited(showDlnaBrowserDialog(context));
      case 'url': unawaited(showOpenUrlPlaybackDialog(context));
      case 'bluray': unawaited(_openBlurayFolder());
      case 'failover': unawaited(_showNetworkFailoverSheet());
      case 'force_rescan_all':
        final list = ref.read(sourcesProvider).asData?.value ?? const <FiraSource>[];
        unawaited(_scanAllSources(list, force: true));
    }
  }

  Widget _buildHeader(BuildContext context, AppLocalizations l10n, List<FiraSource> sources) {
    final colors = context.firaColors;
    final l = Localizations.localeOf(context);
    final width = MediaQuery.sizeOf(context).width;
    final compactScan = width < 640;
    final compactAdd = width < 480;
    final subtitle = _autoEnriching
        ? l10n.sourcesAutoEnrichingLabel
        : sources.isNotEmpty
        ? sourceLoc4(l, '${sources.length} configured ${sources.length == 1 ? 'source' : 'sources'}', '已配置 ${sources.length} 个媒体源', '已設定 ${sources.length} 個媒體來源', '${sources.length} 件のソースを設定済み')
        : null;

    return FiraPageHeader(
      title: l10n.sourcesTitle,
      subtitle: subtitle,
      actions: [
        if (sources.isNotEmpty)
          compactScan
              ? IconButton(
                  key: const Key('sources_scan_all_btn'),
                  tooltip: l10n.sourcesScanAllBtn,
                  onPressed: _scanningAll ? null : () => _scanAllSources(sources),
                  icon: _scanningAll
                      ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync_rounded),
                )
              : OutlinedButton.icon(
                  key: const Key('sources_scan_all_btn'),
                  onPressed: _scanningAll ? null : () => _scanAllSources(sources),
                  icon: _scanningAll
                      ? const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync_rounded, size: 17),
                  label: Text(l10n.sourcesScanAllBtn),
                ),
        if (compactAdd)
          IconButton.filled(
            key: const Key('sources_add_source_btn'),
            tooltip: l10n.actionAddSource,
            onPressed: _showAddSourceSheet,
            icon: const Icon(Icons.add_rounded, size: 20),
          )
        else
          FilledButton.icon(
            key: const Key('sources_add_source_btn'),
            onPressed: _showAddSourceSheet,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(l10n.actionAddSource),
          ),
        PopupMenuButton<String>(
          key: const Key('sources_more_menu_btn'),
          tooltip: l10n.mediaActionMore,
          icon: Icon(Icons.more_horiz_rounded, color: colors.onSurfaceVariant),
          onSelected: _dispatchSourceAction,
          itemBuilder: (_) => [
            buildSourceMenuItem('discover', Icons.radar_rounded, l10n.actionDiscoverLan, key: const Key('sources_menu_discover_lan'), enabled: !_discovering),
            buildSourceMenuItem('dlna', Icons.connected_tv_rounded, l10n.sourcesBrowseDlnaBtn, key: const Key('sources_dlna_browse_btn')),
            buildSourceMenuItem('url', Icons.link_rounded, l10n.sourcesOpenUrlBtn, key: const Key('sources_open_url_btn')),
            buildSourceMenuItem('bluray', Icons.album_outlined, l10n.sourcesOpenDiscBtn, key: const Key('sources_open_bluray_btn')),
            const PopupMenuDivider(),
            if (sources.isNotEmpty)
              buildSourceMenuItem('force_rescan_all', Icons.restart_alt_rounded, sourceLoc4(l, 'Force Rescan All', '强制重新扫描全部', '強制重新掃描全部', 'すべて強制再スキャン'), key: const Key('sources_menu_force_rescan_all'), enabled: !_scanningAll),
            buildSourceMenuItem('failover', Icons.swap_horiz_rounded, sourceLoc4(l, 'Network Failover', '内外网自动切换', '內外網自動切換', 'ネットワークフェイルオーバー'), key: const Key('sources_menu_network_failover')),
          ],
        ),
      ],
    );
  }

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

  Widget _buildDiscoveredSection(BuildContext context, AppLocalizations l10n) {
    final colors = context.firaColors;
    if (_discovering) {
      return const Padding(
        padding: EdgeInsets.only(bottom: FiraSpacing.md),
        child: Center(child: FiraMascot(pose: FiraMascotPose.flying, size: 88)),
      );
    }
    if (_discovered.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.md),
      child: FiraSurfaceCard(
        padding: const EdgeInsets.all(FiraSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FiraSectionHeader(title: l10n.sourcesDiscoveredLanTitle, count: _discovered.length),
            const SizedBox(height: FiraSpacing.sm),
            for (var i = 0; i < _discovered.length; i++) ...[
              if (i > 0) Divider(height: 1, color: colors.hairlineBorder),
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.storage_rounded, size: 20, color: colors.onSurfaceVariant),
                  title: Text(_discovered[i].name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${_discovered[i].kind.toUpperCase()} · ${_discovered[i].host}:${_discovered[i].port}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: (_discovered[i].kind.toLowerCase().contains('dlna') || _discovered[i].kind.toLowerCase().contains('upnp'))
                      ? FilledButton.tonal(
                          onPressed: () => showDlnaBrowserDialog(
                            context,
                            initialDescriptionUrl: 'http://${_discovered[i].host}:${_discovered[i].port}${_discovered[i].path ?? ''}',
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

  Widget _buildSourceCard(BuildContext context, FiraSource src, AppLocalizations l10n, bool showNsfwToggle, FiraTaskProgressState taskProgress) {
    final activeScan = taskProgress.activeScanForSource(src.id);
    return SourceItemCard(
      src: src, l10n: l10n,
      scanning: _scanningIds.contains(src.id) || activeScan != null, scanProgress: activeScan,
      deleting: _deletingIds.contains(src.id), showNsfwToggle: showNsfwToggle, isNsfwMarked: _nsfwSourceFlags[src.id] ?? false,
      onBrowseDirect: isMediaServerKind(src.kind) ? () => _openDirectBrowser(src) : null,
      onBrowse: () => showSavedSourceBrowser(context, source: src),
      onSpeedTest: () => showSourceSpeedTestDialog(context, source: src),
      onPickScanMode: () => _showScanModeDialog(src),
      onToggleNsfw: () => _toggleSourceNsfw(src),
      onEdit: () => isMediaServerKind(src.kind) ? _openServerDialog(existing: src) : _openNetworkDialog(existing: src),
      onAddSiblingFolder: (src.kind != 'local' && !isMediaServerKind(src.kind)) ? () => _openNetworkDialog(template: src) : null,
      onScan: () => _scanSource(src.id, sourceName: src.name),
      onForceScan: () => _scanSource(src.id, sourceName: src.name, force: true),
      onCancelScan: () => unawaited(_cancelScan(sourceId: src.id)),
      onDiagnose: src.kind != 'local'
          ? () => unawaited(showSavedSourceDiagnosticsModal(context, source: src))
          : null,
      onDelete: () => _confirmAndDeleteSource(src),
    );
  }

  Widget _buildSavedSourcesContent(BuildContext context, AppLocalizations l10n, AsyncValue<List<FiraSource>> sourcesAsync, bool showNsfwToggle, FiraTaskProgressState taskProgress) =>
      sourcesAsync.when(
    loading: () => const Padding(
      padding: EdgeInsets.symmetric(vertical: FiraSpacing.xl),
      child: Center(child: FiraMascot(pose: FiraMascotPose.flying, size: 96)),
    ),
    error: (e, _) => FiraEmptyState(pose: FiraMascotPose.shocked, title: l10n.sourcesTitle, body: e.toString()),
    data: (sources) {
      if (sources.isEmpty) {
        return FiraEmptyState(
          pose: FiraMascotPose.happy,
          title: l10n.sourcesEmpty,
          body: l10n.homeEmptyBody,
          primaryAction: FilledButton.icon(
            onPressed: _showAddSourceSheet,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(l10n.actionAddSource),
          ),
          secondaryAction: OutlinedButton.icon(
            key: const Key('sources_empty_auto_scan_btn'),
            onPressed: () => showAutoLocalScanDialog(context, ref),
            icon: const Icon(Icons.auto_awesome_outlined, size: 17),
            label: Text(l10n.sourcesAutoScanLocalBtn),
          ),
        );
      }
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth.isFinite ? constraints.maxWidth : MediaQuery.sizeOf(context).width;
          if (width < 720) {
            return Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [for (final src in sources) _buildSourceCard(context, src, l10n, showNsfwToggle, taskProgress)],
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
                    Expanded(child: _buildSourceCard(context, sources[i], l10n, showNsfwToggle, taskProgress)),
                    const SizedBox(width: FiraSpacing.md),
                    Expanded(
                      child: i + 1 < sources.length
                          ? _buildSourceCard(context, sources[i + 1], l10n, showNsfwToggle, taskProgress)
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

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final adaptive = FiraAdaptiveInfo.of(context);
    final gutter = adaptive.horizontalGutter;
    final sourcesAsync = ref.watch(sourcesProvider);
    final sourcesList = sourcesAsync.asData?.value ?? const <FiraSource>[];
    final taskProgress = ref.watch(firaTaskProgressProvider);
    final coreStatus = ref.watch(firaCoreStatusProvider).asData?.value;
    final coreUnavailableErr = (coreStatus != null && !coreStatus.$1) ? (coreStatus.$2 ?? 'Native bridge unavailable') : null;
    final showNsfwToggle = ref.watch(officialNsfwPluginConfigProvider).enabled;
    final bottomClearance = adaptive.shellBottomClearanceFor(context);
    final rightContent = _buildSavedSourcesContent(context, l10n, sourcesAsync, showNsfwToggle, taskProgress);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, FiraSpacing.lg, gutter, FiraSpacing.md),
          child: _buildHeader(context, l10n, sourcesList),
        ),
        Expanded(
          child: FiraTwoPane(
            key: const Key('sources_two_pane'),
            proportion: 0.34,
            minTwoPaneWidth: 840.0,
            paneGap: FiraSpacing.lg,
            forceTwoPaneOnVerticalHinge: true,
            padding: adaptive.shouldUseTwoPane ? EdgeInsets.fromLTRB(gutter, 0, gutter, 0) : EdgeInsets.zero,
            startPane: SingleChildScrollView(
              key: const Key('sources_left_pane'),
              padding: EdgeInsets.only(bottom: bottomClearance),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (coreUnavailableErr != null) _buildCoreUnavailableBanner(context, l10n, coreUnavailableErr),
                  _buildDiscoveredSection(context, l10n),
                  const NetworkFailoverCard(),
                ],
              ),
            ),
            endPane: SingleChildScrollView(
              key: const Key('sources_right_pane'),
              padding: EdgeInsets.only(bottom: bottomClearance),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: FiraSpacing.md),
                    child: FiraSectionHeader(title: l10n.sourcesSavedSourcesHeading, count: sourcesList.length),
                  ),
                  rightContent,
                ],
              ),
            ),
            compactBuilder: (context, _, _) => SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(gutter, 0, gutter, bottomClearance),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (coreUnavailableErr != null) _buildCoreUnavailableBanner(context, l10n, coreUnavailableErr),
                  _buildDiscoveredSection(context, l10n),
                  rightContent,
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
