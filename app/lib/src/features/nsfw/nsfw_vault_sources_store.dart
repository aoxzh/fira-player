// Isolated Privacy Vault Local / NAS Source Binding Store.
//
// Persists user-bound Local and NAS/SMB/WebDAV/NFS/SFTP vault folders atomically
// under `<appSupportDir>/fira_nsfw_online/vault_bound_folders.json`, coordinates
// with `FiraCoreService` (`addSource`, `setSourceNsfw`, `scanSource`,
// `setItemNsfw`), and reconciles live NSFW-flagged sources so users can 1-tap
// Rescan or Unbind & Restore anytime inside the PIN-locked Privacy Vault.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
import 'nsfw_online_store.dart';

/// Persisted binding between a Local or NAS/Source folder and the Privacy Vault.
@immutable
class NsfwVaultBoundFolder {
  const NsfwVaultBoundFolder({
    required this.sourceId,
    required this.kind,
    required this.displayName,
    required this.address,
    this.rootPath = '',
    required this.addedAtMs,
    this.lastScannedAtMs,
    this.lastAddedCount,
    this.lastUpdatedCount,
  });

  final int sourceId;
  final String kind;
  final String displayName;
  final String address;
  final String rootPath;
  final int addedAtMs;
  final int? lastScannedAtMs;
  final int? lastAddedCount;
  final int? lastUpdatedCount;

  bool get isLocal => kind.toLowerCase() == 'local';

  String get subtitleLocation {
    final addr = address.trim();
    final root = rootPath.trim();
    if (isLocal) {
      return root.isEmpty ? addr : '$addr/$root';
    }
    return root.isEmpty ? addr : '$addr · /$root';
  }

  NsfwVaultBoundFolder copyWith({
    int? sourceId,
    String? kind,
    String? displayName,
    String? address,
    String? rootPath,
    int? addedAtMs,
    int? lastScannedAtMs,
    int? lastAddedCount,
    int? lastUpdatedCount,
  }) => NsfwVaultBoundFolder(
    sourceId: sourceId ?? this.sourceId,
    kind: kind ?? this.kind,
    displayName: displayName ?? this.displayName,
    address: address ?? this.address,
    rootPath: rootPath ?? this.rootPath,
    addedAtMs: addedAtMs ?? this.addedAtMs,
    lastScannedAtMs: lastScannedAtMs ?? this.lastScannedAtMs,
    lastAddedCount: lastAddedCount ?? this.lastAddedCount,
    lastUpdatedCount: lastUpdatedCount ?? this.lastUpdatedCount,
  );

  Map<String, dynamic> toJson() => {
    'sourceId': sourceId,
    'kind': kind,
    'displayName': displayName,
    'address': address,
    'rootPath': rootPath,
    'addedAtMs': addedAtMs,
    if (lastScannedAtMs != null) 'lastScannedAtMs': lastScannedAtMs,
    if (lastAddedCount != null) 'lastAddedCount': lastAddedCount,
    if (lastUpdatedCount != null) 'lastUpdatedCount': lastUpdatedCount,
  };

  static NsfwVaultBoundFolder? fromJson(Map<String, dynamic> json) {
    final sourceId = (json['sourceId'] as num?)?.toInt();
    if (sourceId == null || sourceId <= 0) return null;
    final kind = (json['kind'] ?? 'local').toString().trim();
    final name = (json['displayName'] ?? '').toString().trim();
    final address = (json['address'] ?? '').toString().trim();
    if (name.isEmpty && address.isEmpty) return null;
    return NsfwVaultBoundFolder(
      sourceId: sourceId,
      kind: kind.isEmpty ? 'local' : kind,
      displayName: name.isNotEmpty ? name : address,
      address: address,
      rootPath: (json['rootPath'] ?? '').toString().trim(),
      addedAtMs: (json['addedAtMs'] as num?)?.toInt() ?? 0,
      lastScannedAtMs: (json['lastScannedAtMs'] as num?)?.toInt(),
      lastAddedCount: (json['lastAddedCount'] as num?)?.toInt(),
      lastUpdatedCount: (json['lastUpdatedCount'] as num?)?.toInt(),
    );
  }
}

