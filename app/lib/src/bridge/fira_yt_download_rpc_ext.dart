// Zero-FRB JSON RPC bridge extension for the optional built-in `yt-download`
// (`yt-dlp`) plugin (`dev.fira.plugin.official-yt-download`).
//
// Strictly matches the Rust `fira-core/src/yt_download.rs` camelCase wire contract.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fira_core_service.dart';

const String kOfficialYtDownloadPluginId =
    'dev.fira.plugin.official-yt-download';
const String kQueryYtDownloadStatus = '__fira_query__:yt_download:status';
const String kQueryYtDownloadList = '__fira_query__:yt_download:list';
const String kCmdYtDownloadConfig = '__fira_cmd__:yt_download:config';
const String kCmdYtDownloadInstallBinary =
    '__fira_cmd__:yt_download:install_binary';
const String kCmdYtDownloadProbe = '__fira_cmd__:yt_download:probe';
const String kCmdYtDownloadEnqueue = '__fira_cmd__:yt_download:enqueue';
const String kCmdYtDownloadCancel = '__fira_cmd__:yt_download:cancel';
const String kCmdYtDownloadRetry = '__fira_cmd__:yt_download:retry';
const String kCmdYtDownloadRemove = '__fira_cmd__:yt_download:remove';
const String kCmdResultYtDownloadPrefix = '__fira_cmd_result__:yt_download:';

/// Persisted `yt-download` plugin configuration snapshot.
@immutable
class FiraYtDownloadConfig {
  const FiraYtDownloadConfig({
    this.binaryPath,
    this.ffmpegPath,
    this.defaultFormat = 'best_mp4',
    this.embedSubtitles = true,
    this.subtitleLangs = 'zh-Hans,zh-Hant,en,ja',
    this.cookiesFromBrowser,
    this.outputDir,
  });

  final String? binaryPath;
  final String? ffmpegPath;
  final String defaultFormat;
  final bool embedSubtitles;
  final String subtitleLangs;
  final String? cookiesFromBrowser;
  final String? outputDir;

  factory FiraYtDownloadConfig.fromJson(Map<String, dynamic> json) =>
      FiraYtDownloadConfig(
        binaryPath: _optStr(json['binaryPath']),
        ffmpegPath: _optStr(json['ffmpegPath']),
        defaultFormat: _optStr(json['defaultFormat']) ?? 'best_mp4',
        embedSubtitles: json['embedSubtitles'] is bool
            ? json['embedSubtitles'] as bool
            : true,
        subtitleLangs:
            _optStr(json['subtitleLangs']) ?? 'zh-Hans,zh-Hant,en,ja',
        cookiesFromBrowser: _optStr(json['cookiesFromBrowser']),
        outputDir: _optStr(json['outputDir']),
      );
}

/// Environment & binary capability status returned by `__fira_query__:yt_download:status`.
@immutable
class FiraYtDlpStatus {
  const FiraYtDlpStatus({
    this.pluginId = kOfficialYtDownloadPluginId,
    this.enabled = false,
    this.channelAllowed = true,
    this.platformSupported = true,
    this.platform = 'unknown',
    this.unsupportedReason,
    this.fallbackHint,
    this.binaryFound = false,
    this.binaryPath,
    this.binaryVersion,
    this.isManagedBinary = false,
    this.ffmpegAvailable = false,
    this.ffmpegPath,
    this.effectiveOutputDir = '',
    this.config = const FiraYtDownloadConfig(),
  });

  final String pluginId;
  final bool enabled;
  final bool channelAllowed;
  final bool platformSupported;
  final String platform;
  final String? unsupportedReason;
  final String? fallbackHint;
  final bool binaryFound;
  final String? binaryPath;
  final String? binaryVersion;
  final bool isManagedBinary;
  final bool ffmpegAvailable;
  final String? ffmpegPath;
  final String effectiveOutputDir;
  final FiraYtDownloadConfig config;

  bool get isMobileRestricted =>
      !platformSupported || unsupportedReason == 'mobile_sandbox_restricted';
  bool get isAppStoreRestricted =>
      !channelAllowed || unsupportedReason == 'app_store_restricted';
  bool get isReady => enabled && channelAllowed && platformSupported && binaryFound;

