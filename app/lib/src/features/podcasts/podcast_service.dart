// Pure-Dart RSS 2.0 / Atom / MediaRSS & OPML 2.0 engine + bounded SSRF-guarded
// fetcher and atomic JSON persistence for Official Modular Plugin:
// Video Podcasts & RSS/OPML Feeds (`dev.fira.plugin.official-podcasts`).
//
// Compliance: Default OFF, App Store SAFE, ZERO bundled copyrighted feeds.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'podcast_models.dart';

export 'podcast_models.dart';

/// Hard response size cap for RSS/Atom/OPML payloads (10 MiB).
const int kPodcastMaxFeedBytes = 10 * 1024 * 1024;

/// Injectable HTTP fetcher signature for clean offline unit/widget testing.
typedef PodcastHttpFetcher =
    Future<String> Function(String url, {bool allowLan});

/// Validates a podcast feed or enclosure URL against SSRF rules.
///
/// - Only `http://` and `https://` are allowed (no embedded userinfo).
/// - Cloud metadata (`169.254.0.0/16`, `fd00:ec2::254`, `fe80::/10`,
///   `metadata.google.internal`) and unspecified (`0.0.0.0`, `::`) are ALWAYS blocked.
/// - Loopback & RFC1918 LAN addresses are blocked unless [allowLan] is `true`.
Uri validatePodcastUri(String rawUrl, {bool allowLan = false}) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    throw FormatException('Only http/https feed URLs are allowed: $rawUrl');
  }
  if (uri.userInfo.isNotEmpty) {
    throw const FormatException('Embedded URL credentials are forbidden.');
  }
  var host = uri.host.trim().toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  final zoneIdx = host.indexOf('%');
  if (zoneIdx >= 0) {
    host = host.substring(0, zoneIdx);
  }
  if (_isAlwaysBlockedPodcastHost(host)) {
    throw FormatException('Blocked unsafe metadata/unspecified host: $host');
  }
  if (!allowLan && _isPrivateOrLoopbackPodcastHost(host)) {
    throw FormatException(
      'Host "$host" is a private/loopback address; enable "Allow LAN Feed" to subscribe.',
    );
  }
  return uri;
}

List<int>? _unwrapIpv4MappedBytes(List<int> b) {
  if (b.length != 16) return null;
  for (var i = 0; i < 10; i++) {
    if (b[i] != 0) return null;
  }
  if (b[10] != 0xff || b[11] != 0xff) return null;
  return b.sublist(12, 16);
}

bool _isAlwaysBlockedPodcastIpv4(List<int> b) =>
    b[0] == 0 || (b[0] == 169 && b[1] == 254) || b[0] >= 224;

bool _isPrivateOrLoopbackPodcastIpv4(List<int> b) =>
    b[0] == 127 ||
    b[0] == 10 ||
    (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
    (b[0] == 192 && b[1] == 168) ||
    (b[0] == 100 && b[1] >= 64 && b[1] <= 127);

bool _isAlwaysBlockedPodcastHost(String host) {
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
  if (ip == null) return false;
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4 && b.length == 4) {
    return _isAlwaysBlockedPodcastIpv4(b);
  } else if (ip.type == InternetAddressType.IPv6 && b.length == 16) {
    final mappedV4 = _unwrapIpv4MappedBytes(b);
    if (mappedV4 != null) return _isAlwaysBlockedPodcastIpv4(mappedV4);
    final unspec = b.every((x) => x == 0);
    final linkLocal = b[0] == 0xfe && (b[1] & 0xc0) == 0x80;
    final multicast = b[0] == 0xff;
    final awsImds =
        b[0] == 0xfd && b[1] == 0x00 && b[2] == 0x0e && b[3] == 0xc2;
    if (unspec || linkLocal || multicast || awsImds) return true;
  }
  return false;
}

bool _isPrivateOrLoopbackPodcastHost(String host) {
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local')) {
    return true;
  }
  final ip = InternetAddress.tryParse(host);
  if (ip == null) return false;
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4 && b.length == 4) {
    return _isPrivateOrLoopbackPodcastIpv4(b);
  } else if (ip.type == InternetAddressType.IPv6 && b.length == 16) {
    final mappedV4 = _unwrapIpv4MappedBytes(b);
    if (mappedV4 != null) return _isPrivateOrLoopbackPodcastIpv4(mappedV4);
    final isLoopback =
        b.sublist(0, 15).every((x) => x == 0) && b[15] == 1;
    final isUla = (b[0] & 0xfe) == 0xfc;
    if (isLoopback || isUla) return true;
  }
  return false;
}

