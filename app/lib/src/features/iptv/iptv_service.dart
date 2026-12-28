// Pure-Dart clean-room Extended M3U/M3U8 & XMLTV EPG engine and persistent
// user playlist store for Live TV (IPTV).
//
// Compliance redline: MPL-2.0 clean-room ONLY; ZERO bundled channels, IPTV
// playlists, or third-party stream URLs. Users import their own M3U/XMLTV data.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'iptv_models.dart';

export 'iptv_models.dart';

/// Injectable HTTP fetcher signature for clean offline tests.
typedef IptvHttpFetcher =
    Future<String> Function(String url, {Map<String, String> headers});

/// Maximum decompressed XMLTV / M3U size after gzip expansion (64 MiB, prevents gzip bombs).
const int kIptvMaxDecompressedBytes = 64 * 1024 * 1024;

/// Returns true when [rawHost] targets cloud metadata (`169.254.0.0/16`,
/// `fd00:ec2::254`, `fe80::/10`, `metadata.google.internal`) or unspecified IPs
/// (`0.0.0.0`, `::`). Private LAN hosts (e.g. NAS/HDHomeRun) remain permitted.
bool isBlockedIptvMetadataHost(String rawHost) {
  var host = rawHost.trim().toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  final zoneIdx = host.indexOf('%');
  if (zoneIdx >= 0) {
    host = host.substring(0, zoneIdx);
  }
  if (host.isEmpty ||
      host == '0.0.0.0' ||
      host == '::' ||
      host == '0:0:0:0:0:0:0:0' ||
      host == 'metadata' ||
      host == 'metadata.google.internal' ||
      host == 'metadata.goog' ||
      host.endsWith('.metadata.google.internal') ||
      host == 'instance-data') {
    return true;
  }
  final ip = InternetAddress.tryParse(host);
  if (ip != null) {
    final b = ip.rawAddress;
    if (ip.type == InternetAddressType.IPv4 && b.length == 4) {
      return _isBlockedIptvMetadataIpv4(b);
    } else if (ip.type == InternetAddressType.IPv6 && b.length == 16) {
      final mappedV4 = _unwrapIpv4MappedBytes(b);
      if (mappedV4 != null) return _isBlockedIptvMetadataIpv4(mappedV4);
      final isUnspec = b.every((x) => x == 0);
      final isLinkLocal = b[0] == 0xfe && (b[1] & 0xc0) == 0x80;
      final isMulticast = b[0] == 0xff;
      final isAwsImds =
          b[0] == 0xfd && b[1] == 0x00 && b[2] == 0x0e && b[3] == 0xc2;
      if (isUnspec || isLinkLocal || isMulticast || isAwsImds) return true;
    }
  }
  return false;
}

List<int>? _unwrapIpv4MappedBytes(List<int> b) {
  if (b.length != 16) return null;
  for (var i = 0; i < 10; i++) {
    if (b[i] != 0) return null;
  }
  if (b[10] != 0xff || b[11] != 0xff) return null;
  return b.sublist(12, 16);
}

bool _isBlockedIptvMetadataIpv4(List<int> b) {
  if (b[0] == 0) return true; // 0.0.0.0/8
  if (b[0] == 169 && b[1] == 254) return true; // 169.254.0.0/16 metadata
  if (b[0] == 255 && b[1] == 255 && b[2] == 255 && b[3] == 255) return true;
  if (b[0] >= 224 && b[0] <= 239) return true; // multicast
  return false;
}

/// Validates an HTTP(S) IPTV/EPG URI against SSRF cloud-metadata & credential rules.
Uri validateIptvFetchUri(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    throw FormatException('Only http/https IPTV URLs are allowed: $rawUrl');
  }
  if (uri.userInfo.isNotEmpty) {
    throw const FormatException(
      'Embedded credentials in IPTV/EPG URLs are not allowed.',
    );
  }
  if (isBlockedIptvMetadataHost(uri.host)) {
    throw FormatException(
      'Blocked unsafe metadata/unspecified host in IPTV URL: ${uri.host}',
    );
  }
  return uri;
}