/// Summary returned after linking or rescanning a folder in the Privacy Vault.
@immutable
class NsfwVaultLinkResult {
  const NsfwVaultLinkResult({
    required this.folder,
    required this.added,
    required this.updated,
  });

  final NsfwVaultBoundFolder folder;
  final int added;
  final int updated;
}

/// Normalizes a local filesystem path for stable deduplication across slashes.
String normalizeVaultLocalPath(String raw) {
  var s = raw.trim().replaceAll('\\', '/');
  while (s.length > 1 && s.endsWith('/')) {
    if (s.length == 3 && s[1] == ':') break;
    s = s.substring(0, s.length - 1);
  }
  return s;
}

/// Joins a saved source's `rootPath` and a picked `subfolderPath` cleanly.
String joinVaultRemotePath(String baseRoot, String subfolder) {
  final parts = <String>[
    ...baseRoot
        .split(RegExp(r'[\\/]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '.' && s != '..'),
    ...subfolder
        .split(RegExp(r'[\\/]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != '.' && s != '..'),
  ];
  return parts.join('/');
}

/// Extracts a human-friendly leaf folder name from any local or remote path.
String vaultFolderLeafName(String path, {String fallback = 'Folder'}) {
  final leaf = path
      .split(RegExp(r'[\\/]'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .lastOrNull;
  return (leaf == null || leaf.isEmpty) ? fallback : leaf;
}

/// Whether a [FiraSource] kind supports `browseSavedSource` subfolder picking.
bool isVaultBrowseableSourceKind(String kind) => const {
  'local',
  'smb',
  'webdav',
  'nfs',
  'sftp',
  'ftp',
}.contains(kind.trim().toLowerCase());

/// Manages Privacy Vault local & NAS bound folders and bridges them to Fira Core.
class NsfwVaultSourcesNotifier extends Notifier<List<NsfwVaultBoundFolder>> {
  static const String _fileName = 'vault_bound_folders.json';
  Future<void>? _hydrateFuture;

  @override
  List<NsfwVaultBoundFolder> build() {
    _hydrateFuture = _hydrate();
    return const [];
  }

  Future<void> _hydrate() async {
    final loaded = await _readFromDisk();
    if (!ref.mounted) return;
    if (loaded.isNotEmpty && state.isEmpty) {
      state = loaded;
    }
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
  }

  Future<List<NsfwVaultBoundFolder>> _readFromDisk() async {
    try {
      final f = await ref.read(nsfwOnlineStoreProvider).stateFile(_fileName);
      if (f == null || !f.existsSync()) return const [];
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => NsfwVaultBoundFolder.fromJson(Map<String, dynamic>.from(e)))
          .whereType<NsfwVaultBoundFolder>()
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<void> _persist(List<NsfwVaultBoundFolder> list) async {
    try {
      final f = await ref.read(nsfwOnlineStoreProvider).stateFile(_fileName);
      if (f == null) return;
      if (list.isEmpty) {
        if (f.existsSync()) f.deleteSync();
        return;
      }
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert(
          list.map((e) => e.toJson()).toList(growable: false),
        ),
        flush: true,
      );
      tmp.renameSync(f.path);
    } catch (_) {}
  }

  Future<void> _upsertBinding(NsfwVaultBoundFolder folder) async {
    final next = [
      folder,
      ...state.where((e) => e.sourceId != folder.sourceId),
    ];
    state = List.unmodifiable(next);
    await _persist(state);
  }

  /// Reconciles persisted bindings against live `core.listSources()` and
  /// `core.getSourceNsfw(id)` so sources marked NSFW anywhere appear in Vault.
  Future<void> syncFromCore(FiraCoreService core) async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    final liveSources = await core.listSources();
    if (!ref.mounted) return;
    final byId = <int, NsfwVaultBoundFolder>{
      for (final b in state) b.sourceId: b,
    };
    final now = DateTime.now().millisecondsSinceEpoch;
    final reconciled = <NsfwVaultBoundFolder>[];
    for (final src in liveSources) {
      bool isNsfw = false;
      try {
        isNsfw = await core.getSourceNsfw(src.id);
      } catch (_) {
        isNsfw = byId.containsKey(src.id);
      }
      if (!isNsfw) continue;
      final existing = byId[src.id];
      final primaryAddress = src.addresses.isNotEmpty ? src.addresses.first : '';
      reconciled.add(
        NsfwVaultBoundFolder(
          sourceId: src.id,
          kind: src.kind,
          displayName: src.name,
          address: primaryAddress,
          rootPath: src.rootPath,
          addedAtMs: existing?.addedAtMs ?? now,
          lastScannedAtMs: src.lastScannedAt ?? existing?.lastScannedAtMs,
          lastAddedCount: existing?.lastAddedCount,
          lastUpdatedCount: existing?.lastUpdatedCount,
        ),
      );
    }
    if (!ref.mounted) return;
    state = List.unmodifiable(reconciled);
    await _persist(state);
  }

  /// Links a local directory into the Privacy Vault, marks it `is_nsfw = true`
  /// BEFORE scanning so files never leak into the normal Library, scans it,
  /// and persists the binding for 1-tap Rescan.
  Future<NsfwVaultLinkResult> linkLocalFolder(
    FiraCoreService core,
    String folderPath,
  ) async {
    await _ensureHydrated();
    final trimmed = folderPath.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Folder path cannot be empty');
    }
    final normalized = normalizeVaultLocalPath(trimmed);
    final leaf = vaultFolderLeafName(trimmed, fallback: 'Local Vault');

    final existingSources = await core.listSources();
    FiraSource? match;
    for (final s in existingSources) {
      if (s.kind.toLowerCase() != 'local') continue;
      final primary = s.addresses.isNotEmpty ? s.addresses.first : '';
      if (normalizeVaultLocalPath(primary).toLowerCase() ==
              normalized.toLowerCase() &&
          s.rootPath.trim().isEmpty) {
        match = s;
        break;
      }
    }

    final int sourceId;
    final String displayName;
    if (match != null) {
      sourceId = match.id;
      displayName = match.name;
    } else {
      final createdId = await core.addSource(
        kind: 'local',
        name: leaf,
        address: trimmed,
      );
      if (createdId == null || createdId <= 0) {
        throw StateError('Failed to register local vault source');
      }
      sourceId = createdId;
      displayName = leaf;
    }

    // Mark NSFW BEFORE scanning so ingested items never flash in normal Home/Library.
    await core.setSourceNsfw(sourceId, true);
    final (added, updated) = await core.scanSource(sourceId);
    final now = DateTime.now().millisecondsSinceEpoch;
    final binding = NsfwVaultBoundFolder(
      sourceId: sourceId,
      kind: 'local',
      displayName: displayName,
      address: trimmed,
      addedAtMs: now,
      lastScannedAtMs: now,
      lastAddedCount: added,
      lastUpdatedCount: updated,
    );
    if (ref.mounted) {
      await _upsertBinding(binding);
    }
    return NsfwVaultLinkResult(
      folder: binding,
      added: added,
      updated: updated,
    );
  }

  /// Links either an entire saved NAS/local source OR a chosen subfolder of it
  /// into the Privacy Vault (creating a dedicated NSFW child source for the
  /// subfolder so the parent source stays untouched).
  Future<NsfwVaultLinkResult> linkSavedSourceFolder(
    FiraCoreService core,
    FiraSource source, {
    String subfolderPath = '',
  }) async {
    await _ensureHydrated();
    final cleanSub = joinVaultRemotePath('', subfolderPath);
    final primaryAddr = source.addresses.isNotEmpty ? source.addresses.first : '';
    final int targetSourceId;
    final String displayName;
    final String effectiveRoot;

    if (cleanSub.isEmpty) {
      targetSourceId = source.id;
      displayName = source.name;
      effectiveRoot = source.rootPath;
    } else {
      effectiveRoot = joinVaultRemotePath(source.rootPath, cleanSub);
      final leaf = vaultFolderLeafName(cleanSub, fallback: source.name);
      final existingSources = await core.listSources();
      FiraSource? existingChild;
      for (final s in existingSources) {
        final sAddr = s.addresses.isNotEmpty ? s.addresses.first : '';
        if (s.kind.toLowerCase() == source.kind.toLowerCase() &&
            sAddr.toLowerCase() == primaryAddr.toLowerCase() &&
            joinVaultRemotePath('', s.rootPath).toLowerCase() ==
                effectiveRoot.toLowerCase()) {
          existingChild = s;
          break;
        }
      }
      if (existingChild != null) {
        targetSourceId = existingChild.id;
        displayName = existingChild.name;
      } else {
        final childName = '${source.name} / $leaf';
        final createdId = await core.addSource(
          kind: source.kind,
          name: childName,
          address: primaryAddr,
          extraAddresses: source.addresses.length > 1
              ? source.addresses.sublist(1)
              : const [],
          rootPath: effectiveRoot,
          username: source.username,
          credentialRef: source.credentialRef,
          allowInsecureTls: source.allowInsecureTls,
        );
        if (createdId == null || createdId <= 0) {
          throw StateError('Failed to register NAS subfolder vault source');
        }
        targetSourceId = createdId;
        displayName = childName;
      }
    }

    await core.setSourceNsfw(targetSourceId, true);
    final (added, updated) = await core.scanSource(targetSourceId);
    final now = DateTime.now().millisecondsSinceEpoch;
    final binding = NsfwVaultBoundFolder(
      sourceId: targetSourceId,
      kind: source.kind,
      displayName: displayName,
      address: primaryAddr,
      rootPath: effectiveRoot,
      addedAtMs: now,
      lastScannedAtMs: now,
      lastAddedCount: added,
      lastUpdatedCount: updated,
    );
    if (ref.mounted) {
      await _upsertBinding(binding);
    }
    return NsfwVaultLinkResult(
      folder: binding,
      added: added,
      updated: updated,
    );
  }

  /// Rescans a single bound vault folder and updates its scan metadata.
  Future<NsfwVaultLinkResult> rescanFolder(
    FiraCoreService core,
    NsfwVaultBoundFolder folder,
  ) async {
    await _ensureHydrated();
    final (added, updated) = await core.scanSource(folder.sourceId);
    final now = DateTime.now().millisecondsSinceEpoch;
    final refreshed = folder.copyWith(
      lastScannedAtMs: now,
      lastAddedCount: added,
      lastUpdatedCount: updated,
    );
    if (ref.mounted) {
      await _upsertBinding(refreshed);
    }
    return NsfwVaultLinkResult(
      folder: refreshed,
      added: added,
      updated: updated,
    );
  }

  /// Rescans every bound folder in sequence and returns total `(added, updated)`.
  Future<(int added, int updated)> rescanAll(FiraCoreService core) async {
    await _ensureHydrated();
    var totalAdded = 0;
    var totalUpdated = 0;
    final snapshot = List<NsfwVaultBoundFolder>.from(state);
    for (final folder in snapshot) {
      try {
        final res = await rescanFolder(core, folder);
        totalAdded += res.added;
        totalUpdated += res.updated;
      } catch (_) {}
    }
    return (totalAdded, totalUpdated);
  }

  /// Unbinds a folder from the Privacy Vault and restores its source & items
  /// back to the normal Library (`setSourceNsfw(sourceId, false)`).
  Future<void> unbindFolder(
    FiraCoreService core,
    int sourceId, {
    bool restoreToNormalLibrary = true,
  }) async {
    await _ensureHydrated();
    if (restoreToNormalLibrary) {
      await core.setSourceNsfw(sourceId, false);
    }
    if (!ref.mounted) return;
    state = state.where((e) => e.sourceId != sourceId).toList(growable: false);
    await _persist(state);
  }

  /// Moves selected normal library items into the PIN-locked Privacy Vault.
  Future<int> moveLibraryItemsToVault(
    FiraCoreService core,
    Iterable<int> itemIds,
  ) async {
    var moved = 0;
    for (final id in itemIds) {
      await core.setItemNsfw(id, true);
      moved++;
    }
    return moved;
  }

  /// Clears locally persisted bound-folder records (used on full vault wipe).
  Future<void> clearAll() async {
    await _ensureHydrated();
    if (!ref.mounted) return;
    state = const [];
    await _persist(state);
  }
}

final nsfwVaultBoundFoldersProvider =
    NotifierProvider<NsfwVaultSourcesNotifier, List<NsfwVaultBoundFolder>>(
      NsfwVaultSourcesNotifier.new,
    );
