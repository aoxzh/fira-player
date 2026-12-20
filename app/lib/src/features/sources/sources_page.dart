// 媒体源管理页：本地文件夹、SMB / WebDAV / NFS / SFTP 添加与局域网 NAS 自动发现。

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../layout/window_size.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_mascot.dart';
import '../../widgets/tech_badge.dart';

class SourcesPage extends ConsumerStatefulWidget {
  const SourcesPage({super.key});

  @override
  ConsumerState<SourcesPage> createState() => _SourcesPageState();
}

class _SourcesPageState extends ConsumerState<SourcesPage> {
  bool _discovering = false;
  List<FiraDiscoveredService> _discovered = const [];
  final Set<int> _scanningIds = {};

  Future<void> _addLocalFolder() async {
    // LocalVfs 需要真实文件系统目录路径，暂保留 getDirectoryPath（与 moonmusic 一致）。
    // ignore: deprecated_member_use
    final folder = await FilePicker.getDirectoryPath();
    if (folder == null || folder.trim().isEmpty) return;
    final name = folder.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).last;
    final id = await ref
        .read(firaCoreProvider)
        .addSource(kind: 'local', name: name, address: folder);
    ref.read(libraryRefreshTickProvider.notifier).bump();
    if (id != null) {
      await _scanSource(id);
    }
  }

  Future<void> _discoverLan() async {
    setState(() => _discovering = true);
    final found = await ref.read(firaCoreProvider).discoverLan();
    if (!mounted) return;
    setState(() {
      _discovered = found;
      _discovering = false;
    });
  }

  Future<void> _scanSource(int sourceId) async {
    setState(() => _scanningIds.add(sourceId));
    try {
      final (added, updated) = await ref
          .read(firaCoreProvider)
          .scanSource(sourceId);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Scan complete: +$added / ~$updated')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Scan failed: $e')));
      }
    } finally {
      if (mounted) {
        setState(() => _scanningIds.remove(sourceId));
      }
    }
  }

  Future<void> _openNetworkSourceDialog({FiraDiscoveredService? prefill}) async {
    String kind = prefill?.kind == 'webdavs' || prefill?.kind == 'webdav'
        ? 'webdav'
        : 'smb';
    final nameCtrl = TextEditingController(text: prefill?.name ?? '');
    final defaultAddr = prefill == null
        ? ''
        : (kind == 'webdav'
              ? 'http://${prefill.host}:${prefill.port}${prefill.path ?? "/"}'
              : 'smb://${prefill.host}/media');
    final addrCtrl = TextEditingController(text: defaultAddr);
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(AppLocalizations.of(ctx).sourcesNetworkShare),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: kind,
                  items: const [
                    DropdownMenuItem(value: 'smb', child: Text('SMB 2/3')),
                    DropdownMenuItem(
                      value: 'webdav',
                      child: Text('WebDAV / OpenList / Alist'),
                    ),
                    DropdownMenuItem(value: 'nfs', child: Text('NFS v3')),
                    DropdownMenuItem(value: 'sftp', child: Text('SFTP')),
                  ],
                  onChanged: (v) {
                    if (v != null) setLocal(() => kind = v);
                  },
                ),
                const SizedBox(height: FiraSpacing.md),
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Name'),
                ),
                const SizedBox(height: FiraSpacing.sm),
                TextField(
                  controller: addrCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Address (smb://host/share or https://...)',
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                TextField(
                  controller: userCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Username (optional)',
                  ),
                ),
                const SizedBox(height: FiraSpacing.sm),
                TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Password (stored in OS Keychain)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true && addrCtrl.text.trim().isNotEmpty) {
      final id = await ref
          .read(firaCoreProvider)
          .addSource(
            kind: kind,
            name: nameCtrl.text.trim().isEmpty
                ? addrCtrl.text.trim()
                : nameCtrl.text.trim(),
            address: addrCtrl.text.trim(),
            username: userCtrl.text.trim().isEmpty
                ? null
                : userCtrl.text.trim(),
            password: passCtrl.text.isEmpty ? null : passCtrl.text,
          );
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (id != null) {
        await _scanSource(id);
      }
    }
    nameCtrl.dispose();
    addrCtrl.dispose();
    userCtrl.dispose();
    passCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final gutter = context.widthClass >= WindowWidthClass.expanded
        ? FiraSpacing.pageGutterDesktop
        : FiraSpacing.pageGutter;
    final sourcesAsync = ref.watch(sourcesProvider);

    return ListView(
      padding: EdgeInsets.fromLTRB(
        gutter,
        FiraSpacing.xl,
        gutter,
        FiraSpacing.xxl,
      ),
      children: [
        Wrap(
          spacing: FiraSpacing.sm,
          runSpacing: FiraSpacing.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              l10n.sourcesTitle,
              style: Theme.of(
                context,
              ).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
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
                OutlinedButton.icon(
                  onPressed: () => _openNetworkSourceDialog(),
                  icon: const Icon(Icons.dns_outlined),
                  label: Text(l10n.sourcesNetworkShare),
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
                    subtitle: Text('${svc.kind.toUpperCase()} · ${svc.host}:${svc.port}'),
                    trailing: FilledButton.tonal(
                      onPressed: () => _openNetworkSourceDialog(prefill: svc),
                      child: Text(l10n.actionAddSource),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: FiraSpacing.lg),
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
                        ],
                      ),
                      subtitle: Text(
                        src.addresses.join(', '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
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
                          IconButton(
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
