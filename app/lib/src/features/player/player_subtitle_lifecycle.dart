// Unified libmpv subtitle mounting, path validation, ASS PlayResY safety guard,
// persistent downloaded online subtitle registry, and local sidecar auto-discovery.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../../bridge/fira_core_service.dart';
import 'player_engine.dart';
import 'player_features.dart';
import 'player_track_selection.dart';
import 'series_skip_preferences.dart';
import 'subtitle_pgs_probe.dart';
import 'subtitle_style_sheet.dart';

/// Recognized external subtitle file extensions (lowercase, without dot).
const Set<String> kSubtitleFileExtensions = {
  'srt',
  'ass',
  'ssa',
  'vtt',
  'sup',
  'sub',
  'smi',
  'lrc',
};

/// Computes a deterministic 64-bit FNV-1a lowercase hex digest (16 hex chars)
/// over the UTF-8 encoding of [input]. Stable across restarts and platforms.
String stableFnv1a64Hex(String input) {
  final mask64 = BigInt.parse('ffffffffffffffff', radix: 16);
  final prime = BigInt.parse('100000001b3', radix: 16);
  var hash = BigInt.parse('cbf29ce484222325', radix: 16);
  for (final byte in utf8.encode(input)) {
    hash = ((hash ^ BigInt.from(byte)) * prime) & mask64;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

/// Returns `true` only on the initial video stream probe (when at least one
/// real video track is present and the probe has not already run), ensuring
/// subsequent `sub-add` or subtitle-switch `track-list` events never
/// re-trigger Dolby Vision / HDR backend probes.
bool shouldRunInitialVideoStreamProbe({
  required bool alreadyProbed,
  required Tracks tracks,
}) {
  if (alreadyProbed) return false;
  return tracks.video.any(
    (t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no',
  );
}

/// Returns `true` when [tracks] contains at least one real media stream
/// (excluding media_kit's synthetic `auto` / `no` sentinel entries).
bool hasRealMediaTracks(Tracks tracks) {
  bool hasReal<T>(List<T> items, String Function(T) idOf) =>
      items.any((t) {
        final id = idOf(t);
        return id.isNotEmpty && id != 'auto' && id != 'no';
      });
  return hasReal(tracks.video, (t) => t.id) ||
      hasReal(tracks.audio, (t) => t.id) ||
      hasReal(tracks.subtitle, (t) => t.id);
}

/// Returns `true` if [raw] is a remote or non-filesystem stream URI.
bool isRemoteSubtitleUri(String raw) {
  final lower = raw.trim().toLowerCase();
  return lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('fd://') ||
      lower.startsWith('content://') ||
      lower.startsWith('memory://') ||
      lower.startsWith('dav://') ||
      lower.startsWith('smb://');
}

/// Normalizes a local subtitle path safely across Windows / macOS / Linux / Android,
/// stripping quotes, stray whitespace, and Windows extended `\\?\` prefix while
/// preserving spaces and CJK characters for `libmpv` UTF-8 `sub-add`.
String normalizeSubtitleLocalPath(String rawPath) {
  var clean = rawPath.trim();
  if (clean.length >= 2 &&
      ((clean.startsWith('"') && clean.endsWith('"')) ||
          (clean.startsWith("'") && clean.endsWith("'")))) {
    clean = clean.substring(1, clean.length - 1).trim();
  }
  if (clean.toLowerCase().startsWith('file://')) {
    try {
      clean = Uri.parse(clean).toFilePath();
    } catch (_) {}
  }
  if (clean.startsWith(r'\\?\UNC\')) {
    clean = r'\\' + clean.substring(8);
  } else if (clean.startsWith(r'\\?\')) {
    clean = clean.substring(4);
  }
  if (clean.isEmpty) return clean;
  if (isRemoteSubtitleUri(clean)) return clean;
  return File(clean).absolute.path;
}

/// Guards ASS/SSA scripts that omit `PlayResY:` in `[Script Info]` while specifying
/// HD font sizes (>= 24), which otherwise causes libass to default to 384×288 and
/// scale subtitles to fill the entire screen.
String sanitizeAssSubtitleContent(String content) {
  final scriptInfoMatch = RegExp(
    r'^\uFEFF?\s*\[Script Info\]\s*$',
    multiLine: true,
    caseSensitive: false,
  ).firstMatch(content);
  if (scriptInfoMatch == null) return content;

  final playResYMatch = RegExp(
    r'^\s*PlayResY\s*:\s*(\d+)',
    multiLine: true,
    caseSensitive: false,
  ).firstMatch(content);
  if (playResYMatch != null) {
    final parsed = int.tryParse(playResYMatch.group(1) ?? '') ?? 0;
    if (parsed > 0) return content;
  }

  var maxFontSize = 0.0;
  for (final m in RegExp(
    r'^\s*Style\s*:\s*[^,\r\n]*,[^,\r\n]*,\s*([0-9]+(?:\.[0-9]+)?)',
    multiLine: true,
    caseSensitive: false,
  ).allMatches(content)) {
    final size = double.tryParse(m.group(1) ?? '') ?? 0.0;
    if (size > maxFontSize) maxFontSize = size;
  }
  if (maxFontSize < 24.0) return content;

  final (int resX, int resY) = maxFontSize >= 44.0 ? (1920, 1080) : (1280, 720);
  final lineBreak = content.contains('\r\n') ? '\r\n' : '\n';
  final insertAt = scriptInfoMatch.end;
  final hasPlayResX = RegExp(
    r'^\s*PlayResX\s*:\s*[1-9]\d*',
    multiLine: true,
    caseSensitive: false,
  ).hasMatch(content);
  final injection = hasPlayResX
      ? '${lineBreak}PlayResY: $resY'
      : '${lineBreak}PlayResX: $resX${lineBreak}PlayResY: $resY';
  return '${content.substring(0, insertAt)}$injection${content.substring(insertAt)}';
}

/// Validates and sanitizes an existing local `.ass`/`.ssa` file in-place if needed.
void sanitizeLocalAssFileIfNeeded(File file) {
  final lower = file.path.toLowerCase();
  if (!lower.endsWith('.ass') && !lower.endsWith('.ssa')) return;
  try {
    if (!file.existsSync() || file.lengthSync() > 16 * 1024 * 1024) return;
    final raw = file.readAsStringSync();
    final sanitized = sanitizeAssSubtitleContent(raw);
    if (sanitized != raw) {
      file.writeAsStringSync(sanitized, flush: true);
    }
  } catch (_) {}
}

/// Frozen Rust FFI `getSetting` query prefix for transcoding local legacy-encoded
/// subtitles (GB18030 / Big5 / Shift-JIS / UTF-16) into clean UTF-8 files.
const String kSubtitleEnsureUtf8QueryPrefix = '__fira_query__:subtitle:ensure_utf8:';

FiraCoreService? _lastKnownSubtitleCore;

/// Test helper to override or reset the cached [FiraCoreService] used for
/// local subtitle UTF-8 normalization when callers omit an explicit `core`.
@visibleForTesting
void setLastKnownSubtitleCoreForTest(FiraCoreService? core) {
  _lastKnownSubtitleCore = core;
}

/// Queries the frozen Rust helper (`__fira_query__:subtitle:ensure_utf8:<path>`)
/// to ensure a local text subtitle is valid UTF-8 before libass sanitization or
/// mounting. Falls back safely to the normalized original path if unavailable,
/// null, invalid, or running in headless unit tests.
Future<String> ensureLocalSubtitleUtf8Path(
  String localPath, {
  FiraCoreService? core,
  Future<String?> Function(String key)? settingLookup,
}) async {
  final normalized = normalizeSubtitleLocalPath(localPath);
  if (normalized.isEmpty || isRemoteSubtitleUri(normalized)) {
    return normalized;
  }
  final ext = _extOf(normalized);
  // Skip binary bitmap subtitles (PGS .sup) — UTF-8 transcoding only applies to text subs.
  if (ext == 'sup') return normalized;

  Future<String?> Function(String key)? lookup = settingLookup;
  if (lookup == null) {
    if (core != null) {
      lookup = core.getSetting;
    } else if (_lastKnownSubtitleCore?.nativeAvailable == true) {
      lookup = _lastKnownSubtitleCore!.getSetting;
    }
  }
  if (lookup == null) return normalized;

  try {
    final raw = await lookup('$kSubtitleEnsureUtf8QueryPrefix$normalized');
    if (raw == null) return normalized;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return normalized;
    var resolvedRaw = trimmed;
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map && decoded['path'] != null) {
          resolvedRaw = decoded['path'].toString().trim();
        } else {
          return normalized;
        }
      } catch (_) {
        return normalized;
      }
    }
    if (resolvedRaw.isEmpty || isRemoteSubtitleUri(resolvedRaw)) {
      return normalized;
    }
    final candidate = normalizeSubtitleLocalPath(resolvedRaw);
    final file = File(candidate);
    if (file.existsSync() && file.lengthSync() > 0) {
      return candidate;
    }
  } catch (_) {}
  return normalized;
}

/// Finds an already-registered non-URI subtitle track (e.g. a numeric libmpv
/// `sid` added earlier via `sub-add`) matching [requested], so switching to it
/// selects the existing `sid` instead of issuing a duplicate `sub-add`.
SubtitleTrack? findRegisteredSubtitleTrackMatch(
  SubtitleTrack requested,
  Iterable<SubtitleTrack> existingTracks,
) {
  if (!requested.uri) return null;
  final rawUri = requested.id.trim();
  if (rawUri.isEmpty) return null;
  final requestedPath = isRemoteSubtitleUri(rawUri)
      ? rawUri
      : normalizeSubtitleLocalPath(rawUri);
  final requestedLower = requestedPath.toLowerCase();
  final requestedBasename = requestedPath
      .split(RegExp(r'[/\\]'))
      .last
      .split('?')
      .first
      .trim()
      .toLowerCase();
  final requestedTitle = (requested.title ?? '').trim().toLowerCase();
  final titleHasSubExt = kSubtitleFileExtensions.contains(_extOf(requestedTitle));

  for (final t in existingTracks) {
    final tId = t.id.trim();
    if (tId.isEmpty || tId == 'auto' || tId == 'no' || t.uri || t.data) {
      continue;
    }
    final tIdLower = tId.toLowerCase();
    final tTitleLower = (t.title ?? '').trim().toLowerCase();
    if (tIdLower == requestedLower || tTitleLower == requestedLower) {
      return t;
    }
    if (requestedBasename.isNotEmpty && tTitleLower == requestedBasename) {
      return t;
    }
    if (requestedTitle.isNotEmpty &&
        tTitleLower == requestedTitle &&
        (titleHasSubExt ||
            requestedTitle == requestedBasename ||
            int.tryParse(tId) != null && t.codec == null)) {
      return t;
    }
  }
  return null;
}

/// Authoritative subtitle track mount & visibility helper for `media_kit` + `libmpv`.
///
/// Guarantees:
/// - Selecting Off (`SubtitleTrack.no()`) explicitly sets `sid=no` & `sub-visibility=no`.
/// - Selecting an external URI validates local file existence & non-empty size, normalizes
///   Windows paths with spaces/CJK safely, transcodes non-UTF-8 local text subtitles via
///   Rust before ASS PlayResY sanitization, deduplicates against already-registered
///   `tracks.subtitle` (selecting the existing numeric `sid` instead of issuing a duplicate
///   `sub-add`), enables `sub-visibility=yes`, mounts via `player.setSubtitleTrack(...)`,
///   and re-applies [subtitleStyle].
/// - Selecting an embedded track enables `sub-visibility=yes`, selects the track, and
///   re-applies [subtitleStyle].
Future<SubtitleTrack> mountSubtitleTrackOnPlayer({
  required Player player,
  required SubtitleTrack track,
  SubtitleStyleConfig? subtitleStyle,
  Future<void> Function(String key, String value)? propertySetterOverride,
  FiraCoreService? core,
  Future<String?> Function(String key)? utf8SettingLookup,
  Iterable<SubtitleTrack>? existingTracks,
  bool? pgsDecoderAvailable,
  FiraSubtitleRenderDecision? renderDecision,
  bool preferFlutterTextOverlay = false,
}) async {
  Future<void> setProp(String key, String value) async {
    if (propertySetterOverride != null) {
      await propertySetterOverride(key, value);
      return;
    }
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty(key, value);
      } catch (_) {}
    }
  }

  Future<void> applyStyle({required bool ensureVisible}) async {
    if (subtitleStyle == null) return;
    final props = subtitleStyle.toMpvProperties(
      includeVisibility: ensureVisible,
    );
    if (propertySetterOverride != null) {
      for (final entry in props.entries) {
        await propertySetterOverride(entry.key, entry.value);
      }
      return;
    }
    await subtitleStyle.applyToPlayer(player, ensureVisible: ensureVisible);
  }

  final effectiveDecision =
      renderDecision ??
      resolveSubtitleRenderDecision(
        hasSelectedSubtitle: track.id != 'no',
        codec: track.codec,
        filePathOrUri: track.uri ? track.id : null,
        isPgsOverride: isPgsSubtitleTrack(
          codec: track.codec,
          filePathOrUri: track.uri ? track.id : null,
          title: track.title,
        ),
        pgsDecoderAvailable: pgsDecoderAvailable,
        preferFlutterTextOverlay: preferFlutterTextOverlay,
      );

  if (track.id == 'no' || effectiveDecision.pgsUnsupportedWarning) {
    await player.setSubtitleTrack(SubtitleTrack.no());
    await setProp('sid', 'no');
    await setProp('sub-visibility', 'no');
    return SubtitleTrack.no();
  }

  var effectiveTrack = track;
  if (track.uri) {
    final rawUri = track.id.trim();
    if (rawUri.isEmpty) {
      throw StateError('Subtitle file path is empty');
    }
    if (!isRemoteSubtitleUri(rawUri)) {
      final normalized = normalizeSubtitleLocalPath(rawUri);
      final originalFile = File(normalized);
      if (!originalFile.existsSync()) {
        throw FileSystemException('Subtitle file does not exist', normalized);
      }
      if (originalFile.lengthSync() <= 0) {
        throw FileSystemException('Subtitle file is empty', normalized);
      }
      final utf8Path = await ensureLocalSubtitleUtf8Path(
        normalized,
        core: core,
        settingLookup: utf8SettingLookup,
      );
      sanitizeLocalAssFileIfNeeded(File(utf8Path));
      effectiveTrack = SubtitleTrack.uri(
        utf8Path,
        title: (track.title?.trim().isNotEmpty ?? false)
            ? track.title!.trim()
            : normalized.split(RegExp(r'[/\\]')).last,
        language: track.language,
      );
    }

    Iterable<SubtitleTrack> knownTracks = existingTracks ?? const [];
    if (existingTracks == null) {
      try {
        knownTracks = player.state.tracks.subtitle;
      } catch (_) {
        knownTracks = const [];
      }
    }
    final alreadyRegistered = findRegisteredSubtitleTrackMatch(
      effectiveTrack,
      knownTracks,
    );
    if (alreadyRegistered != null) {
      effectiveTrack = alreadyRegistered;
    }
  } else if (track.data && track.id.trim().isEmpty) {
    throw StateError('Subtitle data payload is empty');
  }

  final subVisibility = effectiveDecision.mpvSubVisibilityValue;
  await setProp('sub-visibility', subVisibility);
  await player.setSubtitleTrack(effectiveTrack);
  await setProp('sub-visibility', subVisibility);
  await applyStyle(ensureVisible: effectiveDecision.enableMpvSubVisibility);
  return effectiveTrack;
}