  factory FiraYtDlpStatus.fromJson(Map<String, dynamic> json) {
    final cfgRaw = json['config'];
    return FiraYtDlpStatus(
      pluginId: _optStr(json['pluginId']) ?? kOfficialYtDownloadPluginId,
      enabled: json['enabled'] == true,
      channelAllowed: json['channelAllowed'] is bool
          ? json['channelAllowed'] as bool
          : true,
      platformSupported: json['platformSupported'] is bool
          ? json['platformSupported'] as bool
          : true,
      platform: _optStr(json['platform']) ?? 'unknown',
      unsupportedReason: _optStr(json['unsupportedReason']),
      fallbackHint: _optStr(json['fallbackHint']),
      binaryFound: json['binaryFound'] == true,
      binaryPath: _optStr(json['binaryPath']),
      binaryVersion: _optStr(json['binaryVersion']),
      isManagedBinary: json['isManagedBinary'] == true,
      ffmpegAvailable: json['ffmpegAvailable'] == true,
      ffmpegPath: _optStr(json['ffmpegPath']),
      effectiveOutputDir: json['effectiveOutputDir']?.toString() ?? '',
      config: cfgRaw is Map<String, dynamic>
          ? FiraYtDownloadConfig.fromJson(cfgRaw)
          : const FiraYtDownloadConfig(),
    );
  }
}

/// Single media format candidate returned by `yt-dlp --dump-single-json`.
@immutable
class FiraYtFormatOption {
  const FiraYtFormatOption({
    required this.formatId,
    required this.ext,
    required this.resolution,
    this.width,
    this.height,
    this.fps,
    this.vcodec,
    this.acodec,
    this.filesizeBytes,
    this.filesizeEstimated = false,
    this.tbrKbps,
    this.isAudioOnly = false,
    this.hasAudio = true,
    this.hasVideo = true,
    this.needsMerge = false,
    this.note,
  });

  final String formatId;
  final String ext;
  final String resolution;
  final int? width;
  final int? height;
  final double? fps;
  final String? vcodec;
  final String? acodec;
  final int? filesizeBytes;
  final bool filesizeEstimated;
  final double? tbrKbps;
  final bool isAudioOnly;
  final bool hasAudio;
  final bool hasVideo;
  final bool needsMerge;
  final String? note;

  factory FiraYtFormatOption.fromJson(Map<String, dynamic> json) =>
      FiraYtFormatOption(
        formatId: json['formatId']?.toString() ?? '',
        ext: json['ext']?.toString() ?? 'mp4',
        resolution: json['resolution']?.toString() ?? 'Auto',
        width: (json['width'] as num?)?.toInt(),
        height: (json['height'] as num?)?.toInt(),
        fps: (json['fps'] as num?)?.toDouble(),
        vcodec: _optStr(json['vcodec']),
        acodec: _optStr(json['acodec']),
        filesizeBytes: (json['filesizeBytes'] as num?)?.toInt(),
        filesizeEstimated: json['filesizeEstimated'] == true,
        tbrKbps: (json['tbrKbps'] as num?)?.toDouble(),
        isAudioOnly: json['isAudioOnly'] == true,
        hasAudio: json['hasAudio'] is bool ? json['hasAudio'] as bool : true,
        hasVideo: json['hasVideo'] is bool ? json['hasVideo'] as bool : true,
        needsMerge: json['needsMerge'] == true,
        note: _optStr(json['note']),
      );
}

/// Curated quick-pick quality preset computed by the Rust `yt_download` engine.
@immutable
class FiraYtQualityPreset {
  const FiraYtQualityPreset({
    required this.id,
    required this.label,
    required this.formatSelector,
    this.audioOnly = false,
    this.needsFfmpeg = false,
    this.estimatedBytes,
  });

  final String id;
  final String label;
  final String formatSelector;
  final bool audioOnly;
  final bool needsFfmpeg;
  final int? estimatedBytes;

  factory FiraYtQualityPreset.fromJson(Map<String, dynamic> json) =>
      FiraYtQualityPreset(
        id: json['id']?.toString() ?? '',
        label: json['label']?.toString() ?? '',
        formatSelector: json['formatSelector']?.toString() ?? 'best',
        audioOnly: json['audioOnly'] == true,
        needsFfmpeg: json['needsFfmpeg'] == true,
        estimatedBytes: (json['estimatedBytes'] as num?)?.toInt(),
      );
}

/// Available subtitle language track returned by URL probe.
@immutable
class FiraYtSubtitleTrack {
  const FiraYtSubtitleTrack({
    required this.lang,
    required this.name,
    this.isAuto = false,
    this.exts = const [],
  });

