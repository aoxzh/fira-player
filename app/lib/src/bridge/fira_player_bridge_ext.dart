// 播放器高阶能力 Rust 桥接扩展（ENR-05 在线字幕、ENR-06 AI 双语字幕、ENR-07 弹幕自动匹配、SYN-05 实时观影记录）。
//
// 通过 extension 挂载到 [FiraCoreService]，零改动 `fira_core_service.dart`，
// 直接复用已在 `app/lib/src/rust/api.dart` 中生成好的 FRB 接口，并在原生桥接未就绪时优雅降级。

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../rust/api.dart' as rust_api;
import 'fira_core_service.dart';

/// Rust RPC command key for saving a subtitle sidecar next to video + deterministic cache.
const String kCmdSubtitleSaveSidecar = '__fira_cmd__:subtitle:save_sidecar';

/// Rust RPC one-shot result prefix for [kCmdSubtitleSaveSidecar].
const String kCmdResultSubtitlePrefix = '__fira_cmd_result__:subtitle:';

/// Rust RPC command key for Fira Connect direct-URI playback handoff.
const String kCmdConnectPlayDirect = '__fira_cmd__:connect:play_direct';

/// Rust RPC query prefix for Direct-Mode server Trickplay frames (`itemId == 0`).
const String kQueryTrickplayDirectPrefix = '__fira_query__:trickplay:direct:';

int _playerBridgeRpcSeq = 0;

/// 在线字幕搜索候选条目（来自 OpenSubtitles / Rust `searchOnlineSubtitles`，ENR-05）。
@immutable
class FiraOnlineSubtitleResult {
  const FiraOnlineSubtitleResult({
    required this.provider,
    required this.id,
    required this.fileId,
    required this.fileName,
    required this.language,
    required this.format,
    this.rating,
    required this.downloadCount,
    this.hearingImpaired = false,
    this.release,
    this.fps,
    this.moviehashMatch = false,
    this.fromTrusted = false,
  });

  final String provider;
  final String id;
  final String fileId;
  final String fileName;
  final String language;
  final String format;
  final double? rating;
  final int downloadCount;
  final bool hearingImpaired;
  final String? release;
  final double? fps;
  final bool moviehashMatch;
  final bool fromTrusted;

  factory FiraOnlineSubtitleResult.fromDto(
    rust_api.OnlineSubtitleResultDto dto,
  ) => FiraOnlineSubtitleResult(
    provider: dto.provider,
    id: dto.id,
    fileId: dto.fileId,
    fileName: dto.fileName,
    language: dto.language,
    format: dto.format,
    rating: dto.rating,
    downloadCount: dto.downloadCount.toInt(),
    hearingImpaired: dto.hearingImpaired,
    release: dto.release,
    fps: dto.fps,
    moviehashMatch: dto.moviehashMatch,
    fromTrusted: dto.fromTrusted,
  );

  rust_api.OnlineSubtitleResultDto toDto() => rust_api.OnlineSubtitleResultDto(
    provider: provider,
    id: id,
    fileId: fileId,
    fileName: fileName,
    language: language,
    format: format,
    rating: rating,
    downloadCount: BigInt.from(downloadCount < 0 ? 0 : downloadCount),
    hearingImpaired: hearingImpaired,
    release: release,
    fps: fps,
    moviehashMatch: moviehashMatch,
    fromTrusted: fromTrusted,
  );
}

/// 在线字幕下载结果（来自 Rust `downloadOnlineSubtitle`，ENR-05）。
@immutable
class FiraOnlineSubtitleDownload {
  const FiraOnlineSubtitleDownload({
    required this.provider,
    required this.fileId,
    required this.fileName,
    required this.format,
    required this.contentUtf8,
    this.remainingDownloads,
    this.savedPath,
    this.sidecarPath,
    this.registeredInDb = false,
  });

  final String provider;
  final String fileId;
  final String fileName;
  final String format;
  final String contentUtf8;
  final int? remainingDownloads;
  final String? savedPath;
  final String? sidecarPath;
  final bool registeredInDb;

  bool get savedToSidecar =>
      sidecarPath != null && sidecarPath!.trim().isNotEmpty;