/// Persisted metadata for an online-downloaded subtitle attached to a media item.
@immutable
class FiraDownloadedSubtitleRecord {
  const FiraDownloadedSubtitleRecord({
    required this.path,
    required this.title,
    this.language,
    this.format = 'srt',
    this.provider,
    required this.downloadedAtMs,
  });

  final String path;
  final String title;
  final String? language;
  final String format;
  final String? provider;
  final int downloadedAtMs;

  FiraExternalSubtitle toExternalSubtitle() => FiraExternalSubtitle(
    uri: path,
    title: title,
    language: language,
    format: format,
  );

  Map<String, dynamic> toJson() => {
    'path': path,
    'title': title,
    'language': language,
    'format': format,
    'provider': provider,
    'downloadedAtMs': downloadedAtMs,
  };

  factory FiraDownloadedSubtitleRecord.fromJson(Map<String, dynamic> json) =>
      FiraDownloadedSubtitleRecord(
        path: (json['path'] ?? '').toString().trim(),
        title: (json['title'] ?? '').toString().trim(),
        language: json['language']?.toString().trim(),
        format: (json['format'] ?? 'srt').toString().trim(),
        provider: json['provider']?.toString().trim(),
        downloadedAtMs: (json['downloadedAtMs'] is num)
            ? (json['downloadedAtMs'] as num).toInt()
            : 0,
      );
}

