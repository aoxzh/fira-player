// Rust 核心桥接服务门面与 Riverpod 状态。
//
// 当原生 FFI 动态库已加载时（真机 / 桌面运行）直接调用 `fira-bridge`（SQLite WAL +
// 127.0.0.1 回环 HTTP Range 代理 + VFS）；在无动态库的纯 Dart Widget 测试环境中优雅降级，
// 保证所有 UI 组件测试零耦合通过。

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge.dart' show Int64List;
import 'package:path_provider/path_provider.dart';

import '../rust/api.dart' as rust_api;
import '../rust/frb_generated.dart';
import 'fira_library_bridge_ext.dart';
import 'fira_media_extra_metadata.dart' show kFiraQueryMediaOverlayPrefix;
import 'fira_rpc_v056_models.dart';

export 'fira_library_bridge_ext.dart'
    show PlaybackDeliveryContext, extractLoopbackProxyCredentialToken;
export 'fira_rpc_v056_models.dart';

/// 单影片可选多版本文件条目（如 4K Remux 与 1080p，来自 `listItemVersions`）。
class FiraMediaVersion {
  const FiraMediaVersion({
    required this.itemId,
    required this.fileId,
    required this.sourceId,
    required this.sourceName,
    required this.sourceKind,
    required this.isLocal,
    required this.isLanDirect,
    required this.path,
    required this.versionLabel,
    required this.qualityScore,
    required this.container,
    this.width,
    this.height,
    this.resolution,
    required this.hdrType,
    this.videoCodec,
    required this.sizeBytes,
    required this.durationMs,
    this.bitrateBps,
    this.dvProfile,
    this.dvCompatId,
  });

  final int itemId;
  final int fileId;
  final int sourceId;
  final String sourceName;
  final String sourceKind;
  final bool isLocal;
  final bool isLanDirect;
  final String path;
  final String versionLabel;
  final int qualityScore;
  final String container;
  final int? width;
  final int? height;
  final String? resolution;
  final String hdrType;
  final String? videoCodec;
  final int sizeBytes;
  final int durationMs;
  final int? bitrateBps;
  final int? dvProfile;
  final int? dvCompatId;

  factory FiraMediaVersion.fromDto(rust_api.MediaVersionDto dto) =>
      FiraMediaVersion(
        itemId: dto.itemId,
        fileId: dto.fileId,
        sourceId: dto.sourceId,
        sourceName: dto.sourceName,
        sourceKind: dto.sourceKind,
        isLocal: dto.isLocal,
        isLanDirect: dto.isLanDirect,
        path: dto.path,
        versionLabel: dto.versionLabel,
        qualityScore: dto.qualityScore,
        container: dto.container,
        width: dto.width,
        height: dto.height,
        resolution: dto.resolution,
        hdrType: dto.hdrType,
        videoCodec: dto.videoCodec,
        sizeBytes: dto.sizeBytes.toInt(),
        durationMs: dto.durationMs.toInt(),
        bitrateBps: dto.bitrateBps?.toInt(),
        dvProfile: dto.dvProfile,
        dvCompatId: dto.dvCompatId,
      );
}

/// 影视演职员条目（来自 `listItemCredits`，LIB-08）。
class FiraItemCredit {
  const FiraItemCredit({
    required this.personId,
    required this.name,
    this.originalName,
    this.tmdbId,
    this.profileImagePath,
    required this.role,
    this.characterName,
    required this.position,
  });

  final int personId;
  final String name;
  final String? originalName;
  final int? tmdbId;
  final String? profileImagePath;
  final String role;
  final String? characterName;
  final int position;

  factory FiraItemCredit.fromDto(rust_api.ItemCreditDto dto) => FiraItemCredit(
    personId: dto.personId,
    name: dto.name,
    originalName: dto.originalName,
    tmdbId: dto.tmdbId,
    profileImagePath: dto.profileImagePath,
    role: dto.role,
    characterName: dto.characterName,
    position: dto.position,
  );
}

/// 演职员参演作品记录（来自 `getPersonDetail`，LIB-08）。
class FiraPersonCreditItem {
  const FiraPersonCreditItem({
    required this.item,
    required this.role,
    this.characterName,
  });

  final FiraMediaItem item;
  final String role;
  final String? characterName;

  factory FiraPersonCreditItem.fromDto(rust_api.PersonCreditItemDto dto) =>
      FiraPersonCreditItem(
        item: FiraMediaItem.fromDto(dto.item),
        role: dto.role,
        characterName: dto.characterName,
      );
}

/// 演职员详情及其本机片库作品列表（来自 `getPersonDetail`，LIB-08）。
class FiraPersonDetail {
  const FiraPersonDetail({
    required this.id,
    required this.name,
    this.originalName,
    this.tmdbId,
    this.biography,
    this.profileImagePath,
    this.roles = const [],
    this.credits = const [],
  });

  final int id;
  final String name;
  final String? originalName;
  final int? tmdbId;
  final String? biography;
  final String? profileImagePath;
  final List<String> roles;
  final List<FiraPersonCreditItem> credits;

  factory FiraPersonDetail.fromDto(rust_api.PersonDetailDto dto) =>
      FiraPersonDetail(
        id: dto.id,
        name: dto.name,
        originalName: dto.originalName,
        tmdbId: dto.tmdbId,
        biography: dto.biography,
        profileImagePath: dto.profileImagePath,
        roles: dto.roles,
        credits: dto.credits.map(FiraPersonCreditItem.fromDto).toList(),
      );
}

/// 进度条缩略图预览帧（支持 BIF JPEG 字节或 WebVTT 雪碧图裁剪坐标）。
class FiraTrickplayFrame {
  const FiraTrickplayFrame({
    required this.kind,
    required this.timestampMs,
    this.jpegBytes,
    this.imageUrl,
    this.x = 0,
    this.y = 0,
    this.w = 0,
    this.h = 0,
  });

  final String kind;
  final int timestampMs;
  final Uint8List? jpegBytes;
  final String? imageUrl;
  final int x;
  final int y;
  final int w;
  final int h;

  factory FiraTrickplayFrame.fromDto(rust_api.TrickplayFrameDto dto) =>
      FiraTrickplayFrame(
        kind: dto.kind,
        timestampMs: dto.timestampMs.toInt(),
        jpegBytes: dto.jpegBytes,
        imageUrl: dto.imageUrl,
        x: dto.x,
        y: dto.y,
        w: dto.w,
        h: dto.h,
      );
}

/// 持久化片头/片尾跳过区间（ENR-08）。
class FiraIntroSegment {
  const FiraIntroSegment({
    required this.id,
    required this.itemStableId,
    required this.kind,
    required this.startMs,
    required this.endMs,
    required this.source,
    required this.confidence,
    required this.updatedAt,
  });

  final int id;
  final String itemStableId;
  final String kind;
  final int startMs;
  final int endMs;
  final String source;
  final double confidence;
  final int updatedAt;

  factory FiraIntroSegment.fromDto(rust_api.IntroSegmentDto dto) =>
      FiraIntroSegment(
        id: dto.id,
        itemStableId: dto.itemStableId,
        kind: dto.kind,
        startMs: dto.startMs.toInt(),
        endMs: dto.endMs.toInt(),
        source: dto.source,
        confidence: dto.confidence,
        updatedAt: dto.updatedAt,
      );
}

/// 媒体源视图模型。
class FiraSource {
  const FiraSource({
    required this.id,
    required this.kind,
    required this.name,
    required this.addresses,
    required this.rootPath,
    this.username,
    this.credentialRef,
    required this.enabled,
    this.scanMode = 'all',
    this.allowInsecureTls = false,
    this.lastScannedAt,
    this.lastScanError,
  });

  final int id;
  final String kind;
  final String name;
  final List<String> addresses;
  final String rootPath;
  final String? username;
  final String? credentialRef;
  final bool enabled;

  /// Source scan mode: `"all"` | `"selected"` | `"on_demand"`.
  final String scanMode;

  /// Opt-in bypass for self-signed/untrusted HTTPS TLS certificates (default `false`).
  final bool allowInsecureTls;
  final int? lastScannedAt;
  final String? lastScanError;

  bool get hasSavedCredential =>
      credentialRef != null && credentialRef!.trim().isNotEmpty;

  factory FiraSource.fromDto(rust_api.SourceDto dto) => FiraSource(
    id: dto.id,
    kind: dto.kind,
    name: dto.name,
    addresses: dto.addresses,
    rootPath: dto.rootPath,
    username: dto.username,
    credentialRef: dto.credentialRef,
    enabled: dto.enabled,
    scanMode: dto.scanMode,
    allowInsecureTls: dto.allowInsecureTls,
    lastScannedAt: dto.lastScannedAt,
    lastScanError: dto.lastScanError,
  );
}

/// 服务器共享 / 导出条目（SMB 共享名或 NFS 导出路径）。
class FiraSourceShare {
  const FiraSourceShare({required this.name, this.comment = ''});

  final String name;
  final String comment;

  factory FiraSourceShare.fromDto(rust_api.SourceShareDto dto) =>
      FiraSourceShare(name: dto.name, comment: dto.comment);
}

/// 远端目录浏览里的单条视频文件。
class FiraRemoteVideoEntry {
  const FiraRemoteVideoEntry({
    required this.name,
    required this.path,
    required this.size,
    required this.mtimeMs,
    required this.imported,
  });

  final String name;
  final String path;
  final int size;
  final int mtimeMs;
  final bool imported;

  factory FiraRemoteVideoEntry.fromDto(rust_api.RemoteVideoEntryDto dto) =>
      FiraRemoteVideoEntry(
        name: dto.name,
        path: dto.path,
        size: dto.size.toInt(),
        mtimeMs: dto.mtimeMs,
        imported: dto.imported,
      );
}

/// 远端一层目录浏览结果。
class FiraSourceListing {
  const FiraSourceListing({
    this.folders = const [],
    this.videoFiles = 0,
    this.files = const [],
    this.importedFolders = const [],
  });

  final List<String> folders;
  final int videoFiles;
  final List<FiraRemoteVideoEntry> files;
  final List<String> importedFolders;

  factory FiraSourceListing.fromDto(rust_api.SourceListingDto dto) =>
      FiraSourceListing(
        folders: dto.folders,
        videoFiles: dto.videoFiles,
        files: dto.files.map(FiraRemoteVideoEntry.fromDto).toList(),
        importedFolders: dto.importedFolders,
      );
}

/// 局域网发现的 NAS 服务。
class FiraPluginInfo {
  const FiraPluginInfo({
    required this.id,
    required this.name,
    required this.version,
    required this.author,
    this.homepage,
    required this.kinds,
    required this.runtime,
    required this.enabled,
    required this.capabilities,
    required this.domains,
    required this.verified,
    required this.installedAt,
    this.loadError,
  });

  final String id;
  final String name;
  final String version;
  final String author;
  final String? homepage;
  final List<String> kinds;
  final String runtime;
  final bool enabled;
  final List<String> capabilities;
  final List<String> domains;
  final bool verified;
  final int installedAt;
  final String? loadError;

  factory FiraPluginInfo.fromDto(rust_api.InstalledPluginDto dto) =>
      FiraPluginInfo(
        id: dto.id,
        name: dto.name,
        version: dto.version,
        author: dto.author,
        homepage: dto.homepage,
        kinds: dto.kinds,
        runtime: dto.runtime,
        enabled: dto.enabled,
        capabilities: dto.capabilities,
        domains: dto.domains,
        verified: dto.verified,
        installedAt: dto.installedAt,
        loadError: dto.loadError,
      );
}

class FiraViewingStats {
  const FiraViewingStats({
    this.totalMovies = 0,
    this.totalSeries = 0,
    this.totalEpisodes = 0,
    this.watchedCount = 0,
    this.favoriteCount = 0,
    this.totalWatchMs = 0,
    this.totalLibraryBytes = 0,
    this.uhd4kCount = 0,
    this.hdrCount = 0,
    this.recentWatched = const [],
  });

  final int totalMovies;
  final int totalSeries;
  final int totalEpisodes;
  final int watchedCount;
  final int favoriteCount;
  final int totalWatchMs;
  final int totalLibraryBytes;
  final int uhd4kCount;
  final int hdrCount;
  final List<FiraMediaItem> recentWatched;

  factory FiraViewingStats.fromDto(rust_api.ViewingStatsDto dto) =>
      FiraViewingStats(
        totalMovies: dto.totalMovies.toInt(),
        totalSeries: dto.totalSeries.toInt(),
        totalEpisodes: dto.totalEpisodes.toInt(),
        watchedCount: dto.watchedCount.toInt(),
        favoriteCount: dto.favoriteCount.toInt(),
        totalWatchMs: dto.totalWatchMs.toInt(),
        totalLibraryBytes: dto.totalLibraryBytes.toInt(),
        uhd4kCount: dto.uhd4KCount.toInt(),
        hdrCount: dto.hdrCount.toInt(),
        recentWatched: dto.recentWatched.map(FiraMediaItem.fromDto).toList(),
      );
}