  FiraOnlineSubtitleDownload copyWith({
    String? savedPath,
    String? sidecarPath,
    bool? registeredInDb,
  }) => FiraOnlineSubtitleDownload(
    provider: provider,
    fileId: fileId,
    fileName: fileName,
    format: format,
    contentUtf8: contentUtf8,
    remainingDownloads: remainingDownloads,
    savedPath: savedPath ?? this.savedPath,
    sidecarPath: sidecarPath ?? this.sidecarPath,
    registeredInDb: registeredInDb ?? this.registeredInDb,
  );

  factory FiraOnlineSubtitleDownload.fromDto(
    rust_api.OnlineSubtitleDownloadDto dto,
  ) => FiraOnlineSubtitleDownload(
    provider: dto.provider,
    fileId: dto.fileId,
    fileName: dto.fileName,
    format: dto.format,
    contentUtf8: dto.contentUtf8,
    remainingDownloads: dto.remainingDownloads?.toInt(),
    savedPath: dto.savedPath,
  );
}

/// 字幕侧车保存结果（对应 Rust `SaveSubtitleSidecarOutcome`）。
@immutable
class FiraSaveSubtitleSidecarOutcome {
  const FiraSaveSubtitleSidecarOutcome({
    required this.savedPath,
    this.sidecarPath,
    required this.cachePath,
    this.registeredInDb = false,
  });

  final String savedPath;
  final String? sidecarPath;
  final String cachePath;
  final bool registeredInDb;

  bool get savedToSidecar =>
      sidecarPath != null && sidecarPath!.trim().isNotEmpty;

  factory FiraSaveSubtitleSidecarOutcome.fromJson(Map<String, dynamic> json) {
    final rawSidecar = json['sidecar_path']?.toString().trim();
    return FiraSaveSubtitleSidecarOutcome(
      savedPath: json['saved_path']?.toString().trim() ?? '',
      sidecarPath: (rawSidecar != null && rawSidecar.isNotEmpty)
          ? rawSidecar
          : null,
      cachePath: json['cache_path']?.toString().trim() ?? '',
      registeredInDb: json['registered_in_db'] == true,
    );
  }

  static FiraSaveSubtitleSidecarOutcome? tryParseJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return FiraSaveSubtitleSidecarOutcome.fromJson(
        decoded.cast<String, dynamic>(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Direct-Mode 服务器 Trickplay 预览帧（对应 `__fira_query__:trickplay:direct:`）。
@immutable
class FiraDirectTrickplayFrame {
  const FiraDirectTrickplayFrame({
    this.imageUrl,
    this.imageBytes,
    this.x = 0,
    this.y = 0,
    this.width = 0,
    this.height = 0,
    this.index = 0,
    this.intervalMs = 0,
    this.httpHeaders,
  });

  final String? imageUrl;
  final Uint8List? imageBytes;
  final int x;
  final int y;
  final int width;
  final int height;
  final int index;
  final int intervalMs;
  final Map<String, String>? httpHeaders;

  static Map<String, String>? _parseHeaders(Object? raw) {
    if (raw == null) return null;
    final out = <String, String>{};
    if (raw is List) {
      for (final entry in raw) {
        if (entry is List && entry.length >= 2) {
          final k = entry[0]?.toString().trim() ?? '';
          final v = entry[1]?.toString() ?? '';
          if (k.isNotEmpty) out[k] = v;
        }
      }
    } else if (raw is Map) {
      raw.forEach((key, value) {
        final k = key?.toString().trim() ?? '';
        if (k.isNotEmpty && value != null) {
          out[k] = value.toString();
        }
      });
    }
    return out.isEmpty ? null : out;
  }

  static FiraDirectTrickplayFrame? tryParseJson(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty || trimmed == 'null') return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) return null;
      final map = decoded.cast<String, dynamic>();
      final rawUrl = map['image_url']?.toString().trim();
      Uint8List? bytes;
      final rawB64 = map['image_base64']?.toString().trim();
      if (rawB64 != null && rawB64.isNotEmpty) {
        try {
          bytes = base64Decode(rawB64);
        } catch (_) {}
      }
      final hasUrl = rawUrl != null && rawUrl.isNotEmpty;
      final hasBytes = bytes != null && bytes.isNotEmpty;
      if (!hasUrl && !hasBytes) return null;
      return FiraDirectTrickplayFrame(
        imageUrl: hasUrl ? rawUrl : null,
        imageBytes: hasBytes ? bytes : null,
        x: (map['x'] as num?)?.round() ?? 0,
        y: (map['y'] as num?)?.round() ?? 0,
        width:
            (map['width'] as num?)?.round() ??
            (map['w'] as num?)?.round() ??
            0,
        height:
            (map['height'] as num?)?.round() ??
            (map['h'] as num?)?.round() ??
            0,
        index: (map['index'] as num?)?.round() ?? 0,
        intervalMs: (map['interval_ms'] as num?)?.round() ?? 0,
        httpHeaders: _parseHeaders(map['http_headers']),
      );
    } catch (_) {
      return null;
    }
  }
}

