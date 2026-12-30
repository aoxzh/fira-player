// F4: Cross-platform Local Video Playlist (.m3u/.m3u8/.xspf/.pls) Opener,
// Multi-File Video Queue Builder, and M3U8 Queue Exporter (Zero-FRB RPC + fallback).

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../platform/fira_deep_link.dart';
import '../../widgets/fira_motion.dart';
import '../player/player_features.dart';
import '../player/video_player_page.dart';

/// Zero-FRB `getSetting` prefix handled by Rust `video_playlist::handle_playlist_query`.
const String kPlaylistParseQueryPrefix = '__fira_query__:playlist:parse:';

/// Zero-FRB `getSetting` prefix for M3U8 export (implemented by Rust `video_playlist`).
const String kPlaylistExportQueryPrefix = '__fira_query__:playlist:export:';

/// Supported local/HTTP video playlist extensions.
const List<String> kSupportedPlaylistExtensions = <String>[
  'm3u',
  'm3u8',
  'xspf',
  'pls',
];

/// Supported local video extensions for multi-file queue building and file picking.
const List<String> kSupportedLocalVideoExtensions = <String>[
  'mkv',
  'mp4',
  'm4v',
  'mov',
  'avi',
  'webm',
  'ts',
  'm2ts',
  'mts',
  'flv',
  'wmv',
  'mpg',
  'mpeg',
  'rmvb',
  'rm',
  'vob',
  'ogv',
  '3gp',
  '3g2',
  'f4v',
  'asf',
  'divx',
  'iso',
  'strm',
  'm3u8',
  'mpd',
];

/// Single parsed entry returned by `__fira_query__:playlist:parse:`.
@immutable
class FiraLocalPlaylistEntry {
  const FiraLocalPlaylistEntry({
    required this.uri,
    required this.title,
    this.durationMs,
    this.isRemote = false,
  });

  final String uri;
  final String title;
  final int? durationMs;
  final bool isRemote;

  factory FiraLocalPlaylistEntry.fromJson(Map<String, Object?> json) {
    final uri = (json['uri'] as String?)?.trim() ?? '';
    final rawTitle = (json['title'] as String?)?.trim() ?? '';
    final dur = (json['duration_ms'] as num?)?.toInt();
    final remote = json['is_remote'] == true || _looksRemoteUri(uri);
    return FiraLocalPlaylistEntry(
      uri: uri,
      title: rawTitle.isEmpty ? inferVideoTitleFromPath(uri) : rawTitle,
      durationMs: (dur != null && dur > 0) ? dur : null,
      isRemote: remote,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'uri': uri,
    'title': title,
    if (durationMs != null && durationMs! > 0) 'duration_ms': durationMs,
    'is_remote': isRemote,
  };
}

/// Structured error raised when opening or parsing a local video playlist fails.
class FiraPlaylistParseException implements Exception {
  const FiraPlaylistParseException({
    required this.kind,
    required this.message,
  });

  /// One of: `'unsupported_cue'`, `'empty'`, `'invalid_format'`, `'io_error'`.
  final String kind;
  final String message;