class FiraOfflineDownload {
  const FiraOfflineDownload({
    required this.itemId,
    required this.itemUid,
    required this.title,
    this.subtitle,
    required this.container,
    this.posterPath,
    required this.localPath,
    required this.status,
    required this.bytesDone,
    required this.bytesTotal,
    this.error,
    required this.updatedAt,
  });

  final int itemId;
  final String itemUid;
  final String title;
  final String? subtitle;
  final String container;
  final String? posterPath;
  final String localPath;
  final String status;
  final int bytesDone;
  final int bytesTotal;
  final String? error;
  final int updatedAt;

  bool get isActive => status == 'queued' || status == 'downloading';
  bool get isPaused => status == 'paused';

  factory FiraOfflineDownload.fromDto(rust_api.OfflineDownloadDto dto) =>
      FiraOfflineDownload(
        itemId: dto.itemId,
        itemUid: dto.itemUid,
        title: dto.title,
        subtitle: dto.subtitle,
        container: dto.container,
        posterPath: dto.posterPath,
        localPath: dto.localPath,
        status: dto.status,
        bytesDone: dto.bytesDone.toInt(),
        bytesTotal: dto.bytesTotal.toInt(),
        error: dto.error,
        updatedAt: dto.updatedAt,
      );

  factory FiraOfflineDownload.fromJson(Map<String, dynamic> map) =>
      FiraOfflineDownload(
        itemId: (map['item_id'] as num?)?.toInt() ?? 0,
        itemUid: (map['item_uid'] as String?) ?? '',
        title: (map['title'] as String?) ?? '',
        subtitle: map['subtitle'] as String?,
        container: (map['container'] as String?) ?? '',
        posterPath: map['poster_path'] as String?,
        localPath: (map['local_path'] as String?) ?? '',
        status: (map['status'] as String?) ?? 'queued',
        bytesDone: (map['bytes_done'] as num?)?.toInt() ?? 0,
        bytesTotal: (map['bytes_total'] as num?)?.toInt() ?? 0,
        error: map['error'] as String?,
        updatedAt: (map['updated_at'] as num?)?.toInt() ?? 0,
      );
}

class FiraOfflineStorage {
  const FiraOfflineStorage({
    this.usedBytes = 0,
    this.reservedBytes = 0,
    this.quotaMb = 20480,
    this.completedCount = 0,
    this.activeCount = 0,
  });

  final int usedBytes;
  final int reservedBytes;
  final int quotaMb;
  final int completedCount;
  final int activeCount;

  int get totalCommittedBytes => usedBytes + reservedBytes;

  factory FiraOfflineStorage.fromDto(
    rust_api.OfflineStorageDto dto, {
    int reservedBytes = 0,
  }) => FiraOfflineStorage(
    usedBytes: dto.usedBytes.toInt(),
    reservedBytes: reservedBytes,
    quotaMb: dto.quotaMb.toInt(),
    completedCount: dto.completedCount.toInt(),
    activeCount: dto.activeCount.toInt(),
  );

  factory FiraOfflineStorage.fromJson(Map<String, dynamic> json) =>
      FiraOfflineStorage(
        usedBytes: (json['used_bytes'] as num?)?.toInt() ?? 0,
        reservedBytes: (json['reserved_bytes'] as num?)?.toInt() ?? 0,
        quotaMb: (json['quota_mb'] as num?)?.toInt() ?? 20480,
        completedCount: (json['completed_count'] as num?)?.toInt() ?? 0,
        activeCount: (json['active_count'] as num?)?.toInt() ?? 0,
      );
}

class FiraDlnaReceiverStatus {
  const FiraDlnaReceiverStatus({
    required this.running,
    required this.friendlyName,
    required this.port,
    this.locationUrl,
    required this.udn,
  });

  final bool running;
  final String friendlyName;
  final int port;
  final String? locationUrl;
  final String udn;

  factory FiraDlnaReceiverStatus.fromDto(rust_api.DlnaReceiverStatusDto dto) =>
      FiraDlnaReceiverStatus(
        running: dto.running,
        friendlyName: dto.friendlyName,
        port: dto.port,
        locationUrl: dto.locationUrl,
        udn: dto.udn,
      );
}

class FiraCollectionSummary {
  const FiraCollectionSummary({
    required this.id,
    required this.uid,
    required this.name,
    required this.description,
    required this.isSmart,
    this.smartRulesJson,
    required this.itemCount,
    this.coverPosterPath,
    required this.updatedAt,
  });

  final int id;
  final String uid;
  final String name;
  final String description;
  final bool isSmart;
  final String? smartRulesJson;
  final int itemCount;
  final String? coverPosterPath;
  final int updatedAt;

  factory FiraCollectionSummary.fromDto(rust_api.CollectionSummaryDto dto) =>
      FiraCollectionSummary(
        id: dto.id,
        uid: dto.uid,
        name: dto.name,
        description: dto.description,
        isSmart: dto.isSmart,
        smartRulesJson: dto.smartRulesJson,
        itemCount: dto.itemCount.toInt(),
        coverPosterPath: dto.coverPosterPath,
        updatedAt: dto.updatedAt,
      );
}

class FiraHealthSummary {
  const FiraHealthSummary({
    this.totalItems = 0,
    this.duplicateGroupCount = 0,
    this.missingPosterCount = 0,
    this.unmatchedMetadataCount = 0,
    this.missingFileCount = 0,
  });

  final int totalItems;
  final int duplicateGroupCount;
  final int missingPosterCount;
  final int unmatchedMetadataCount;
  final int missingFileCount;

  factory FiraHealthSummary.fromDto(rust_api.HealthSummaryDto dto) =>
      FiraHealthSummary(
        totalItems: dto.totalItems.toInt(),
        duplicateGroupCount: dto.duplicateGroupCount.toInt(),
        missingPosterCount: dto.missingPosterCount.toInt(),
        unmatchedMetadataCount: dto.unmatchedMetadataCount.toInt(),
        missingFileCount: dto.missingFileCount.toInt(),
      );
}

class FiraDuplicateVideoEntry {
  const FiraDuplicateVideoEntry({
    required this.itemId,
    required this.fileId,
    required this.sourceId,
    required this.sourceName,
    required this.title,
    required this.path,
    required this.container,
    this.resolutionBadge,
    this.hdrBadge,
    this.videoCodec,
    required this.sizeBytes,
    required this.durationMs,
    required this.qualityScore,
    required this.suggestedKeep,
  });

  final int itemId;
  final int fileId;
  final int sourceId;
  final String sourceName;
  final String title;
  final String path;
  final String container;
  final String? resolutionBadge;
  final String? hdrBadge;
  final String? videoCodec;
  final int sizeBytes;
  final int durationMs;
  final int qualityScore;
  final bool suggestedKeep;

  factory FiraDuplicateVideoEntry.fromDto(
    rust_api.DuplicateVideoEntryDto dto,
  ) => FiraDuplicateVideoEntry(
    itemId: dto.itemId,
    fileId: dto.fileId,
    sourceId: dto.sourceId,
    sourceName: dto.sourceName,
    title: dto.title,
    path: dto.path,
    container: dto.container,
    resolutionBadge: dto.resolutionBadge,
    hdrBadge: dto.hdrBadge,
    videoCodec: dto.videoCodec,
    sizeBytes: dto.sizeBytes.toInt(),
    durationMs: dto.durationMs.toInt(),
    qualityScore: dto.qualityScore,
    suggestedKeep: dto.suggestedKeep,
  );
}

class FiraDuplicateVideoGroup {
  const FiraDuplicateVideoGroup({
    required this.key,
    required this.title,
    this.year,
    required this.keepFileId,
    required this.entries,
  });

  final String key;
  final String title;
  final int? year;
  final int keepFileId;
  final List<FiraDuplicateVideoEntry> entries;

  factory FiraDuplicateVideoGroup.fromDto(
    rust_api.DuplicateVideoGroupDto dto,
  ) => FiraDuplicateVideoGroup(
    key: dto.key,
    title: dto.title,
    year: dto.year,
    keepFileId: dto.keepFileId,
    entries: dto.entries.map(FiraDuplicateVideoEntry.fromDto).toList(),
  );
}

class FiraHealthIssueItem {
  const FiraHealthIssueItem({
    required this.kind,
    required this.itemId,
    this.fileId,
    this.sourceId,
    required this.title,
    this.year,
    required this.path,
    required this.detail,
  });

  final String kind;
  final int itemId;
  final int? fileId;
  final int? sourceId;
  final String title;
  final int? year;
  final String path;
  final String detail;

  factory FiraHealthIssueItem.fromDto(rust_api.HealthIssueItemDto dto) =>
      FiraHealthIssueItem(
        kind: dto.kind,
        itemId: dto.itemId,
        fileId: dto.fileId,
        sourceId: dto.sourceId,
        title: dto.title,
        year: dto.year,
        path: dto.path,
        detail: dto.detail,
      );
}

class FiraNetworkStatus {
  const FiraNetworkStatus({
    required this.isAway,
    required this.manualAway,
    this.currentSsid,
    required this.homeSsids,
  });

  final bool isAway;
  final bool manualAway;
  final String? currentSsid;
  final String homeSsids;

  factory FiraNetworkStatus.fromDto(rust_api.NetworkStatusDto dto) =>
      FiraNetworkStatus(
        isAway: dto.isAway,
        manualAway: dto.manualAway,
        currentSsid: dto.currentSsid,
        homeSsids: dto.homeSsids,
      );
}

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

/// Plex PIN 授权信息。
class FiraPlexPin {
  const FiraPlexPin({
    required this.id,
    required this.code,
    required this.clientIdentifier,
    required this.authUrl,
    required this.expiresIn,
  });

  final int id;
  final String code;
  final String clientIdentifier;
  final String authUrl;
  final int expiresIn;

  factory FiraPlexPin.fromDto(rust_api.PlexPinDto dto) => FiraPlexPin(
    id: dto.id.toInt(),
    code: dto.code,
    clientIdentifier: dto.clientIdentifier,
    authUrl: dto.authUrl,
    expiresIn: dto.expiresIn.toInt(),
  );
}

/// Plex PIN 轮询结果（token 已写入系统钥匙串，仅返回凭据引用）。
class FiraPlexPoll {
  const FiraPlexPoll({
    required this.authorized,
    required this.expiresIn,
    this.credentialRef,
  });

  final bool authorized;
  final int expiresIn;
  final String? credentialRef;

  factory FiraPlexPoll.fromDto(rust_api.PlexPollDto dto) => FiraPlexPoll(
    authorized: dto.authorized,
    expiresIn: dto.expiresIn.toInt(),
    credentialRef: dto.credentialRef,
  );
}

/// plex.tv 发现的 Plex Media Server。
class FiraPlexResource {
  const FiraPlexResource({
    required this.name,
    required this.clientIdentifier,
    required this.owned,
    required this.connections,
    required this.credentialRef,
  });

  final String name;
  final String clientIdentifier;
  final bool owned;
  final List<String> connections;
  final String credentialRef;

  factory FiraPlexResource.fromDto(rust_api.PlexResourceDto dto) =>
      FiraPlexResource(
        name: dto.name,
        clientIdentifier: dto.clientIdentifier,
        owned: dto.owned,
        connections: dto.connections,
        credentialRef: dto.credentialRef,
      );
}

/// 跨设备同步配置（HTTP 令牌只返回是否已保存，绝不回传明文）。
class FiraSyncConfig {
  const FiraSyncConfig({
    this.enabled = false,
    this.channel = 'nas',
    this.sourceId,
    this.sourceName,
    this.httpUrl = '',
    this.httpTokenSaved = false,
    this.deviceId = '',
    this.lastSyncAt,
    this.lastPushed = 0,
    this.lastPulled = 0,
    this.lastApplied = 0,
    this.lastPendingMatch = 0,
    this.pendingMatchCount = 0,
    this.lastError,
  });

  final bool enabled;
  final String channel;
  final int? sourceId;
  final String? sourceName;
  final String httpUrl;
  final bool httpTokenSaved;
  final String deviceId;
  final int? lastSyncAt;
  final int lastPushed;
  final int lastPulled;
  final int lastApplied;
  final int lastPendingMatch;
  final int pendingMatchCount;
  final String? lastError;

  factory FiraSyncConfig.fromDto(
    rust_api.SyncConfigDto dto, {
    int lastPendingMatch = 0,
    int pendingMatchCount = 0,
  }) => FiraSyncConfig(
    enabled: dto.enabled,
    channel: dto.channel,
    sourceId: dto.sourceId?.toInt(),
    sourceName: dto.sourceName,
    httpUrl: dto.httpUrl,
    httpTokenSaved: dto.httpTokenSaved,
    deviceId: dto.deviceId,
    lastSyncAt: dto.lastSyncAt?.toInt(),
    lastPushed: dto.lastPushed.toInt(),
    lastPulled: dto.lastPulled.toInt(),
    lastApplied: dto.lastApplied.toInt(),
    lastPendingMatch: lastPendingMatch,
    pendingMatchCount: pendingMatchCount,
    lastError: dto.lastError,
  );
}

/// 一次跨设备同步执行结果。
class FiraSyncReport {
  const FiraSyncReport({
    this.pushed = 0,
    this.pulled = 0,
    this.applied = 0,
    this.pendingMatch = 0,
    this.watchProgress = 0,
    this.favorites = 0,
    this.settings = 0,
  });