/// AI 双语字幕翻译结果（支持 ASS/SRT/VTT 与 SQLite 翻译缓存，ENR-06）。
@immutable
class FiraBilingualTranslationResult {
  const FiraBilingualTranslationResult({
    required this.content,
    required this.format,
    required this.sourceHash,
    required this.targetLang,
    required this.provider,
    required this.fromCache,
  });

  final String content;
  final String format;
  final String sourceHash;
  final String targetLang;
  final String provider;
  final bool fromCache;

  factory FiraBilingualTranslationResult.fromDto(
    rust_api.BilingualTranslationResultDto dto,
  ) => FiraBilingualTranslationResult(
    content: dto.content,
    format: dto.format,
    sourceHash: dto.sourceHash,
    targetLang: dto.targetLang,
    provider: dto.provider,
    fromCache: dto.fromCache,
  );
}

/// 单条弹幕记录（来自 Rust `fetchDanmakuForItem`，ENR-07）。
@immutable
class FiraDanmakuComment {
  const FiraDanmakuComment({
    required this.timeSec,
    required this.mode,
    required this.colorRgb,
    required this.text,
    required this.source,
  });

  final double timeSec;
  final String mode;
  final int colorRgb;
  final String text;
  final String source;

  factory FiraDanmakuComment.fromDto(rust_api.DanmakuCommentDto dto) =>
      FiraDanmakuComment(
        timeSec: dto.timeSec,
        mode: dto.mode,
        colorRgb: dto.colorRgb,
        text: dto.text,
        source: dto.source,
      );
}

/// 影片弹幕拉取结果（本地/VFS 侧车或弹弹play 哈希/标题匹配，ENR-07）。
@immutable
class FiraDanmakuFetchResult {
  const FiraDanmakuFetchResult({
    required this.comments,
    required this.source,
    this.matchedEpisodeId,
    this.shiftSec = 0.0,
  });

  final List<FiraDanmakuComment> comments;
  final String source;
  final int? matchedEpisodeId;
  final double shiftSec;

  factory FiraDanmakuFetchResult.fromDto(rust_api.DanmakuFetchResultDto dto) =>
      FiraDanmakuFetchResult(
        comments: dto.comments.map(FiraDanmakuComment.fromDto).toList(),
        source: dto.source,
        matchedEpisodeId: dto.matchedEpisodeId?.toInt(),
        shiftSec: dto.shiftSec,
      );
}

/// 观影记录同步结果报告（Trakt / Bangumi / Simkl，SYN-05）。
@immutable
class FiraScrobbleReport {
  const FiraScrobbleReport({
    required this.provider,
    this.action,
    this.progressPercent,
    required this.markedWatched,
    this.remoteId,
    this.error,
  });

  final String provider;
  final String? action;
  final double? progressPercent;
  final bool markedWatched;
  final String? remoteId;
  final String? error;

  factory FiraScrobbleReport.fromDto(rust_api.ScrobbleReportDto dto) =>
      FiraScrobbleReport(
        provider: dto.provider,
        action: dto.action,
        progressPercent: dto.progressPercent,
        markedWatched: dto.markedWatched,
        remoteId: dto.remoteId,
        error: dto.error,
      );
}