  @override
  String toString() => 'FiraPlaylistParseException($kind): $message';
}

bool _looksRemoteUri(String uri) {
  final lower = uri.trim().toLowerCase();
  return lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('rtsp://') ||
      lower.startsWith('rtmp://') ||
      lower.startsWith('rtmps://') ||
      lower.startsWith('rtp://') ||
      lower.startsWith('udp://') ||
      lower.startsWith('mms://');
}

/// Extracts a clean lowercase extension (without dot) from a local path or URL.
String extractPathExtension(String pathOrUrl) {
  final clean = pathOrUrl.split(RegExp(r'[?#]')).first.trim();
  final name = clean.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).lastOrNull ?? '';
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot >= name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

/// Returns `true` if [pathOrUrl] ends in a supported video playlist extension.
bool isSupportedPlaylistPath(String pathOrUrl) =>
    kSupportedPlaylistExtensions.contains(extractPathExtension(pathOrUrl));

/// Derives a clean display title from a local file path or URL.
String inferVideoTitleFromPath(String pathOrUrl) {
  final clean = pathOrUrl.split(RegExp(r'[?#]')).first.trim();
  final segs = clean.split(RegExp(r'[/\\]')).where((s) => s.isNotEmpty).toList();
  if (segs.isEmpty) return 'Video';
  final name = Uri.decodeComponent(segs.last);
  final dot = name.lastIndexOf('.');
  if (dot > 0 && dot < name.length - 1) {
    final stem = name.substring(0, dot).trim();
    if (stem.isNotEmpty) return stem;
  }
  return name;
}

/// Parses a local playlist file via Rust `__fira_query__:playlist:parse:` RPC.
///
/// Rejects `.cue` audio CD sheets explicitly and raises a structured
/// [FiraPlaylistParseException] when the file contains no playable video items
/// or cannot be parsed.
Future<List<FiraLocalPlaylistEntry>> parseLocalVideoPlaylist(
  FiraCoreService core,
  String filePath,
) async {
  final trimmed = filePath.trim();
  if (trimmed.isEmpty) {
    throw const FiraPlaylistParseException(
      kind: 'invalid_format',
      message: 'Playlist path is empty',
    );
  }
  if (extractPathExtension(trimmed) == 'cue') {
    throw const FiraPlaylistParseException(
      kind: 'unsupported_cue',
      message: 'CUE audio sheets are not supported in video playlists',
    );
  }

  String? raw;
  try {
    raw = await core.getSetting('$kPlaylistParseQueryPrefix$trimmed');
  } catch (e) {
    final msg = e.toString();
    if (msg.toLowerCase().contains('cue')) {
      throw FiraPlaylistParseException(kind: 'unsupported_cue', message: msg);
    }
    throw FiraPlaylistParseException(kind: 'io_error', message: msg);
  }

  if (raw == null || raw.trim().isEmpty) {
    throw const FiraPlaylistParseException(
      kind: 'empty',
      message: 'No playable video entries found in playlist',
    );
  }

  return decodePlaylistEntriesJson(raw);
}

/// Parses inline playlist text via Rust `__fira_query__:playlist:parse:{...}`.
Future<List<FiraLocalPlaylistEntry>> parseInlineVideoPlaylist(
  FiraCoreService core, {
  required String content,
  String? format,
  String? baseDir,
}) async {
  if (format != null &&
      format.trim().replaceFirst(RegExp(r'^\.'), '').toLowerCase() == 'cue') {
    throw const FiraPlaylistParseException(
      kind: 'unsupported_cue',
      message: 'CUE audio sheets are not supported in video playlists',
    );
  }
  final payload = jsonEncode(<String, Object?>{
    'content': content,
    if (format != null && format.isNotEmpty) 'format': format,
    if (baseDir != null && baseDir.isNotEmpty) 'base_dir': baseDir,
  });
  String? raw;
  try {
    raw = await core.getSetting('$kPlaylistParseQueryPrefix$payload');
  } catch (e) {
    throw FiraPlaylistParseException(kind: 'invalid_format', message: '$e');
  }
  if (raw == null || raw.trim().isEmpty) {
    throw const FiraPlaylistParseException(
      kind: 'empty',
      message: 'No playable video entries found in playlist',
    );
  }
  return decodePlaylistEntriesJson(raw);
}

/// Decodes the JSON array returned by `__fira_query__:playlist:parse:`.
List<FiraLocalPlaylistEntry> decodePlaylistEntriesJson(String rawJson) {
  try {
    final decoded = jsonDecode(rawJson);
    if (decoded is! List) {
      throw const FiraPlaylistParseException(
        kind: 'invalid_format',
        message: 'Unexpected playlist payload format',
      );
    }
    final entries = <FiraLocalPlaylistEntry>[];
    for (final item in decoded) {
      if (item is Map) {
        final map = item.map((k, v) => MapEntry(k.toString(), v));
        final entry = FiraLocalPlaylistEntry.fromJson(map);
        if (entry.uri.isNotEmpty) {
          entries.add(entry);
        }
      }
    }
    if (entries.isEmpty) {
      throw const FiraPlaylistParseException(
        kind: 'empty',
        message: 'No playable video entries found in playlist',
      );
    }
    return entries;
  } on FiraPlaylistParseException {
    rethrow;
  } catch (e) {
    throw FiraPlaylistParseException(kind: 'invalid_format', message: '$e');
  }
}

/// Converts a [FiraLocalPlaylistEntry] into a queue-compatible [FiraMediaItem].
///
/// Uses the `direct:<uri>` UID convention shared with [FiraPlaybackTarget.directFile]
/// so queue switching and M3U8 export always recover the exact URI.
FiraMediaItem mediaItemFromPlaylistEntry(FiraLocalPlaylistEntry entry) =>
    FiraMediaItem(
      id: 0,
      uid: 'direct:${entry.uri}',
      kind: 'movie',
      title: entry.title,
      durationMs: entry.durationMs ?? 0,
      positionMs: 0,
      isWatched: false,
      isFavorite: false,
      childCount: 0,
    );

/// Converts a [FiraLocalPlaylistEntry] into a directly playable [FiraPlaybackTarget].
FiraPlaybackTarget playbackTargetFromPlaylistEntry(
  FiraLocalPlaylistEntry entry, {
  int? profileId,
}) => FiraPlaybackTarget(
  itemId: 0,
  itemUid: 'direct:${entry.uri}',
  title: entry.title,
  uri: entry.uri,
  viaProxy: false,
  container: extractPathExtension(entry.uri),
  sizeBytes: 0,
  resumePositionMs: 0,
  durationMs: entry.durationMs ?? 0,
  profileId: profileId,
);

/// Builds a [FiraPlaybackQueue] from parsed playlist entries.
FiraPlaybackQueue buildPlaybackQueueFromPlaylistEntries(
  List<FiraLocalPlaylistEntry> entries, {
  int startIndex = 0,
}) {
  final items = [for (final e in entries) mediaItemFromPlaylistEntry(e)];
  return FiraPlaybackQueue(
    items: List<FiraMediaItem>.unmodifiable(items),
    currentIndex: items.isEmpty ? 0 : startIndex.clamp(0, items.length - 1),
  );
}

/// Builds a [FiraPlaybackQueue] from a list of local video file paths or stream URIs
/// (e.g. multi-file drag-and-drop or Queue Studio "Add local files").
FiraPlaybackQueue buildPlaybackQueueFromVideoFiles(
  List<String> paths, {
  int startIndex = 0,
}) {
  final entries = <FiraLocalPlaylistEntry>[];
  for (final raw in paths) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;
    entries.add(
      FiraLocalPlaylistEntry(
        uri: trimmed,
        title: inferVideoTitleFromPath(trimmed),
        isRemote: _looksRemoteUri(trimmed),
      ),
    );
  }
  return buildPlaybackQueueFromPlaylistEntries(entries, startIndex: startIndex);
}