  final String lang;
  final String name;
  final bool isAuto;
  final List<String> exts;

  factory FiraYtSubtitleTrack.fromJson(Map<String, dynamic> json) =>
      FiraYtSubtitleTrack(
        lang: json['lang']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        isAuto: json['isAuto'] == true,
        exts: [
          for (final e in (json['exts'] as List? ?? const [])) e.toString(),
        ],
      );
}

/// Probed media metadata, quality presets, format table, and subtitle tracks.
@immutable
class FiraYtProbeInfo {
  const FiraYtProbeInfo({
    required this.url,
    required this.webpageUrl,
    required this.title,
    this.uploader,
    this.durationSec,
    this.thumbnailUrl,
    this.extractor,
    this.ffmpegAvailable = false,
    this.formats = const [],
    this.presets = const [],
    this.subtitles = const [],
  });

  final String url;
  final String webpageUrl;
  final String title;
  final String? uploader;
  final double? durationSec;
  final String? thumbnailUrl;
  final String? extractor;
  final bool ffmpegAvailable;
  final List<FiraYtFormatOption> formats;
  final List<FiraYtQualityPreset> presets;
  final List<FiraYtSubtitleTrack> subtitles;

  factory FiraYtProbeInfo.fromJson(Map<String, dynamic> json) => FiraYtProbeInfo(
    url: json['url']?.toString() ?? '',
    webpageUrl: json['webpageUrl']?.toString() ?? '',
    title: json['title']?.toString() ?? '',
    uploader: _optStr(json['uploader']),
    durationSec: (json['durationSec'] as num?)?.toDouble(),
    thumbnailUrl: _optStr(json['thumbnailUrl']),
    extractor: _optStr(json['extractor']),
    ffmpegAvailable: json['ffmpegAvailable'] == true,
    formats: [
      for (final f in (json['formats'] as List? ?? const []))
        if (f is Map<String, dynamic>) FiraYtFormatOption.fromJson(f),
    ],
    presets: [
      for (final p in (json['presets'] as List? ?? const []))
        if (p is Map<String, dynamic>) FiraYtQualityPreset.fromJson(p),
    ],
    subtitles: [
      for (final s in (json['subtitles'] as List? ?? const []))
        if (s is Map<String, dynamic>) FiraYtSubtitleTrack.fromJson(s),
    ],
  );
}