/// Bounded, SSRF-guarded HTTP(S) text fetcher with per-hop redirect validation.
Future<String> defaultPodcastHttpFetch(
  String url, {
  bool allowLan = false,
}) async {
  var currentUri = validatePodcastUri(url, allowLan: allowLan);
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
  try {
    HttpClientResponse? resp;
    for (var hop = 0; hop <= 5; hop++) {
      final req = await client.getUrl(currentUri);
      req.followRedirects = false;
      req.headers.set('User-Agent', 'FiraPlayer/0.5.0 (Podcast RSS Reader)');
      req.headers.set(
        'Accept',
        'application/rss+xml, application/atom+xml, application/xml, text/xml;q=0.9, */*;q=0.5',
      );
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
        currentUri = validatePodcastUri(
          currentUri.resolve(loc).toString(),
          allowLan: allowLan,
        );
        continue;
      }
      resp = candidate;
      break;
    }
    if (resp == null) {
      throw HttpException('Failed to fetch feed', uri: currentUri);
    }
    if (resp.statusCode >= 400) {
      throw HttpException('HTTP ${resp.statusCode}', uri: currentUri);
    }
    final bytes = <int>[];
    await for (final chunk in resp.timeout(const Duration(seconds: 25))) {
      bytes.addAll(chunk);
      if (bytes.length > kPodcastMaxFeedBytes) {
        throw const FormatException('Feed payload exceeds 10 MiB limit.');
      }
    }
    return utf8.decode(bytes, allowMalformed: true);
  } finally {
    client.close(force: true);
  }
}