/// Persistent SQLite-backed store + local cache/sidecar scanner for auto-mounting
/// downloaded online subtitles across playback sessions.
abstract final class DownloadedSubtitleStore {
  /// Generous timeout for `getApplicationSupportDirectory()` so slow mobile/desktop
  /// startup never prematurely dumps downloaded subtitles into OS-purged temp dirs.
  static const Duration persistentDirTimeout = Duration(seconds: 5);

  /// Deterministic target prefix (`item_<id>` or `uid_<fnv1a>`) shared by SQLite
  /// setting keys and persistent cache filenames.
  static String stableCacheKeyForTarget({
    required int itemId,
    String itemUid = '',
    String mediaUri = '',
  }) {
    if (itemId > 0) return 'item_$itemId';
    final cleanUid = itemUid.trim();
    if (cleanUid.isNotEmpty) {
      return 'uid_${stableFnv1a64Hex(cleanUid)}';
    }
    final cleanUri = mediaUri.trim().replaceAll(r'\', '/');
    if (cleanUri.isNotEmpty) {
      return 'uid_${stableFnv1a64Hex(cleanUri)}';
    }
    return '';
  }

  static String settingKeyForTarget({
    required int itemId,
    required String itemUid,
    String mediaUri = '',
  }) {
    final stable = stableCacheKeyForTarget(
      itemId: itemId,
      itemUid: itemUid,
      mediaUri: mediaUri,
    );
    if (stable.isEmpty) return '';
    return 'player.downloaded_subs.$stable';
  }

  static String? _legacyUidSettingKey(int itemId, String itemUid) {
    if (itemId > 0) return null;
    final cleanUid = itemUid.trim();
    if (cleanUid.isEmpty) return null;
    return 'player.downloaded_subs.uid_$cleanUid';
  }

  /// Resolves the persistent directory where downloaded online subtitles are cached.
  static Future<Directory> resolvePersistentSubtitlesDir({
    Directory? baseDirOverride,
    Duration timeout = persistentDirTimeout,
    @visibleForTesting Future<Directory> Function()? supportDirResolver,
    @visibleForTesting Future<Directory> Function()? tempDirResolver,
  }) async {
    Directory base;
    if (baseDirOverride != null) {
      base = baseDirOverride;
    } else {
      try {
        base = await (supportDirResolver ?? getApplicationSupportDirectory)()
            .timeout(timeout);
      } catch (_) {
        try {
          base = await (tempDirResolver ?? getTemporaryDirectory)()
              .timeout(timeout);
        } catch (_) {
          base = Directory.systemTemp;
        }
      }
    }
    final dir = Directory(
      '${base.path}${Platform.pathSeparator}fira_downloaded_subs',
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  /// Loads persisted downloaded subtitle records (newest first) whose local files
  /// still exist and are non-empty.
  static Future<List<FiraDownloadedSubtitleRecord>> loadPersisted(
    FiraCoreService core, {
    required int itemId,
    required String itemUid,
    String mediaUri = '',
  }) async {
    final key = settingKeyForTarget(
      itemId: itemId,
      itemUid: itemUid,
      mediaUri: mediaUri,
    );
    if (key.isEmpty) return const [];
    try {
      var raw = await core.getSetting(key);
      if (raw == null || raw.trim().isEmpty) {
        final legacyKey = _legacyUidSettingKey(itemId, itemUid);
        if (legacyKey != null && legacyKey != key) {
          raw = await core.getSetting(legacyKey);
        }
      }
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final valid = <FiraDownloadedSubtitleRecord>[];
      final seen = <String>{};
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final rec = FiraDownloadedSubtitleRecord.fromJson(
          Map<String, dynamic>.from(entry),
        );
        if (rec.path.isEmpty) continue;
        final norm = normalizeSubtitleLocalPath(rec.path);
        final file = File(norm);
        if (!file.existsSync() || file.lengthSync() <= 0) continue;
        final dedupeKey = norm.toLowerCase();
        if (!seen.add(dedupeKey)) continue;
        valid.add(
          FiraDownloadedSubtitleRecord(
            path: norm,
            title: rec.title.isEmpty
                ? norm.split(RegExp(r'[/\\]')).last
                : rec.title,
            language: rec.language,
            format: rec.format.isEmpty ? _extOf(norm) : rec.format,
            provider: rec.provider,
            downloadedAtMs: rec.downloadedAtMs,
          ),
        );
      }
      valid.sort((a, b) => b.downloadedAtMs.compareTo(a.downloadedAtMs));
      return valid;
    } catch (_) {
      return const [];
    }
  }

  /// Persists a newly downloaded subtitle at the head of the item's history list.
  static Future<void> recordDownloaded(
    FiraCoreService core, {
    required int itemId,
    required String itemUid,
    required FiraDownloadedSubtitleRecord record,
  }) async {
    final key = settingKeyForTarget(itemId: itemId, itemUid: itemUid);
    if (key.isEmpty || record.path.trim().isEmpty) return;
    final normPath = normalizeSubtitleLocalPath(record.path);
    final normalizedRec = FiraDownloadedSubtitleRecord(
      path: normPath,
      title: record.title.trim().isEmpty
          ? normPath.split(RegExp(r'[/\\]')).last
          : record.title.trim(),
      language: record.language,
      format: record.format.trim().isEmpty ? _extOf(normPath) : record.format,
      provider: record.provider,
      downloadedAtMs: record.downloadedAtMs,
    );
    final existing = await loadPersisted(
      core,
      itemId: itemId,
      itemUid: itemUid,
    );
    final merged = <FiraDownloadedSubtitleRecord>[
      normalizedRec,
      for (final item in existing)
        if (item.path.toLowerCase() != normPath.toLowerCase()) item,
    ];
    final capped = merged.length > 12 ? merged.sublist(0, 12) : merged;
    try {
      await core.setSetting(
        key,
        jsonEncode([for (final r in capped) r.toJson()]),
      );
    } catch (_) {}
  }

  /// Removes a downloaded/cached subtitle record from SQLite history and
  /// optionally deletes its local file from disk.
  ///
  /// Returns `true` if either a persisted record or a local file was removed.
  static Future<bool> deleteDownloaded(
    FiraCoreService core, {
    required int itemId,
    required String itemUid,
    required String path,
    bool deleteFileFromDisk = true,
  }) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return false;
    final normTarget = isRemoteSubtitleUri(trimmed)
        ? trimmed.toLowerCase()
        : normalizeSubtitleLocalPath(trimmed).toLowerCase();

    var removedRecord = false;
    final key = settingKeyForTarget(itemId: itemId, itemUid: itemUid);
    if (key.isNotEmpty) {
      try {
        final raw = await core.getSetting(key);
        if (raw != null && raw.trim().isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is List) {
            final kept = <Map<String, dynamic>>[];
            for (final entry in decoded) {
              if (entry is! Map) continue;
              final map = Map<String, dynamic>.from(entry);
              final entryPath = (map['path'] ?? '').toString().trim();
              final normEntry = isRemoteSubtitleUri(entryPath)
                  ? entryPath.toLowerCase()
                  : normalizeSubtitleLocalPath(entryPath).toLowerCase();
              if (normEntry == normTarget) {
                removedRecord = true;
                continue;
              }
              kept.add(map);
            }
            if (removedRecord) {
              await core.setSetting(key, jsonEncode(kept));
            }
          }
        }
      } catch (_) {}
    }

    var deletedDiskFile = false;
    if (deleteFileFromDisk && !isRemoteSubtitleUri(trimmed)) {
      try {
        final file = File(normalizeSubtitleLocalPath(trimmed));
        if (file.existsSync()) {
          file.deleteSync();
          deletedDiskFile = true;
        }
      } catch (_) {}
    }

    return removedRecord || deletedDiskFile;
  }