  final int pushed;
  final int pulled;
  final int applied;
  final int pendingMatch;
  final int watchProgress;
  final int favorites;
  final int settings;

  factory FiraSyncReport.fromDto(
    rust_api.SyncReportDto dto, {
    int pendingMatch = 0,
  }) => FiraSyncReport(
    pushed: dto.pushed.toInt(),
    pulled: dto.pulled.toInt(),
    applied: dto.applied.toInt(),
    pendingMatch: pendingMatch,
    watchProgress: dto.watchProgress.toInt(),
    favorites: dto.favorites.toInt(),
    settings: dto.settings.toInt(),
  );
}

/// 扫库后重试回放待匹配同步字段的结果。
class FiraSyncPendingReplayReport {
  const FiraSyncPendingReplayReport({
    this.received = 0,
    this.applied = 0,
    this.pendingMatch = 0,
    this.favorites = 0,
    this.collections = 0,
    this.metadataOverrides = 0,
  });

  final int received;
  final int applied;
  final int pendingMatch;
  final int favorites;
  final int collections;
  final int metadataOverrides;

  factory FiraSyncPendingReplayReport.fromJson(Map<String, dynamic> json) =>
      FiraSyncPendingReplayReport(
        received: (json['received'] as num?)?.toInt() ?? 0,
        applied: (json['applied'] as num?)?.toInt() ?? 0,
        pendingMatch: (json['pending_match'] as num?)?.toInt() ?? 0,
        favorites: (json['favorites'] as num?)?.toInt() ?? 0,
        collections: (json['collections'] as num?)?.toInt() ?? 0,
        metadataOverrides: (json['metadata_overrides'] as num?)?.toInt() ?? 0,
      );
}

/// 是否为 Jellyfin / Emby / Plex 媒体服务器源。
bool isMediaServerKind(String kind) =>
    kind == 'jellyfin' || kind == 'emby' || kind == 'plex';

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

/// 刮削凭据状态（仅布尔值，不回传明文密钥）。
class FiraEnrichConfigStatus {
  const FiraEnrichConfigStatus({
    this.hasTmdbKey = false,
    this.hasBangumiToken = false,
  });

  final bool hasTmdbKey;
  final bool hasBangumiToken;

  factory FiraEnrichConfigStatus.fromDto(rust_api.EnrichConfigStatusDto dto) =>
      FiraEnrichConfigStatus(
        hasTmdbKey: dto.hasTmdbKey,
        hasBangumiToken: dto.hasBangumiToken,
      );
}

/// 刮削统计。
class FiraEnrichStats {
  const FiraEnrichStats({
    this.processed = 0,
    this.autoApplied = 0,
    this.pendingReview = 0,
    this.noMatch = 0,
  });

  final int processed;
  final int autoApplied;
  final int pendingReview;
  final int noMatch;

  factory FiraEnrichStats.fromDto(rust_api.EnrichStatsDto dto) =>
      FiraEnrichStats(
        processed: dto.processed,
        autoApplied: dto.autoApplied,
        pendingReview: dto.pendingReview,
        noMatch: dto.noMatch,
      );
}

/// 刮削待人工确认候选。
class FiraEnrichCandidate {
  const FiraEnrichCandidate({
    required this.id,
    required this.mediaItemId,
    required this.mediaTitle,
    required this.mediaKind,
    required this.provider,
    required this.providerId,
    required this.title,
    this.originalTitle,
    this.year,
    this.overview,
    this.rating,
    this.posterUrl,
    this.backdropUrl,
    required this.confidence,
    required this.status,
  });

  final int id;
  final int mediaItemId;
  final String mediaTitle;
  final String mediaKind;
  final String provider;
  final String providerId;
  final String title;
  final String? originalTitle;
  final int? year;
  final String? overview;
  final double? rating;
  final String? posterUrl;
  final String? backdropUrl;
  final double confidence;
  final String status;

  factory FiraEnrichCandidate.fromDto(rust_api.EnrichCandidateDto dto) =>
      FiraEnrichCandidate(
        id: dto.id,
        mediaItemId: dto.mediaItemId,
        mediaTitle: dto.mediaTitle,
        mediaKind: dto.mediaKind,
        provider: dto.provider,
        providerId: dto.providerId,
        title: dto.title,
        originalTitle: dto.originalTitle,
        year: dto.year,
        overview: dto.overview,
        rating: dto.rating,
        posterUrl: dto.posterUrl,
        backdropUrl: dto.backdropUrl,
        confidence: dto.confidence,
        status: dto.status,
      );
}

/// 媒体流轨道视图模型。
class FiraMediaStream {
  const FiraMediaStream({
    required this.index,
    required this.kind,
    required this.codec,
    this.language,
    this.title,
    this.width,
    this.height,
    this.channels,
    required this.isDefault,
    required this.isForced,
    required this.isExternal,
  });

  final int index;
  final String kind;
  final String codec;
  final String? language;
  final String? title;
  final int? width;
  final int? height;
  final int? channels;
  final bool isDefault;
  final bool isForced;
  final bool isExternal;

  factory FiraMediaStream.fromDto(rust_api.MediaStreamDto dto) =>
      FiraMediaStream(
        index: dto.index,
        kind: dto.kind,
        codec: dto.codec,
        language: dto.language,
        title: dto.title,
        width: dto.width,
        height: dto.height,
        channels: dto.channels,
        isDefault: dto.isDefault,
        isForced: dto.isForced,
        isExternal: dto.isExternal,
      );
}

/// 影视详情视图模型（含分集与轨道清单）。
class FiraMediaDetail {
  const FiraMediaDetail({
    required this.summary,
    this.episodes = const [],
    this.container = '',
    this.fileSize = 0,
    this.streams = const [],
  });

  final FiraMediaItem summary;
  final List<FiraMediaItem> episodes;
  final String container;
  final int fileSize;
  final List<FiraMediaStream> streams;

  factory FiraMediaDetail.fromDto(rust_api.MediaDetailDto dto) =>
      FiraMediaDetail(
        summary: FiraMediaItem.fromDto(dto.summary),
        episodes: dto.episodes.map(FiraMediaItem.fromDto).toList(),
        container: dto.container,
        fileSize: dto.fileSize.toInt(),
        streams: dto.streams.map(FiraMediaStream.fromDto).toList(),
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
    this.profileId,
    this.fileId,
    this.dolbyVisionProfile,
    this.dolbyVisionCompatId,
    this.deliveryContext,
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

  /// 播放会话启动时捕获的家庭档案 ID，确保退出/切档时进度始终写回发起播放的档案。
  final int? profileId;

  /// 手动或解析选中的版本文件 ID（`media_file.id`）。
  final int? fileId;

  /// 容器探测得到的杜比视界 Profile（如 5、7、8），未知为 `null`。
  final int? dolbyVisionProfile;

  /// 容器探测得到的杜比视界基础层兼容 ID（如 0=P5、1=HDR10/P8.1、4=HLG/P8.4、6=P7），未知为 `null`。
  final int? dolbyVisionCompatId;

  /// Explicit delivery/session context (Direct Mode `playSessionId`,
  /// `mediaSourceId`, `deliveryMode`, proxy credential token, transcodability).
  final PlaybackDeliveryContext? deliveryContext;

  FiraPlaybackTarget copyWith({
    int? resumePositionMs,
    int? profileId,
    int? fileId,
    String? subtitle,
    int? dolbyVisionProfile,
    int? dolbyVisionCompatId,
    PlaybackDeliveryContext? deliveryContext,
  }) => FiraPlaybackTarget(
    itemId: itemId,
    itemUid: itemUid,
    title: title,
    subtitle: subtitle ?? this.subtitle,
    uri: uri,
    viaProxy: viaProxy,
    container: container,
    sizeBytes: sizeBytes,
    resumePositionMs: resumePositionMs ?? this.resumePositionMs,
    durationMs: durationMs,
    externalSubtitles: externalSubtitles,
    profileId: profileId ?? this.profileId,
    fileId: fileId ?? this.fileId,
    dolbyVisionProfile: dolbyVisionProfile ?? this.dolbyVisionProfile,
    dolbyVisionCompatId: dolbyVisionCompatId ?? this.dolbyVisionCompatId,
    deliveryContext: deliveryContext ?? this.deliveryContext,
  );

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
      deliveryContext: PlaybackDeliveryContext.fromLocalFile(
        path,
        container: ext,
        versionLabel: name,
      ),
    );
  }

  factory FiraPlaybackTarget.fromDto(
    rust_api.PlaybackTargetDto dto, {
    int? profileId,
    int? fileId,
  }) => FiraPlaybackTarget(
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
    profileId: profileId,
    fileId: fileId,
    dolbyVisionProfile: dto.dolbyVisionProfile,
    dolbyVisionCompatId: dto.dolbyVisionCompatId,
  );
}


/// 局域网里可投放的 Chromecast / DLNA 设备。
class FiraCastDevice {
  const FiraCastDevice({
    required this.id,
    required this.name,
    this.model,
    required this.kind,
    required this.host,
    required this.port,
    this.locationUrl,
  });

  final String id;
  final String name;
  final String? model;

  /// `chromecast` 或 `dlna`。
  final String kind;
  final String host;
  final int port;
  final String? locationUrl;

  bool get isChromecast => kind == 'chromecast';

  factory FiraCastDevice.fromDto(rust_api.CastDeviceDto dto) => FiraCastDevice(
    id: dto.id,
    name: dto.name,
    model: dto.model,
    kind: dto.kind,
    host: dto.host,
    port: dto.port,
    locationUrl: dto.locationUrl,
  );
}

/// 投放会话状态快照。
class FiraCastPlaybackState {
  const FiraCastPlaybackState({
    required this.deviceId,
    required this.deviceName,
    required this.kind,
    required this.isPlaying,
    required this.positionMs,
    required this.durationMs,
    required this.volume,
    this.itemId,
    required this.itemUid,
    required this.title,
    required this.subtitle,
    this.deliveryMode,
  });

  final String deviceId;
  final String deviceName;
  final String kind;
  final bool isPlaying;
  final int positionMs;
  final int durationMs;
  final double volume;
  final int? itemId;
  final String itemUid;
  final String title;
  final String subtitle;

  /// Explicit backend delivery mode (`"direct"` or `"lan_relay"`), when
  /// reported by Rust `CastPlaybackState.delivery_mode`.
  final String? deliveryMode;

  factory FiraCastPlaybackState.fromDto(
    rust_api.CastPlaybackStateDto dto, {
    String? deliveryMode,
  }) => FiraCastPlaybackState(
    deviceId: dto.deviceId,
    deviceName: dto.deviceName,
    kind: dto.kind,
    isPlaying: dto.isPlaying,
    positionMs: dto.positionMs.toInt(),
    durationMs: dto.durationMs.toInt(),
    volume: dto.volume,
    itemId: dto.itemId?.toInt(),
    itemUid: dto.itemUid,
    title: dto.title,
    subtitle: dto.subtitle,
    deliveryMode: deliveryMode,
  );
}

/// Connect 本机设置。
class FiraConnectSettings {
  const FiraConnectSettings({
    required this.deviceId,
    required this.deviceName,
    required this.allowControl,
    required this.port,
    required this.started,
  });

  final String deviceId;
  final String deviceName;
  final bool allowControl;
  final int port;
  final bool started;

  factory FiraConnectSettings.fromDto(rust_api.ConnectSettingsDto dto) =>
      FiraConnectSettings(
        deviceId: dto.deviceId,
        deviceName: dto.deviceName,
        allowControl: dto.allowControl,
        port: dto.port,
        started: dto.started,
      );
}

/// 局域网内的一台 Fira Player 设备。
class FiraConnectDevice {
  const FiraConnectDevice({
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.host,
    required this.port,
    required this.paired,
    required this.connected,
  });

  final String deviceId;
  final String name;
  final String platform;
  final String host;
  final int port;
  final bool paired;
  final bool connected;

  factory FiraConnectDevice.fromDto(rust_api.ConnectDeviceDto dto) =>
      FiraConnectDevice(
        deviceId: dto.deviceId,
        name: dto.name,
        platform: dto.platform,
        host: dto.host,
        port: dto.port,
        paired: dto.paired,
        connected: dto.connected,
      );
}

/// 远端正在播放的视频信息。
class FiraRemoteMediaInfo {
  const FiraRemoteMediaInfo({
    required this.uid,
    required this.title,
    this.subtitle,
    required this.container,
    required this.durationMs,
  });

  final String uid;
  final String title;
  final String? subtitle;
  final String container;
  final int durationMs;

  factory FiraRemoteMediaInfo.fromDto(rust_api.RemoteMediaInfoDto dto) =>
      FiraRemoteMediaInfo(
        uid: dto.uid,
        title: dto.title,
        subtitle: dto.subtitle,
        container: dto.container,
        durationMs: dto.durationMs.toInt(),
      );
}

/// 远端设备播放状态。
class FiraRemoteState {
  const FiraRemoteState({
    required this.state,
    this.media,
    required this.positionMs,
    required this.durationMs,
    required this.volume,
    required this.queueIndex,
    required this.queueLen,
  });