/// Resolves any queue item — either a library DB item (`id > 0`) or a direct
/// local/remote playlist entry (`uid` starting with `direct:`) — into a
/// [FiraPlaybackTarget] with active [profileId] attached.
Future<FiraPlaybackTarget?> resolveDirectOrLibraryQueueItem(
  FiraCoreService core,
  FiraMediaItem item, {
  int? profileId,
}) async {
  if (item.id > 0) {
    final resolved = await core.resolvePlayback(item.id, profileId: profileId);
    if (resolved == null) return null;
    if (resolved.profileId == null && profileId != null) {
      return resolved.copyWith(profileId: profileId);
    }
    return resolved;
  }
  if (item.uid.startsWith('direct:')) {
    final uri = item.uid.substring('direct:'.length).trim();
    if (uri.isEmpty) return null;
    return FiraPlaybackTarget(
      itemId: 0,
      itemUid: item.uid,
      title: item.title,
      uri: uri,
      viaProxy: false,
      container: extractPathExtension(uri),
      sizeBytes: 0,
      resumePositionMs: 0,
      durationMs: item.durationMs,
      profileId: profileId,
    );
  }
  return null;
}

/// Localizes playlist parse/open error messages across `en / zh / zh-Hant / ja`.
String playlistErrorMessage(Locale locale, FiraPlaylistParseException error) {
  return switch (error.kind) {
    'unsupported_cue' => deepLinkLocalized(
      locale,
      en: 'CUE audio sheets are not supported. Pick a video playlist (.m3u, .m3u8, .xspf, .pls).',
      zhHans: '不支持 CUE 音频分轨文件，请选择视频播放列表（.m3u / .m3u8 / .xspf / .pls）。',
      zhHant: '不支援 CUE 音訊分軌檔案，請選擇影片播放清單（.m3u / .m3u8 / .xspf / .pls）。',
      ja: 'CUEオーディオシートには非対応です。動画プレイリスト（.m3u / .m3u8 / .xspf / .pls）を選択してください。',
    ),
    'empty' => deepLinkLocalized(
      locale,
      en: 'No playable video entries were found in this playlist.',
      zhHans: '该播放列表中未找到可播放的视频条目。',
      zhHant: '該播放清單中未找到可播放的影片項目。',
      ja: 'このプレイリストに再生可能な動画項目が見つかりませんでした。',
    ),
    'io_error' => deepLinkLocalized(
      locale,
      en: 'Unable to read playlist file. Check file permissions and path.',
      zhHans: '无法读取播放列表文件，请检查路径与访问权限。',
      zhHant: '無法讀取播放清單檔案，請檢查路徑與存取權限。',
      ja: 'プレイリストファイルを読み込めませんでした。パスと権限を確認してください。',
    ),
    _ => deepLinkLocalized(
      locale,
      en: 'Failed to parse playlist. Make sure it is valid M3U, XSPF, or PLS.',
      zhHans: '播放列表解析失败，请确认文件为有效的 M3U / XSPF / PLS 格式。',
      zhHant: '播放清單解析失敗，請確認檔案為有效的 M3U / XSPF / PLS 格式。',
      ja: 'プレイリストの解析に失敗しました。有効な M3U / XSPF / PLS 形式か確認してください。',
    ),
  };
}