  /// Scans [directories] for cached subtitles matching `item_<itemId>.*` or
  /// `uid_<fnv1a>.*` (created by either Rust `data_dir/subtitles/` or Dart
  /// `fira_downloaded_subs/`), ordered newest-modified first.
  static List<FiraDownloadedSubtitleRecord> scanCachedFilesForItem({
    required int itemId,
    required Iterable<Directory> directories,
    String itemUid = '',
    String mediaUri = '',
  }) {
    final prefix = stableCacheKeyForTarget(
      itemId: itemId,
      itemUid: itemUid,
      mediaUri: mediaUri,
    );
    if (prefix.isEmpty) return const [];
    final hits = <(DateTime mtime, FiraDownloadedSubtitleRecord rec)>[];
    final seen = <String>{};
    for (final dir in directories) {
      if (!dir.existsSync()) continue;
      List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: false);
      } catch (_) {
        continue;
      }
      for (final entity in entries) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[/\\]')).last;
        final lower = name.toLowerCase();
        if (!lower.startsWith('${prefix}_') && !lower.startsWith('$prefix.')) {
          continue;
        }
        final ext = _extOf(name);
        if (!kSubtitleFileExtensions.contains(ext)) continue;
        try {
          final stat = entity.statSync();
          if (stat.size <= 0) continue;
          final norm = normalizeSubtitleLocalPath(entity.path);
          if (!seen.add(norm.toLowerCase())) continue;
          hits.add((
            stat.modified,
            FiraDownloadedSubtitleRecord(
              path: norm,
              title: name,
              language: _inferLangFromFileName(name),
              format: ext,
              downloadedAtMs: stat.modified.millisecondsSinceEpoch,
            ),
          ));
        } catch (_) {}
      }
    }
    hits.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final h in hits) h.$2];
  }

  /// Discovers local sidecar `.srt`/`.ass`/`.ssa`/`.vtt`/`.sup` files sitting next
  /// to a local video file (matching the video stem), ordered newest-modified first.
  static List<FiraExternalSubtitle> discoverLocalSidecarSubtitles(
    String videoUri,
  ) {
    final trimmed = videoUri.trim();
    if (trimmed.isEmpty ||
        isRemoteSubtitleUri(trimmed) ||
        trimmed.toLowerCase().startsWith('bd://') ||
        trimmed.toLowerCase().startsWith('dvd://')) {
      return const [];
    }
    try {
      final videoFile = File(normalizeSubtitleLocalPath(trimmed));
      final parent = videoFile.parent;
      if (!parent.existsSync()) return const [];
      final videoName = videoFile.path.split(RegExp(r'[/\\]')).last;
      final dot = videoName.lastIndexOf('.');
      final stem = (dot > 0 ? videoName.substring(0, dot) : videoName)
          .toLowerCase();
      if (stem.isEmpty) return const [];

      final hits = <(DateTime mtime, FiraExternalSubtitle sub)>[];
      for (final entity in parent.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[/\\]')).last;
        final lower = name.toLowerCase();
        final ext = _extOf(name);
        if (!kSubtitleFileExtensions.contains(ext)) continue;
        if (!lower.startsWith('$stem.') &&
            !lower.startsWith('${stem}_') &&
            !lower.startsWith('$stem ')) {
          continue;
        }
        final stat = entity.statSync();
        if (stat.size <= 0) continue;
        final norm = normalizeSubtitleLocalPath(entity.path);
        hits.add((
          stat.modified,
          FiraExternalSubtitle(
            uri: norm,
            title: name,
            language: _inferLangFromFileName(name),
            format: ext,
          ),
        ));
      }
      hits.sort((a, b) => b.$1.compareTo(a.$1));
      return [for (final h in hits) h.$2];
    } catch (_) {
      return const [];
    }
  }

  /// Discovers all auto-mountable external subtitles for [target]:
  /// 1. Persisted downloaded online subtitles (newest first)
  /// 2. Disk-cached `item_<id>.*` subtitles in persistent cache dirs
  /// 3. Local sidecar files next to [target.uri]
  /// 4. [target.externalSubtitles] from core playback resolution
  static Future<({
    List<FiraExternalSubtitle> downloaded,
    List<FiraExternalSubtitle> sidecarsAndTarget,
    List<FiraExternalSubtitle> allMerged,
  })> discoverAllForTarget({
    required FiraCoreService core,
    required FiraPlaybackTarget target,
    List<Directory>? extraCacheDirs,
  }) async {
    _lastKnownSubtitleCore = core;
    final persisted = await loadPersisted(
      core,
      itemId: target.itemId,
      itemUid: target.itemUid,
      mediaUri: target.uri,
    );

    final cacheDirs = <Directory>[
      ...?extraCacheDirs,
    ];
    if (extraCacheDirs == null) {
      try {
        cacheDirs.add(await resolvePersistentSubtitlesDir());
      } catch (_) {}
      try {
        final support = await getApplicationSupportDirectory().timeout(
          persistentDirTimeout,
        );
        cacheDirs.add(
          Directory('${support.path}${Platform.pathSeparator}subtitles'),
        );
      } catch (_) {}
    }

    final scannedCache = scanCachedFilesForItem(
      itemId: target.itemId,
      itemUid: target.itemUid,
      mediaUri: target.uri,
      directories: cacheDirs,
    );

    final seen = <String>{};
    final downloaded = <FiraExternalSubtitle>[];
    for (final rec in [...persisted, ...scannedCache]) {
      final key = normalizeSubtitleLocalPath(rec.path).toLowerCase();
      if (seen.add(key)) {
        downloaded.add(rec.toExternalSubtitle());
      }
    }

    final sidecars = target.viaProxy
        ? const <FiraExternalSubtitle>[]
        : discoverLocalSidecarSubtitles(target.uri);

    final sidecarsAndTarget = <FiraExternalSubtitle>[];
    for (final sub in [...sidecars, ...target.externalSubtitles]) {
      var normUri = isRemoteSubtitleUri(sub.uri)
          ? sub.uri.trim()
          : normalizeSubtitleLocalPath(sub.uri);
      if (normUri.isEmpty) continue;
      if (!isRemoteSubtitleUri(normUri)) {
        final f = File(normUri);
        if (!f.existsSync() || f.lengthSync() <= 0) continue;
        normUri = await ensureLocalSubtitleUtf8Path(normUri, core: core);
      }
      if (seen.add(normUri.toLowerCase())) {
        sidecarsAndTarget.add(
          FiraExternalSubtitle(
            uri: normUri,
            title: sub.title,
            language: sub.language,
            format: sub.format,
          ),
        );
      }
    }

    return (
      downloaded: downloaded,
      sidecarsAndTarget: sidecarsAndTarget,
      allMerged: [...downloaded, ...sidecarsAndTarget],
    );
  }
}