  /// `idle` / `playing` / `paused` / `buffering`。
  final String state;
  final FiraRemoteMediaInfo? media;
  final int positionMs;
  final int durationMs;
  final double volume;
  final int queueIndex;
  final int queueLen;

  bool get isPlaying => state == 'playing' || state == 'buffering';

  factory FiraRemoteState.fromDto(rust_api.RemoteStateDto dto) =>
      FiraRemoteState(
        state: dto.state,
        media: dto.media == null
            ? null
            : FiraRemoteMediaInfo.fromDto(dto.media!),
        positionMs: dto.positionMs.toInt(),
        durationMs: dto.durationMs.toInt(),
        volume: dto.volume,
        queueIndex: dto.queueIndex,
        queueLen: dto.queueLen,
      );
}

/// 媒体源文件引用。
class FiraFileRef {
  const FiraFileRef({
    required this.kind,
    required this.addresses,
    required this.path,
  });

  final String kind;
  final List<String> addresses;
  final String path;

  factory FiraFileRef.fromDto(rust_api.FileRefDto dto) => FiraFileRef(
    kind: dto.kind,
    addresses: dto.addresses,
    path: dto.path,
  );

  rust_api.FileRefDto toDto() =>
      rust_api.FileRefDto(kind: kind, addresses: addresses, path: path);
}

/// 远端队列条目。
class FiraMediaRef {
  const FiraMediaRef({
    required this.uid,
    required this.title,
    this.subtitle,
    required this.container,
    required this.durationMs,
    this.streamUrl,
    this.files = const [],
  });

  final String uid;
  final String title;
  final String? subtitle;
  final String container;
  final int durationMs;
  final String? streamUrl;
  final List<FiraFileRef> files;

  factory FiraMediaRef.fromDto(rust_api.MediaRefDto dto) => FiraMediaRef(
    uid: dto.uid,
    title: dto.title,
    subtitle: dto.subtitle,
    container: dto.container,
    durationMs: dto.durationMs.toInt(),
    streamUrl: dto.streamUrl,
    files: dto.files.map(FiraFileRef.fromDto).toList(),
  );

  rust_api.MediaRefDto toDto() => rust_api.MediaRefDto(
    uid: uid,
    title: title,
    subtitle: subtitle,
    container: container,
    durationMs: BigInt.from(durationMs),
    streamUrl: streamUrl,
    files: files.map((f) => f.toDto()).toList(),
  );
}

/// 投送队列解析统计。
class FiraQueueReport {
  const FiraQueueReport({
    required this.total,
    required this.library,
    required this.sameSource,
    required this.stream,
    required this.skipped,
  });

  final int total;
  final int library;
  final int sameSource;
  final int stream;
  final int skipped;

  factory FiraQueueReport.fromDto(rust_api.QueueReportDto dto) =>
      FiraQueueReport(
        total: dto.total,
        library: dto.library_,
        sameSource: dto.sameSource,
        stream: dto.stream,
        skipped: dto.skipped,
      );
}

/// Connect 事件（`kind` 决定哪些字段有效）。
class FiraConnectEvent {
  const FiraConnectEvent({
    required this.kind,
    this.devices = const [],
    this.peerId = '',
    this.peerName = '',
    this.code = '',
    this.success = false,
    this.deviceId = '',
    this.state,
    this.reason = '',
    this.names = const [],
  });

  final String kind;
  final List<FiraConnectDevice> devices;
  final String peerId;
  final String peerName;
  final String code;
  final bool success;
  final String deviceId;
  final FiraRemoteState? state;
  final String reason;
  final List<String> names;

  factory FiraConnectEvent.fromDto(rust_api.ConnectEventDto dto) =>
      FiraConnectEvent(
        kind: dto.kind,
        devices: dto.devices.map(FiraConnectDevice.fromDto).toList(),
        peerId: dto.peerId,
        peerName: dto.peerName,
        code: dto.code,
        success: dto.success,
        deviceId: dto.deviceId,
        state: dto.state == null ? null : FiraRemoteState.fromDto(dto.state!),
        reason: dto.reason,
        names: dto.names,
      );
}

/// 本机播放器上报给控制端的状态。
class FiraConnectPlaybackReport {
  const FiraConnectPlaybackReport({
    required this.state,
    required this.uid,
    required this.title,
    this.subtitle,
    required this.container,
    required this.positionMs,
    required this.durationMs,
    required this.volume,
    required this.queueIndex,
    required this.queueLen,
    this.queue = const [],
  });

  final String state;
  final String uid;
  final String title;
  final String? subtitle;
  final String container;
  final int positionMs;
  final int durationMs;
  final double volume;
  final int queueIndex;
  final int queueLen;
  final List<FiraMediaRef> queue;
}

/// 远端发给本机播放器的控制命令。
class FiraLocalCommand {
  const FiraLocalCommand({
    required this.kind,
    this.positionMs,
    this.volume,
    this.targets = const [],
    this.start,
    this.play,
  });

  final String kind;
  final int? positionMs;
  final double? volume;
  final List<FiraPlaybackTarget> targets;
  final int? start;
  final bool? play;

  factory FiraLocalCommand.fromDto(rust_api.LocalCommandDto dto) =>
      FiraLocalCommand(
        kind: dto.kind,
        positionMs: dto.positionMs?.toInt(),
        volume: dto.volume,
        targets: dto.targets.map(FiraPlaybackTarget.fromDto).toList(),
        start: dto.start,
        play: dto.play,
      );
}

/// 原生核心不可用（`fira_bridge` 动态库缺失或 `initCore` 失败）时抛出，绝不再静默返回空结果。
class FiraCoreUnavailableException implements Exception {
  const FiraCoreUnavailableException(this.reason);
  final String reason;

  @override
  String toString() => 'Fira core unavailable: $reason';
}

/// Reserved maintenance command keys routed natively through `FiraCore::set_setting`.
const String kFiraCmdPurgeOrphans = '__fira_cmd__:purge_orphans';
const String kFiraCmdResultPurgeOrphans = '__fira_cmd_result__:purge_orphans';
const String kFiraCmdResetAllData = '__fira_cmd__:reset_all_data';
const String kFiraCmdRescanAllSources = '__fira_cmd__:rescan_all_sources';
const String kFiraCmdResultRescanAllSources =
    '__fira_cmd_result__:rescan_all_sources';
const String kFiraCmdRescanSource = '__fira_cmd__:rescan_source';
const String kFiraCmdResultRescanSource = '__fira_cmd_result__:rescan_source';
const String kFiraProgressScanKey = '__fira_cmd_result__:progress_scan';
const String kFiraProgressEnrichKey = '__fira_cmd_result__:progress_enrich';

/// Lifecycle events emitted by [FiraCoreService] for long-running scan & metadata tasks.
enum FiraCoreTaskEventKind {
  scanStarted,
  scanFinished,
  scanFailed,
  enrichStarted,
  enrichFinished,
  enrichFailed,
}

/// Event payload broadcast on [FiraCoreService.taskEvents].
class FiraCoreTaskEvent {
  const FiraCoreTaskEvent({
    required this.kind,
    this.sourceId,
    this.sourceName,
    this.added = 0,
    this.updated = 0,
    this.processed = 0,
    this.autoApplied = 0,
    this.pendingReview = 0,
    this.noMatch = 0,
    this.error,
  });

  final FiraCoreTaskEventKind kind;
  final int? sourceId;
  final String? sourceName;
  final int added;
  final int updated;
  final int processed;
  final int autoApplied;
  final int pendingReview;
  final int noMatch;
  final String? error;
}

/// Fira 核心门面。
class FiraCoreService {
  FiraCoreService({this.nativeInitializer});

  final Future<int> Function()? nativeInitializer;

  @visibleForTesting
  Future<int> Function()? debugPurgeOrphanMediaOverride;

  @visibleForTesting
  Future<({int sourcesScanned, int added, int updated, int orphansPurged})>
  Function({bool force})?
  debugRescanAllSourcesOverride;

  @visibleForTesting
  Future<(int added, int updated)> Function(int sourceId, {bool force})?
  debugRescanSourceOverride;

  @visibleForTesting
  Future<void> Function()? debugResetAllAppDataOverride;
  Future<void>? _initFuture;
  bool _nativeAvailable = false;
  String? _initError;
  int? _proxyPort;
  final StreamController<FiraCoreTaskEvent> _taskEvents =
      StreamController<FiraCoreTaskEvent>.broadcast();

  bool get nativeAvailable => _nativeAvailable;
  bool get isInitialized => _initFuture != null;
  String? get initError => _initError;
  int? get proxyPort => _proxyPort;

  /// Broadcast stream of scan / metadata lifecycle events (safe in headless tests).
  Stream<FiraCoreTaskEvent> get taskEvents => _taskEvents.stream;

  /// Emits a task lifecycle event if listeners exist.
  void emitTaskEvent(FiraCoreTaskEvent event) {
    if (!_taskEvents.isClosed) {
      _taskEvents.add(event);
    }
  }