/// Decompresses gzip bytes with a hard [maxBytes] cap to defeat gzip bombs.
List<int> decodeBoundedGzip(
  List<int> compressed, {
  int maxBytes = kIptvMaxDecompressedBytes,
}) {
  final out = <int>[];
  final sink = ByteConversionSink.withCallback((chunk) {
    if (out.length + chunk.length > maxBytes) {
      throw FormatException(
        'Decompressed IPTV/EPG payload exceeds ${maxBytes ~/ (1024 * 1024)} MiB limit.',
      );
    }
    out.addAll(chunk);
  });
  final byteSink = gzip.decoder.startChunkedConversion(sink);
  const slice = 16 * 1024;
  for (var offset = 0; offset < compressed.length; offset += slice) {
    final end = (offset + slice).clamp(0, compressed.length);
    byteSink.add(compressed.sublist(offset, end));
  }
  byteSink.close();
  return out;
}

/// Default pure-Dart bounded, SSRF-guarded HTTP(S) text fetcher (handles optional `.gz`).
Future<String> defaultIptvHttpFetch(
  String url, {
  Map<String, String> headers = const {},
}) async {
  var currentUri = validateIptvFetchUri(url);
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    HttpClientResponse? resp;
    for (var hop = 0; hop <= 5; hop++) {
      final req = await client.getUrl(currentUri);
      req.followRedirects = false;
      if (hop == 0) {
        headers.forEach(req.headers.set);
      }
      final candidate = await req.close().timeout(const Duration(seconds: 20));
      if (const {301, 302, 303, 307, 308}.contains(candidate.statusCode)) {
        final loc = candidate.headers.value(HttpHeaders.locationHeader)?.trim();
        await candidate.drain<void>().catchError((_) {});
        if (loc == null || loc.isEmpty || hop == 5) {
          throw HttpException(
            'Too many or invalid redirects (${candidate.statusCode})',
            uri: currentUri,
          );
        }
        currentUri = validateIptvFetchUri(currentUri.resolve(loc).toString());
        continue;
      }
      resp = candidate;
      break;
    }
    if (resp == null) {
      throw HttpException('Failed to fetch IPTV payload', uri: currentUri);
    }
    if (resp.statusCode >= 400) {
      throw HttpException('HTTP ${resp.statusCode}', uri: currentUri);
    }
    const maxBytes = 24 * 1024 * 1024;
    final bytes = <int>[];
    await for (final chunk in resp.timeout(const Duration(seconds: 30))) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) {
        throw const FormatException('IPTV/EPG payload exceeds 24 MiB limit.');
      }
    }
    final isGzip = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
    final decodedBytes = isGzip ? decodeBoundedGzip(bytes) : bytes;
    return utf8.decode(decodedBytes, allowMalformed: true);
  } finally {
    client.close(force: true);
  }
}

/// Validates an HTTP/HTTPS stream or EPG URL (blocks metadata/unspecified hosts).
bool isValidIptvHttpUrl(String raw) {
  final uri = Uri.tryParse(raw.trim());
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !isBlockedIptvMetadataHost(uri.host);
}

final RegExp _iptvBracketTagPattern = RegExp(
  r'[\[\(\{【（][^\]\)\}】）]*[\]\)\}】）]',
);

final RegExp _iptvQualitySuffixPattern = RegExp(
  r'(?:^|\s)(?:4k|uhd|fhd|hd|sd|1080p|720p|2160p|hevc|h\.?265|h\.?264|ipv6|ipv4|backup|main|line\s*\d+|超清|高清|标清|流畅|蓝光|备用\d*|主线|线路\s*\d+)(?=$|\s)',
  caseSensitive: false,
);

/// Normalizes an IPTV channel name so multi-line entries across playlists
/// (e.g. `CCTV-1 4K`, `CCTV-1 [HD]`, `cctv-1 (Backup)`) group together cleanly.
String normalizeIptvChannelName(String raw) {
  var text = raw.trim().toLowerCase();
  if (text.isEmpty) return '';
  text = text.replaceAll(_iptvBracketTagPattern, ' ');
  text = text.replaceAll(RegExp(r'[\u3000_\s]+'), ' ');
  var prev = '';
  while (prev != text) {
    prev = text;
    text = text.replaceAll(_iptvQualitySuffixPattern, ' ').trim();
  }
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return text.isEmpty ? raw.trim().toLowerCase() : text;
}

