// 媒体源管理页：本地文件夹、SMB / WebDAV / NFS / SFTP 添加/编辑、局域网发现、远端浏览与扫库自动免 Key 刮削。

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/app_diagnostic_log.dart';
import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';
import '../settings/settings_card_primitives.dart';
import 'bluray_folder_opener.dart';
import 'dlna_browser_dialog.dart';
import 'local_media_scanner.dart';
import 'network_failover_card.dart';
import 'network_source_dialog.dart';
import 'open_url_dialog.dart';
import 'remote_folder_picker.dart';
import 'server_source_dialog.dart';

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
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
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
      if (id != null && mounted) {
        await _scanSource(id);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(isZh ? '添加目录失败：$e' : 'Failed to add folder: $e')),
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
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() => _scanningIds.add(sourceId));
    try {
      final (added, updated) = await ref
          .read(firaCoreProvider)
          .scanSource(sourceId);
      unawaited(AppDiagnosticLog.instance.info(
        'Sources',
        'Scanned source #$sourceId (+$added / ~$updated)',
      ));
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        final msg = (added == 0 && updated == 0)
            ? (isZh
                  ? '扫描完成：未发现新视频（请检查共享名、子目录或权限）'
                  : 'Scan complete: 0 new videos found (check share, subfolder, or permissions)')
            : (isZh
                  ? '扫描完成：新增 $added，更新 $updated'
                  : 'Scan complete: +$added / ~$updated');
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
      if (mounted &&
          (added > 0 || updated > 0) &&
          ref.read(autoEnrichAfterScanProvider)) {
        await _runAutoEnrich();
      }
    } catch (e) {
      unawaited(AppDiagnosticLog.instance.error('Sources', 'Scan #$sourceId failed', e));
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(isZh ? '扫描失败：$e' : 'Scan failed: $e'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _scanningIds.remove(sourceId));
      }
    }
  }

  Future<void> _runAutoEnrich() async {
    if (_autoEnriching) return;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() => _autoEnriching = true);
    try {
      final stats = await ref.read(firaCoreProvider).enrichLibrary();
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted && stats.processed > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isZh
                  ? '免 Key 自动刮削完成：匹配 ${stats.autoApplied}，待确认 ${stats.pendingReview}'
                  : 'Auto-enriched: ${stats.autoApplied} matched, ${stats.pendingReview} pending',
            ),
          ),
        );
      }
    } catch (_) {
      // 离线环境下静默跳过，不干扰扫库结果
    } finally {
      if (mounted) setState(() => _autoEnriching = false);
    }
  }

  Future<void> _openNetworkDialog({
    FiraDiscoveredService? prefill,
    FiraSource? existing,
  }) async {
    var shouldScan = true;
    final savedId = await showNetworkSourceDialog(
      context,
      prefill: prefill,
      existing: existing,
      onScanImmediatelyChanged: (v) => shouldScan = v,
    );
    if (savedId == null || !mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    if (shouldScan) {
      await _scanSource(savedId);
    }
  }

  Future<void> _scanAllSources(List<FiraSource> sources) async {
    if (_scanningAll || sources.isEmpty) return;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    setState(() => _scanningAll = true);
    var totalAdded = 0;
    var totalUpdated = 0;
    var failed = 0;
    try {
      final core = ref.read(firaCoreProvider);
      for (final src in sources.where((s) => s.enabled)) {
        if (!mounted) break;
        setState(() => _scanningIds.add(src.id));
        try {
          final (added, updated) = await core.scanSource(src.id);
          totalAdded += added;
          totalUpdated += updated;
        } catch (e) {
          failed++;
          unawaited(
            AppDiagnosticLog.instance.error(
              'Sources',
              'Batch scan #${src.id} failed',
              e,
            ),
          );
        } finally {
          if (mounted) setState(() => _scanningIds.remove(src.id));
        }
      }
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        final msg = failed > 0
            ? (isZh
                  ? '全部扫库完成：新增 $totalAdded，更新 $totalUpdated（$failed 个源出错）'
                  : 'Scan all finished: +$totalAdded / ~$totalUpdated ($failed failed)')
            : (isZh
                  ? '全部扫库完成：新增 $totalAdded，更新 $totalUpdated'
                  : 'Scan all finished: +$totalAdded / ~$totalUpdated');
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
      if (mounted &&
          (totalAdded > 0 || totalUpdated > 0) &&
          ref.read(autoEnrichAfterScanProvider)) {
        await _runAutoEnrich();
      }
    } finally {
      if (mounted) setState(() => _scanningAll = false);
    }
  }

  Future<void> _confirmAndDeleteSource(FiraSource src) async {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('sources_delete_confirm_dialog'),
        title: Text(isZh ? '删除媒体源？' : 'Delete Media Source?'),
        content: Text(
          isZh
              ? '确定移除「${src.name}」吗？该媒体源及其已索引的片库条目将被移除（不会删除 NAS 或本地原始文件）。'
              : 'Remove "${src.name}"? This source and its indexed library entries will be removed (original files on disk/NAS are never deleted).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(isZh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            key: const Key('sources_delete_confirm_btn'),
            style: FilledButton.styleFrom(backgroundColor: colors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(isZh ? '删除源' : 'Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(firaCoreProvider).deleteSource(src.id);
    ref.read(libraryRefreshTickProvider.notifier).bump();
  }

  Future<void> _openServerDialog({FiraSource? existing}) async {
    final savedId = await showServerSourceDialog(context, existing: existing);
    if (savedId == null || !mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    await _scanSource(savedId);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;
    final sourcesAsync = ref.watch(sourcesProvider);
    final coreStatus = ref.watch(firaCoreStatusProvider).asData?.value;
    final coreUnavailableErr = (coreStatus != null && !coreStatus.$1)
        ? (coreStatus.$2 ?? 'Native bridge unavailable')
        : null;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.xl,
        gutter,
        FiraSpacing.xxl,
      ),
      children: [
        if (coreUnavailableErr != null)
          SettingsCardSurface(
            key: const Key('sources_core_unavailable_banner'),
            margin: const EdgeInsets.only(bottom: FiraSpacing.md),
            borderColor: colors.danger.withValues(alpha: 0.45),
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SettingsIconBadge(
                  icon: Icons.error_outline_rounded,
                  tint: colors.danger,
                  size: 34,
                  iconSize: 18,
                ),
                const SizedBox(width: FiraSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isZh
                            ? '原生媒体引擎未加载，无法添加或扫描 NAS 源'
                            : 'Native media core unavailable — cannot add or scan NAS sources',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: colors.danger,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        coreUnavailableErr,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l10n.sourcesTitle,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (_autoEnriching)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: FiraSpacing.xs),
                      Text(
                        isZh ? '正在免 Key 自动刮削海报…' : 'Auto-enriching artwork…',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.flameGold,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.sm,
              children: [
                FilledButton.icon(
                  onPressed: _addLocalFolder,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: Text(l10n.sourcesLocalFolder),
                ),
                FilledButton.tonalIcon(
                  key: const Key('sources_auto_local_scan_btn'),
                  onPressed: () => showAutoLocalScanDialog(context, ref),
                  icon: const Icon(Icons.video_library_outlined),
                  label: Text(isZh ? '一键扫描本机视频' : 'Auto-Scan Local'),
                ),
                OutlinedButton.icon(
                  key: const Key('sources_open_url_btn'),
                  onPressed: () => showOpenUrlPlaybackDialog(context),
                  icon: const Icon(Icons.link_rounded),
                  label: Text(isZh ? '打开链接播放' : 'Open URL'),
                ),
                OutlinedButton.icon(
                  key: const Key('sources_open_bluray_btn'),
                  onPressed: _openBlurayFolder,
                  icon: const Icon(Icons.album_outlined),
                  label: Text(
                    isZh ? '打开光盘 (蓝光 / DVD / ISO)' : 'Open Disc (BD / DVD / ISO)',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => _openNetworkDialog(),
                  icon: const Icon(Icons.dns_outlined),
                  label: Text(l10n.sourcesNetworkShare),
                ),
                OutlinedButton.icon(
                  onPressed: () => _openServerDialog(),
                  icon: const Icon(Icons.video_library_outlined),
                  label: Text(l10n.sourcesMediaServer),
                ),
                OutlinedButton.icon(
                  key: const Key('sources_dlna_browse_btn'),
                  onPressed: () => showDlnaBrowserDialog(context),
                  icon: const Icon(Icons.connected_tv_rounded),
                  label: Text(isZh ? '浏览 DLNA' : 'Browse DLNA'),
                ),
                OutlinedButton.icon(
                  onPressed: _discovering ? null : _discoverLan,
                  icon: const Icon(Icons.radar_rounded),
                  label: Text(l10n.actionDiscoverLan),
                ),
                if ((sourcesAsync.asData?.value ?? const <FiraSource>[])
                    .isNotEmpty)
                  FilledButton.tonalIcon(
                    key: const Key('sources_scan_all_btn'),
                    onPressed: _scanningAll
                        ? null
                        : () => _scanAllSources(
                            sourcesAsync.asData?.value ?? const [],
                          ),
                    icon: _scanningAll
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded, size: 18),
                    label: Text(isZh ? '全部扫库' : 'Scan All Sources'),
                  ),
              ],
            ),
          ],
        ),
        if (_discovering) ...[
          const SizedBox(height: FiraSpacing.lg),
          const Center(
            child: FiraMascot(pose: FiraMascotPose.flying, size: 96),
          ),
        ] else if (_discovered.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.lg),
          SettingsCardSurface(
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SettingsCardHeader(
                  icon: Icons.radar_rounded,
                  tint: colors.accent,
                  title: isZh ? '局域网发现的服务' : 'Discovered LAN Services',
                  trailing: TechBadge(
                    label: '${_discovered.length}',
                    tone: TechBadgeTone.flame,
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                for (var i = 0; i < _discovered.length; i++) ...[
                  if (i > 0)
                    Divider(height: 1, color: colors.hairlineBorder),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: SettingsIconBadge(
                      icon: Icons.storage_rounded,
                      tint: colors.accent,
                      size: 34,
                      iconSize: 17,
                    ),
                    title: Text(
                      _discovered[i].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${_discovered[i].kind.toUpperCase()} · ${_discovered[i].host}:${_discovered[i].port}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing:
                        (_discovered[i].kind.toLowerCase().contains('dlna') ||
                            _discovered[i].kind.toLowerCase().contains('upnp'))
                        ? FilledButton.tonal(
                            onPressed: () => showDlnaBrowserDialog(
                              context,
                              initialDescriptionUrl:
                                  'http://${_discovered[i].host}:${_discovered[i].port}${_discovered[i].path ?? ''}',
                            ),
                            child: Text(isZh ? '浏览 DLNA' : 'Browse DLNA'),
                          )
                        : FilledButton.tonal(
                            onPressed: () =>
                                _openNetworkDialog(prefill: _discovered[i]),
                            child: Text(l10n.actionAddSource),
                          ),
                  ),
                ],
              ],
            ),
          ),
        ],
        const SizedBox(height: FiraSpacing.lg),
        const NetworkFailoverCard(),
        sourcesAsync.when(
          loading: () => const Center(
            child: FiraMascot(pose: FiraMascotPose.flying, size: 96),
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
            return Column(
              children: [
                for (final src in sources)
                  _SourceItemCard(
                    src: src,
                    isZh: isZh,
                    l10n: l10n,
                    scanning: _scanningIds.contains(src.id),
                    compact: MediaQuery.sizeOf(context).width < 520,
                    onBrowse: () => showSavedSourceBrowser(context, source: src),
                    onEdit: () => isMediaServerKind(src.kind)
                        ? _openServerDialog(existing: src)
                        : _openNetworkDialog(existing: src),
                    onScan: () => _scanSource(src.id),
                    onDelete: () => _confirmAndDeleteSource(src),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _SourceItemCard extends StatefulWidget {
  const _SourceItemCard({
    required this.src,
    required this.isZh,
    required this.l10n,
    required this.scanning,
    required this.compact,
    required this.onBrowse,
    required this.onEdit,
    required this.onScan,
    required this.onDelete,
  });

  final FiraSource src;
  final bool isZh;
  final AppLocalizations l10n;
  final bool scanning;
  final bool compact;
  final VoidCallback onBrowse;
  final VoidCallback onEdit;
  final VoidCallback onScan;
  final Future<void> Function() onDelete;

  @override
  State<_SourceItemCard> createState() => _SourceItemCardState();
}

class _SourceItemCardState extends State<_SourceItemCard> {
  bool _hovered = false;

  static String _formatLastScanned(int? rawTs, bool isZh) {
    if (rawTs == null || rawTs <= 0) {
      return isZh ? '尚未扫描' : 'Never scanned';
    }
    final ms = rawTs < 100000000000 ? rawTs * 1000 : rawTs;
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
    return isZh ? '上次扫描 $stamp' : 'Last scanned $stamp';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final src = widget.src;
    final isZh = widget.isZh;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final hasError =
        src.lastScanError != null && src.lastScanError!.trim().isNotEmpty;
    final rootDisplay = src.rootPath.length > 24
        ? '/…${src.rootPath.substring(src.rootPath.length - 20)}'
        : '/${src.rootPath}';
    final iconData = src.kind == 'local'
        ? Icons.folder_rounded
        : isMediaServerKind(src.kind)
        ? Icons.video_library_rounded
        : Icons.cloud_queue_rounded;
    final tint = hasError
        ? colors.danger
        : src.kind == 'local'
        ? colors.flameGold
        : colors.cinemaCyan;

    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.md),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: disableAnim ? Duration.zero : FiraDurations.fast,
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            color: colors.surfaceElevated,
            borderRadius: BorderRadius.circular(FiraRadius.lg),
            border: Border.all(
              color: hasError
                  ? colors.danger.withValues(alpha: 0.45)
                  : _hovered
                  ? colors.accent.withValues(alpha: 0.35)
                  : colors.hairlineBorder,
              width: _hovered ? 1.0 : 0.75,
            ),
          ),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.md,
              vertical: FiraSpacing.xs + 2,
            ),
            leading: SettingsIconBadge(
              icon: iconData,
              tint: tint,
              size: 40,
              iconSize: 20,
            ),
            title: Wrap(
              spacing: FiraSpacing.xs + 2,
              runSpacing: FiraSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  src.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                TechBadge(
                  label: src.kind.toUpperCase(),
                  tone: TechBadgeTone.cyan,
                ),
                if (src.rootPath.isNotEmpty)
                  TechBadge(
                    label: rootDisplay,
                    tone: TechBadgeTone.gold,
                  ),
                if (widget.scanning)
                  TechBadge(
                    label: isZh ? '扫描中' : 'SCANNING',
                    tone: TechBadgeTone.flame,
                  ),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 2),
                Text(
                  src.addresses.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _formatLastScanned(src.lastScannedAt, isZh),
                  key: Key('source_last_scanned_${src.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                if (hasError) ...[
                  const SizedBox(height: 4),
                  Text(
                    '${isZh ? '上次扫描出错' : 'Last scan error'}: ${src.lastScanError!.trim()}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.danger,
                    ),
                  ),
                ],
              ],
            ),
            trailing: widget.compact
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: widget.l10n.actionScan,
                        onPressed: widget.scanning ? null : widget.onScan,
                        icon: widget.scanning
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh_rounded),
                      ),
                      PopupMenuButton<String>(
                        onSelected: (act) async {
                          if (act == 'browse') {
                            widget.onBrowse();
                          } else if (act == 'edit') {
                            widget.onEdit();
                          } else if (act == 'delete') {
                            await widget.onDelete();
                          }
                        },
                        itemBuilder: (_) => [
                          if (!isMediaServerKind(src.kind))
                            PopupMenuItem(
                              value: 'browse',
                              child: Text(
                                isZh ? '浏览文件并直接播放' : 'Browse & Play',
                              ),
                            ),
                          if (src.kind != 'local')
                            PopupMenuItem(
                              value: 'edit',
                              child: Text(isZh ? '编辑源配置' : 'Edit Source'),
                            ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text(isZh ? '删除源' : 'Delete Source'),
                          ),
                        ],
                      ),
                    ],
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!isMediaServerKind(src.kind))
                        IconButton(
                          tooltip: isZh ? '浏览文件并直接播放' : 'Browse & Play',
                          onPressed: widget.onBrowse,
                          icon: const Icon(Icons.folder_open_outlined),
                        ),
                      if (src.kind != 'local')
                        IconButton(
                          tooltip: isZh ? '编辑源配置' : 'Edit Source',
                          onPressed: widget.onEdit,
                          icon: const Icon(Icons.edit_outlined),
                        ),
                      IconButton(
                        tooltip: widget.l10n.actionScan,
                        onPressed: widget.scanning ? null : widget.onScan,
                        icon: widget.scanning
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh_rounded),
                      ),
                      IconButton(
                        tooltip: isZh ? '删除源' : 'Delete Source',
                        onPressed: () => unawaited(widget.onDelete()),
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          color: colors.danger,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