final RegExp _xmlAttrPattern = RegExp(
  r'''([a-zA-Z0-9_:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
);

Map<String, String> _parseXmlAttrs(String raw) {
  final out = <String, String>{};
  for (final m in _xmlAttrPattern.allMatches(raw)) {
    out[m.group(1)!.toLowerCase()] = _unescapeXml(m.group(2) ?? m.group(3) ?? '');
  }
  return out;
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
      .replaceAll('&#39;', "'")
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

String _escapeXmlAttr(String raw) => raw
    .replaceAll('&', '&amp;')
    .replaceAll('"', '&quot;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');

String _firstTagText(String xml, List<String> tagNames) {
  for (final tag in tagNames) {
    final re = RegExp(
      '<$tag\\b[^>]*>([\\s\\S]*?)</$tag>',
      caseSensitive: false,
    );
    final match = re.firstMatch(xml);
    if (match != null) {
      final text = _unescapeXml(match.group(1) ?? '');
      if (text.isNotEmpty) return text;
    }
  }
  return '';
}

/// Parses `HH:MM:SS`, `MM:SS`, or raw seconds strings into integer seconds.
int parsePodcastDurationSec(String raw) {
  final cleaned = raw.trim();
  if (cleaned.isEmpty) return 0;
  final direct = int.tryParse(cleaned);
  if (direct != null && direct >= 0) return direct;
  final parts = cleaned.split(':').map((p) => int.tryParse(p.trim())).toList();
  if (parts.any((p) => p == null || p < 0)) return 0;
  if (parts.length == 2) return parts[0]! * 60 + parts[1]!;
  if (parts.length == 3) {
    return parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
  }
  return 0;
}

int _parsePodcastTimestampMs(String raw) {
  final cleaned = raw.trim();
  if (cleaned.isEmpty) return 0;
  final iso = DateTime.tryParse(cleaned);
  if (iso != null) return iso.toUtc().millisecondsSinceEpoch;
  try {
    return HttpDate.parse(cleaned).toUtc().millisecondsSinceEpoch;
  } catch (_) {
    return 0;
  }
}

/// Clean-room pure-Dart parser supporting RSS 2.0, Atom 1.0, and MediaRSS feeds.
PodcastFeed parsePodcastFeedXml(
  String xml, {
  required String feedUrl,
  String? feedId,
  bool allowLan = false,
}) {
  final normalized = xml.startsWith('\uFEFF') ? xml.substring(1) : xml;
  final isAtom =
      RegExp(r'<feed\b', caseSensitive: false).hasMatch(normalized) &&
      !RegExp(r'<channel\b', caseSensitive: false).hasMatch(normalized);

  final resolvedId =
      feedId ?? 'pod_${feedUrl.hashCode.toUnsigned(32).toRadixString(16)}';

  if (isAtom) {
    return _parseAtomFeed(
      normalized,
      feedId: resolvedId,
      feedUrl: feedUrl,
      allowLan: allowLan,
    );
  }
  return _parseRssFeed(
    normalized,
    feedId: resolvedId,
    feedUrl: feedUrl,
    allowLan: allowLan,
  );
}

PodcastFeed _parseRssFeed(
  String xml, {
  required String feedId,
  required String feedUrl,
  required bool allowLan,
}) {
  final firstItemIdx = xml.toLowerCase().indexOf('<item');
  final headerXml = firstItemIdx > 0 ? xml.substring(0, firstItemIdx) : xml;

  final title = _firstTagText(headerXml, const ['title']);
  final desc = _firstTagText(headerXml, const [
    'description',
    'itunes:summary',
    'itunes:subtitle',
  ]);
  final siteUrl = _firstTagText(headerXml, const ['link']);
  final author = _firstTagText(headerXml, const [
    'itunes:author',
    'managingEditor',
    'author',
  ]);

  var artwork = '';
  final itunesImg = RegExp(
    r'''<itunes:image\b([^>]*)>''',
    caseSensitive: false,
  ).firstMatch(headerXml);
  if (itunesImg != null) {
    artwork = _parseXmlAttrs(itunesImg.group(1)!)['href'] ?? '';
  }
  if (artwork.isEmpty) {
    final imgBlock = RegExp(
      r'<image\b[^>]*>([\s\S]*?)</image>',
      caseSensitive: false,
    ).firstMatch(headerXml);
    if (imgBlock != null) {
      artwork = _firstTagText(imgBlock.group(1)!, const ['url']);
    }
  }

  final itemRe = RegExp(
    r'<item\b[^>]*>([\s\S]*?)</item>',
    caseSensitive: false,
  );
  final encRe = RegExp(
    r'''<(?:enclosure|media:content)\b([^>]*)>''',
    caseSensitive: false,
  );
  final thumbRe = RegExp(
    r'''<(?:itunes:image|media:thumbnail)\b([^>]*)>''',
    caseSensitive: false,
  );

  final episodes = <PodcastEpisode>[];
  var seq = 0;
  for (final m in itemRe.allMatches(xml)) {
    final body = m.group(1) ?? '';
    String mediaUrl = '';
    String mimeType = '';
    for (final em in encRe.allMatches(body)) {
      final attrs = _parseXmlAttrs(em.group(1)!);
      final candidate = (attrs['url'] ?? '').trim();
      final type = (attrs['type'] ?? '').trim();
      if (candidate.isEmpty) continue;
      try {
        validatePodcastUri(candidate, allowLan: allowLan);
      } catch (_) {
        continue;
      }
      if (mediaUrl.isEmpty || type.toLowerCase().startsWith('video/')) {
        mediaUrl = candidate;
        mimeType = type;
        if (type.toLowerCase().startsWith('video/')) break;
      }
    }
    if (mediaUrl.isEmpty) continue;

    final epTitle = _firstTagText(body, const ['title']);
    final epDesc = _firstTagText(body, const [
      'description',
      'itunes:summary',
      'content:encoded',
    ]);
    final guid = _firstTagText(body, const ['guid']);
    final pubDate = _firstTagText(body, const ['pubDate', 'dc:date']);
    final durStr = _firstTagText(body, const ['itunes:duration']);
    var epArt = '';
    final tm = thumbRe.firstMatch(body);
    if (tm != null) {
      final tAttrs = _parseXmlAttrs(tm.group(1)!);
      epArt = tAttrs['href'] ?? tAttrs['url'] ?? '';
    }
    episodes.add(
      PodcastEpisode(
        id: guid.isNotEmpty ? '$feedId:$guid' : '$feedId:${seq++}:$mediaUrl',
        feedId: feedId,
        title: epTitle.isNotEmpty ? epTitle : 'Episode ${episodes.length + 1}',
        mediaUrl: mediaUrl,
        description: epDesc,
        mimeType: mimeType,
        durationSec: parsePodcastDurationSec(durStr),
        publishedAtMs: _parsePodcastTimestampMs(pubDate),
        artworkUrl: epArt.isNotEmpty ? epArt : artwork,
      ),
    );
  }

  return PodcastFeed(
    id: feedId,
    title: title.isNotEmpty ? title : (Uri.tryParse(feedUrl)?.host ?? 'Feed'),
    feedUrl: feedUrl,
    description: desc,
    siteUrl: siteUrl,
    artworkUrl: artwork,
    author: author,
    allowLan: allowLan,
    episodes: episodes,
    updatedAtMs: DateTime.now().millisecondsSinceEpoch,
  );
}

PodcastFeed _parseAtomFeed(
  String xml, {
  required String feedId,
  required String feedUrl,
  required bool allowLan,
}) {
  final firstEntryIdx = xml.toLowerCase().indexOf('<entry');
  final headerXml = firstEntryIdx > 0 ? xml.substring(0, firstEntryIdx) : xml;

  final title = _firstTagText(headerXml, const ['title']);
  final desc = _firstTagText(headerXml, const ['subtitle']);
  final author = _firstTagText(headerXml, const ['name']);
  final artwork = _firstTagText(headerXml, const ['logo', 'icon']);

  final entryRe = RegExp(
    r'<entry\b[^>]*>([\s\S]*?)</entry>',
    caseSensitive: false,
  );
  final linkRe = RegExp(
    r'''<(?:link|media:content)\b([^>]*)>''',
    caseSensitive: false,
  );
  final thumbRe = RegExp(
    r'''<media:thumbnail\b([^>]*)>''',
    caseSensitive: false,
  );

  final episodes = <PodcastEpisode>[];
  var seq = 0;
  for (final m in entryRe.allMatches(xml)) {
    final body = m.group(1) ?? '';
    String mediaUrl = '';
    String mimeType = '';
    for (final lm in linkRe.allMatches(body)) {
      final attrs = _parseXmlAttrs(lm.group(1)!);
      final rel = (attrs['rel'] ?? '').toLowerCase();
      final candidate = (attrs['url'] ?? attrs['href'] ?? '').trim();
      final type = (attrs['type'] ?? '').trim();
      final isMediaTag = lm.group(0)!.toLowerCase().startsWith('<media:content');
      if (!isMediaTag && rel != 'enclosure') continue;
      if (candidate.isEmpty) continue;
      try {
        validatePodcastUri(candidate, allowLan: allowLan);
      } catch (_) {
        continue;
      }
      if (mediaUrl.isEmpty || type.toLowerCase().startsWith('video/')) {
        mediaUrl = candidate;
        mimeType = type;
        if (type.toLowerCase().startsWith('video/')) break;
      }
    }
    if (mediaUrl.isEmpty) continue;

    final epTitle = _firstTagText(body, const ['title']);
    final epDesc = _firstTagText(body, const [
      'summary',
      'content',
      'media:description',
    ]);
    final entryId = _firstTagText(body, const ['id']);
    final pub = _firstTagText(body, const ['published', 'updated']);
    var epArt = '';
    final tm = thumbRe.firstMatch(body);
    if (tm != null) {
      epArt = _parseXmlAttrs(tm.group(1)!)['url'] ?? '';
    }
    episodes.add(
      PodcastEpisode(
        id: entryId.isNotEmpty
            ? '$feedId:$entryId'
            : '$feedId:${seq++}:$mediaUrl',
        feedId: feedId,
        title: epTitle.isNotEmpty ? epTitle : 'Episode ${episodes.length + 1}',
        mediaUrl: mediaUrl,
        description: epDesc,
        mimeType: mimeType,
        publishedAtMs: _parsePodcastTimestampMs(pub),
        artworkUrl: epArt.isNotEmpty ? epArt : artwork,
      ),
    );
  }

  return PodcastFeed(
    id: feedId,
    title: title.isNotEmpty ? title : (Uri.tryParse(feedUrl)?.host ?? 'Feed'),
    feedUrl: feedUrl,
    description: desc,
    artworkUrl: artwork,
    author: author,
    allowLan: allowLan,
    episodes: episodes,
    updatedAtMs: DateTime.now().millisecondsSinceEpoch,
  );
}

/// Parses OPML 2.0 subscription files (`<outline xmlUrl="..." .../>`).
List<OpmlSubscriptionEntry> parseOpmlFeeds(
  String opmlXml, {
  bool allowLan = false,
}) {
  final outlineRe = RegExp(
    r'''<outline\b([^>]*)>''',
    caseSensitive: false,
  );
  final seen = <String>{};
  final out = <OpmlSubscriptionEntry>[];
  for (final m in outlineRe.allMatches(opmlXml)) {
    final attrs = _parseXmlAttrs(m.group(1)!);
    final xmlUrl = (attrs['xmlurl'] ?? '').trim();
    if (xmlUrl.isEmpty || !seen.add(xmlUrl)) continue;
    try {
      validatePodcastUri(xmlUrl, allowLan: allowLan);
    } catch (_) {
      continue;
    }
    final title = (attrs['title'] ?? attrs['text'] ?? '').trim();
    final htmlUrl = (attrs['htmlurl'] ?? '').trim();
    out.add(
      OpmlSubscriptionEntry(
        title: title.isNotEmpty ? title : (Uri.tryParse(xmlUrl)?.host ?? xmlUrl),
        feedUrl: xmlUrl,
        siteUrl: htmlUrl,
      ),
    );
  }
  return out;
}

/// Exports subscribed feeds as a standards-compliant OPML 2.0 XML document.
String exportOpmlFeeds(List<PodcastFeed> feeds) {
  final buf = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<opml version="2.0">')
    ..writeln('  <head><title>Fira Player Podcast &amp; Video RSS Subscriptions</title></head>')
    ..writeln('  <body>');
  for (final f in feeds) {
    final title = _escapeXmlAttr(f.title);
    final xmlUrl = _escapeXmlAttr(f.feedUrl);
    final htmlAttr = f.siteUrl.isNotEmpty
        ? ' htmlUrl="${_escapeXmlAttr(f.siteUrl)}"'
        : '';
    buf.writeln(
      '    <outline type="rss" text="$title" title="$title" xmlUrl="$xmlUrl"$htmlAttr />',
    );
  }
  buf
    ..writeln('  </body>')
    ..writeln('</opml>');
  return buf.toString();
}

/// Atomic local JSON store under `<appSupportDir>/fira_podcasts/state.json`.
class PodcastLocalStore {
  const PodcastLocalStore({this.overrideDir, this.memoryOnly = false});

  final Directory? overrideDir;
  final bool memoryOnly;

  Future<File?> _stateFile() async {
    if (memoryOnly) return null;
    try {
      final root = overrideDir ?? await getApplicationSupportDirectory();
      final dir = Directory('${root.path}${Platform.pathSeparator}fira_podcasts');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return File('${dir.path}${Platform.pathSeparator}state.json');
    } catch (_) {
      return null;
    }
  }

  Future<(List<PodcastFeed>, Map<String, PodcastEpisodeProgress>)> load() async {
    try {
      final f = await _stateFile();
      if (f == null || !f.existsSync()) return (const <PodcastFeed>[], const <String, PodcastEpisodeProgress>{});
      final decoded = jsonDecode(f.readAsStringSync());
      if (decoded is! Map<String, dynamic>) {
        return (const <PodcastFeed>[], const <String, PodcastEpisodeProgress>{});
      }
      final feeds = [
        for (final raw in (decoded['feeds'] as List? ?? const []))
          if (raw is Map<String, dynamic>) PodcastFeed.fromJson(raw),
      ];
      final progMap = <String, PodcastEpisodeProgress>{};
      final rawProg = decoded['progress'];
      if (rawProg is Map) {
        for (final entry in rawProg.entries) {
          if (entry.value is Map) {
            final p = PodcastEpisodeProgress.fromJson(
              Map<String, dynamic>.from(entry.value as Map),
            );
            progMap[entry.key.toString()] = p;
          }
        }
      }
      return (feeds, progMap);
    } catch (_) {
      return (const <PodcastFeed>[], const <String, PodcastEpisodeProgress>{});
    }
  }

  Future<void> save(
    List<PodcastFeed> feeds,
    Map<String, PodcastEpisodeProgress> progress,
  ) async {
    try {
      final f = await _stateFile();
      if (f == null) return;
      final tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(
        jsonEncode({
          'feeds': [for (final feed in feeds) feed.toJson()],
          'progress': {
            for (final e in progress.entries) e.key: e.value.toJson(),
          },
        }),
        flush: true,
      );
      tmp.renameSync(f.path);
    } catch (_) {}
  }
}

final podcastStoreProvider = Provider<PodcastLocalStore>(
  (_) => const PodcastLocalStore(),
);

final podcastHttpFetcherProvider = Provider<PodcastHttpFetcher>(
  (_) => defaultPodcastHttpFetch,
);

final podcastStateProvider =
    NotifierProvider<PodcastController, PodcastHubState>(
      PodcastController.new,
    );

class PodcastController extends Notifier<PodcastHubState> {
  Future<void>? _hydrateFuture;

  @override
  PodcastHubState build() {
    _hydrateFuture = _hydrate();
    return const PodcastHubState();
  }

  Future<void> _hydrate() async {
    final (feeds, progress) = await ref.read(podcastStoreProvider).load();
    if (!ref.mounted) return;
    state = state.copyWith(
      feeds: feeds,
      progressByEpisodeId: progress,
      hydrated: true,
    );
  }

  Future<void> _ensureHydrated() async {
    try {
      await _hydrateFuture;
    } catch (_) {}
  }

  Future<PodcastFeed> subscribeUrl(
    String rawUrl, {
    bool allowLan = false,
  }) async {
    await _ensureHydrated();
    final validated = validatePodcastUri(rawUrl, allowLan: allowLan);
    final urlStr = validated.toString();
    final fetcher = ref.read(podcastHttpFetcherProvider);
    final xml = await fetcher(urlStr, allowLan: allowLan);
    final existing = state.feeds.where((f) => f.feedUrl == urlStr).firstOrNull;
    final parsed = parsePodcastFeedXml(
      xml,
      feedUrl: urlStr,
      feedId: existing?.id,
      allowLan: allowLan,
    );
    if (!ref.mounted) return parsed;
    final updated = existing != null
        ? [for (final f in state.feeds) f.id == existing.id ? parsed : f]
        : [parsed, ...state.feeds];
    state = state.copyWith(feeds: updated, lastError: '');
    await ref
        .read(podcastStoreProvider)
        .save(updated, state.progressByEpisodeId);
    return parsed;
  }

  Future<PodcastFeed?> refreshFeed(String feedId) async {
    await _ensureHydrated();
    final target = state.feeds.where((f) => f.id == feedId).firstOrNull;
    if (target == null) return null;
    state = state.copyWith(
      refreshingFeedIds: {...state.refreshingFeedIds, feedId},
      lastError: '',
    );
    try {
      final updated = await subscribeUrl(
        target.feedUrl,
        allowLan: target.allowLan,
      );
      return updated;
    } catch (e) {
      if (ref.mounted) {
        state = state.copyWith(lastError: '${target.title}: $e');
      }
      rethrow;
    } finally {
      if (ref.mounted) {
        final next = {...state.refreshingFeedIds}..remove(feedId);
        state = state.copyWith(refreshingFeedIds: next);
      }
    }
  }

  Future<int> refreshAllFeeds() async {
    await _ensureHydrated();
    var ok = 0;
    for (final feed in List<PodcastFeed>.from(state.feeds)) {
      try {
        await refreshFeed(feed.id);
        ok++;
      } catch (_) {}
    }
    return ok;
  }

  Future<int> importOpml(String opmlXml, {bool allowLan = false}) async {
    await _ensureHydrated();
    final entries = parseOpmlFeeds(opmlXml, allowLan: allowLan);
    if (entries.isEmpty) {
      throw const FormatException('No valid RSS/Atom feed URLs found in OPML.');
    }
    var added = 0;
    for (final entry in entries.take(64)) {
      try {
        await subscribeUrl(entry.feedUrl, allowLan: allowLan);
        added++;
      } catch (_) {}
    }
    if (added == 0) {
      throw const FormatException(
        'Failed to fetch any feeds listed in the OPML file.',
      );
    }
    return added;
  }

  String exportOpml() => exportOpmlFeeds(state.feeds);

  Future<void> deleteFeed(String feedId) async {
    await _ensureHydrated();
    final updated = state.feeds.where((f) => f.id != feedId).toList(growable: false);
    final validEpIds = {
      for (final f in updated)
        for (final e in f.episodes) e.id,
    };
    final updatedProg = {
      for (final entry in state.progressByEpisodeId.entries)
        if (validEpIds.contains(entry.key)) entry.key: entry.value,
    };
    state = state.copyWith(feeds: updated, progressByEpisodeId: updatedProg);
    await ref.read(podcastStoreProvider).save(updated, updatedProg);
  }

  Future<void> saveEpisodeProgress(
    String episodeId, {
    required int positionMs,
    required int durationMs,
    bool? completed,
  }) async {
    await _ensureHydrated();
    final isDone =
        completed ?? (durationMs > 0 && positionMs >= (durationMs * 0.92).round());
    final next = Map<String, PodcastEpisodeProgress>.from(
      state.progressByEpisodeId,
    );
    next[episodeId] = PodcastEpisodeProgress(
      episodeId: episodeId,
      positionMs: positionMs,
      durationMs: durationMs,
      completed: isDone,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    state = state.copyWith(progressByEpisodeId: next);
    await ref.read(podcastStoreProvider).save(state.feeds, next);
  }
}