/// Groups IPTV channels sharing the same normalized channel name across
/// M3U lines/playlists into single logical [IptvGroupedChannel] entries
/// (GAP-09), deduplicating identical stream URLs while preserving order.
List<IptvGroupedChannel> groupIptvChannelsByLine(List<IptvChannel> channels) {
  if (channels.isEmpty) return const [];
  final order = <String>[];
  final linesByKey = <String, List<IptvChannel>>{};
  final seenUrlsByKey = <String, Set<String>>{};

  for (final ch in channels) {
    final normName = normalizeIptvChannelName(ch.name);
    final key = normName.isNotEmpty
        ? 'name:$normName'
        : (ch.tvgId.trim().isNotEmpty
              ? 'tvg:${ch.tvgId.trim().toLowerCase()}'
              : 'id:${ch.id}');
    final normalizedUrl = ch.streamUrl.trim();
    if (!linesByKey.containsKey(key)) {
      order.add(key);
      linesByKey[key] = <IptvChannel>[ch];
      seenUrlsByKey[key] = <String>{normalizedUrl};
    } else if (seenUrlsByKey[key]!.add(normalizedUrl)) {
      linesByKey[key]!.add(ch);
    }
  }

  return [
    for (final key in order)
      IptvGroupedChannel(
        normalizedKey: key,
        primary: linesByKey[key]!.first,
        lines: List<IptvChannel>.unmodifiable(linesByKey[key]!),
      ),
  ];
}

final _attrPattern = RegExp(
  r'''([a-zA-Z0-9_-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"',]+))''',
);

Map<String, String> _parseAttributes(String raw) {
  final out = <String, String>{};
  for (final m in _attrPattern.allMatches(raw)) {
    final value = m.group(2) ?? m.group(3) ?? m.group(4) ?? '';
    out[m.group(1)!.toLowerCase()] = value.trim();
  }
  return out;
}

/// Parses Kodi/VLC stream headers formatted as `Key1=Val1&Key2=Val2`.
void _parseStreamHeaders(String raw, Map<String, String> target) {
  for (final part in raw.split('&')) {
    final idx = part.indexOf('=');
    if (idx <= 0) continue;
    final k = Uri.decodeComponent(part.substring(0, idx).trim());
    final v = Uri.decodeComponent(part.substring(idx + 1).trim());
    if (k.isNotEmpty && v.isNotEmpty) {
      target[k] = v;
    }
  }
}