/// 纯 Dart 单测 / Widget 测试钩子，允许在不加载原生 FFI 动态库时注入确定性模拟返回。
@visibleForTesting
class FiraPlayerBridgeTestDelegate {
  const FiraPlayerBridgeTestDelegate({
    this.onSearchOnlineSubtitles,
    this.onDownloadOnlineSubtitle,
    this.onSaveSubtitleSidecar,
    this.onConnectPlayDirect,
    this.onGetDirectTrickplayFrame,
    this.onTranslateSubtitleBilingual,
    this.onFetchDanmakuForItem,
    this.onScrobbleItemPlayback,
  });

  final Future<List<FiraOnlineSubtitleResult>> Function({
    int? itemId,
    String? title,
    String? imdbId,
    int? tmdbId,
    int? season,
    int? episode,
    required List<String> languages,
  })?
  onSearchOnlineSubtitles;

  final Future<FiraOnlineSubtitleDownload?> Function({
    required FiraOnlineSubtitleResult subtitle,
    int? saveNextToItemId,
  })?
  onDownloadOnlineSubtitle;

  final Future<FiraSaveSubtitleSidecarOutcome?> Function({
    int? itemId,
    String? itemUid,
    int? saveNextToSourceId,
    String? saveNextToRelPath,
    String? localVideoPath,
    required String language,
    required String format,
    String? contentUtf8,
    String? contentBase64,
    String? sourceFilePath,
  })?
  onSaveSubtitleSidecar;

  final Future<void> Function({
    required String deviceId,
    required String uri,
    required String title,
    required List<List<String>> headers,
    required int positionMs,
  })?
  onConnectPlayDirect;

  final Future<FiraDirectTrickplayFrame?> Function({
    required int sourceId,
    required String remoteId,
    required int positionMs,
  })?
  onGetDirectTrickplayFrame;

  final Future<FiraBilingualTranslationResult?> Function({
    required String sourceContent,
    String? formatHint,
    required int focusTimeMs,
    required String mode,
    String? secondaryStyleTag,
    required String baseUrl,
    String? apiKey,
    required String model,
    required String targetLang,
    int? batchSize,
    int? concurrency,
  })?
  onTranslateSubtitleBilingual;

  final Future<FiraDanmakuFetchResult?> Function({
    required int itemId,
    required bool allowOnline,
  })?
  onFetchDanmakuForItem;

  final Future<List<FiraScrobbleReport>> Function({
    required int itemId,
    required String action,
    required double progressPercent,
  })?
  onScrobbleItemPlayback;
}

final Expando<FiraPlayerBridgeTestDelegate> _playerBridgeTestDelegates =
    Expando<FiraPlayerBridgeTestDelegate>('fira_player_bridge_test_delegate');

/// 为指定 [FiraCoreService] 实例绑定或清除播放器桥接测试替身。
@visibleForTesting
void setFiraPlayerBridgeTestDelegate(
  FiraCoreService core,
  FiraPlayerBridgeTestDelegate? delegate,
) {
  _playerBridgeTestDelegates[core] = delegate;
}

/// 播放器专用 Rust 核心能力扩展。
extension FiraPlayerBridgeExt on FiraCoreService {
  /// 检查当前实例是否可直接调用播放器扩展桥接（原生就绪或已挂载测试替身）。
  bool get hasPlayerBridgeSupport =>
      nativeAvailable || _playerBridgeTestDelegates[this] != null;

  /// 在线搜索字幕（支持 OpenSubtitles 64 位文件哈希与片名/季集检索，ENR-05）。
  Future<List<FiraOnlineSubtitleResult>> searchOnlineSubtitles({
    int? itemId,
    String? title,
    String? imdbId,
    int? tmdbId,
    int? season,
    int? episode,
    List<String> languages = const ['zh-cn', 'zh-tw', 'en'],
  }) async {
    final cleanLangs = languages
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final effectiveLangs =
        cleanLangs.isEmpty ? const ['zh-cn', 'en'] : cleanLangs;
    final delegate = _playerBridgeTestDelegates[this];
    if (delegate?.onSearchOnlineSubtitles != null) {
      return delegate!.onSearchOnlineSubtitles!(
        itemId: itemId,
        title: title,
        imdbId: imdbId,
        tmdbId: tmdbId,
        season: season,
        episode: episode,
        languages: effectiveLangs,
      );
    }

    await ensureInitialized();
    if (!nativeAvailable) return const [];
    final dtos = await rust_api.searchOnlineSubtitles(
      itemId: (itemId != null && itemId > 0) ? itemId : null,
      title: title?.trim().isEmpty == true ? null : title?.trim(),
      imdbId: imdbId?.trim().isEmpty == true ? null : imdbId?.trim(),
      tmdbId: (tmdbId != null && tmdbId > 0) ? BigInt.from(tmdbId) : null,
      season: season,
      episode: episode,
      languages: effectiveLangs,
    );
    return dtos.map(FiraOnlineSubtitleResult.fromDto).toList();
  }