/// Opens a known local playlist file path into [VideoPlayerPage] with queue navigation.
Future<bool> openLocalPlaylistFile(
  BuildContext context,
  WidgetRef ref,
  String filePath, {
  void Function(VideoPlayerPage page)? onLaunchPlayerForTest,
}) => openLocalPlaylistFileWithCore(
  context,
  core: ref.read(firaCoreProvider),
  activeProfileId: ref.read(activeFamilyProfileProvider).asData?.value.id,
  filePath: filePath,
  onLaunchPlayerForTest: onLaunchPlayerForTest,
);

/// Opens a local playlist file using pre-captured [core] and [activeProfileId]
/// (safe to invoke after popping a dialog whose `WidgetRef` has been disposed).
Future<bool> openLocalPlaylistFileWithCore(
  BuildContext context, {
  required FiraCoreService core,
  int? activeProfileId,
  required String filePath,
  void Function(VideoPlayerPage page)? onLaunchPlayerForTest,
}) async {
  final locale = Localizations.localeOf(context);

  List<FiraLocalPlaylistEntry> entries;
  try {
    entries = await parseLocalVideoPlaylist(core, filePath);
  } on FiraPlaylistParseException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(playlistErrorMessage(locale, e))));
    }
    return false;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              playlistErrorMessage(
                locale,
                FiraPlaylistParseException(
                  kind: 'invalid_format',
                  message: '$e',
                ),
              ),
            ),
          ),
        );
    }
    return false;
  }

  if (!context.mounted) return false;
  final queue = buildPlaybackQueueFromPlaylistEntries(entries);
  final firstTarget = playbackTargetFromPlaylistEntry(
    entries.first,
    profileId: activeProfileId,
  );
  final playerPage = VideoPlayerPage(
    target: firstTarget,
    queue: queue,
    onResolveQueueEpisode: (nextIndex) async {
      if (nextIndex < 0 || nextIndex >= queue.items.length) return null;
      final resolved = await resolveDirectOrLibraryQueueItem(
        core,
        queue.items[nextIndex],
        profileId: activeProfileId,
      );
      return resolved == null ? null : (resolved, null);
    },
  );
  if (onLaunchPlayerForTest != null) {
    onLaunchPlayerForTest(playerPage);
    return true;
  }
  await Navigator.of(
    context,
  ).push(FiraCinemaPageRoute<void>(builder: (_) => playerPage));
  return true;
}