/// Single `yt-download` (`yt-dlp`) offline task in Rust `YtDownloadHub`.
@immutable
class FiraYtDownloadTask {
  const FiraYtDownloadTask({
    required this.id,
    required this.url,
    required this.title,
    this.uploader,
    this.thumbnailUrl,
    required this.formatSelector,
    required this.qualityLabel,
    this.audioOnly = false,
    this.subtitleLangs = const [],
    this.embedSubtitles = true,
    required this.status,
    this.progress = 0.0,
    this.bytesDone = 0,
    this.bytesTotal = 0,
    this.speedBps,
    this.etaSeconds,
    this.localPath,
    this.container = 'mp4',
    this.subtitlePaths = const [],
    this.error,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String url;
  final String title;
  final String? uploader;
  final String? thumbnailUrl;
  final String formatSelector;
  final String qualityLabel;
  final bool audioOnly;
  final List<String> subtitleLangs;
  final bool embedSubtitles;

  /// `queued` | `probing` | `downloading` | `merging` | `completed` | `failed` | `cancelled`.
  final String status;
  final double progress;
  final int bytesDone;
  final int bytesTotal;
  final int? speedBps;
  final int? etaSeconds;
  final String? localPath;
  final String container;
  final List<String> subtitlePaths;
  final String? error;
  final int createdAt;
  final int updatedAt;

  bool get isActive =>
      status == 'queued' ||
      status == 'probing' ||
      status == 'downloading' ||
      status == 'merging';
  bool get isCompleted => status == 'completed';
  bool get isFailed => status == 'failed' || status == 'cancelled';

  /// Builds a non-NSFW playback target (`itemUid: 'ytdl:<id>'`) with sidecar subtitles.
  FiraPlaybackTarget? toPlaybackTarget() {
    final path = localPath?.trim() ?? '';
    if (path.isEmpty) return null;
    final file = File(path);
    final size = file.existsSync() ? file.lengthSync() : bytesTotal;
    final subs = <FiraExternalSubtitle>[
      for (final sp in subtitlePaths)
        if (sp.trim().isNotEmpty)
          FiraExternalSubtitle(
            title: sp.split(RegExp(r'[/\\]')).last,
            format: sp.contains('.') ? sp.split('.').last.toLowerCase() : 'srt',
            uri: sp,
          ),
    ];
    return FiraPlaybackTarget(
      itemId: 0,
      itemUid: 'ytdl:$id',
      title: title,
      subtitle: [
        qualityLabel,
        if (uploader != null && uploader!.isNotEmpty) uploader!,
        'yt-dlp',
      ].join(' · '),
      uri: path,
      viaProxy: false,
      container: container.isEmpty ? 'mp4' : container,
      sizeBytes: size,
      resumePositionMs: 0,
      durationMs: 0,
      externalSubtitles: subs,
    );
  }

  factory FiraYtDownloadTask.fromJson(Map<String, dynamic> json) =>
      FiraYtDownloadTask(
        id: json['id']?.toString() ?? '',
        url: json['url']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        uploader: _optStr(json['uploader']),
        thumbnailUrl: _optStr(json['thumbnailUrl']),
        formatSelector: json['formatSelector']?.toString() ?? 'best',
        qualityLabel: json['qualityLabel']?.toString() ?? 'Auto',
        audioOnly: json['audioOnly'] == true,
        subtitleLangs: [
          for (final s in (json['subtitleLangs'] as List? ?? const []))
            s.toString(),
        ],
        embedSubtitles: json['embedSubtitles'] is bool
            ? json['embedSubtitles'] as bool
            : true,
        status: json['status']?.toString() ?? 'failed',
        progress: ((json['progress'] as num?)?.toDouble() ?? 0.0).clamp(
          0.0,
          1.0,
        ),
        bytesDone: (json['bytesDone'] as num?)?.toInt() ?? 0,
        bytesTotal: (json['bytesTotal'] as num?)?.toInt() ?? 0,
        speedBps: (json['speedBps'] as num?)?.toInt(),
        etaSeconds: (json['etaSeconds'] as num?)?.toInt(),
        localPath: _optStr(json['localPath']),
        container: json['container']?.toString() ?? 'mp4',
        subtitlePaths: [
          for (final p in (json['subtitlePaths'] as List? ?? const []))
            p.toString(),
        ],
        error: _optStr(json['error']),
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

String? _optStr(Object? raw) {
  final s = raw?.toString().trim() ?? '';
  return s.isEmpty ? null : s;
}

int _ytRpcSeq = 0;

String _nextYtRpcReqId() {
  _ytRpcSeq++;
  return 'yt_${DateTime.now().microsecondsSinceEpoch}_$_ytRpcSeq';
}

extension FiraYtDownloadRpcExt on FiraCoreService {
  /// Reads environment & binary status for the optional `yt-download` plugin.
  Future<FiraYtDlpStatus> ytDownloadStatus() async {
    final raw = await getSetting(kQueryYtDownloadStatus);
    if (raw == null || raw.trim().isEmpty) {
      return const FiraYtDlpStatus();
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return const FiraYtDlpStatus();
    return FiraYtDlpStatus.fromJson(decoded);
  }

  /// Lists all persisted & live `yt-download` tasks (sorted newest-first).
  Future<List<FiraYtDownloadTask>> ytDownloadList() async {
    final raw = await getSetting(kQueryYtDownloadList);
    if (raw == null || raw.trim().isEmpty) return const [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [
      for (final item in decoded)
        if (item is Map<String, dynamic>) FiraYtDownloadTask.fromJson(item),
    ];
  }

  /// Updates `yt-download` plugin configuration (empty string clears an override).
  Future<FiraYtDlpStatus> ytDownloadUpdateConfig({
    String? binaryPath,
    String? ffmpegPath,
    String? defaultFormat,
    bool? embedSubtitles,
    String? subtitleLangs,
    String? cookiesFromBrowser,
    String? outputDir,
  }) async {
    final reqId = _nextYtRpcReqId();
    final payload = <String, Object?>{
      'reqId': reqId,
      'binaryPath': ?binaryPath,
      'ffmpegPath': ?ffmpegPath,
      'defaultFormat': ?defaultFormat,
      'embedSubtitles': ?embedSubtitles,
      'subtitleLangs': ?subtitleLangs,
      'cookiesFromBrowser': ?cookiesFromBrowser,
      'outputDir': ?outputDir,
    };
    await setSetting(kCmdYtDownloadConfig, jsonEncode(payload));
    final raw = await getSetting('$kCmdResultYtDownloadPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) return ytDownloadStatus();
    return FiraYtDlpStatus.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  /// Downloads & SHA-256 verifies the official `yt-dlp` binary on Desktop.
  Future<FiraYtDlpStatus> ytDownloadInstallBinary() async {
    final reqId = _nextYtRpcReqId();
    await setSetting(
      kCmdYtDownloadInstallBinary,
      jsonEncode({'reqId': reqId}),
    );
    final raw = await getSetting('$kCmdResultYtDownloadPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) return ytDownloadStatus();
    return FiraYtDlpStatus.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  /// Probes [url] with `yt-dlp --dump-single-json` and returns formats/presets/subtitles.
  Future<FiraYtProbeInfo> ytDownloadProbe(String url) async {
    final reqId = _nextYtRpcReqId();
    await setSetting(
      kCmdYtDownloadProbe,
      jsonEncode({'reqId': reqId, 'url': url.trim()}),
    );
    final raw = await getSetting('$kCmdResultYtDownloadPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) {
      throw StateError('Empty response probing URL with yt-dlp');
    }
    return FiraYtProbeInfo.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  /// Enqueues a new `yt-dlp` download task.
  Future<FiraYtDownloadTask> ytDownloadEnqueue({
    required String url,
    String? title,
    String? uploader,
    String? thumbnailUrl,
    String? formatSelector,
    String? qualityLabel,
    bool audioOnly = false,
    List<String> subtitleLangs = const [],
    bool embedSubtitles = true,
  }) async {
    final reqId = _nextYtRpcReqId();
    await setSetting(
      kCmdYtDownloadEnqueue,
      jsonEncode({
        'reqId': reqId,
        'url': url.trim(),
        if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        if (uploader != null && uploader.trim().isNotEmpty)
          'uploader': uploader.trim(),
        if (thumbnailUrl != null && thumbnailUrl.trim().isNotEmpty)
          'thumbnailUrl': thumbnailUrl.trim(),
        if (formatSelector != null && formatSelector.trim().isNotEmpty)
          'formatSelector': formatSelector.trim(),
        if (qualityLabel != null && qualityLabel.trim().isNotEmpty)
          'qualityLabel': qualityLabel.trim(),
        'audioOnly': audioOnly,
        'subtitleLangs': subtitleLangs,
        'embedSubtitles': embedSubtitles,
      }),
    );
    final raw = await getSetting('$kCmdResultYtDownloadPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) {
      throw StateError('Empty response enqueuing yt-download task');
    }
    return FiraYtDownloadTask.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
  }

  /// Cancels an active `yt-download` task.
  Future<FiraYtDownloadTask?> ytDownloadCancel(String taskId) async {
    final reqId = _nextYtRpcReqId();
    await setSetting(
      kCmdYtDownloadCancel,
      jsonEncode({'reqId': reqId, 'taskId': taskId}),
    );
    final raw = await getSetting('$kCmdResultYtDownloadPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) return null;
    return FiraYtDownloadTask.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
  }

  /// Retries a failed or cancelled `yt-download` task.
  Future<FiraYtDownloadTask?> ytDownloadRetry(String taskId) async {
    final reqId = _nextYtRpcReqId();
    await setSetting(
      kCmdYtDownloadRetry,
      jsonEncode({'reqId': reqId, 'taskId': taskId}),
    );
    final raw = await getSetting('$kCmdResultYtDownloadPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) return null;
    return FiraYtDownloadTask.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
  }

  /// Removes a `yt-download` task and optionally deletes its local file(s).
  Future<bool> ytDownloadRemove(
    String taskId, {
    bool deleteFile = true,
  }) async {
    final reqId = _nextYtRpcReqId();
    await setSetting(
      kCmdYtDownloadRemove,
      jsonEncode({
        'reqId': reqId,
        'taskId': taskId,
        'deleteFile': deleteFile,
      }),
    );
    final raw = await getSetting('$kCmdResultYtDownloadPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) return true;
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded['removed'] == true : true;
  }
}

final ytDownloadStatusProvider = FutureProvider<FiraYtDlpStatus>((ref) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).ytDownloadStatus();
});

final ytDownloadTasksProvider = FutureProvider<List<FiraYtDownloadTask>>((
  ref,
) async {
  ref.watch(libraryRefreshTickProvider);
  return ref.read(firaCoreProvider).ytDownloadList();
});