  /// 下载在线字幕候选，并在提供 `saveNextToItemId` 时写入视频同目录侧车或本地缓存（ENR-05）。
  Future<FiraOnlineSubtitleDownload?> downloadOnlineSubtitle({
    required FiraOnlineSubtitleResult subtitle,
    int? saveNextToItemId,
  }) async {
    final delegate = _playerBridgeTestDelegates[this];
    if (delegate?.onDownloadOnlineSubtitle != null) {
      return delegate!.onDownloadOnlineSubtitle!(
        subtitle: subtitle,
        saveNextToItemId: saveNextToItemId,
      );
    }

    await ensureInitialized();
    if (!nativeAvailable) return null;
    final dto = await rust_api.downloadOnlineSubtitle(
      subtitle: subtitle.toDto(),
      saveNextToItemId:
          (saveNextToItemId != null && saveNextToItemId > 0)
              ? saveNextToItemId
              : null,
    );
    return FiraOnlineSubtitleDownload.fromDto(dto);
  }

  /// 通过 Rust 核心执行 AI 双语字幕翻译（支持 ASS/SRT/VTT、播放进度优先调度与 SQLite 缓存，ENR-06）。
  Future<FiraBilingualTranslationResult?> translateSubtitleBilingual({
    required String sourceContent,
    String? formatHint,
    int focusTimeMs = 0,
    String mode = 'bilingual_translated_top',
    String? secondaryStyleTag,
    required String baseUrl,
    String? apiKey,
    required String model,
    String targetLang = 'zh-CN',
    int? batchSize,
    int? concurrency,
  }) async {
    final cleanContent = sourceContent;
    if (cleanContent.trim().isEmpty) return null;
    final safeFocus = focusTimeMs < 0 ? 0 : focusTimeMs;
    final cleanKey = apiKey?.trim().isEmpty == true ? null : apiKey?.trim();
    final delegate = _playerBridgeTestDelegates[this];
    if (delegate?.onTranslateSubtitleBilingual != null) {
      return delegate!.onTranslateSubtitleBilingual!(
        sourceContent: cleanContent,
        formatHint: formatHint,
        focusTimeMs: safeFocus,
        mode: mode,
        secondaryStyleTag: secondaryStyleTag,
        baseUrl: baseUrl.trim(),
        apiKey: cleanKey,
        model: model.trim(),
        targetLang: targetLang.trim().isEmpty ? 'zh-CN' : targetLang.trim(),
        batchSize: batchSize,
        concurrency: concurrency,
      );
    }

    await ensureInitialized();
    if (!nativeAvailable) return null;
    final dto = await rust_api.translateSubtitleBilingual(
      req: rust_api.BilingualTranslationRequestDto(
        sourceContent: cleanContent,
        formatHint: formatHint?.trim().isEmpty == true ? null : formatHint,
        focusTimeMs: BigInt.from(safeFocus),
        mode: mode,
        secondaryStyleTag: secondaryStyleTag,
        baseUrl: baseUrl.trim(),
        apiKey: cleanKey,
        model: model.trim(),
        targetLang: targetLang.trim().isEmpty ? 'zh-CN' : targetLang.trim(),
        batchSize: batchSize,
        concurrency: concurrency,
      ),
    );
    return FiraBilingualTranslationResult.fromDto(dto);
  }