  /// Safely reads a JSON progress snapshot stored in Rust SQLite settings.
  /// Never throws when the native bridge is unloaded (e.g. unit/widget tests).
  Future<Map<String, dynamic>?> readProgressSnapshotJson(String key) async {
    try {
      if (!_nativeAvailable) return null;
      final raw = await getSetting(key);
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return null;
  }

  /// 幂等初始化：所有并发调用方共享同一个初始化 Future，
  /// 修复启动时首页 / 片库 / 媒体源并发请求在初始化完成前拿到空列表并永久缓存的竞态；
  /// 若首次初始化因瞬时锁文件等原因失败，清除 `_initFuture` 允许后续操作自动重试。
  Future<void> ensureInitialized() {
    if (_nativeAvailable) return Future<void>.value();
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    try {
      if (nativeInitializer != null) {
        _proxyPort = await nativeInitializer!();
      } else {
        await RustLib.init();
        final dir = await getApplicationSupportDirectory();
        _proxyPort = await rust_api.initCore(dataDir: dir.path);
      }
      _nativeAvailable = true;
      _initError = null;
    } catch (e) {
      debugPrint('FiraCore native bridge unavailable (fallback mode): $e');
      _nativeAvailable = false;
      _initError = '$e';
      _initFuture = null;
    }
  }

  /// 写操作前确保原生核心可用，否则抛出可读错误（而不是静默返回 null / 0）。
  Future<void> _requireNative() async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw FiraCoreUnavailableException(_initError ?? 'native bridge not loaded');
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
    List<String> extraAddresses = const [],
    String rootPath = '',
    String? username,
    String? password,
    String? credentialRef,
    bool allowInsecureTls = false,
  }) async {
    await _requireNative();
    String? credRef = credentialRef;
    if ((credRef == null || credRef.isEmpty) &&
        password != null &&
        password.isNotEmpty) {
      credRef = 'src_${DateTime.now().microsecondsSinceEpoch}';
      await rust_api.setCredential(credentialRef: credRef, secret: password);
    }
    final allAddresses = [
      address,
      ...extraAddresses.map((e) => e.trim()).where((e) => e.isNotEmpty),
    ];
    if (allAddresses.length > 1) {
      return rust_api.addSourceWithAddresses(
        kind: kind,
        name: name,
        addresses: allAddresses,
        rootPath: rootPath,
        username: username,
        credentialRef: credRef,
        allowInsecureTls: allowInsecureTls,
      );
    }
    return rust_api.addSource(
      kind: kind,
      name: name,
      address: address,
      rootPath: rootPath,
      username: username,
      credentialRef: credRef,
      allowInsecureTls: allowInsecureTls,
    );
  }

  Future<void> updateSource({
    required int sourceId,
    required String kind,
    required String name,
    required List<String> addresses,
    String rootPath = '',
    String? username,
    String? existingCredentialRef,
    String? newPassword,
    bool clearPassword = false,
    bool? allowInsecureTls,
  }) async {
    await _requireNative();
    String? credRef = existingCredentialRef;
    Future<bool> isCredRefShared(String ref) async {
      try {
        final all = await listSources();
        return all.any((s) => s.id != sourceId && s.credentialRef == ref);
      } catch (_) {
        return false;
      }
    }

    if (clearPassword) {
      if (credRef != null && credRef.isNotEmpty) {
        if (!await isCredRefShared(credRef)) {
          await rust_api.deleteCredential(credentialRef: credRef);
        }
      }
      credRef = null;
    } else if (newPassword != null && newPassword.isNotEmpty) {
      final shared =
          credRef != null && credRef.isNotEmpty && await isCredRefShared(credRef);
      credRef = (!shared && credRef != null && credRef.isNotEmpty)
          ? credRef
          : 'src_${DateTime.now().microsecondsSinceEpoch}';
      await rust_api.setCredential(credentialRef: credRef, secret: newPassword);
    }
    await rust_api.updateSource(
      sourceId: sourceId,
      kind: kind,
      name: name,
      addresses: addresses,
      rootPath: rootPath,
      username: username,
      credentialRef: credRef,
      allowInsecureTls: allowInsecureTls,
    );
  }

  /// 登录 Jellyfin / Emby 并把 AccessToken 存入系统钥匙串，返回凭据引用。
  Future<String> loginServer({
    required String kind,
    required String address,
    required String username,
    required String password,
    bool allowInsecureTls = false,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw StateError('Native Fira core is unavailable');
    }
    return rust_api.serverLogin(
      kind: kind,
      address: address,
      username: username,
      password: password,
      allowInsecureTls: allowInsecureTls,
    );
  }

  /// 向 plex.tv 申请新的 PIN 授权码。
  Future<FiraPlexPin> plexCreatePin() async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw StateError('Native Fira core is unavailable');
    }
    return FiraPlexPin.fromDto(await rust_api.plexCreatePin());
  }

  /// 轮询 Plex PIN；授权成功后 token 已存入系统钥匙串，仅返回引用。
  Future<FiraPlexPoll> plexPollPin({
    required int pinId,
    required String clientIdentifier,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw StateError('Native Fira core is unavailable');
    }
    final dto = await rust_api.plexPollPin(
      pinId: pinId,
      clientIdentifier: clientIdentifier,
    );
    return FiraPlexPoll.fromDto(dto);
  }

  /// 列出账号下的 Plex Media Server（tokens 仅存钥匙串）。
  Future<List<FiraPlexResource>> plexDiscoverResources({
    required String credentialRef,
    required String clientIdentifier,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.plexDiscoverResources(
      credentialRef: credentialRef,
      clientIdentifier: clientIdentifier,
    );
    return list.map(FiraPlexResource.fromDto).toList();
  }

  /// 将任意密钥（如手动粘贴的 Plex X-Plex-Token）加密写入系统钥匙串。
  Future<String?> storeCredential(String secret) async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    final ref = 'src_${DateTime.now().microsecondsSinceEpoch}';
    await rust_api.setCredential(credentialRef: ref, secret: secret);
    return ref;
  }

  /// 删除系统钥匙串中的指定凭据。
  Future<void> deleteCredential(String credentialRef) async {
    await ensureInitialized();
    if (!_nativeAvailable || credentialRef.trim().isEmpty) return;
    await rust_api.deleteCredential(credentialRef: credentialRef);
  }

  Future<void> testSource({
    required String kind,
    required String address,
    String rootPath = '',
    String? username,
    String? password,
    String? credentialRef,
    bool allowInsecureTls = false,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.testSource(
      kind: kind,
      address: address,
      rootPath: rootPath,
      username: username,
      password: password,
      credentialRef: credentialRef,
      allowInsecureTls: allowInsecureTls,
    );
  }

  /// Cooperatively requests cancellation of an active scan (`sourceId == null` cancels all).
  /// Safe in mock/stub tests when the native bridge is unavailable.
  Future<void> cancelScan({int? sourceId}) async {
    try {
      final payload = jsonEncode(<String, Object?>{'source_id': sourceId});
      await setSetting(kFiraCmdScanCancel, payload);
    } catch (_) {}
  }

  /// Cooperatively requests cancellation of active library/batch metadata enrichment.
  /// Safe in mock/stub tests when the native bridge is unavailable.
  Future<void> cancelEnrich() async {
    try {
      await setSetting(kFiraCmdEnrichCancel, '{}');
    } catch (_) {}
  }

  /// Runs rich source connection diagnostics via `__fira_query__:source:diagnose:<json>`.
  /// Falls back gracefully to [testSource] in mocks/stubs that don't implement the query.
  Future<FiraSourceDiagnoseResult> diagnoseSource({
    int? sourceId,
    Map<String, Object?>? config,
    String? kind,
    String? address,
    String rootPath = '',
    String? username,
    String? password,
    String? credentialRef,
    bool allowInsecureTls = false,
  }) async {
    final Map<String, Object?> payload;
    if (sourceId != null &&
        config == null &&
        (address == null || address.trim().isEmpty)) {
      payload = <String, Object?>{'source_id': sourceId};
    } else {
      final resolvedConfig =
          config ??
          <String, Object?>{
            'id': sourceId,
            'kind': kind ?? 'smb',
            'name': address ?? kind ?? 'source',
            'addresses': <String>[
              if (address != null && address.trim().isNotEmpty) address.trim(),
            ],
            'root_path': rootPath,
            'credential_ref': credentialRef,
            'options': <String, String>{
              if (username != null && username.trim().isNotEmpty)
                'username': username.trim(),
            },
            'enabled': true,
            'allow_insecure_tls': allowInsecureTls,
          };
      payload = <String, Object?>{
        'config': resolvedConfig,
        if (password != null && password.isNotEmpty) 'password': password,
      };
    }

    try {
      final raw = await getSetting(
        '$kFiraQuerySourceDiagnosePrefix${jsonEncode(payload)}',
      );
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return FiraSourceDiagnoseResult.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
    } catch (_) {
      // Fall through to legacy testSource fallback when query isn't supported.
    }

    if (kind != null && address != null && address.trim().isNotEmpty) {
      final sw = Stopwatch()..start();
      try {
        await testSource(
          kind: kind,
          address: address.trim(),
          rootPath: rootPath,
          username: username,
          password: password,
          credentialRef: credentialRef,
          allowInsecureTls: allowInsecureTls,
        );
        sw.stop();
        return FiraSourceDiagnoseResult(
          ok: true,
          latencyMs: sw.elapsedMilliseconds,
          stage: 'done',
        );
      } catch (e) {
        sw.stop();
        final detail = '$e';
        final lower = detail.toLowerCase();
        final stage =
            (lower.contains('tls') ||
                lower.contains('ssl') ||
                lower.contains('certificate') ||
                lower.contains('x509') ||
                lower.contains('handshake') ||
                lower.contains('self-signed') ||
                lower.contains('unknown issuer'))
            ? 'tls'
            : (lower.contains('401') ||
                  lower.contains('403') ||
                  lower.contains('unauthorized') ||
                  lower.contains('auth') ||
                  lower.contains('password') ||
                  lower.contains('credential') ||
                  lower.contains('permission'))
            ? 'auth'
            : 'connect';
        return FiraSourceDiagnoseResult(
          ok: false,
          latencyMs: sw.elapsedMilliseconds,
          stage: stage,
          errorDetail: detail,
        );
      }
    }

    return const FiraSourceDiagnoseResult(ok: true, latencyMs: 0, stage: 'done');
  }

  /// Queries persisted external metadata provider IDs (`tmdb_id`, `imdb_id`, `bangumi_id`, `tvdb_id`)
  /// via `__fira_query__:media:external_ids:<itemId>` with overlay & `uid` fallbacks.
  Future<FiraItemExternalIds> getItemExternalIds(
    int itemId, {
    String? fallbackUid,
  }) async {
    var result = FiraItemExternalIds.empty;
    if (itemId > 0) {
      try {
        final raw = await getSetting('$kFiraQueryMediaExternalIdsPrefix$itemId');
        if (raw != null && raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            result = FiraItemExternalIds.fromJson(
              Map<String, dynamic>.from(decoded),
            );
          }
        }
      } catch (_) {}

      if (result.isEmpty) {
        try {
          final overlayRaw = await getSetting(
            '$kFiraQueryMediaOverlayPrefix$itemId',
          );
          if (overlayRaw != null && overlayRaw.trim().isNotEmpty) {
            final decoded = jsonDecode(overlayRaw);
            if (decoded is Map) {
              result = FiraItemExternalIds.fromJson(
                Map<String, dynamic>.from(decoded),
              );
            }
          }
        } catch (_) {}
      }
    }
    return result.mergeFallback(FiraItemExternalIds.fromUid(fallbackUid));
  }

  /// Fetches the configured Bangumi user's currently watching anime list via
  /// `__fira_query__:scrobbler:bangumi_watching`.
  Future<List<FiraBangumiWatchingItem>> fetchBangumiWatching() async {
    final raw = await getSetting(kFiraQueryScrobblerBangumiWatching);
    return FiraBangumiWatchingItem.decodeList(raw);
  }

  /// Triggers Simkl credential verification / watched history sync via
  /// `__fira_cmd__:scrobbler:simkl_sync` and reads `__fira_cmd_result__:scrobbler:simkl_sync`.
  Future<FiraSimklSyncResult> syncSimklHistory() async {
    await setSetting(kFiraCmdScrobblerSimklSync, '{}');
    final raw = await getSetting(kFiraCmdResultScrobblerSimklSync);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return FiraSimklSyncResult.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      } catch (_) {}
    }
    return const FiraSimklSyncResult(ok: true);
  }

  Future<List<FiraSourceShare>> listShares({
    required String kind,
    required String address,
    String? username,
    String? password,
    String? credentialRef,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final dtos = await rust_api.listShares(
      kind: kind,
      address: address,
      username: username,
      password: password,
      credentialRef: credentialRef,
    );
    return dtos.map(FiraSourceShare.fromDto).toList();
  }

  Future<FiraSourceListing> browseSource({
    required String kind,
    required String address,
    String path = '',
    String? username,
    String? password,
    String? credentialRef,
    bool allowInsecureTls = false,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraSourceListing();
    final dto = await rust_api.browseSource(
      kind: kind,
      address: address,
      path: path,
      username: username,
      password: password,
      credentialRef: credentialRef,
      allowInsecureTls: allowInsecureTls,
    );
    return FiraSourceListing.fromDto(dto);
  }

  Future<FiraSourceListing> browseSavedSource(
    int sourceId, {
    String path = '',
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraSourceListing();
    final dto = await rust_api.browseSavedSource(
      sourceId: sourceId,
      path: path,
    );
    return FiraSourceListing.fromDto(dto);
  }

  Future<FiraPlaybackTarget?> resolveRemoteFilePlayback(
    int sourceId,
    String relPath,
  ) async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    int? effectiveProfileId;
    try {
      effectiveProfileId = (await getActiveProfile()).id;
    } catch (_) {}
    final dto = await rust_api.resolveRemoteFilePlayback(
      sourceId: sourceId,
      relPath: relPath,
    );
    return FiraPlaybackTarget.fromDto(dto, profileId: effectiveProfileId);
  }

  Future<String?> getSetting(String key) async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    return rust_api.getSetting(key: key);
  }

  Future<void> setSetting(String key, String value) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.setSetting(key: key, value: value);
  }

  /// Deletes a non-protected setting key cleanly via `__fira_cmd__:setting:delete`.
  Future<void> deleteSetting(String key) async {
    await setSetting('__fira_cmd__:setting:delete', key);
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
    await _requireNative();
    emitTaskEvent(
      FiraCoreTaskEvent(
        kind: FiraCoreTaskEventKind.scanStarted,
        sourceId: sourceId,
      ),
    );
    try {
      final stats = await rust_api.scanSource(
        sourceId: sourceId,
        probeHeaders: probeHeaders,
      );
      final added = stats.added.toInt();
      final updated = stats.updated.toInt();
      emitTaskEvent(
        FiraCoreTaskEvent(
          kind: FiraCoreTaskEventKind.scanFinished,
          sourceId: sourceId,
          added: added,
          updated: updated,
        ),
      );
      return (added, updated);
    } catch (e) {
      emitTaskEvent(
        FiraCoreTaskEvent(
          kind: FiraCoreTaskEventKind.scanFailed,
          sourceId: sourceId,
          error: '$e',
        ),
      );
      rethrow;
    }
  }

  /// 重新扫描单个媒体源；当 [force] 为 `true` 时强制驱逐 VFS / DirectMode 缓存并绕过共享扫描索引。
  Future<(int added, int updated)> rescanSource(
    int sourceId, {
    bool force = true,
  }) async {
    final override = debugRescanSourceOverride;
    if (override != null) {
      return override(sourceId, force: force);
    }
    await _requireNative();
    emitTaskEvent(
      FiraCoreTaskEvent(
        kind: FiraCoreTaskEventKind.scanStarted,
        sourceId: sourceId,
      ),
    );
    try {
      await setSetting(kFiraCmdRescanSource, '$sourceId:${force ? 1 : 0}');
      final raw = await getSetting(kFiraCmdResultRescanSource);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            final added = (decoded['added'] as num?)?.toInt() ?? 0;
            final updated = (decoded['updated'] as num?)?.toInt() ?? 0;
            emitTaskEvent(
              FiraCoreTaskEvent(
                kind: FiraCoreTaskEventKind.scanFinished,
                sourceId: sourceId,
                added: added,
                updated: updated,
              ),
            );
            return (added, updated);
          }
        } catch (_) {}
      }
      return await scanSource(sourceId, probeHeaders: true);
    } catch (e) {
      emitTaskEvent(
        FiraCoreTaskEvent(
          kind: FiraCoreTaskEventKind.scanFailed,
          sourceId: sourceId,
          error: '$e',
        ),
      );
      rethrow;
    }
  }

  /// 清理片库中所有已删源遗留的孤立影视条目、悬空文件记录与幽灵 FTS5 索引，返回清理条数。
  Future<int> purgeOrphanMedia() async {
    final override = debugPurgeOrphanMediaOverride;
    if (override != null) {
      return override();
    }
    await ensureInitialized();
    await setSetting(kFiraCmdPurgeOrphans, '1');
    final raw = await getSetting(kFiraCmdResultPurgeOrphans);
    return int.tryParse(raw?.trim() ?? '') ?? 0;
  }

  /// 全量重新扫描全部已启用媒体源并在扫描结束后自动清理孤立影视条目。
  Future<({int sourcesScanned, int added, int updated, int orphansPurged})>
  rescanAllSources({bool force = true}) async {
    final override = debugRescanAllSourcesOverride;
    if (override != null) {
      return override(force: force);
    }
    await _requireNative();
    emitTaskEvent(
      const FiraCoreTaskEvent(kind: FiraCoreTaskEventKind.scanStarted),
    );
    try {
      await setSetting(kFiraCmdRescanAllSources, force ? '1' : '0');
      final raw = await getSetting(kFiraCmdResultRescanAllSources);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            final res = (
              sourcesScanned:
                  (decoded['sources_scanned'] as num?)?.toInt() ?? 0,
              added: (decoded['added'] as num?)?.toInt() ?? 0,
              updated: (decoded['updated'] as num?)?.toInt() ?? 0,
              orphansPurged: (decoded['orphans_purged'] as num?)?.toInt() ?? 0,
            );
            emitTaskEvent(
              FiraCoreTaskEvent(
                kind: FiraCoreTaskEventKind.scanFinished,
                added: res.added,
                updated: res.updated,
              ),
            );
            return res;
          }
        } catch (_) {}
      }
      emitTaskEvent(
        const FiraCoreTaskEvent(kind: FiraCoreTaskEventKind.scanFinished),
      );
      return (sourcesScanned: 0, added: 0, updated: 0, orphansPurged: 0);
    } catch (e) {
      emitTaskEvent(
        FiraCoreTaskEvent(
          kind: FiraCoreTaskEventKind.scanFailed,
          error: '$e',
        ),
      );
      rethrow;
    }
  }

  /// 一键清除 Rust 核心全部应用数据（数据库用户表、磁盘缓存、离线任务与系统钥匙串凭据）。
  Future<void> resetAllAppData() async {
    final override = debugResetAllAppDataOverride;
    if (override != null) {
      return override();
    }
    await ensureInitialized();
    await setSetting(kFiraCmdResetAllData, '1');
  }

  Future<List<FiraPluginInfo>> pluginList() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.pluginList();
    return list.map(FiraPluginInfo.fromDto).toList();
  }

  Future<FiraPluginInfo> pluginInstallDir(String dirPath) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw StateError('FiraCore native bridge unavailable');
    }
    final dto = await rust_api.pluginInstallDir(dirPath: dirPath);
    return FiraPluginInfo.fromDto(dto);
  }

  Future<List<FiraPluginInfo>> pluginImportRule(String rawText) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw StateError('FiraCore native bridge unavailable');
    }
    final list = await rust_api.pluginImportRule(rawText: rawText);
    return list.map(FiraPluginInfo.fromDto).toList();
  }

  Future<String> pluginExportRuleShareCode(String pluginId) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw StateError('FiraCore native bridge unavailable');
    }
    return rust_api.pluginExportRuleShareCode(pluginId: pluginId);
  }

  Future<FiraPluginInfo> pluginSetEnabled(String pluginId, bool enabled) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw StateError('FiraCore native bridge unavailable');
    }
    final dto = await rust_api.pluginSetEnabled(
      pluginId: pluginId,
      enabled: enabled,
    );
    return FiraPluginInfo.fromDto(dto);
  }

  Future<void> pluginUninstall(String pluginId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.pluginUninstall(pluginId: pluginId);
  }

  Future<String> pluginInvoke({
    required String pluginId,
    required String capability,
    required String paramsJson,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw StateError('FiraCore native bridge unavailable');
    }
    return rust_api.pluginInvoke(
      pluginId: pluginId,
      capability: capability,
      paramsJson: paramsJson,
    );
  }

  Future<FiraViewingStats> viewingStats({int recentLimit = 12}) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraViewingStats();
    final dto = await rust_api.viewingStats(recentLimit: recentLimit);
    return FiraViewingStats.fromDto(dto);
  }

  Future<List<FiraOfflineDownload>> offlineList() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.offlineList();
    return list.map(FiraOfflineDownload.fromDto).toList();
  }

  Future<FiraOfflineStorage> offlineStorage() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraOfflineStorage();
    try {
      final raw = await rust_api.getSetting(
        key: '__fira_query__:offline:storage',
      );
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return FiraOfflineStorage.fromJson(decoded);
        }
      }
    } catch (_) {}
    return FiraOfflineStorage.fromDto(await rust_api.offlineStorage());
  }

  Future<FiraOfflineStorage> offlineSetQuotaMb(int quotaMb) async {
    await ensureInitialized();
    if (!_nativeAvailable) return FiraOfflineStorage(quotaMb: quotaMb);
    return FiraOfflineStorage.fromDto(
      await rust_api.offlineSetQuotaMb(quotaMb: BigInt.from(quotaMb)),
    );
  }

  Future<FiraOfflineDownload?> offlineEnqueue(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    final dto = await rust_api.offlineEnqueue(itemId: itemId);
    return FiraOfflineDownload.fromDto(dto);
  }

  /// 将指定影片的特定文件版本（`fileId`）加入离线缓存下载队列（与 Rust `__fira_query__:offline:enqueue_for_file` 对齐）。
  Future<FiraOfflineDownload?> offlineEnqueueForFile(
    int itemId, {
    int? fileId,
  }) async {
    if (fileId == null) {
      return offlineEnqueue(itemId);
    }
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    final payload = jsonEncode(<String, Object?>{
      'item_id': itemId,
      'file_id': fileId,
    });
    final raw = await getSetting(
      '__fira_query__:offline:enqueue_for_file:$payload',
    );
    if (raw != null && raw.trim().isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return FiraOfflineDownload.fromJson(decoded);
      }
    }
    return offlineEnqueue(itemId);
  }

  Future<void> offlineCancel(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.offlineCancel(itemId: itemId);
  }

  Future<void> offlineRemove(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.offlineRemove(itemId: itemId);
  }

  Future<FiraDlnaReceiverStatus> dlnaReceiverStart({
    required String friendlyName,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw StateError('FiraCore native bridge unavailable');
    }
    final dto = await rust_api.dlnaReceiverStart(friendlyName: friendlyName);
    return FiraDlnaReceiverStatus.fromDto(dto);
  }

  Future<void> dlnaReceiverStop() async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.dlnaReceiverStop();
  }

  Future<FiraDlnaReceiverStatus> dlnaReceiverStatus() async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      return const FiraDlnaReceiverStatus(
        running: false,
        friendlyName: 'Fira Player',
        port: 0,
        udn: '',
      );
    }
    return FiraDlnaReceiverStatus.fromDto(await rust_api.dlnaReceiverStatus());
  }

  Future<List<FiraCollectionSummary>> listCollections() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.listCollections();
    return list.map(FiraCollectionSummary.fromDto).toList();
  }

  Future<int> createCollection({
    required String name,
    String description = '',
    bool isSmart = false,
    String? smartRulesJson,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return 0;
    return rust_api.createCollection(
      name: name,
      description: description,
      isSmart: isSmart,
      smartRulesJson: smartRulesJson,
    );
  }

  Future<void> updateCollection({
    required int id,
    required String name,
    String description = '',
    String? smartRulesJson,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.updateCollection(
      id: id,
      name: name,
      description: description,
      smartRulesJson: smartRulesJson,
    );
  }

  Future<void> deleteCollection(int id) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.deleteCollection(id: id);
  }

  Future<void> addToCollection({
    required int collectionId,
    required int itemId,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.addToCollection(collectionId: collectionId, itemId: itemId);
  }

  Future<void> removeFromCollection({
    required int collectionId,
    required int itemId,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.removeFromCollection(
      collectionId: collectionId,
      itemId: itemId,
    );
  }

  Future<List<FiraMediaItem>> listCollectionItems(int collectionId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.listCollectionItems(collectionId: collectionId);
    return list.map(FiraMediaItem.fromDto).toList();
  }

  Future<List<int>> listItemCollectionIds(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final ids = await rust_api.listItemCollectionIds(itemId: itemId);
    return ids.map((e) => e.toInt()).toList();
  }

  Future<FiraHealthSummary> healthSummary() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraHealthSummary();
    return FiraHealthSummary.fromDto(await rust_api.healthSummary());
  }

  Future<List<FiraDuplicateVideoGroup>> healthDuplicates() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.healthDuplicates();
    return list.map(FiraDuplicateVideoGroup.fromDto).toList();
  }

  Future<List<FiraHealthIssueItem>> healthIssues(
    String kind, {
    int limit = 200,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.healthIssues(kind: kind, limit: limit);
    return list.map(FiraHealthIssueItem.fromDto).toList();
  }

  Future<bool> healthRemoveFile({
    required int fileId,
    bool deleteFromDisk = false,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return false;
    return rust_api.healthRemoveFile(
      fileId: fileId,
      deleteFromDisk: deleteFromDisk,
    );
  }

  Future<int> healthPruneMissing() async {
    await ensureInitialized();
    if (!_nativeAvailable) return 0;
    final removed = await rust_api.healthPruneMissing();
    return removed.toInt();
  }

  Future<FiraNetworkStatus> networkStatus() async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      return const FiraNetworkStatus(
        isAway: false,
        manualAway: false,
        homeSsids: '',
      );
    }
    final dto = await rust_api.networkStatus();
    return FiraNetworkStatus.fromDto(dto);
  }

  Future<FiraNetworkStatus> networkSetEnvironment({
    required bool away,
    bool metered = false,
    bool lowBattery = false,
    String? currentSsid,
    String? connectionType,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      return FiraNetworkStatus(
        isAway: away,
        manualAway: false,
        currentSsid: currentSsid,
        homeSsids: '',
      );
    }
    if (connectionType != null && connectionType.isNotEmpty) {
      try {
        final payload = jsonEncode(<String, Object?>{
          'away': away,
          'metered': metered,
          'low_battery': lowBattery,
          'current_ssid': currentSsid,
          'connection_type': connectionType,
        });
        final raw = await rust_api.getSetting(
          key: '__fira_query__:network:set_environment:$payload',
        );
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) {
            return FiraNetworkStatus(
              isAway: decoded['is_away'] == true,
              manualAway: decoded['manual_away'] == true,
              currentSsid: decoded['current_ssid'] as String?,
              homeSsids: (decoded['home_ssids'] as String?) ?? '',
            );
          }
        }
      } catch (_) {}
    }
    final dto = await rust_api.networkSetEnvironment(
      away: away,
      metered: metered,
      lowBattery: lowBattery,
      currentSsid: currentSsid,
    );
    return FiraNetworkStatus.fromDto(dto);
  }

  Future<FiraNetworkStatus> networkSetPreferences({
    required String homeSsids,
    required bool manualAway,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      return FiraNetworkStatus(
        isAway: manualAway,
        manualAway: manualAway,
        homeSsids: homeSsids,
      );
    }
    final dto = await rust_api.networkSetPreferences(
      homeSsids: homeSsids,
      manualAway: manualAway,
    );
    return FiraNetworkStatus.fromDto(dto);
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

  /// 按指定家庭档案执行多语言全文搜索（在分页/LIMIT 前应用儿童/内容分级规则）。
  Future<List<FiraMediaItem>> searchMediaForProfile(
    int profileId,
    String query, {
    int limit = 50,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable || query.trim().isEmpty) return const [];
    final list = await rust_api.searchMediaForProfile(
      profileId: profileId,
      query: query,
      limit: limit,
    );
    return list.map(FiraMediaItem.fromDto).toList();
  }

  Future<FiraMediaDetail?> getMediaDetail(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    final dto = await rust_api.getMediaDetail(itemId: itemId);
    return FiraMediaDetail.fromDto(dto);
  }

  Future<void> setFavorite(int itemId, bool favorite) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.setFavorite(itemId: itemId, favorite: favorite);
  }

  Future<FiraPlaybackTarget?> resolvePlayback(
    int itemId, {
    int? profileId,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    final effectiveProfileId = profileId ?? (await getActiveProfile()).id;
    final dto = await rust_api.resolvePlaybackForProfile(
      itemId: itemId,
      profileId: effectiveProfileId,
    );
    return FiraPlaybackTarget.fromDto(dto, profileId: effectiveProfileId);
  }

  /// 为指定影视条目的特定文件版本（`fileId`）解析完整播放目标（含完整路径/代理 URL 与外挂字幕）。
  Future<FiraPlaybackTarget?> resolvePlaybackForFile(
    int itemId,
    int fileId, {
    int? profileId,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    final effectiveProfileId = profileId ?? (await getActiveProfile()).id;
    final dto = await rust_api.resolvePlaybackForFileAndProfile(
      itemId: itemId,
      fileId: fileId,
      profileId: effectiveProfileId,
    );
    return FiraPlaybackTarget.fromDto(
      dto,
      profileId: effectiveProfileId,
      fileId: fileId,
    );
  }

  /// 为片库内蓝光原盘条目切换指定 `.mpls` 标题并生成 `.m2ts` / 虚拟 Concat 播放目标。
  Future<FiraPlaybackTarget?> resolvePlaybackForBlurayTitle(
    int itemId, {
    int? playlistId,
    int? profileId,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    final effectiveProfileId = profileId ?? (await getActiveProfile()).id;
    final dto = await rust_api.resolvePlaybackForBlurayTitleForProfile(
      itemId: itemId,
      playlistId: playlistId,
      profileId: effectiveProfileId,
    );
    return FiraPlaybackTarget.fromDto(dto, profileId: effectiveProfileId);
  }

  /// 调用 Rust 核心快速探测本机标准视频文件夹（VLC 风格自动发现）。
  Future<List<rust_api.LocalMediaFolderDto>?> discoverLocalMediaFoldersNative() async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    try {
      return await rust_api.discoverLocalMediaFolders();
    } catch (_) {
      return null;
    }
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

  /// 按显式捕获的家庭档案 ID 保存观影进度（避免播放途中切换档案时写错归属）。
  Future<void> saveWatchProgressForProfile({
    required int profileId,
    required String itemUid,
    required int positionMs,
    required int durationMs,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemUid.startsWith('direct:')) return;
    await rust_api.saveWatchProgressForProfile(
      profileId: profileId,
      itemUid: itemUid,
      positionMs: BigInt.from(positionMs),
      durationMs: BigInt.from(durationMs),
    );
  }

  Future<FiraEnrichConfigStatus> getEnrichConfigStatus() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraEnrichConfigStatus();
    final dto = await rust_api.getEnrichConfigStatus();
    return FiraEnrichConfigStatus.fromDto(dto);
  }

  Future<void> setTmdbApiKey(String? apiKey) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.setTmdbApiKey(apiKey: apiKey);
  }

  Future<void> setBangumiToken(String? token) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.setBangumiToken(token: token);
  }

  Future<FiraEnrichStats> enrichMediaItem(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraEnrichStats();
    final dto = await rust_api.enrichMediaItem(itemId: itemId);
    return FiraEnrichStats.fromDto(dto);
  }

  Future<FiraEnrichStats> enrichLibrary({int limit = 60}) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraEnrichStats();
    emitTaskEvent(
      const FiraCoreTaskEvent(kind: FiraCoreTaskEventKind.enrichStarted),
    );
    try {
      final dto = await rust_api.enrichLibrary(limit: limit);
      final stats = FiraEnrichStats.fromDto(dto);
      emitTaskEvent(
        FiraCoreTaskEvent(
          kind: FiraCoreTaskEventKind.enrichFinished,
          processed: stats.processed,
          autoApplied: stats.autoApplied,
          pendingReview: stats.pendingReview,
          noMatch: stats.noMatch,
        ),
      );
      return stats;
    } catch (e) {
      emitTaskEvent(
        FiraCoreTaskEvent(
          kind: FiraCoreTaskEventKind.enrichFailed,
          error: '$e',
        ),
      );
      rethrow;
    }
  }

  Future<List<FiraEnrichCandidate>> listEnrichCandidates({
    int limit = 50,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.listEnrichCandidates(limit: limit);
    return list.map(FiraEnrichCandidate.fromDto).toList();
  }

  Future<void> resolveEnrichCandidate(
    int candidateId, {
    required bool accept,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.resolveEnrichCandidate(
      candidateId: candidateId,
      accept: accept,
    );
  }

  static const String kFiraCmdSyncReplayPending =
      '__fira_cmd__:sync:replay_pending';
  static const String kFiraCmdResultSyncReplayPending =
      '__fira_cmd_result__:sync:replay_pending';
  static const String kFiraQuerySyncPendingStats =
      '__fira_query__:sync:pending_stats';

  Future<({int pendingMatchCount, int lastPendingMatch})>
  _readSyncPendingStats() async {
    try {
      final raw = await getSetting(kFiraQuerySyncPendingStats);
      if (raw == null || raw.trim().isEmpty) {
        return (pendingMatchCount: 0, lastPendingMatch: 0);
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return (
          pendingMatchCount:
              (decoded['pending_match_count'] as num?)?.toInt() ?? 0,
          lastPendingMatch:
              (decoded['last_pending_match'] as num?)?.toInt() ?? 0,
        );
      }
    } catch (_) {}
    return (pendingMatchCount: 0, lastPendingMatch: 0);
  }

  Future<FiraSyncConfig> getSyncConfig() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraSyncConfig();
    final dto = await rust_api.getSyncConfig();
    final stats = await _readSyncPendingStats();
    return FiraSyncConfig.fromDto(
      dto,
      lastPendingMatch: stats.lastPendingMatch,
      pendingMatchCount: stats.pendingMatchCount,
    );
  }

  Future<FiraSyncConfig> configureSync({
    required bool enabled,
    required String channel,
    int? sourceId,
    String? httpUrl,
    String? httpToken,
    bool clearHttpToken = false,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraSyncConfig();
    final dto = await rust_api.configureSync(
      enabled: enabled,
      channel: channel,
      sourceId: sourceId,
      httpUrl: httpUrl,
      httpToken: httpToken,
      clearHttpToken: clearHttpToken,
    );
    final stats = await _readSyncPendingStats();
    return FiraSyncConfig.fromDto(
      dto,
      lastPendingMatch: stats.lastPendingMatch,
      pendingMatchCount: stats.pendingMatchCount,
    );
  }

  Future<FiraSyncReport> syncNow() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraSyncReport();
    final dto = await rust_api.syncNow();
    final stats = await _readSyncPendingStats();
    return FiraSyncReport.fromDto(dto, pendingMatch: stats.pendingMatchCount);
  }

  /// 扫库后重试回放待匹配的跨设备同步字段（零 FRB 命令路由）。
  Future<FiraSyncPendingReplayReport> replayPendingSyncOps() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const FiraSyncPendingReplayReport();
    await setSetting(kFiraCmdSyncReplayPending, '1');
    final raw = await getSetting(kFiraCmdResultSyncReplayPending);
    if (raw == null || raw.trim().isEmpty) {
      return const FiraSyncPendingReplayReport();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return FiraSyncPendingReplayReport.fromJson(decoded);
      }
    } catch (_) {}
    return const FiraSyncPendingReplayReport();
  }

  /// 扫描局域网里的 Chromecast 与 DLNA 设备。
  Future<List<FiraCastDevice>> castDiscover({int timeoutMs = 3000}) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.castDiscover(timeoutMs: timeoutMs);
    return list.map(FiraCastDevice.fromDto).toList();
  }

  /// 把片库条目投放到 Chromecast / DLNA 设备。
  Future<FiraCastPlaybackState> castPlay({
    required FiraCastDevice device,
    required int itemId,
    int positionMs = 0,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      throw StateError('Native Fira core is unavailable');
    }
    final dto = await rust_api.castPlay(
      device: rust_api.CastDeviceDto(
        id: device.id,
        name: device.name,
        model: device.model,
        kind: device.kind,
        host: device.host,
        port: device.port,
        locationUrl: device.locationUrl,
      ),
      itemId: itemId,
      positionMs: BigInt.from(positionMs),
    );
    final deliveryMode = await _fetchCastDeliveryMode();
    return FiraCastPlaybackState.fromDto(dto, deliveryMode: deliveryMode);
  }

  Future<void> castPause() async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.castPause();
  }

  Future<void> castResume() async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.castResume();
  }

  Future<void> castSeek(int positionMs) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.castSeek(positionMs: BigInt.from(positionMs));
  }

  Future<void> castSetVolume(double volume) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.castSetVolume(volume: volume.clamp(0.0, 1.0));
  }

  Future<void> castStop() async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.castStop();
  }

  Future<String?> _fetchCastDeliveryMode() async {
    try {
      final raw = await getSetting('__fira_query__:cast:status');
      if (raw == null || raw.trim().isEmpty || raw.trim() == 'null') {
        return null;
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final mode = decoded['delivery_mode'];
        if (mode is String && mode.trim().isNotEmpty) {
          return mode.trim();
        }
      }
    } catch (_) {}
    return null;
  }

  Future<FiraCastPlaybackState?> castStatus() async {
    await ensureInitialized();
    if (!_nativeAvailable) return null;
    final dto = await rust_api.castStatus();
    if (dto == null) return null;
    final deliveryMode = await _fetchCastDeliveryMode();
    return FiraCastPlaybackState.fromDto(dto, deliveryMode: deliveryMode);
  }

  /// 启动 Connect 局域网服务（监听控制通道 + mDNS）。
  Future<int> connectStart() async {
    await ensureInitialized();
    if (!_nativeAvailable) return 0;
    return rust_api.connectStart();
  }

  Future<void> connectStop() async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.connectStop();
  }

  Future<FiraConnectSettings> connectSettings() async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      return const FiraConnectSettings(
        deviceId: '',
        deviceName: 'Fira Player',
        allowControl: true,
        port: 0,
        started: false,
      );
    }
    return FiraConnectSettings.fromDto(await rust_api.connectSettings());
  }

  Future<FiraConnectSettings> connectSetSettings({
    required String deviceName,
    required bool allowControl,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      return FiraConnectSettings(
        deviceId: '',
        deviceName: deviceName,
        allowControl: allowControl,
        port: 0,
        started: false,
      );
    }
    final dto = await rust_api.connectSetSettings(
      deviceName: deviceName,
      allowControl: allowControl,
    );
    return FiraConnectSettings.fromDto(dto);
  }

  Future<List<FiraConnectDevice>> connectDevices() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.connectDevices();
    return list.map(FiraConnectDevice.fromDto).toList();
  }

  Future<FiraConnectDevice> connectAddDevice({
    required String host,
    required int port,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      return FiraConnectDevice(
        deviceId: '',
        name: host,
        platform: '',
        host: host,
        port: port,
        paired: false,
        connected: false,
      );
    }
    final dto = await rust_api.connectAddDevice(host: host, port: port);
    return FiraConnectDevice.fromDto(dto);
  }

  /// 发起配对；返回 true 表示对方屏幕会显示 6 位配对码。
  Future<bool> connectPair(String deviceId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return false;
    return rust_api.connectPair(deviceId: deviceId);
  }

  Future<void> connectPairConfirm(String deviceId, String code) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.connectPairConfirm(deviceId: deviceId, code: code);
  }

  Future<void> connectPairCancel(String deviceId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.connectPairCancel(deviceId: deviceId);
  }

  Future<void> connectForget(String deviceId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.connectForget(deviceId: deviceId);
  }

  Future<void> connectDisconnect(String deviceId) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.connectDisconnect(deviceId: deviceId);
  }

  Future<FiraRemoteState> connectRemoteState(String deviceId) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      return const FiraRemoteState(
        state: 'idle',
        positionMs: 0,
        durationMs: 0,
        volume: 1,
        queueIndex: 0,
        queueLen: 0,
      );
    }
    return FiraRemoteState.fromDto(
      await rust_api.connectRemoteState(deviceId: deviceId),
    );
  }

  Future<void> connectControl({
    required String deviceId,
    required String kind,
    int? positionMs,
    double? volume,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.connectControl(
      deviceId: deviceId,
      kind: kind,
      positionMs: positionMs == null ? null : BigInt.from(positionMs),
      volume: volume,
    );
  }

  Future<List<FiraMediaRef>> connectRemoteQueue(
    String deviceId, {
    int offset = 0,
    int limit = 100,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.connectRemoteQueue(
      deviceId: deviceId,
      offset: offset,
      limit: limit,
    );
    return list.map(FiraMediaRef.fromDto).toList();
  }

  Future<FiraQueueReport> connectPlayOn({
    required String deviceId,
    required List<int> itemIds,
    int start = 0,
    int positionMs = 0,
    bool play = true,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable) {
      return const FiraQueueReport(
        total: 0,
        library: 0,
        sameSource: 0,
        stream: 0,
        skipped: 0,
      );
    }
    final dto = await rust_api.connectPlayOn(
      deviceId: deviceId,
      itemIds: Int64List.fromList(itemIds),
      start: start,
      positionMs: BigInt.from(positionMs),
      play: play,
    );
    return FiraQueueReport.fromDto(dto);
  }

  Future<void> connectReportState(FiraConnectPlaybackReport report) async {
    await ensureInitialized();
    if (!_nativeAvailable) return;
    await rust_api.connectReportState(
      report: rust_api.ConnectPlaybackReportDto(
        state: report.state,
        uid: report.uid,
        title: report.title,
        subtitle: report.subtitle,
        container: report.container,
        positionMs: BigInt.from(report.positionMs),
        durationMs: BigInt.from(report.durationMs),
        volume: report.volume,
        queueIndex: report.queueIndex,
        queueLen: report.queueLen,
        queue: report.queue.map((m) => m.toDto()).toList(),
      ),
    );
  }

  Future<List<FiraConnectEvent>> connectPollEvents() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.connectPollEvents();
    return list.map(FiraConnectEvent.fromDto).toList();
  }

  Future<List<FiraLocalCommand>> connectPollCommands() async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.connectPollCommands();
    return list.map(FiraLocalCommand.fromDto).toList();
  }

  /// 获取 Jellyfin 风格的「接下来看（Next Up）」下一集正片列表。
  Future<List<FiraMediaItem>> listNextUpEpisodes({int limit = 12}) async {
    await ensureInitialized();
    if (!_nativeAvailable) return const [];
    final list = await rust_api.listNextUpEpisodes(limit: limit);
    return list.map(FiraMediaItem.fromDto).toList();
  }

  /// 获取本地相似影视推荐列表（More Like This）。
  Future<List<FiraMediaItem>> listSimilarItems(
    int itemId, {
    int limit = 10,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemId <= 0) return const [];
    final list = await rust_api.listSimilarItems(itemId: itemId, limit: limit);
    return list.map(FiraMediaItem.fromDto).toList();
  }

  /// 原子批量标记整部剧集或指定季为已看/未看，返回更新的单集数量。
  Future<int> markSeriesOrSeasonWatched({
    required int seriesId,
    int? seasonNo,
    required bool watched,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable || seriesId <= 0) return 0;
    return rust_api.markSeriesOrSeasonWatched(
      seriesId: seriesId,
      seasonNo: seasonNo,
      watched: watched,
    );
  }

  /// 列出同一部影视关联的全部可用版本（多分辨率 / 本地与 NAS 副本）。
  Future<List<FiraMediaVersion>> listItemVersions(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemId <= 0) return const [];
    final list = await rust_api.listItemVersions(itemId: itemId);
    return list.map(FiraMediaVersion.fromDto).toList();
  }

  /// 自动选择最佳播放版本。
  Future<FiraMediaVersion?> selectBestVersion(
    int itemId, {
    bool preferLocal = true,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemId <= 0) return null;
    final dto = await rust_api.selectBestVersion(
      itemId: itemId,
      preferLocal: preferLocal,
    );
    return dto == null ? null : FiraMediaVersion.fromDto(dto);
  }

  /// 查询指定影视的演职员列表（LIB-08）。
  Future<List<FiraItemCredit>> listItemCredits(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemId <= 0) return const [];
    final list = await rust_api.listItemCredits(itemId: itemId);
    return list.map(FiraItemCredit.fromDto).toList();
  }

  /// 查询演职员详情及其本机片库参演作品（LIB-08）。
  Future<FiraPersonDetail?> getPersonDetail(int personId) async {
    await ensureInitialized();
    if (!_nativeAvailable || personId <= 0) return null;
    final dto = await rust_api.getPersonDetail(personId: personId);
    return FiraPersonDetail.fromDto(dto);
  }

  /// 按姓名查找演职员主键 ID（LIB-08）。
  Future<int?> findPersonByName(String name) async {
    await ensureInitialized();
    if (!_nativeAvailable || name.trim().isEmpty) return null;
    return rust_api.findPersonByName(name: name.trim());
  }

  /// 查询进度条缩略图预览帧（支持 `.bif` JPEG 与 WebVTT 雪碧图）。
  Future<FiraTrickplayFrame?> getTrickplayFrameForItem(
    int itemId,
    int positionMs,
  ) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemId <= 0 || positionMs < 0) return null;
    final dto = await rust_api.getTrickplayFrameForItem(
      itemId: itemId,
      positionMs: BigInt.from(positionMs),
    );
    return dto == null ? null : FiraTrickplayFrame.fromDto(dto);
  }

  /// 查询持久化片头/片尾跳过区间（ENR-08）。
  Future<List<FiraIntroSegment>> getIntroSegmentsForItem(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemId <= 0) return const [];
    final list = await rust_api.getIntroSegmentsForItem(itemId: itemId);
    return list.map(FiraIntroSegment.fromDto).toList();
  }

  /// 保存单集手动标记的 OP/ED 区间（ENR-08）。
  Future<FiraIntroSegment?> saveManualIntroSegment({
    required int itemId,
    required String kind,
    required int startMs,
    required int endMs,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemId <= 0) return null;
    final dto = await rust_api.saveManualIntroSegment(
      itemId: itemId,
      kind: kind,
      startMs: BigInt.from(startMs),
      endMs: BigInt.from(endMs),
    );
    return FiraIntroSegment.fromDto(dto);
  }

  /// 将手动标记的 OP/ED 传播应用至同剧集同季全部单集（ENR-08）。
  Future<List<FiraIntroSegment>> applySeasonIntroSegment({
    required int itemId,
    required String kind,
    required int startMs,
    required int endMs,
  }) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemId <= 0) return const [];
    final list = await rust_api.applySeasonIntroSegment(
      itemId: itemId,
      kind: kind,
      startMs: BigInt.from(startMs),
      endMs: BigInt.from(endMs),
    );
    return list.map(FiraIntroSegment.fromDto).toList();
  }

  /// 从 Jellyfin / Emby 媒体服务器同步跳过区间到本地库（ENR-08）。
  Future<List<FiraIntroSegment>> syncServerIntroSegments(int itemId) async {
    await ensureInitialized();
    if (!_nativeAvailable || itemId <= 0) return const [];
    final list = await rust_api.syncServerIntroSegments(itemId: itemId);
    return list.map(FiraIntroSegment.fromDto).toList();
  }
}

