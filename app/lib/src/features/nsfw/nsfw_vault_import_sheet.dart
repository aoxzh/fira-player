// Privacy Vault Local & NAS Source Import Sheet + Bound Vault Sources Strip.
//
// Lets users:
// 1. Pick a local directory (`FilePicker.getDirectoryPath`) and link/scan it
//    straight into the PIN-locked Privacy Vault.
// 2. Browse any saved NAS/SMB/WebDAV/NFS/SFTP/Local source (whole source OR
//    specific subfolder via `showRemoteFolderPicker` / `browseSavedSource`)
//    and bind it into the Vault with 1-tap Rescan & Unbind.
// 3. Multi-select existing normal Library items (`listMedia` / `searchMedia`)
//    to move into the Privacy Vault (`setItemNsfw(id, true)`).

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import '../sources/remote_folder_picker.dart';
import 'nsfw_l10n.dart';
import 'nsfw_ux_l10n.dart';
import 'nsfw_vault_sources_store.dart';

typedef VaultLocalDirectoryPicker = Future<String?> Function();
typedef VaultRemoteFolderPicker = Future<String?> Function(FiraSource source);

enum _VaultImportTab { local, nas, library }

/// Opens the adaptive "Import Local / NAS Media into Vault" sheet.
/// Returns `true` if any folder or item was linked/moved/rescanned/unbound.
Future<bool> showNsfwVaultImportSheet(
  BuildContext context, {
  VaultLocalDirectoryPicker? pickLocalDirectoryOverride,
  VaultRemoteFolderPicker? pickRemoteFolderOverride,
}) async {
  final ux = NsfwUxL10n.of(context);
  final result = await showFiraAdaptiveSheet<bool>(
    context: context,
    title: ux.vaultImportSheetTitle,
    builder: (ctx) => _NsfwVaultImportSheetBody(
      pickLocalDirectoryOverride: pickLocalDirectoryOverride,
      pickRemoteFolderOverride: pickRemoteFolderOverride,
    ),
  );
  return result == true;
}

class _NsfwVaultImportSheetBody extends ConsumerStatefulWidget {
  const _NsfwVaultImportSheetBody({
    this.pickLocalDirectoryOverride,
    this.pickRemoteFolderOverride,
  });

  final VaultLocalDirectoryPicker? pickLocalDirectoryOverride;
  final VaultRemoteFolderPicker? pickRemoteFolderOverride;

  @override
  ConsumerState<_NsfwVaultImportSheetBody> createState() =>
      _NsfwVaultImportSheetBodyState();
}