  /// 为指定影片自动拉取弹幕（本地/VFS 同目录侧车优先，回落弹弹play 前 16 MiB 哈希 + 标题匹配，ENR-07）。
  Future<FiraDanmakuFetchResult?> fetchDanmakuForItem({
    required int itemId,
    bool allowOnline = true,
  }) async {
    if (itemId <= 0) return null;
    final delegate = _playerBridgeTestDelegates[this];
    if (delegate?.onFetchDanmakuForItem != null) {
      return delegate!.onFetchDanmakuForItem!(
        itemId: itemId,
        allowOnline: allowOnline,
      );
    }

    await ensureInitialized();
    if (!nativeAvailable) return null;
    try {
      final dto = await rust_api.fetchDanmakuForItem(
        itemId: itemId,
        allowOnline: allowOnline,
      );
      return FiraDanmakuFetchResult.fromDto(dto);
    } catch (e) {
      debugPrint('FiraPlayerBridgeExt.fetchDanmakuForItem failed: $e');
      return null;
    }
  }

  /// 上报实时播放进度至已配置的 Trakt / Bangumi / Simkl（尽最大努力、非阻塞、绝不抛出，SYN-05）。
  Future<List<FiraScrobbleReport>> scrobbleItemPlayback({
    required int itemId,
    required String action,
    required double progressPercent,
  }) async {
    if (itemId <= 0) return const [];
    final clamped = progressPercent.clamp(0.0, 100.0).toDouble();
    final delegate = _playerBridgeTestDelegates[this];
    if (delegate?.onScrobbleItemPlayback != null) {
      try {
        return await delegate!.onScrobbleItemPlayback!(
          itemId: itemId,
          action: action,
          progressPercent: clamped,
        );
      } catch (e) {
        debugPrint('FiraPlayerBridgeExt.scrobbleItemPlayback delegate error: $e');
        return const [];
      }
    }

    await ensureInitialized();
    if (!nativeAvailable) return const [];
    try {
      final dtos = await rust_api.scrobbleItemPlayback(
        itemId: itemId,
        action: action,
        progressPercent: clamped,
      );
      return dtos.map(FiraScrobbleReport.fromDto).toList();
    } catch (e) {
      debugPrint('FiraPlayerBridgeExt.scrobbleItemPlayback failed: $e');
      return const [];
    }
  }

  /// 调用 Rust `__fira_cmd__:subtitle:save_sidecar` 将字幕保存至影片同目录（本地/NAS/VFS/BDMV）
  /// 并注册至 SQLite `media_stream`，同时保留确定性本地缓存路径。
  Future<FiraSaveSubtitleSidecarOutcome?> saveSubtitleSidecar({
    int? itemId,
    String? itemUid,
    int? saveNextToSourceId,
    String? saveNextToRelPath,
    String? localVideoPath,
    required String language,
    required String format,
    String? contentUtf8,
    String? contentBase64,
    String? sourceFilePath,
  }) async {
    final cleanUid = itemUid?.trim();
    final cleanRel = saveNextToRelPath?.trim();
    final cleanLocal = localVideoPath?.trim();
    final cleanSourcePath = sourceFilePath?.trim();
    final delegate = _playerBridgeTestDelegates[this];
    if (delegate?.onSaveSubtitleSidecar != null) {
      return delegate!.onSaveSubtitleSidecar!(
        itemId: itemId,
        itemUid: (cleanUid != null && cleanUid.isNotEmpty) ? cleanUid : null,
        saveNextToSourceId: saveNextToSourceId,
        saveNextToRelPath: (cleanRel != null && cleanRel.isNotEmpty)
            ? cleanRel
            : null,
        localVideoPath: (cleanLocal != null && cleanLocal.isNotEmpty)
            ? cleanLocal
            : null,
        language: language.trim(),
        format: format.trim(),
        contentUtf8: contentUtf8,
        contentBase64: contentBase64,
        sourceFilePath: (cleanSourcePath != null && cleanSourcePath.isNotEmpty)
            ? cleanSourcePath
            : null,
      );
    }

    final reqId =
        'sub_${DateTime.now().microsecondsSinceEpoch}_${++_playerBridgeRpcSeq}';
    final payload = <String, Object?>{
      'req_id': reqId,
      if (itemId != null && itemId > 0) 'item_id': itemId,
      if (cleanUid != null && cleanUid.isNotEmpty) 'item_uid': cleanUid,
      if (saveNextToSourceId != null && saveNextToSourceId > 0)
        'save_next_to_source_id': saveNextToSourceId,
      if (cleanRel != null && cleanRel.isNotEmpty)
        'save_next_to_rel_path': cleanRel,
      if (cleanLocal != null && cleanLocal.isNotEmpty)
        'local_video_path': cleanLocal,
      'language': language.trim(),
      'format': format.trim(),
      if (contentUtf8 != null && contentUtf8.isNotEmpty)
        'content_utf8': contentUtf8,
      if (contentBase64 != null && contentBase64.isNotEmpty)
        'content_base64': contentBase64,
      if (cleanSourcePath != null && cleanSourcePath.isNotEmpty)
        'source_file_path': cleanSourcePath,
    };
    try {
      await setSetting(kCmdSubtitleSaveSidecar, jsonEncode(payload));
      final raw = await getSetting('$kCmdResultSubtitlePrefix$reqId');
      return FiraSaveSubtitleSidecarOutcome.tryParseJson(raw);
    } catch (e) {
      debugPrint('FiraPlayerBridgeExt.saveSubtitleSidecar failed: $e');
      return null;
    }
  }

