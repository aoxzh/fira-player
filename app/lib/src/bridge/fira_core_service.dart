// Rust 核心桥接服务门面与 Riverpod 状态。
//
// 当原生 FFI 动态库已加载时（真机 / 桌面运行）直接调用 `fira-bridge`（SQLite WAL +
// 127.0.0.1 回环 HTTP Range 代理 + VFS）；在无动态库的纯 Dart Widget 测试环境中优雅降级，
// 保证所有 UI 组件测试零耦合通过。

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../rust/api.dart' as rust_api;
import '../rust/frb_generated.dart';

/// 媒体源视图模型。
class FiraSource {
  const FiraSource({
    required this.id,
    required this.kind,
    required this.name,
    required this.addresses,
    required this.rootPath,
    required this.enabled,
    this.lastScannedAt,
    this.lastScanError,
  });

  final int id;
  final String kind;
  final String name;
  final List<String> addresses;
  final String rootPath;
  final bool enabled;
  final int? lastScannedAt;
  final String? lastScanError;

  factory FiraSource.fromDto(rust_api.SourceDto dto) => FiraSource(
    id: dto.id,
    kind: dto.kind,
    name: dto.name,
    addresses: dto.addresses,
    rootPath: dto.rootPath,
    enabled: dto.enabled,
    lastScannedAt: dto.lastScannedAt,
    lastScanError: dto.lastScanError,
  );
}

/// 局域网发现的 NAS 服务。
class FiraDiscoveredService {
  const FiraDiscoveredService({
    required this.kind,
    required this.name,
    required this.host,
    this.hostname,
    required this.port,
    this.path,
    required this.via,
  });

  final String kind;
  final String name;
  final String host;
  final String? hostname;
  final int port;
  final String? path;
  final String via;

  factory FiraDiscoveredService.fromDto(rust_api.DiscoveredServiceDto dto) =>
      FiraDiscoveredService(
        kind: dto.kind,
        name: dto.name,
        host: dto.host,
        hostname: dto.hostname,
        port: dto.port,
        path: dto.path,
        via: dto.via,
      );
}

/// 海报墙影视条目。
class FiraMediaItem {
  const FiraMediaItem({
    required this.id,
    required this.uid,
    required this.kind,
    this.parentId,
    this.seasonNo,
    this.episodeNo,
    required this.title,
    this.originalTitle,
    this.year,
    this.overview,
    this.rating,
    required this.durationMs,
    this.posterPath,
    this.backdropPath,
    this.resolutionBadge,
    this.hdrBadge,
    this.videoCodec,
    required this.positionMs,
    required this.isWatched,
    required this.isFavorite,
    required this.childCount,
  });

  final int id;
  final String uid;
  final String kind;
  final int? parentId;
  final int? seasonNo;
  final int? episodeNo;
  final String title;
  final String? originalTitle;
  final int? year;
  final String? overview;
  final double? rating;
  final int durationMs;
  final String? posterPath;
  final String? backdropPath;
  final String? resolutionBadge;
  final String? hdrBadge;
  final String? videoCodec;
  final int positionMs;
  final bool isWatched;
  final bool isFavorite;
  final int childCount;

  double get progressFraction {
    if (durationMs <= 0) return 0;
    return (positionMs / durationMs).clamp(0.0, 1.0);
  }

  factory FiraMediaItem.fromDto(rust_api.MediaItemDto dto) => FiraMediaItem(
    id: dto.id,
    uid: dto.uid,
    kind: dto.kind,
    parentId: dto.parentId,
    seasonNo: dto.seasonNo,
    episodeNo: dto.episodeNo,
    title: dto.title,
    originalTitle: dto.originalTitle,
    year: dto.year,
    overview: dto.overview,
    rating: dto.rating,
    durationMs: dto.durationMs.toInt(),
    posterPath: dto.posterPath,
    backdropPath: dto.backdropPath,
    resolutionBadge: dto.resolutionBadge,
    hdrBadge: dto.hdrBadge,
    videoCodec: dto.videoCodec,
    positionMs: dto.positionMs.toInt(),
    isWatched: dto.isWatched,
    isFavorite: dto.isFavorite,
    childCount: dto.childCount,
  );
}

/// 外挂字幕目标。
class FiraExternalSubtitle {
  const FiraExternalSubtitle({
    required this.title,
    this.language,
    required this.format,
    required this.uri,
  });

  final String title;
  final String? language;
  final String format;
  final String uri;
}

/// 播放器打开目标（本机直通路径或 127.0.0.1 Rust 回环 Range 代理 URL）。
class FiraPlaybackTarget {
  const FiraPlaybackTarget({
    required this.itemId,
    required this.itemUid,
    required this.title,
    this.subtitle,
    required this.uri,
    required this.viaProxy,
    required this.container,
    required this.sizeBytes,
    required this.resumePositionMs,
    required this.durationMs,
    this.externalSubtitles = const [],
  });

  final int itemId;
  final String itemUid;
  final String title;
  final String? subtitle;
  final String uri;
  final bool viaProxy;
  final String container;
  final int sizeBytes;
  final int resumePositionMs;
  final int durationMs;
  final List<FiraExternalSubtitle> externalSubtitles;

