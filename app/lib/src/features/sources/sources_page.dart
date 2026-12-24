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
import 'bluray_folder_opener.dart';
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

  Future<void> _openBlurayFolder() async {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final mode = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.folder_special_rounded),
              title: Text(
                isZh ? '打开光盘文件夹（BDMV / VIDEO_TS）' : 'Open Disc Folder (BDMV / VIDEO_TS)',
              ),
              subtitle: Text(
                isZh
                    ? '支持蓝光与 DVD 交互式鼠标/键盘菜单导航'
                    : 'Supports interactive Blu-ray & DVD mouse/keyboard menus',
              ),
              onTap: () => Navigator.of(ctx).pop('folder'),
            ),
            ListTile(
              leading: const Icon(Icons.album_rounded),
              title: Text(isZh ? '打开光盘镜像文件 (.iso)' : 'Open Disc Image (.iso)'),
              subtitle: Text(
                isZh
                    ? '直接挂载 Blu-ray / DVD ISO 原盘菜单'
                    : 'Launch Blu-ray / DVD ISO interactive menu directly',
              ),
              onTap: () => Navigator.of(ctx).pop('iso'),
            ),
          ],
        ),
      ),
    );
    if (mode == null || !mounted) return;
    if (mode == 'folder') {
      // ignore: deprecated_member_use
      final folder = await FilePicker.getDirectoryPath();
      if (folder == null || folder.trim().isEmpty || !mounted) return;
      await openLocalOpticalDisc(context, folder);
    } else if (mode == 'iso') {
      final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['iso'],
      );
      final isoPath = picked.isEmpty ? null : picked.first.path;
      if (isoPath == null || isoPath.trim().isEmpty || !mounted) return;
      await openLocalOpticalDisc(context, isoPath);
    }
  }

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
    final savedId = await showNetworkSourceDialog(
      context,
      prefill: prefill,
      existing: existing,
    );
    if (savedId == null || !mounted) return;
    ref.read(libraryRefreshTickProvider.notifier).bump();
    await _scanSource(savedId);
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
          Card(
            key: const Key('sources_core_unavailable_banner'),
            margin: const EdgeInsets.only(bottom: FiraSpacing.md),
            child: ListTile(
              leading: Icon(Icons.error_outline_rounded, color: colors.danger),
              title: Text(
                isZh
                    ? '原生媒体引擎未加载，无法添加或扫描 NAS 源'
                    : 'Native media core unavailable — cannot add or scan NAS sources',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: colors.danger,
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Text(
                coreUnavailableErr,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.sourcesTitle,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (_autoEnriching) ...[
                  const SizedBox(width: FiraSpacing.md),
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
                  onPressed: _discovering ? null : _discoverLan,
                  icon: const Icon(Icons.radar_rounded),
                  label: Text(l10n.actionDiscoverLan),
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
          Card(
            child: Column(
              children: [
                for (final svc in _discovered)
                  ListTile(
                    leading: Icon(Icons.storage_rounded, color: colors.accent),
                    title: Text(svc.name),
                    subtitle: Text(
                      '${svc.kind.toUpperCase()} · ${svc.host}:${svc.port}',
                    ),
                    trailing: FilledButton.tonal(
                      onPressed: () => _openNetworkDialog(prefill: svc),
                      child: Text(l10n.actionAddSource),
                    ),
                  ),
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
                  Card(
                    margin: const EdgeInsets.only(bottom: FiraSpacing.md),
                    child: ListTile(
                      leading: Icon(
                        src.kind == 'local'
                            ? Icons.folder_rounded
                            : isMediaServerKind(src.kind)
                            ? Icons.video_library_rounded
                            : Icons.cloud_queue_rounded,
                        color: colors.flameGold,
                      ),
                      title: Row(
                        children: [
                          Flexible(
                            child: Text(
                              src.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: FiraSpacing.sm),
                          TechBadge(
                            label: src.kind.toUpperCase(),
                            tone: TechBadgeTone.cyan,
                          ),
                          if (src.rootPath.isNotEmpty) ...[
                            const SizedBox(width: FiraSpacing.xs),
                            TechBadge(
                              label: '/${src.rootPath}',
                              tone: TechBadgeTone.gold,
                            ),
                          ],
                        ],
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            src.addresses.join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (src.lastScanError != null &&
                              src.lastScanError!.trim().isNotEmpty)
                            Text(
                              '${isZh ? '上次扫描出错' : 'Last scan error'}: ${src.lastScanError!.trim()}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.danger),
                            ),
                        ],
                      ),
                      trailing: MediaQuery.sizeOf(context).width < 520
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: l10n.actionScan,
                                  onPressed: _scanningIds.contains(src.id)
                                      ? null
                                      : () => _scanSource(src.id),
                                  icon: _scanningIds.contains(src.id)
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
                                      unawaited(
                                        showSavedSourceBrowser(
                                          context,
                                          source: src,
                                        ),
                                      );
                                    } else if (act == 'edit') {
                                      if (isMediaServerKind(src.kind)) {
                                        unawaited(
                                          _openServerDialog(existing: src),
                                        );
                                      } else {
                                        unawaited(
                                          _openNetworkDialog(existing: src),
                                        );
                                      }
                                    } else if (act == 'delete') {
                                      await ref
                                          .read(firaCoreProvider)
                                          .deleteSource(src.id);
                                      ref
                                          .read(libraryRefreshTickProvider.notifier)
                                          .bump();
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
                                        child: Text(
                                          isZh ? '编辑源配置' : 'Edit Source',
                                        ),
                                      ),
                                    PopupMenuItem(
                                      value: 'delete',
                                      child: Text(
                                        isZh ? '删除源' : 'Delete Source',
                                      ),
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
                                    onPressed: () =>
                                        showSavedSourceBrowser(context, source: src),
                                    icon: const Icon(Icons.folder_open_outlined),
                                  ),
                                if (src.kind != 'local')
                                  IconButton(
                                    tooltip: isZh ? '编辑源配置' : 'Edit Source',
                                    onPressed: () => isMediaServerKind(src.kind)
                                        ? _openServerDialog(existing: src)
                                        : _openNetworkDialog(existing: src),
                                    icon: const Icon(Icons.edit_outlined),
                                  ),
                                IconButton(
                                  tooltip: l10n.actionScan,
                                  onPressed: _scanningIds.contains(src.id)
                                      ? null
                                      : () => _scanSource(src.id),
                                  icon: _scanningIds.contains(src.id)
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
                                  onPressed: () async {
                                    await ref
                                        .read(firaCoreProvider)
                                        .deleteSource(src.id);
                                    ref
                                        .read(libraryRefreshTickProvider.notifier)
                                        .bump();
                                  },
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    color: colors.danger,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