/// Clean-room Extended M3U / M3U8 parser supporting `#EXTM3U`, `#EXTINF`,
/// `#EXTGRP`, `#EXTVLCOPT`, and `#KODIPROP`.
ParsedIptvM3u parseIptvM3u(
  String content, {
  String playlistId = 'default',
}) {
  final normalized = content.startsWith('\uFEFF') ? content.substring(1) : content;
  final lines = normalized
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  String? discoveredEpgUrl;
  final channels = <IptvChannel>[];

  Map<String, String> pendingAttrs = const {};
  String pendingTitle = '';
  String pendingExtGrp = '';
  var pendingHeaders = <String, String>{};
  var seq = 0;

  void resetPending() {
    pendingAttrs = const {};
    pendingTitle = '';
    pendingExtGrp = '';
    pendingHeaders = <String, String>{};
  }

  for (final rawLine in lines) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;

    if (line.startsWith('#EXTM3U')) {
      final headerAttrs = _parseAttributes(line);
      final rawEpg = headerAttrs['url-tvg'] ?? headerAttrs['x-tvg-url'];
      if (rawEpg != null && rawEpg.isNotEmpty) {
        final firstUrl = rawEpg.split(',').first.trim();
        if (isValidIptvHttpUrl(firstUrl)) {
          discoveredEpgUrl = firstUrl;
        }
      }
      continue;
    }

    if (line.startsWith('#EXTINF:')) {
      final body = line.substring('#EXTINF:'.length);
      // Split attributes from display title at the last unquoted comma.
      var inQuotes = false;
      var commaIndex = -1;
      for (var i = 0; i < body.length; i++) {
        final ch = body[i];
        if (ch == '"') {
          inQuotes = !inQuotes;
        } else if (ch == ',' && !inQuotes) {
          commaIndex = i;
        }
      }
      final attrPart = commaIndex >= 0 ? body.substring(0, commaIndex) : body;
      pendingAttrs = _parseAttributes(attrPart);
      pendingTitle = commaIndex >= 0 ? body.substring(commaIndex + 1).trim() : '';
      continue;
    }

    if (line.startsWith('#EXTGRP:')) {
      pendingExtGrp = line.substring('#EXTGRP:'.length).trim();
      continue;
    }

    if (line.startsWith('#EXTVLCOPT:')) {
      final opt = line.substring('#EXTVLCOPT:'.length).trim();
      final eq = opt.indexOf('=');
      if (eq > 0) {
        final key = opt.substring(0, eq).trim().toLowerCase();
        final val = opt.substring(eq + 1).trim();
        if (key == 'http-user-agent' && val.isNotEmpty) {
          pendingHeaders['User-Agent'] = val;
        } else if ((key == 'http-referrer' || key == 'http-referer') &&
            val.isNotEmpty) {
          pendingHeaders['Referer'] = val;
        }
      }
      continue;
    }

    if (line.startsWith('#KODIPROP:')) {
      final prop = line.substring('#KODIPROP:'.length).trim();
      final eq = prop.indexOf('=');
      if (eq > 0) {
        final key = prop.substring(0, eq).trim().toLowerCase();
        final val = prop.substring(eq + 1).trim();
        if (key == 'inputstream.adaptive.stream_headers' ||
            key == 'http-headers') {
          _parseStreamHeaders(val, pendingHeaders);
        } else if (key == 'http-user-agent' && val.isNotEmpty) {
          pendingHeaders['User-Agent'] = val;
        } else if ((key == 'http-referrer' || key == 'http-referer') &&
            val.isNotEmpty) {
          pendingHeaders['Referer'] = val;
        }
      }
      continue;
    }

    if (line.startsWith('#')) continue;

    // Stream URL line (support optional `|User-Agent=...&Referer=...` suffix)
    var streamUrl = line;
    final pipeIdx = line.indexOf('|');
    if (pipeIdx > 0) {
      streamUrl = line.substring(0, pipeIdx).trim();
      _parseStreamHeaders(line.substring(pipeIdx + 1), pendingHeaders);
    }

    if (!isValidIptvHttpUrl(streamUrl)) {
      resetPending();
      continue;
    }

    final tvgId = pendingAttrs['tvg-id'] ?? '';
    final tvgName = pendingAttrs['tvg-name'] ?? '';
    final tvgLogo = pendingAttrs['tvg-logo'] ?? '';
    final tvgChno = pendingAttrs['tvg-chno'] ?? '';
    final group =
        (pendingAttrs['group-title'] ?? '').isNotEmpty
            ? pendingAttrs['group-title']!
            : (pendingExtGrp.isNotEmpty ? pendingExtGrp : 'General');
    final name = pendingTitle.isNotEmpty
        ? pendingTitle
        : (tvgName.isNotEmpty ? tvgName : 'Channel ${seq + 1}');
    final catchupDays = int.tryParse(pendingAttrs['catchup-days'] ?? '') ?? 0;

    channels.add(
      IptvChannel(
        id: '$playlistId:${seq++}:${streamUrl.hashCode.toUnsigned(32)}',
        playlistId: playlistId,
        name: name,
        streamUrl: streamUrl,
        tvgId: tvgId,
        tvgName: tvgName,
        tvgLogo: isValidIptvHttpUrl(tvgLogo) ? tvgLogo : '',
        tvgChno: tvgChno,
        group: group,
        catchup: pendingAttrs['catchup'] ?? '',
        catchupSource: pendingAttrs['catchup-source'] ?? '',
        catchupDays: catchupDays,
        httpHeaders: Map<String, String>.unmodifiable(pendingHeaders),
      ),
    );
    resetPending();
  }

  return ParsedIptvM3u(
    channels: channels,
    discoveredEpgUrl: discoveredEpgUrl,
  );
}

String _unescapeXml(String raw) {
  final stripped = raw
      .replaceAll(RegExp(r'<!\[CDATA\[([\s\S]*?)\]\]>'), r'$1')
      .trim();
  return stripped
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'");
}