/// Prompts the user to pick a `.m3u / .m3u8 / .xspf / .pls` file and plays it as a queue.
Future<bool> pickAndOpenLocalPlaylist(
  BuildContext context,
  WidgetRef ref, {
  Future<String?> Function()? onPickFileForTest,
  void Function(VideoPlayerPage page)? onLaunchPlayerForTest,
}) async {
  String? pickedPath;
  if (onPickFileForTest != null) {
    pickedPath = await onPickFileForTest();
  } else {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: kSupportedPlaylistExtensions,
    );
    pickedPath = picked.isEmpty ? null : picked.first.path;
  }
  if (pickedPath == null || pickedPath.trim().isEmpty || !context.mounted) {
    return false;
  }
  return openLocalPlaylistFile(
    context,
    ref,
    pickedPath,
    onLaunchPlayerForTest: onLaunchPlayerForTest,
  );
}

/// Container-safe variant of [pickAndOpenLocalPlaylist] for callers that pop a
/// dialog before picking a file (e.g. `CommandPaletteDialog`).
Future<bool> pickAndOpenLocalPlaylistInContainer(
  BuildContext context,
  ProviderContainer container, {
  Future<String?> Function()? onPickFileForTest,
  void Function(VideoPlayerPage page)? onLaunchPlayerForTest,
}) async {
  final core = container.read(firaCoreProvider);
  final activeProfileId =
      container.read(activeFamilyProfileProvider).asData?.value.id;
  String? pickedPath;
  if (onPickFileForTest != null) {
    pickedPath = await onPickFileForTest();
  } else {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: kSupportedPlaylistExtensions,
    );
    pickedPath = picked.isEmpty ? null : picked.first.path;
  }
  if (pickedPath == null || pickedPath.trim().isEmpty || !context.mounted) {
    return false;
  }
  return openLocalPlaylistFileWithCore(
    context,
    core: core,
    activeProfileId: activeProfileId,
    filePath: pickedPath,
    onLaunchPlayerForTest: onLaunchPlayerForTest,
  );
}

/// Serializes [entries] to a valid UTF-8 `#EXTM3U` playlist string locally in Dart.
///
/// Used as a clean fallback when the Rust `__fira_query__:playlist:export:` RPC
/// is unavailable (e.g., unit tests or before parallel branch merge).
String serializeM3u8PlaylistLocal(
  List<FiraLocalPlaylistEntry> entries, {
  String? playlistTitle,
}) {
  final buf = StringBuffer('#EXTM3U\n');
  final cleanTitle = playlistTitle?.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  if (cleanTitle != null && cleanTitle.isNotEmpty) {
    buf.writeln('#PLAYLIST:$cleanTitle');
  }
  for (final e in entries) {
    final uri = e.uri.replaceAll(RegExp(r'[\r\n]+'), '').trim();
    if (uri.isEmpty) continue;
    final safeTitle = e.title.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    final seconds = (e.durationMs != null && e.durationMs! > 0)
        ? (e.durationMs! / 1000).round()
        : -1;
    buf.writeln('#EXTINF:$seconds,${safeTitle.isEmpty ? inferVideoTitleFromPath(uri) : safeTitle}');
    buf.writeln(uri);
  }
  return buf.toString();
}