final firaCoreProvider = Provider<FiraCoreService>((ref) => FiraCoreService());

/// 原生核心初始化状态（用于在媒体源页等位置明确提示核心未加载的原因）。
final firaCoreStatusProvider = FutureProvider<(bool available, String? error)>((
  ref,
) async {
  final core = ref.read(firaCoreProvider);
  await core.ensureInitialized();
  return (core.nativeAvailable, core.initError);
});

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

final pluginsProvider = FutureProvider<List<FiraPluginInfo>>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).pluginList();
});

final viewingStatsProvider = FutureProvider<FiraViewingStats>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  ref.watch(activeFamilyProfileProvider);
  return ref.read(firaCoreProvider).viewingStats();
});

final offlineDownloadsProvider = FutureProvider<List<FiraOfflineDownload>>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  ref.watch(activeFamilyProfileProvider);
  return ref.read(firaCoreProvider).offlineList();
});

final offlineStorageProvider = FutureProvider<FiraOfflineStorage>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).offlineStorage();
});

final dlnaReceiverStatusProvider = FutureProvider<FiraDlnaReceiverStatus>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).dlnaReceiverStatus();
});

final collectionsProvider = FutureProvider<List<FiraCollectionSummary>>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  ref.watch(activeFamilyProfileProvider);
  return ref.read(firaCoreProvider).listCollections();
});