/// Parses XMLTV timestamp (`YYYYMMDDHHMMSS +0800` or `YYYYMMDDHHMMSS`).
DateTime? parseXmltvTimestamp(String raw) {
  final m = RegExp(
    r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?\s*([+-]\d{4}|Z)?$',
  ).firstMatch(raw.trim());
  if (m == null) return null;
  final year = int.parse(m.group(1)!);
  final month = int.parse(m.group(2)!);
  final day = int.parse(m.group(3)!);
  final hour = int.parse(m.group(4)!);
  final minute = int.parse(m.group(5)!);
  final second = m.group(6) != null ? int.parse(m.group(6)!) : 0;
  var dt = DateTime.utc(year, month, day, hour, minute, second);
  final tz = m.group(7);
  if (tz != null && tz != 'Z' && tz.length == 5) {
    final sign = tz[0] == '-' ? -1 : 1;
    final tzH = int.parse(tz.substring(1, 3));
    final tzM = int.parse(tz.substring(3, 5));
    // Local time = UTC + offset  =>  UTC = local - offset
    dt = dt.subtract(Duration(hours: sign * tzH, minutes: sign * tzM));
  }
  return dt;
}

/// Clean-room pure-Dart XMLTV EPG parser (`<channel>` and `<programme>`).
IptvEpgSchedule parseXmltvEpg(String xml) {
  final displayNameToId = <String, String>{};
  final byChannel = <String, List<IptvEpgProgram>>{};

  final channelRe = RegExp(
    r'''<channel\b[^>]*\bid\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)</channel>''',
    caseSensitive: false,
  );
  final displayNameRe = RegExp(
    r'<display-name\b[^>]*>([\s\S]*?)</display-name>',
    caseSensitive: false,
  );

  for (final cm in channelRe.allMatches(xml)) {
    final cid = _unescapeXml(cm.group(1)!);
    displayNameToId[cid.toLowerCase()] = cid;
    final body = cm.group(2)!;
    for (final dm in displayNameRe.allMatches(body)) {
      final name = _unescapeXml(dm.group(1)!);
      if (name.isNotEmpty) {
        displayNameToId[name.toLowerCase()] = cid;
      }
    }
  }

  final progRe = RegExp(
    r'<programme\b([^>]*)>([\s\S]*?)</programme>',
    caseSensitive: false,
  );
  final titleRe = RegExp(
    r'<title\b[^>]*>([\s\S]*?)</title>',
    caseSensitive: false,
  );
  final descRe = RegExp(
    r'<desc\b[^>]*>([\s\S]*?)</desc>',
    caseSensitive: false,
  );
  final catRe = RegExp(
    r'<category\b[^>]*>([\s\S]*?)</category>',
    caseSensitive: false,
  );

  for (final pm in progRe.allMatches(xml)) {
    final attrs = _parseAttributes(pm.group(1)!);
    final channelId = _unescapeXml(attrs['channel'] ?? '');
    final start = parseXmltvTimestamp(attrs['start'] ?? '');
    final stop = parseXmltvTimestamp(attrs['stop'] ?? '');
    if (channelId.isEmpty || start == null || stop == null) continue;
    final body = pm.group(2)!;
    final title = _unescapeXml(titleRe.firstMatch(body)?.group(1) ?? '');
    if (title.isEmpty) continue;
    final desc = _unescapeXml(descRe.firstMatch(body)?.group(1) ?? '');
    final cat = _unescapeXml(catRe.firstMatch(body)?.group(1) ?? '');
    final prog = IptvEpgProgram(
      channelId: channelId,
      title: title,
      start: start,
      stop: stop,
      description: desc,
      category: cat,
    );
    byChannel.putIfAbsent(channelId, () => <IptvEpgProgram>[]).add(prog);
    displayNameToId.putIfAbsent(channelId.toLowerCase(), () => channelId);
  }

  for (final list in byChannel.values) {
    list.sort((a, b) => a.start.compareTo(b.start));
  }

  return IptvEpgSchedule(
    programsByChannel: byChannel,
    displayNameToChannelId: displayNameToId,
  );
}

/// Atomic local JSON persistence store for user-imported IPTV playlists & favorites.
class IptvStore {
  const IptvStore({this.directoryProvider, this.memoryOnly = false});

  final Future<Directory> Function()? directoryProvider;
  final bool memoryOnly;

  Future<File> _stateFile() async {
    final dir = directoryProvider != null
        ? await directoryProvider!()
        : await getApplicationSupportDirectory();
    final iptvDir = Directory('${dir.path}${Platform.pathSeparator}iptv');
    if (!await iptvDir.exists()) {
      await iptvDir.create(recursive: true);
    }
    return File('${iptvDir.path}${Platform.pathSeparator}playlists.json');
  }