/// Exports the given queue [items] as an `#EXTM3U` playlist string.
///
/// Tries Rust `__fira_query__:playlist:export:` first (when available), and
/// falls back seamlessly to [serializeM3u8PlaylistLocal].
Future<String> exportQueueAsM3u8({
  required FiraCoreService? core,
  required List<FiraMediaItem> items,
  String? playlistTitle,
}) async {
  final entries = <FiraLocalPlaylistEntry>[];
  for (final item in items) {
    String? uri;
    if (item.uid.startsWith('direct:')) {
      uri = item.uid.substring('direct:'.length).trim();
    } else if (item.id > 0 && core != null) {
      try {
        final target = await core.resolvePlayback(item.id);
        uri = target?.uri;
      } catch (_) {}
    }
    if (uri == null || uri.isEmpty) continue;
    entries.add(
      FiraLocalPlaylistEntry(
        uri: uri,
        title: item.title,
        durationMs: item.durationMs > 0 ? item.durationMs : null,
        isRemote: _looksRemoteUri(uri),
      ),
    );
  }

  if (entries.isEmpty) {
    return serializeM3u8PlaylistLocal(const [], playlistTitle: playlistTitle);
  }

  if (core != null) {
    final jsonEntries = [for (final e in entries) e.toJson()];
    final payloads = <String>[
      jsonEncode(jsonEntries),
      jsonEncode(<String, Object?>{
        'entries': jsonEntries,
        if (playlistTitle != null && playlistTitle.trim().isNotEmpty)
          'title': playlistTitle.trim(),
      }),
    ];
    for (final payload in payloads) {
      try {
        final rpcOut = await core.getSetting(
          '$kPlaylistExportQueryPrefix$payload',
        );
        if (rpcOut == null || rpcOut.trim().isEmpty) continue;
        if (rpcOut.trimLeft().startsWith('#EXTM3U')) {
          return rpcOut;
        }
        if (rpcOut.trimLeft().startsWith('{')) {
          final decoded = jsonDecode(rpcOut);
          if (decoded is Map) {
            final content = decoded['content']?.toString();
            if (content != null && content.trimLeft().startsWith('#EXTM3U')) {
              return content;
            }
          }
        }
      } catch (_) {}
    }
  }

  return serializeM3u8PlaylistLocal(entries, playlistTitle: playlistTitle);
}

/// Picks local video files OR local playlists via [FilePicker] and converts them
/// into queue-ready [FiraMediaItem]s (for Queue Studio "Add files / playlist").
Future<List<FiraMediaItem>> pickAdditionalQueueItems(
  FiraCoreService? core, {
  Future<List<String>> Function()? onPickPathsForTest,
}) async {
  List<String> paths;
  if (onPickPathsForTest != null) {
    paths = await onPickPathsForTest();
  } else {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: <String>[
        ...kSupportedLocalVideoExtensions,
        ...kSupportedPlaylistExtensions,
      ],
    );
    if (picked.isEmpty) return const [];
    paths = [
      for (final f in picked)
        if (f.path != null && f.path!.trim().isNotEmpty) f.path!.trim(),
    ];
  }

  final out = <FiraMediaItem>[];
  for (final path in paths) {
    if (isSupportedPlaylistPath(path) && core != null) {
      try {
        final parsed = await parseLocalVideoPlaylist(core, path);
        for (final entry in parsed) {
          out.add(mediaItemFromPlaylistEntry(entry));
        }
        continue;
      } catch (_) {
        // If a .m3u8 is an HLS stream rather than a playlist file, treat it directly.
      }
    }
    if (File(path).existsSync() || _looksRemoteUri(path) || onPickPathsForTest != null) {
      out.add(
        mediaItemFromPlaylistEntry(
          FiraLocalPlaylistEntry(
            uri: path,
            title: inferVideoTitleFromPath(path),
            isRemote: _looksRemoteUri(path),
          ),
        ),
      );
    }
  }
  return out;
}