final collectionItemsProvider = FutureProvider.family<List<FiraMediaItem>, int>(
  (ref, collectionId) async {
    ref.watch(libraryRefreshTickProvider);
    ref.watch(activeFamilyProfileProvider);
    return ref.read(firaCoreProvider).listCollectionItems(collectionId);
  },
);

final itemCollectionIdsProvider = FutureProvider.family<List<int>, int>((
  ref,
  itemId,
) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).listItemCollectionIds(itemId);
});

final healthSummaryProvider = FutureProvider<FiraHealthSummary>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).healthSummary();
});

final healthDuplicatesProvider =
    FutureProvider<List<FiraDuplicateVideoGroup>>((ref) async {
      ref.watch(libraryRefreshTickProvider);
      return ref.read(firaCoreProvider).healthDuplicates();
    });

final healthIssuesProvider =
    FutureProvider.family<List<FiraHealthIssueItem>, String>((ref, kind) async {
      ref.watch(libraryRefreshTickProvider);
      return ref.read(firaCoreProvider).healthIssues(kind);
    });

final networkStatusProvider = FutureProvider<FiraNetworkStatus>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).networkStatus();
});

final sourcesProvider = FutureProvider<List<FiraSource>>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).listSources();
});

/// Currently active family profile (defaults cleanly to `"owner"`).
/// Shared across shell and library/home providers to avoid redundant FFI calls.
final activeFamilyProfileProvider = FutureProvider<FiraUserProfile>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).getActiveProfile();
});