  Future<(List<IptvPlaylistRecord>, Set<String>)> load() async {
    if (memoryOnly) return (const <IptvPlaylistRecord>[], const <String>{});
    try {
      final file = await _stateFile();
      if (!await file.exists()) {
        return (const <IptvPlaylistRecord>[], const <String>{});
      }
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        return (const <IptvPlaylistRecord>[], const <String>{});
      }
      final rawPlaylists = decoded['playlists'] as List? ?? const [];
      final rawFavs = decoded['favorites'] as List? ?? const [];
      return (
        [
          for (final item in rawPlaylists)
            if (item is Map<String, dynamic>) IptvPlaylistRecord.fromJson(item),
        ],
        {for (final f in rawFavs) f.toString()},
      );
    } catch (_) {
      return (const <IptvPlaylistRecord>[], const <String>{});
    }
  }

  Future<void> save(
    List<IptvPlaylistRecord> playlists,
    Set<String> favorites,
  ) async {
    if (memoryOnly) return;
    try {
      final file = await _stateFile();
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'playlists': [for (final p in playlists) p.toJson()],
          'favorites': favorites.toList(),
        }),
        flush: true,
      );
      await tmp.rename(file.path);
    } catch (_) {}
  }
}

final iptvStoreProvider = Provider<IptvStore>((ref) => const IptvStore());
final iptvHttpFetcherProvider = Provider<IptvHttpFetcher>(
  (ref) => defaultIptvHttpFetch,
);

final iptvStateProvider = NotifierProvider<IptvController, IptvState>(
  IptvController.new,
);

class IptvController extends Notifier<IptvState> {
  @override
  IptvState build() {
    unawaited(_hydrate());
    return const IptvState();
  }

  Future<void> _hydrate() async {
    final (playlists, favorites) = await ref.read(iptvStoreProvider).load();
    if (playlists.isNotEmpty || favorites.isNotEmpty) {
      state = state.copyWith(
        playlists: playlists,
        favoriteChannelIds: favorites,
      );
    }
  }