/// Decides which external/downloaded subtitle (if any) should be auto-mounted on
/// video open, respecting explicit Off preferences and detail-page pre-selections.
SubtitleTrack? selectAutoMountSubtitleCandidate({
  required List<FiraExternalSubtitle> downloadedSubtitles,
  required List<FiraExternalSubtitle> sidecarsAndTargetSubtitles,
  required PlayerEngineSettings engineSettings,
  int? initialSubtitleIndex,
  FiraMediaTrackPreference? legacyPref,
  PlayerTrackMemory? seriesMemory,
  String? appLocale,
}) {
  // Respect explicit "Subtitles Off" passed from Detail Page or saved per-item/series.
  if (initialSubtitleIndex == -1) return SubtitleTrack.no();
  if (initialSubtitleIndex != null && initialSubtitleIndex >= 0) {
    // Caller explicitly pre-selected a specific embedded track index.
    return null;
  }
  if (legacyPref?.subtitleId == 'no' ||
      (legacyPref?.subtitleId == null && seriesMemory?.subtitleId == 'no')) {
    return SubtitleTrack.no();
  }

  // 1. Most recently downloaded online subtitle takes highest auto-mount priority.
  if (downloadedSubtitles.isNotEmpty) {
    final newest = downloadedSubtitles.first;
    return SubtitleTrack.uri(
      newest.uri,
      title: newest.title,
      language: newest.language,
    );
  }

  // 2. Otherwise fall back to preferred local sidecar / target external subtitle.
  if (sidecarsAndTargetSubtitles.isNotEmpty) {
    final preferred = selectPreferredExternalSubtitle(
      sidecarsAndTargetSubtitles,
      engineSettings,
      appLocale: appLocale,
    );
    if (preferred != null) {
      return SubtitleTrack.uri(
        preferred.uri,
        title: preferred.title,
        language: preferred.language,
      );
    }
  }

  return null;
}

String _extOf(String path) {
  final clean = path.split('?').first;
  final dot = clean.lastIndexOf('.');
  if (dot < 0 || dot + 1 >= clean.length) return '';
  return clean.substring(dot + 1).toLowerCase();
}

String? _inferLangFromFileName(String fileName) {
  final lower = fileName.toLowerCase();
  if (RegExp(r'[\.\-_ ](zh-tw|zh-hk|zh-hant|cht|tc|big5)[\.\-_ ]').hasMatch(lower) ||
      lower.contains('繁')) {
    return 'zh-tw';
  }
  if (RegExp(r'[\.\-_ ](zh-cn|zh-hans|zh|chs|sc|chi|gb)[\.\-_ ]').hasMatch(lower) ||
      lower.contains('简') ||
      lower.contains('中')) {
    return 'zh-cn';
  }
  if (RegExp(r'[\.\-_ ](en|eng|en-us|en-gb)[\.\-_ ]').hasMatch(lower)) {
    return 'en';
  }
  if (RegExp(r'[\.\-_ ](ja|jpn|jp)[\.\-_ ]').hasMatch(lower)) {
    return 'ja';
  }
  return null;
}