  /// 调用 Rust `__fira_cmd__:connect:play_direct` 将直连/在线/IPTV/未入库流接力至已配对 Fira Connect 设备。
  Future<void> connectPlayDirect({
    required String deviceId,
    required String uri,
    String title = '',
    Map<String, String>? headers,
    int positionMs = 0,
  }) async {
    final cleanDeviceId = deviceId.trim();
    final cleanUri = uri.trim();
    if (cleanDeviceId.isEmpty || cleanUri.isEmpty) {
      throw ArgumentError('deviceId and uri are required for direct handoff');
    }
    final cleanTitle = title.trim();
    final safePositionMs = positionMs < 0 ? 0 : positionMs;
    final encodedHeaders = <List<String>>[
      for (final entry in (headers ?? const <String, String>{}).entries)
        if (entry.key.trim().isNotEmpty) [entry.key.trim(), entry.value],
    ];
    final delegate = _playerBridgeTestDelegates[this];
    if (delegate?.onConnectPlayDirect != null) {
      await delegate!.onConnectPlayDirect!(
        deviceId: cleanDeviceId,
        uri: cleanUri,
        title: cleanTitle,
        headers: encodedHeaders,
        positionMs: safePositionMs,
      );
      return;
    }

    final payload = <String, Object?>{
      'device_id': cleanDeviceId,
      'uri': cleanUri,
      'title': cleanTitle,
      'headers': encodedHeaders,
      'position_ms': safePositionMs,
    };
    await setSetting(kCmdConnectPlayDirect, jsonEncode(payload));
  }

  /// 调用 Rust `__fira_query__:trickplay:direct:<json>` 为直连模式媒体服务器条目拉取 Trickplay 缩略图帧。
  Future<FiraDirectTrickplayFrame?> getDirectTrickplayFrame({
    required int sourceId,
    required String remoteId,
    required int positionMs,
  }) async {
    final cleanRemoteId = remoteId.trim();
    if (sourceId <= 0 || cleanRemoteId.isEmpty) return null;
    final safePositionMs = positionMs < 0 ? 0 : positionMs;
    final delegate = _playerBridgeTestDelegates[this];
    if (delegate?.onGetDirectTrickplayFrame != null) {
      return delegate!.onGetDirectTrickplayFrame!(
        sourceId: sourceId,
        remoteId: cleanRemoteId,
        positionMs: safePositionMs,
      );
    }

    final payload = <String, Object?>{
      'source_id': sourceId,
      'remote_id': cleanRemoteId,
      'position_ms': safePositionMs,
    };
    try {
      final raw = await getSetting(
        '$kQueryTrickplayDirectPrefix${jsonEncode(payload)}',
      );
      return FiraDirectTrickplayFrame.tryParseJson(raw);
    } catch (e) {
      debugPrint('FiraPlayerBridgeExt.getDirectTrickplayFrame failed: $e');
      return null;
    }
  }
}