  Future<IptvPlaylistRecord> importM3uText({
    required String name,
    required String content,
    String? sourceUrl,
    String? epgUrl,
    bool autoFetchEpg = true,
  }) async {
    final trimmedName = name.trim().isEmpty ? 'My IPTV' : name.trim();
    // Re-importing / re-syncing the same source URL replaces the playlist in
    // place (stable id keeps favorites) instead of duplicating every channel.
    final cleanSource = sourceUrl?.trim();
    final existingIdx = (cleanSource == null || cleanSource.isEmpty)
        ? -1
        : state.playlists.indexWhere((p) => p.sourceUrl == cleanSource);
    final id = existingIdx >= 0
        ? state.playlists[existingIdx].id
        : 'pl_${DateTime.now().microsecondsSinceEpoch}';
    final parsed = content.length >= 4096
        ? await Isolate.run(() => parseIptvM3u(content, playlistId: id))
        : parseIptvM3u(content, playlistId: id);
    if (parsed.channels.isEmpty) {
      throw const FormatException(
        'No valid HTTP(S) channels found in M3U playlist.',
      );
    }
    final resolvedEpg = (epgUrl != null && isValidIptvHttpUrl(epgUrl))
        ? epgUrl.trim()
        : parsed.discoveredEpgUrl;
    final record = IptvPlaylistRecord(
      id: id,
      name: trimmedName,
      channels: parsed.channels,
      sourceUrl: cleanSource,
      epgUrl: resolvedEpg,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    final updated = existingIdx >= 0
        ? [
            for (var i = 0; i < state.playlists.length; i++)
              i == existingIdx ? record : state.playlists[i],
          ]
        : [...state.playlists, record];
    state = state.copyWith(playlists: updated);
    await ref
        .read(iptvStoreProvider)
        .save(updated, state.favoriteChannelIds);
    if (autoFetchEpg &&
        resolvedEpg != null &&
        isValidIptvHttpUrl(resolvedEpg)) {
      unawaited(
        refreshEpg(explicitEpgUrl: resolvedEpg).catchError((_) => 0),
      );
    }
    return record;
  }

  Future<IptvPlaylistRecord> importM3uUrl({
    required String name,
    required String url,
    String? epgUrl,
  }) async {
    final fetcher = ref.read(iptvHttpFetcherProvider);
    final body = await fetcher(url.trim());
    return importM3uText(
      name: name,
      content: body,
      sourceUrl: url.trim(),
      epgUrl: epgUrl,
    );
  }

  Future<void> deletePlaylist(String playlistId) async {
    final updated = state.playlists
        .where((p) => p.id != playlistId)
        .toList(growable: false);
    final remainingIds = {
      for (final p in updated)
        for (final c in p.channels) c.id,
    };
    final updatedFavs = state.favoriteChannelIds
        .where(remainingIds.contains)
        .toSet();
    state = state.copyWith(
      playlists: updated,
      favoriteChannelIds: updatedFavs,
    );
    await ref.read(iptvStoreProvider).save(updated, updatedFavs);
  }

  Future<void> toggleFavorite(String channelId) async {
    final next = {...state.favoriteChannelIds};
    if (!next.add(channelId)) {
      next.remove(channelId);
    }
    state = state.copyWith(favoriteChannelIds: next);
    await ref.read(iptvStoreProvider).save(state.playlists, next);
  }

  /// Toggles favorite status across all lines belonging to a grouped channel.
  Future<void> toggleFavoriteGroup(IptvGroupedChannel grouped) async {
    final next = {...state.favoriteChannelIds};
    final anyFav = grouped.lines.any((l) => next.contains(l.id));
    if (anyFav) {
      for (final line in grouped.lines) {
        next.remove(line.id);
      }
    } else {
      next.add(grouped.primary.id);
    }
    state = state.copyWith(favoriteChannelIds: next);
    await ref.read(iptvStoreProvider).save(state.playlists, next);
  }

  /// Refreshes a single URL-backed playlist in place.
  Future<IptvPlaylistRecord?> refreshPlaylist(String playlistId) async {
    final record = state.playlists
        .where((p) => p.id == playlistId)
        .firstOrNull;
    if (record == null ||
        record.sourceUrl == null ||
        !isValidIptvHttpUrl(record.sourceUrl!)) {
      return null;
    }
    return importM3uUrl(
      name: record.name,
      url: record.sourceUrl!,
      epgUrl: record.epgUrl,
    );
  }

  void loadEpgXml(String xml) {
    final parsed = parseXmltvEpg(xml);
    state = state.copyWith(epg: parsed);
  }

  Future<int> refreshEpg({String? explicitEpgUrl}) async {
    final urls = <String>{
      if (explicitEpgUrl != null && isValidIptvHttpUrl(explicitEpgUrl))
        explicitEpgUrl.trim(),
      for (final p in state.playlists)
        if (p.epgUrl != null && isValidIptvHttpUrl(p.epgUrl!)) p.epgUrl!,
    };
    if (urls.isEmpty) return 0;
    state = state.copyWith(isRefreshingEpg: true, epgError: '');
    final failures = <String>[];
    try {
      final fetcher = ref.read(iptvHttpFetcherProvider);
      final mergedPrograms = <String, List<IptvEpgProgram>>{};
      final mergedNames = <String, String>{};
      for (final url in urls) {
        // A slow/dead EPG URL must never throw out of the page or block others.
        try {
          final xml = await fetcher(url).timeout(const Duration(seconds: 45));
          final parsed = xml.length >= 4096
              ? await Isolate.run(() => parseXmltvEpg(xml))
              : parseXmltvEpg(xml);
          parsed.programsByChannel.forEach((k, v) {
            mergedPrograms.putIfAbsent(k, () => <IptvEpgProgram>[]).addAll(v);
          });
          mergedNames.addAll(parsed.displayNameToChannelId);
        } catch (e) {
          failures.add('${Uri.tryParse(url)?.host ?? url}: $e');
        }
      }
      for (final list in mergedPrograms.values) {
        list.sort((a, b) => a.start.compareTo(b.start));
      }
      if (mergedPrograms.isNotEmpty) {
        state = state.copyWith(
          epg: IptvEpgSchedule(
            programsByChannel: mergedPrograms,
            displayNameToChannelId: mergedNames,
          ),
        );
      }
      return mergedPrograms.length;
    } finally {
      state = state.copyWith(
        isRefreshingEpg: false,
        epgError: failures.isEmpty ? '' : failures.join('\n'),
      );
    }
  }
}