class _NsfwVaultImportSheetBodyState
    extends ConsumerState<_NsfwVaultImportSheetBody> {
  final TextEditingController _libSearchCtrl = TextEditingController();

  _VaultImportTab _tab = _VaultImportTab.local;
  bool _busy = false;
  bool _changed = false;
  String? _statusMessage;
  bool _statusIsError = false;

  bool _loadingSources = false;
  List<FiraSource> _savedSources = const [];
  Map<int, bool> _sourceNsfwFlags = const {};

  bool _loadingLibrary = false;
  List<FiraMediaItem> _libraryItems = const [];
  final Set<int> _selectedItemIds = <int>{};

  @override
  void initState() {
    super.initState();
    unawaited(_loadSavedSources());
  }

  @override
  void dispose() {
    _libSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSavedSources() async {
    setState(() => _loadingSources = true);
    try {
      final core = ref.read(firaCoreProvider);
      final sources = await core.listSources();
      final flags = <int, bool>{};
      for (final s in sources) {
        try {
          flags[s.id] = await core.getSourceNsfw(s.id);
        } catch (_) {
          flags[s.id] = false;
        }
      }
      if (!mounted) return;
      setState(() {
        _savedSources = sources;
        _sourceNsfwFlags = flags;
        _loadingSources = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingSources = false;
        _statusMessage = '$e';
        _statusIsError = true;
      });
    }
  }

  Future<void> _loadLibraryItems([String query = '']) async {
    setState(() => _loadingLibrary = true);
    try {
      final core = ref.read(firaCoreProvider);
      final q = query.trim();
      final items = q.isEmpty
          ? await core.listMedia(limit: 200)
          : await core.searchMedia(q, limit: 120);
      if (!mounted) return;
      setState(() {
        _libraryItems = items;
        _selectedItemIds.removeWhere(
          (id) => !items.any((item) => item.id == id),
        );
        _loadingLibrary = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingLibrary = false;
        _statusMessage = '$e';
        _statusIsError = true;
      });
    }
  }

  Future<void> _pickAndLinkLocalFolder() async {
    if (_busy) return;
    final ux = NsfwUxL10n.of(context);
    final picked = widget.pickLocalDirectoryOverride != null
        ? await widget.pickLocalDirectoryOverride!()
        // ignore: deprecated_member_use
        : await FilePicker.getDirectoryPath();
    if (picked == null || picked.trim().isEmpty || !mounted) return;

    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final core = ref.read(firaCoreProvider);
      final res = await ref
          .read(nsfwVaultBoundFoldersProvider.notifier)
          .linkLocalFolder(core, picked.trim());
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _changed = true;
        _statusMessage = ux.vaultLinkedSnack(
          res.folder.displayName,
          res.added,
          res.updated,
        );
        _statusIsError = false;
      });
      unawaited(_loadSavedSources());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = '$e';
        _statusIsError = true;
      });
    }
  }

  Future<void> _bindSavedSource(
    FiraSource source, {
    bool pickSubfolder = false,
  }) async {
    if (_busy) return;
    final ux = NsfwUxL10n.of(context);
    final core = ref.read(firaCoreProvider);
    var subfolder = '';
    if (pickSubfolder) {
      final chosen = widget.pickRemoteFolderOverride != null
          ? await widget.pickRemoteFolderOverride!(source)
          : await showRemoteFolderPicker(
              context,
              title: source.name,
              load: (path) => core.browseSavedSource(source.id, path: path),
            );
      if (chosen == null || !mounted) return;
      subfolder = chosen;
    }

    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final res = await ref
          .read(nsfwVaultBoundFoldersProvider.notifier)
          .linkSavedSourceFolder(core, source, subfolderPath: subfolder);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _changed = true;
        _statusMessage = ux.vaultLinkedSnack(
          res.folder.displayName,
          res.added,
          res.updated,
        );
        _statusIsError = false;
      });
      await _loadSavedSources();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = '$e';
        _statusIsError = true;
      });
    }
  }

  Future<void> _rescanFolder(NsfwVaultBoundFolder folder) async {
    if (_busy) return;
    final ux = NsfwUxL10n.of(context);
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      final res = await ref
          .read(nsfwVaultBoundFoldersProvider.notifier)
          .rescanFolder(core, folder);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _changed = true;
        _statusMessage = ux.vaultRescannedSnack(
          res.folder.displayName,
          res.added,
          res.updated,
        );
        _statusIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = '$e';
        _statusIsError = true;
      });
    }
  }

  Future<void> _unbindFolder(NsfwVaultBoundFolder folder) async {
    if (_busy) return;
    final ux = NsfwUxL10n.of(context);
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      await ref
          .read(nsfwVaultBoundFoldersProvider.notifier)
          .unbindFolder(core, folder.sourceId);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _changed = true;
        _statusMessage = ux.vaultUnboundSnack(folder.displayName);
        _statusIsError = false;
      });
      await _loadSavedSources();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = '$e';
        _statusIsError = true;
      });
    }
  }

  Future<void> _moveSelectedLibraryItems() async {
    if (_busy || _selectedItemIds.isEmpty) return;
    final ux = NsfwUxL10n.of(context);
    final ids = List<int>.from(_selectedItemIds);
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      final count = await ref
          .read(nsfwVaultBoundFoldersProvider.notifier)
          .moveLibraryItemsToVault(core, ids);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _changed = true;
        _selectedItemIds.clear();
        _libraryItems = _libraryItems
            .where((item) => !ids.contains(item.id))
            .toList(growable: false);
        _statusMessage = ux.vaultMovedItemsSnack(count);
        _statusIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = '$e';
        _statusIsError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ux = NsfwUxL10n.of(context);
    final nl = NsfwL10n.of(context);
    final colors = context.firaColors;
    final boundFolders = ref.watch(nsfwVaultBoundFoldersProvider);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 540),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            FiraSpacing.md,
            FiraSpacing.xs,
            FiraSpacing.md,
            FiraSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<_VaultImportTab>(
                key: const Key('nsfw_vault_import_tabs'),
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                segments: [
                  ButtonSegment(
                    value: _VaultImportTab.local,
                    icon: const Icon(Icons.folder_outlined, size: 16),
                    label: Text(
                      ux.vaultTabLocalFolder,
                      key: const Key('nsfw_vault_import_tab_local'),
                    ),
                  ),
                  ButtonSegment(
                    value: _VaultImportTab.nas,
                    icon: const Icon(Icons.dns_outlined, size: 16),
                    label: Text(
                      ux.vaultTabNasSources,
                      key: const Key('nsfw_vault_import_tab_nas'),
                    ),
                  ),
                  ButtonSegment(
                    value: _VaultImportTab.library,
                    icon: const Icon(Icons.video_library_outlined, size: 16),
                    label: Text(
                      ux.vaultTabExistingLibrary,
                      key: const Key('nsfw_vault_import_tab_library'),
                    ),
                  ),
                ],
                selected: {_tab},
                onSelectionChanged: (next) {
                  final picked = next.first;
                  setState(() => _tab = picked);
                  if (picked == _VaultImportTab.nas &&
                      _savedSources.isEmpty &&
                      !_loadingSources) {
                    unawaited(_loadSavedSources());
                  } else if (picked == _VaultImportTab.library &&
                      _libraryItems.isEmpty &&
                      !_loadingLibrary) {
                    unawaited(_loadLibraryItems(_libSearchCtrl.text));
                  }
                },
              ),
              if (_busy) ...[
                const SizedBox(height: FiraSpacing.sm),
                Row(
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    Text(
                      ux.vaultWorking,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ],
              if (_statusMessage != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                FiraSurfaceCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                    vertical: FiraSpacing.sm,
                  ),
                  child: Text(
                    _statusMessage!,
                    key: const Key('nsfw_vault_import_status'),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: _statusIsError ? colors.danger : colors.success,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: FiraSpacing.md),
              Flexible(
                child: switch (_tab) {
                  _VaultImportTab.local => _buildLocalTab(
                    context,
                    ux,
                    boundFolders.where((f) => f.isLocal).toList(),
                  ),
                  _VaultImportTab.nas => _buildNasTab(
                    context,
                    ux,
                    boundFolders,
                  ),
                  _VaultImportTab.library => _buildLibraryTab(context, ux),
                },
              ),
              const SizedBox(height: FiraSpacing.sm),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const Key('nsfw_vault_import_close_btn'),
                  onPressed: () => Navigator.of(context).pop(_changed),
                  child: Text(nl.close),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLocalTab(
    BuildContext context,
    NsfwUxL10n ux,
    List<NsfwVaultBoundFolder> localFolders,
  ) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      shrinkWrap: true,
      children: [
        Text(
          ux.vaultLocalFolderIntro,
          style: textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.45,
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        FilledButton.icon(
          key: const Key('nsfw_vault_pick_local_btn'),
          onPressed: _busy ? null : () => unawaited(_pickAndLinkLocalFolder()),
          icon: const Icon(Icons.create_new_folder_outlined, size: 18),
          label: Text(ux.vaultPickLocalFolderBtn),
        ),
        if (localFolders.isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.md),
          Text(
            ux.vaultBoundFoldersLabel,
            style: textTheme.labelMedium?.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: FiraSpacing.xs),
          for (final folder in localFolders) _buildBoundRow(context, ux, folder),
        ],
      ],
    );
  }

  Widget _buildNasTab(
    BuildContext context,
    NsfwUxL10n ux,
    List<NsfwVaultBoundFolder> boundFolders,
  ) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final boundBySourceId = {for (final b in boundFolders) b.sourceId: b};

    if (_loadingSources) {
      return const Center(child: CircularProgressIndicator());
    }

    return ListView(
      shrinkWrap: true,
      children: [
        Text(
          ux.vaultNasIntro,
          style: textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.45,
          ),
        ),
        const SizedBox(height: FiraSpacing.md),
        if (_savedSources.isEmpty)
          FiraSurfaceCard(
            padding: const EdgeInsets.all(FiraSpacing.md),
            child: Text(
              ux.vaultNoSavedSources,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          )
        else
          for (final src in _savedSources) ...[
            _buildSavedSourceCard(
              context,
              ux,
              src,
              boundFolder: boundBySourceId[src.id],
              isMarkedNsfw:
                  (_sourceNsfwFlags[src.id] ?? false) ||
                  boundBySourceId.containsKey(src.id),
            ),
            const SizedBox(height: FiraSpacing.sm),
          ],
      ],
    );
  }

  Widget _buildSavedSourceCard(
    BuildContext context,
    NsfwUxL10n ux,
    FiraSource src, {
    required NsfwVaultBoundFolder? boundFolder,
    required bool isMarkedNsfw,
  }) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final addr = src.addresses.isNotEmpty ? src.addresses.first : '';
    final loc = src.rootPath.trim().isEmpty ? addr : '$addr · /${src.rootPath}';
    final browseable = isVaultBrowseableSourceKind(src.kind);

    return FiraSurfaceCard(
      key: Key('nsfw_vault_saved_source_${src.id}'),
      padding: const EdgeInsets.all(FiraSpacing.sm + 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                src.kind.toLowerCase() == 'local'
                    ? Icons.folder_outlined
                    : Icons.storage_rounded,
                size: 18,
                color: isMarkedNsfw ? colors.accent : colors.onSurfaceVariant,
              ),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      src.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${src.kind.toUpperCase()} · $loc',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (isMarkedNsfw)
                FiraMetaTag(label: ux.vaultBoundTag, tone: FiraMetaTagTone.success),
            ],
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.xs,
            runSpacing: FiraSpacing.xs,
            children: [
              if (browseable)
                OutlinedButton.icon(
                  key: Key('nsfw_vault_pick_subfolder_${src.id}'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(
                          _bindSavedSource(src, pickSubfolder: true),
                        ),
                  icon: const Icon(Icons.folder_open_rounded, size: 15),
                  label: Text(ux.vaultPickSubfolder),
                ),
              if (!isMarkedNsfw)
                FilledButton.tonalIcon(
                  key: Key('nsfw_vault_bind_source_${src.id}'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(
                          _bindSavedSource(src, pickSubfolder: false),
                        ),
                  icon: const Icon(Icons.lock_outline_rounded, size: 15),
                  label: Text(ux.vaultBindWholeSource),
                )
              else if (boundFolder != null) ...[
                FilledButton.tonalIcon(
                  key: Key('nsfw_vault_rescan_source_${src.id}'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(_rescanFolder(boundFolder)),
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: Text(ux.vaultRescan),
                ),
                TextButton.icon(
                  key: Key('nsfw_vault_unbind_source_${src.id}'),
                  onPressed: _busy
                      ? null
                      : () => unawaited(_unbindFolder(boundFolder)),
                  icon: const Icon(Icons.drive_file_move_outlined, size: 15),
                  label: Text(ux.vaultUnbindRestore),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBoundRow(
    BuildContext context,
    NsfwUxL10n ux,
    NsfwVaultBoundFolder folder,
  ) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: FiraSpacing.xs),
      child: FiraSurfaceCard(
        key: Key('nsfw_vault_bound_row_${folder.sourceId}'),
        padding: const EdgeInsets.symmetric(
          horizontal: FiraSpacing.sm,
          vertical: FiraSpacing.xs + 2,
        ),
        child: Row(
          children: [
            Icon(Icons.folder_special_outlined, size: 18, color: colors.accent),
            const SizedBox(width: FiraSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    folder.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    folder.subtitleLocation,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              key: Key('nsfw_vault_bound_rescan_${folder.sourceId}'),
              tooltip: ux.vaultRescan,
              onPressed: _busy ? null : () => unawaited(_rescanFolder(folder)),
              icon: const Icon(Icons.refresh_rounded, size: 18),
            ),
            IconButton(
              key: Key('nsfw_vault_bound_unbind_${folder.sourceId}'),
              tooltip: ux.vaultUnbindRestore,
              onPressed: _busy ? null : () => unawaited(_unbindFolder(folder)),
              icon: const Icon(Icons.drive_file_move_outlined, size: 18),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLibraryTab(BuildContext context, NsfwUxL10n ux) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          ux.vaultLibraryIntro,
          style: textTheme.bodySmall?.copyWith(
            color: colors.onSurfaceVariant,
            height: 1.4,
          ),
        ),
        const SizedBox(height: FiraSpacing.sm),
        TextField(
          key: const Key('nsfw_vault_library_search_input'),
          controller: _libSearchCtrl,
          onChanged: (q) => unawaited(_loadLibraryItems(q)),
          decoration: InputDecoration(
            hintText: ux.vaultLibrarySearchHint,
            prefixIcon: const Icon(Icons.search_rounded, size: 18),
            isDense: true,
          ),
        ),
        const SizedBox(height: FiraSpacing.xs),
        Row(
          children: [
            TextButton(
              onPressed: _libraryItems.isEmpty
                  ? null
                  : () => setState(() {
                      if (_selectedItemIds.length == _libraryItems.length) {
                        _selectedItemIds.clear();
                      } else {
                        _selectedItemIds
                          ..clear()
                          ..addAll(_libraryItems.map((e) => e.id));
                      }
                    }),
              child: Text(
                _selectedItemIds.length == _libraryItems.length &&
                        _libraryItems.isNotEmpty
                    ? ux.vaultClearSelection
                    : ux.vaultSelectAll,
              ),
            ),
            const Spacer(),
            FilledButton.icon(
              key: const Key('nsfw_vault_move_selected_btn'),
              onPressed: (_busy || _selectedItemIds.isEmpty)
                  ? null
                  : () => unawaited(_moveSelectedLibraryItems()),
              icon: const Icon(Icons.lock_outline_rounded, size: 16),
              label: Text(ux.vaultMoveSelectedBtn(_selectedItemIds.length)),
            ),
          ],
        ),
        const SizedBox(height: FiraSpacing.xs),
        Expanded(
          child: _loadingLibrary
              ? const Center(child: CircularProgressIndicator())
              : _libraryItems.isEmpty
              ? Center(
                  child: Text(
                    ux.vaultLibraryEmpty,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                )
              : Material(
                  type: MaterialType.transparency,
                  child: ListView.builder(
                    itemCount: _libraryItems.length,
                    itemBuilder: (_, idx) {
                      final item = _libraryItems[idx];
                      final checked = _selectedItemIds.contains(item.id);
                      return CheckboxListTile(
                        key: Key('nsfw_vault_lib_item_${item.id}'),
                        dense: true,
                        value: checked,
                        onChanged: (v) {
                          setState(() {
                            if (v == true) {
                              _selectedItemIds.add(item.id);
                            } else {
                              _selectedItemIds.remove(item.id);
                            }
                          });
                        },
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          [
                            item.kind.toUpperCase(),
                            if (item.year != null) '${item.year}',
                          ].join(' · '),
                          style: textTheme.labelSmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

/// Compact horizontal strip shown inside unlocked `NsfwVaultPage` listing all
/// bound Local/NAS folders with 1-tap Rescan, Rescan All, and Unbind actions.
class NsfwVaultBoundSourcesBar extends StatelessWidget {
  const NsfwVaultBoundSourcesBar({
    super.key,
    required this.folders,
    required this.gutter,
    required this.rescanning,
    required this.onRescanFolder,
    required this.onRescanAll,
    required this.onUnbindFolder,
  });

  final List<NsfwVaultBoundFolder> folders;
  final double gutter;
  final bool rescanning;
  final ValueChanged<NsfwVaultBoundFolder> onRescanFolder;
  final VoidCallback onRescanAll;
  final ValueChanged<NsfwVaultBoundFolder> onUnbindFolder;

  @override
  Widget build(BuildContext context) {
    if (folders.isEmpty) return const SizedBox.shrink();
    final ux = NsfwUxL10n.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      key: const Key('nsfw_vault_bound_sources_bar'),
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, FiraSpacing.xs),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Icon(Icons.folder_special_outlined, size: 15, color: colors.accent),
            const SizedBox(width: FiraSpacing.xs),
            Text(
              ux.vaultBoundFoldersLabel,
              style: textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: FiraSpacing.sm),
            for (final folder in folders) ...[
              InputChip(
                key: Key('nsfw_vault_bound_chip_${folder.sourceId}'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                avatar: Icon(
                  folder.isLocal
                      ? Icons.folder_outlined
                      : Icons.storage_rounded,
                  size: 14,
                ),
                label: Text(folder.displayName),
                tooltip: '${folder.subtitleLocation} (${ux.vaultRescan})',
                onPressed: rescanning ? null : () => onRescanFolder(folder),
                deleteIcon: const Icon(Icons.close_rounded, size: 14),
                deleteButtonTooltipMessage: ux.vaultUnbindRestore,
                onDeleted: rescanning ? null : () => onUnbindFolder(folder),
              ),
              const SizedBox(width: FiraSpacing.xs),
            ],
            ActionChip(
              key: const Key('nsfw_vault_rescan_all_btn'),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              avatar: rescanning
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.8),
                    )
                  : const Icon(Icons.refresh_rounded, size: 15),
              label: Text(ux.vaultRescanAll),
              onPressed: rescanning ? null : onRescanAll,
            ),
          ],
        ),
      ),
    );
  }
}