/// Resolves the active profile via [activeFamilyProfileProvider] and returns it
/// only when parental/profile scoping restrictions apply.
Future<FiraUserProfile?> resolveRestrictedActiveProfile(Ref ref) async {
  try {
    final active = await ref.watch(activeFamilyProfileProvider.future);
    if (!active.isOwner || active.isKids || active.maxRating != null) {
      return active;
    }
  } catch (_) {}
  return null;
}

/// Capped initial fetch size for Home "Recently Added" so startup does not
/// deserialize 100+ items before the user scrolls or visits Library.
const int homeRecentMediaLimit = 36;

final continueWatchingProvider = FutureProvider<List<FiraMediaItem>>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  final core = ref.read(firaCoreProvider);
  final restricted = await resolveRestrictedActiveProfile(ref);
  if (restricted != null) {
    return core.listContinueWatchingForProfile(profileId: restricted.id);
  }
  return core.listContinueWatching();
});

final nextUpEpisodesProvider = FutureProvider<List<FiraMediaItem>>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  ref.watch(activeFamilyProfileProvider);
  return ref.read(firaCoreProvider).listNextUpEpisodes(limit: 12);
});

final similarItemsProvider = FutureProvider.family<List<FiraMediaItem>, int>((
  ref,
  itemId,
) async {
  ref.watch(libraryRefreshTickProvider);
  ref.watch(activeFamilyProfileProvider);
  return ref.read(firaCoreProvider).listSimilarItems(itemId, limit: 10);
});

final itemVersionsProvider = FutureProvider.family<List<FiraMediaVersion>, int>(
  (ref, itemId) async {
    ref.watch(libraryRefreshTickProvider);
    return ref.read(firaCoreProvider).listItemVersions(itemId);
  },
);

final itemCreditsProvider = FutureProvider.family<List<FiraItemCredit>, int>((
  ref,
  itemId,
) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).listItemCredits(itemId);
});

final libraryMediaProvider = FutureProvider.family<List<FiraMediaItem>, String?>(
  (ref, kind) async {
    ref.watch(libraryRefreshTickProvider);
    final core = ref.read(firaCoreProvider);
    final restricted = await resolveRestrictedActiveProfile(ref);
    if (restricted != null) {
      return core.listMediaForProfile(profileId: restricted.id, kind: kind);
    }
    return core.listMedia(kind: kind);
  },
);

/// Capped Home "Recently Added" feed (`limit: homeRecentMediaLimit`) that
/// reuses [activeFamilyProfileProvider] instead of redundant profile FFI calls.
final homeRecentMediaProvider = FutureProvider<List<FiraMediaItem>>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  final core = ref.read(firaCoreProvider);
  final restricted = await resolveRestrictedActiveProfile(ref);
  if (restricted != null) {
    return core.listMediaForProfile(
      profileId: restricted.id,
      limit: homeRecentMediaLimit,
    );
  }
  return core.listMedia(limit: homeRecentMediaLimit);
});

final mediaDetailProvider = FutureProvider.family<FiraMediaDetail?, int>((
  ref,
  itemId,
) async {
  ref.watch(libraryRefreshTickProvider);
  ref.watch(activeFamilyProfileProvider);
  return ref.read(firaCoreProvider).getMediaDetail(itemId);
});

final syncConfigProvider = FutureProvider<FiraSyncConfig>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).getSyncConfig();
});

final enrichConfigStatusProvider = FutureProvider<FiraEnrichConfigStatus>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).getEnrichConfigStatus();
});

final enrichCandidatesProvider = FutureProvider<List<FiraEnrichCandidate>>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).listEnrichCandidates();
});

/// 扫库后是否自动免 Key 联网刮削（默认开启，并持久化到 SQLite setting 表）。
final autoEnrichAfterScanProvider =
    NotifierProvider<AutoEnrichAfterScanNotifier, bool>(
      AutoEnrichAfterScanNotifier.new,
    );

class AutoEnrichAfterScanNotifier extends Notifier<bool> {
  static const String _key = 'enrich.auto_after_scan';
  bool _loaded = false;

  @override
  bool build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return true;
  }

  Future<void> _hydrate() async {
    final saved = await ref.read(firaCoreProvider).getSetting(_key);
    if (saved == 'false' || saved == '0') {
      state = false;
    } else if (saved == 'true' || saved == '1') {
      state = true;
    }
  }

  Future<void> set(bool enabled) async {
    state = enabled;
    await ref
        .read(firaCoreProvider)
        .setSetting(_key, enabled ? 'true' : 'false');
  }
}

/// 是否启用 NAS 共享扫描索引（.fira/index，默认开启）。
final sharedScanIndexProvider =
    NotifierProvider<SharedScanIndexNotifier, bool>(
      SharedScanIndexNotifier.new,
    );

class SharedScanIndexNotifier extends Notifier<bool> {
  static const String _key = 'scanner.shared_index';
  bool _loaded = false;

  @override
  bool build() {
    if (!_loaded) {
      _loaded = true;
      unawaited(_hydrate());
    }
    return true;
  }

  Future<void> _hydrate() async {
    final saved = await ref.read(firaCoreProvider).getSetting(_key);
    if (saved == 'false' || saved == '0') {
      state = false;
    } else if (saved == 'true' || saved == '1') {
      state = true;
    }
  }

  Future<void> set(bool enabled) async {
    state = enabled;
    await ref
        .read(firaCoreProvider)
        .setSetting(_key, enabled ? 'true' : 'false');
  }
}