  factory FiraPlaybackTarget.directFile(String path) {
    final name = path.split(RegExp(r'[/\\]')).last;
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    return FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'direct:$path',
      title: name,
      uri: path,
      viaProxy: false,
      container: ext,
      sizeBytes: 0,
      resumePositionMs: 0,
      durationMs: 0,
    );
  }

  factory FiraPlaybackTarget.fromDto(rust_api.PlaybackTargetDto dto) =>
      FiraPlaybackTarget(
        itemId: dto.itemId,
        itemUid: dto.itemUid,
        title: dto.title,
        subtitle: dto.subtitle,
        uri: dto.uri,
        viaProxy: dto.viaProxy,
        container: dto.container,
        sizeBytes: dto.sizeBytes.toInt(),
        resumePositionMs: dto.resumePositionMs.toInt(),
        durationMs: dto.durationMs.toInt(),
        externalSubtitles: dto.externalSubtitles
            .map(
              (s) => FiraExternalSubtitle(
                title: s.title,
                language: s.language,
                format: s.format,
                uri: s.uri,
              ),
            )
            .toList(),
      );
}

/// Fira 核心门面。
class FiraCoreService {
  bool _initialized = false;
  bool _nativeAvailable = false;
  int? _proxyPort;

  bool get nativeAvailable => _nativeAvailable;
  int? get proxyPort => _proxyPort;

  Future<void> ensureInitialized() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await RustLib.init();
      final dir = await getApplicationSupportDirectory();
      _proxyPort = await rust_api.initCore(dataDir: dir.path);
      _nativeAvailable = true;
    } catch (e) {
      debugPrint('FiraCore native bridge unavailable (fallback mode): $e');
      _nativeAvailable = false;
    }
  }

  Future<List<FiraSource>> listSources() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final dtos = await rust_api.listSources();
    return dtos.map(FiraSource.fromDto).toList();
  }

  Future<int?> addSource({
    required String kind,
    required String name,
    required String address,
    String rootPath = '',
    String? username,
    String? password,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    String? credRef;
    if (password != null && password.isNotEmpty) {
      credRef = 'src_${DateTime.now().microsecondsSinceEpoch}';
      await rust_api.setCredential(credentialRef: credRef, secret: password);
    }
    return rust_api.addSource(
      kind: kind,
      name: name,
      address: address,
      rootPath: rootPath,
      username: username,
      credentialRef: credRef,
    );
  }

  Future<void> deleteSource(int sourceId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.deleteSource(sourceId: sourceId);
  }

  Future<(int added, int updated)> scanSource(
    int sourceId, {
    bool probeHeaders = true,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return (0, 0);
    final stats = await rust_api.scanSource(
      sourceId: sourceId,
      probeHeaders: probeHeaders,
    );
    return (stats.added.toInt(), stats.updated.toInt());
  }

  Future<List<FiraDiscoveredService>> discoverLan({
    int timeoutMs = 2500,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.discoverLan(timeoutMs: BigInt.from(timeoutMs));
    return list.map(FiraDiscoveredService.fromDto).toList();
  }

  Future<List<FiraMediaItem>> listContinueWatching({int limit = 12}) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.listContinueWatching(limit: limit);
    return list.map(FiraMediaItem.fromDto).toList();
  }

  Future<List<FiraMediaItem>> listMedia({
    String? kind,
    int limit = 100,
    int offset = 0,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.listMedia(
      kind: kind,
      limit: limit,
      offset: offset,
    );
    return list.map(FiraMediaItem.fromDto).toList();
  }

  Future<List<FiraMediaItem>> searchMedia(
    String query, {
    int limit = 50,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable || query.trim().isEmpty) return const [];
    final list = await rust_api.searchMedia(query: query, limit: limit);
    return list.map(FiraMediaItem.fromDto).toList();
  }

  Future<FiraPlaybackTarget?> resolvePlayback(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    final dto = await rust_api.resolvePlayback(itemId: itemId);
    return FiraPlaybackTarget.fromDto(dto);
  }

  Future<void> saveWatchProgress({
    required String itemUid,
    required int positionMs,
    required int durationMs,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemUid.startsWith('direct:')) return;
    await rust_api.saveWatchProgress(
      itemUid: itemUid,
      positionMs: BigInt.from(positionMs),
      durationMs: BigInt.from(durationMs),
    );
  }
}

final firaCoreProvider = Provider<FiraCoreService>((ref) => FiraCoreService());

/// 刷新信号：扫库、增删源或保存进度后自增触发海报墙刷新。
final libraryRefreshTickProvider =
    NotifierProvider<LibraryRefreshTickNotifier, int>(
      LibraryRefreshTickNotifier.new,
    );

class LibraryRefreshTickNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

final sourcesProvider = FutureProvider<List<FiraSource>>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).listSources();
});

final continueWatchingProvider = FutureProvider<List<FiraMediaItem>>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).listContinueWatching();
});

final libraryMediaProvider = FutureProvider.family<List<FiraMediaItem>, String?>(
  (ref, kind) async {
    ref.watch(libraryRefreshTickProvider);
    return ref.read(firaCoreProvider).listMedia(kind: kind);
  },
);
