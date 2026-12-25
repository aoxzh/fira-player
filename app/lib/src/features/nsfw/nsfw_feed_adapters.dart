// Declarative Custom JSON & Direct Feed adapters for Peach-Mitao NSFW Online Hub.
//
// - `CustomJsonFeedAdapter` (`custom_json`): URL templates (`{page}`, `{category}`,
//   `{query}`, `{id}`, `{code}`) + dot-path / JSONPath `fieldMap`.
// - `DirectFeedAdapter` (`direct_feed`): JSON playlist / M3U / RSS media enclosures.

import 'dart:convert';

import 'package:json_path/json_path.dart';

import 'nsfw_adapter_helpers.dart';
import 'nsfw_http_client.dart';
import 'nsfw_online_models.dart';
import 'nsfw_source_adapters.dart';

// ============================================================================
// 3. Declarative Custom JSON Feed Adapter (`custom_json`)
// ============================================================================

class CustomJsonFeedAdapter extends NsfwSourceAdapter {
  const CustomJsonFeedAdapter(this.client);

  final NsfwHttpClient client;

  String _renderTemplate(
    String template,
    Map<String, String> vars, {
    required String baseUrl,
  }) {
    var out = template.trim();
    for (final e in vars.entries) {
      out = out.replaceAll('{${e.key}}', e.value);
    }
    return nsfwResolveUrl(baseUrl, out) ?? out;
  }

  dynamic _readField(dynamic root, String? path, [String? fallbackKey]) {
    final effectivePath = (path != null && path.trim().isNotEmpty)
        ? path.trim()
        : fallbackKey;
    if (effectivePath == null || effectivePath.isEmpty || root == null) {
      return null;
    }
    if (effectivePath.startsWith(r'$')) {
      try {
        final matches = JsonPath(effectivePath).read(root).toList();
        if (matches.isEmpty) return null;
        return matches.length == 1
            ? matches.first.value
            : matches.map((m) => m.value).toList(growable: false);
      } catch (_) {
        return null;
      }
    }
    dynamic current = root;
    for (final segment in effectivePath.split('.')) {
      if (current == null) return null;
      if (current is Map) {
        current = current[segment];
      } else if (current is List) {
        final idx = int.tryParse(segment);
        if (idx == null || idx < 0 || idx >= current.length) return null;
        current = current[idx];
      } else {
        return null;
      }
    }
    return current;
  }

  @override
  Future<List<NsfwCategory>> fetchCategories(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async {
    final tpl = config.categoriesUrl;
    if (tpl == null || tpl.trim().isEmpty) return const [];
    final url = _renderTemplate(tpl, const {}, baseUrl: config.baseUrl);
    final decoded = await client.getJson(
      url,
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    final raw = config.fieldMap['categories'] != null
        ? _readField(decoded, config.fieldMap['categories'])
        : (decoded is List ? decoded : _readField(decoded, 'categories'));
    if (raw is! List) return const [];
    final idPath = config.fieldMap['categoryId'] ?? 'id';
    final namePath = config.fieldMap['categoryName'] ?? 'name';
    return [
      for (final entry in raw)
        if (entry is Map)
          if (nsfwOptStr(_readField(entry, idPath)) != null &&
              nsfwOptStr(_readField(entry, namePath)) != null)
            NsfwCategory(
              id: nsfwOptStr(_readField(entry, idPath))!,
              name: nsfwOptStr(_readField(entry, namePath))!,
            ),
    ];
  }

  @override
  Future<NsfwPageResult> fetchBrowsePage(
    NsfwSourceConfig config, {
    String? categoryId,
    int page = 1,
    NsfwSourceSecret? secret,
  }) async {
    final tpl = config.listUrl?.trim().isNotEmpty == true
        ? config.listUrl!
        : config.baseUrl;
    final url = _renderTemplate(
      tpl,
      {
        'page': '$page',
        'category': Uri.encodeQueryComponent(categoryId?.trim() ?? ''),
      },
      baseUrl: config.baseUrl,
    );
    final decoded = await client.getJson(
      url,
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    return _parseMappedPage(config, decoded, page: page);
  }

  @override
  Future<NsfwPageResult> search(
    NsfwSourceConfig config, {
    required String query,
    int page = 1,
    NsfwSourceSecret? secret,
  }) async {
    final tpl = config.searchUrl?.trim().isNotEmpty == true
        ? config.searchUrl!
        : (config.listUrl?.trim().isNotEmpty == true
              ? config.listUrl!
              : config.baseUrl);
    final url = _renderTemplate(
      tpl,
      {
        'query': Uri.encodeQueryComponent(query.trim()),
        'code': Uri.encodeQueryComponent(
          NsfwReleaseCodeDetector.detect(query) ?? query.trim(),
        ),
        'page': '$page',
        'category': '',
      },
      baseUrl: config.baseUrl,
    );
    final decoded = await client.getJson(
      url,
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    return _parseMappedPage(config, decoded, page: page);
  }

  @override
  Future<NsfwVideoDetail> fetchDetail(
    NsfwSourceConfig config, {
    required String itemId,
    NsfwVideoSummary? summary,
    NsfwSourceSecret? secret,
  }) async {
    final fm = config.fieldMap;
    final authHeaders = <String, String>{
      ...nsfwBuildStreamHeaders(config),
      ...?secret?.buildCredentialHeaders(),
    };

    if (config.detailUrl == null || config.detailUrl!.trim().isEmpty) {
      final fallbackSummary =
          summary ??
          NsfwVideoSummary(sourceId: config.id, itemId: itemId, title: itemId);
      final direct = fallbackSummary.streamUrl;
      return NsfwVideoDetail(
        summary: fallbackSummary,
        streams: direct != null && direct.isNotEmpty
            ? [
                NsfwStreamOption(
                  label: fallbackSummary.qualityBadge ?? 'Direct',
                  url: direct,
                  format: nsfwInferFormat(direct, ''),
                  height: nsfwInferHeight(direct),
                  headers: authHeaders,
                ),
              ]
            : const [],
        actors: fallbackSummary.actors,
        tags: fallbackSummary.tags,
        studio: fallbackSummary.studio,
        series: fallbackSummary.series,
        releaseDate: fallbackSummary.releaseDate,
        durationSec: fallbackSummary.durationSec,
      );
    }

    final url = _renderTemplate(
      config.detailUrl!,
      {
        'id': Uri.encodeComponent(itemId),
        'code': Uri.encodeComponent(summary?.code ?? itemId),
      },
      baseUrl: config.baseUrl,
    );
    final decoded = await client.getJson(
      url,
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    final root = fm['detailRoot'] != null
        ? _readField(decoded, fm['detailRoot'])
        : decoded;
    final parsedSummary = root is Map
        ? _mapItem(config, root, fallback: summary)
        : (summary ??
              NsfwVideoSummary(
                sourceId: config.id,
                itemId: itemId,
                title: itemId,
              ));

    final streams = <NsfwStreamOption>[];
    final rawStreams = _readField(root, fm['streams'], 'streams');
    if (rawStreams is List) {
      for (var i = 0; i < rawStreams.length; i++) {
        final s = rawStreams[i];
        if (s is String && s.trim().isNotEmpty) {
          final resolved = nsfwResolveUrl(config.baseUrl, s);
          if (resolved != null) {
            streams.add(
              NsfwStreamOption(
                label: 'Stream ${i + 1}',
                url: resolved,
                format: nsfwInferFormat(resolved, ''),
                height: nsfwInferHeight(resolved),
                headers: authHeaders,
              ),
            );
          }
        } else if (s is Map) {
          final sUrl = nsfwResolveUrl(
            config.baseUrl,
            nsfwOptStr(_readField(s, fm['streamItemUrl'], 'url')),
          );
          if (sUrl == null) continue;
          final label =
              nsfwOptStr(_readField(s, fm['streamLabel'], 'label')) ??
              'Stream ${i + 1}';
          streams.add(
            NsfwStreamOption(
              label: label,
              url: sUrl,
              format:
                  nsfwOptStr(_readField(s, fm['streamFormat'], 'format')) ??
                  nsfwInferFormat(sUrl, label),
              height:
                  nsfwParseInt(_readField(s, fm['streamHeight'], 'height')) ??
                  nsfwInferHeight('$label $sUrl'),
              headers: authHeaders,
            ),
          );
        }
      }
    }
    final singleStream = nsfwResolveUrl(
      config.baseUrl,
      nsfwOptStr(_readField(root, fm['streamUrl'], 'streamUrl')) ??
          parsedSummary.streamUrl,
    );
    if (streams.isEmpty && singleStream != null) {
      streams.add(
        NsfwStreamOption(
          label: parsedSummary.qualityBadge ?? 'Direct',
          url: singleStream,
          format: nsfwInferFormat(singleStream, ''),
          height: nsfwInferHeight(singleStream),
          headers: authHeaders,
        ),
      );
    }

    final previewUrl = nsfwResolveUrl(
      config.baseUrl,
      nsfwOptStr(_readField(root, fm['previewUrl'], 'previewUrl')),
    );
    final rawSamples = _readField(root, fm['sampleImages'], 'sampleImages');
    final samples = rawSamples is List
        ? rawSamples
              .map((e) => nsfwResolveUrl(config.baseUrl, nsfwOptStr(e)))
              .whereType<String>()
              .toList(growable: false)
        : const <String>[];

    return NsfwVideoDetail(
      summary: parsedSummary,
      streams: streams,
      previewStreams: previewUrl != null
          ? [
              NsfwStreamOption(
                label: 'Trailer',
                url: previewUrl,
                format: nsfwInferFormat(previewUrl, ''),
                headers: authHeaders,
                isPreview: true,
              ),
            ]
          : const [],
      sampleImages: samples,
      description: nsfwOptStr(
        _readField(root, fm['description'], 'description'),
      ),
      actors: parsedSummary.actors,
      tags: parsedSummary.tags,
      studio: parsedSummary.studio,
      series: parsedSummary.series,
      releaseDate: parsedSummary.releaseDate,
      durationSec: parsedSummary.durationSec,
    );
  }

  NsfwPageResult _parseMappedPage(
    NsfwSourceConfig config,
    dynamic decoded, {
    required int page,
  }) {
    final fm = config.fieldMap;
    final rawItems = fm['items'] != null
        ? _readField(decoded, fm['items'])
        : (decoded is List ? decoded : _readField(decoded, 'items'));
    if (rawItems is! List) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Custom JSON feed did not resolve to an items array.',
      );
    }
    final items = rawItems
        .whereType<Map>()
        .map((m) => _mapItem(config, m))
        .toList(growable: false);
    final rawHasMore = _readField(decoded, fm['hasMore'], 'hasMore');
    final hasMore = rawHasMore is bool ? rawHasMore : false;
    final total = nsfwParseInt(_readField(decoded, fm['total'], 'total'));
    return NsfwPageResult(
      items: items,
      page: page,
      hasMore: hasMore,
      total: total,
    );
  }

  NsfwVideoSummary _mapItem(
    NsfwSourceConfig config,
    Map raw, {
    NsfwVideoSummary? fallback,
  }) {
    final fm = config.fieldMap;
    final id =
        nsfwOptStr(_readField(raw, fm['id'], 'id')) ??
        fallback?.itemId ??
        '${raw.hashCode}';
    final title =
        nsfwOptStr(_readField(raw, fm['title'], 'title')) ??
        fallback?.title ??
        id;
    final code =
        nsfwOptStr(_readField(raw, fm['code'], 'code')) ??
        fallback?.code ??
        NsfwReleaseCodeDetector.detect(title);
    final cover =
        nsfwResolveUrl(
          config.baseUrl,
          nsfwOptStr(_readField(raw, fm['cover'], 'cover')),
        ) ??
        fallback?.coverUrl;
    final poster =
        nsfwResolveUrl(
          config.baseUrl,
          nsfwOptStr(_readField(raw, fm['poster'], 'poster')),
        ) ??
        fallback?.posterUrl ??
        cover;
    final actors = nsfwParseStringList(_readField(raw, fm['actors'], 'actors'));
    final tags = nsfwParseStringList(_readField(raw, fm['tags'], 'tags'));
    return NsfwVideoSummary(
      sourceId: config.id,
      itemId: id,
      title: title,
      code: code,
      coverUrl: cover ?? poster,
      posterUrl: poster ?? cover,
      durationSec:
          nsfwParseDurationSec(_readField(raw, fm['duration'], 'duration')) ??
          fallback?.durationSec,
      releaseDate:
          nsfwOptStr(_readField(raw, fm['releaseDate'], 'releaseDate')) ??
          fallback?.releaseDate,
      actors: actors.isNotEmpty ? actors : (fallback?.actors ?? const []),
      tags: tags.isNotEmpty ? tags : (fallback?.tags ?? const []),
      studio:
          nsfwOptStr(_readField(raw, fm['studio'], 'studio')) ??
          fallback?.studio,
      series:
          nsfwOptStr(_readField(raw, fm['series'], 'series')) ??
          fallback?.series,
      qualityBadge:
          nsfwOptStr(_readField(raw, fm['quality'], 'quality')) ??
          fallback?.qualityBadge,
      streamUrl:
          nsfwResolveUrl(
            config.baseUrl,
            nsfwOptStr(_readField(raw, fm['streamUrl'], 'streamUrl')),
          ) ??
          fallback?.streamUrl,
    );
  }
}

// ============================================================================
// 4. Direct Feed Adapter (`direct_feed`: JSON playlist / M3U / RSS media)
// ============================================================================

class DirectFeedAdapter extends NsfwSourceAdapter {
  const DirectFeedAdapter(this.client);

  final NsfwHttpClient client;
  static const int _pageSize = 24;

  Future<(List<NsfwVideoSummary>, List<NsfwCategory>)> _loadAll(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async {
    final resp = await client.get(
      config.baseUrl,
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    final body = resp.body.trim();
    if (body.isEmpty) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Direct feed returned an empty payload.',
      );
    }

    List<NsfwVideoSummary> items;
    if (body.startsWith('{') || body.startsWith('[')) {
      items = _parseJsonPlaylist(config, body);
    } else if (body.startsWith('#EXTM3U') || body.contains('#EXTINF:')) {
      items = _parseM3u(config, body);
    } else if (body.contains('<rss') ||
        body.contains('<feed') ||
        body.contains('<item>')) {
      items = _parseRss(config, body);
    } else {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Unrecognized feed format (expected JSON, M3U, or RSS).',
      );
    }

    final catCounts = <String, int>{};
    for (final item in items) {
      for (final tag in item.tags) {
        catCounts[tag] = (catCounts[tag] ?? 0) + 1;
      }
    }
    final categories = catCounts.entries
        .map((e) => NsfwCategory(id: e.key, name: e.key, count: e.value))
        .toList(growable: false);
    return (items, categories);
  }

  @override
  Future<List<NsfwCategory>> fetchCategories(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async => (await _loadAll(config, secret: secret)).$2;

  @override
  Future<NsfwPageResult> fetchBrowsePage(
    NsfwSourceConfig config, {
    String? categoryId,
    int page = 1,
    NsfwSourceSecret? secret,
  }) async {
    final (all, cats) = await _loadAll(config, secret: secret);
    final filtered = (categoryId != null && categoryId.trim().isNotEmpty)
        ? all.where((i) => i.tags.contains(categoryId.trim())).toList()
        : all;
    return _paginate(filtered, page: page, categories: cats);
  }

  @override
  Future<NsfwPageResult> search(
    NsfwSourceConfig config, {
    required String query,
    int page = 1,
    NsfwSourceSecret? secret,
  }) async {
    final (all, cats) = await _loadAll(config, secret: secret);
    final q = query.trim().toLowerCase();
    final filtered = all.where((i) {
      final hay = [
        i.title,
        i.code ?? '',
        ...i.actors,
        ...i.tags,
        i.studio ?? '',
      ].join(' ').toLowerCase();
      return hay.contains(q);
    }).toList();
    return _paginate(filtered, page: page, categories: cats);
  }

  @override
  Future<NsfwVideoDetail> fetchDetail(
    NsfwSourceConfig config, {
    required String itemId,
    NsfwVideoSummary? summary,
    NsfwSourceSecret? secret,
  }) async {
    NsfwVideoSummary? target = summary;
    if (target == null || target.streamUrl == null) {
      final (all, _) = await _loadAll(config, secret: secret);
      target = all.where((e) => e.itemId == itemId).firstOrNull ?? summary;
    }
    if (target == null) {
      throw NsfwSourceFailure(
        code: NsfwSourceFailureCode.notFound,
        message: 'Feed item "$itemId" not found.',
      );
    }
    final headers = <String, String>{
      ...nsfwBuildStreamHeaders(config),
      ...?secret?.buildCredentialHeaders(),
    };
    final url = target.streamUrl;
    return NsfwVideoDetail(
      summary: target,
      streams: url != null && url.isNotEmpty
          ? [
              NsfwStreamOption(
                label: target.qualityBadge ?? 'Direct',
                url: url,
                format: nsfwInferFormat(url, ''),
                height: nsfwInferHeight('${target.title} $url'),
                headers: headers,
              ),
            ]
          : const [],
      actors: target.actors,
      tags: target.tags,
      studio: target.studio,
      releaseDate: target.releaseDate,
      durationSec: target.durationSec,
    );
  }

  NsfwPageResult _paginate(
    List<NsfwVideoSummary> items, {
    required int page,
    required List<NsfwCategory> categories,
  }) {
    final start = ((page - 1) * _pageSize).clamp(0, items.length);
    final end = (start + _pageSize).clamp(0, items.length);
    return NsfwPageResult(
      items: items.sublist(start, end),
      page: page,
      hasMore: end < items.length,
      total: items.length,
      categories: categories,
    );
  }

  List<NsfwVideoSummary> _parseJsonPlaylist(
    NsfwSourceConfig config,
    String body,
  ) {
    final decoded = jsonDecode(body);
    final list = decoded is List
        ? decoded
        : (decoded is Map ? decoded['items'] ?? decoded['videos'] : null);
    if (list is! List) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'JSON playlist must be an array or contain an "items" array.',
      );
    }
    final out = <NsfwVideoSummary>[];
    for (var i = 0; i < list.length; i++) {
      final raw = list[i];
      if (raw is! Map) continue;
      final url = nsfwResolveUrl(
        config.baseUrl,
        nsfwOptStr(raw['url'] ?? raw['streamUrl'] ?? raw['src']),
      );
      if (url == null) continue;
      final title = nsfwOptStr(raw['title'] ?? raw['name']) ?? 'Item ${i + 1}';
      final id = nsfwOptStr(raw['id']) ?? 'feed_${i + 1}';
      out.add(
        NsfwVideoSummary(
          sourceId: config.id,
          itemId: id,
          title: title,
          code: nsfwOptStr(raw['code']) ?? NsfwReleaseCodeDetector.detect(title),
          coverUrl: nsfwResolveUrl(
            config.baseUrl,
            nsfwOptStr(raw['coverUrl'] ?? raw['cover'] ?? raw['poster']),
          ),
          durationSec: nsfwParseDurationSec(
            raw['durationSec'] ?? raw['duration'],
          ),
          releaseDate: nsfwOptStr(raw['releaseDate'] ?? raw['date']),
          actors: nsfwParseStringList(raw['actors'] ?? raw['performers']),
          tags: nsfwParseStringList(raw['tags'] ?? raw['group']),
          qualityBadge:
              nsfwOptStr(raw['quality']) ?? nsfwExtractQualityBadge(title),
          streamUrl: url,
        ),
      );
    }
    return out;
  }

  List<NsfwVideoSummary> _parseM3u(NsfwSourceConfig config, String body) {
    final lines = const LineSplitter().convert(body);
    final out = <NsfwVideoSummary>[];
    String? pendingTitle;
    String? pendingLogo;
    String? pendingGroup;
    int? pendingDuration;

    final attrRegex = RegExp(r'([a-zA-Z0-9_-]+)="([^"]*)"');
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTINF:')) {
        final comma = line.lastIndexOf(',');
        pendingTitle = comma >= 0 ? line.substring(comma + 1).trim() : null;
        final durMatch = RegExp(r'#EXTINF:(-?\d+)').firstMatch(line);
        final parsedDur = int.tryParse(durMatch?.group(1) ?? '');
        pendingDuration =
            (parsedDur != null && parsedDur > 0) ? parsedDur : null;
        pendingLogo = null;
        pendingGroup = null;
        for (final m in attrRegex.allMatches(line)) {
          final k = m.group(1)!.toLowerCase();
          final v = m.group(2)!.trim();
          if (k == 'tvg-logo' && v.isNotEmpty) pendingLogo = v;
          if (k == 'group-title' && v.isNotEmpty) pendingGroup = v;
        }
        continue;
      }
      if (line.startsWith('#')) continue;
      final resolved = nsfwResolveUrl(config.baseUrl, line);
      if (resolved == null) continue;
      final idx = out.length + 1;
      final title = pendingTitle?.isNotEmpty == true
          ? pendingTitle!
          : 'Stream $idx';
      out.add(
        NsfwVideoSummary(
          sourceId: config.id,
          itemId: 'm3u_$idx',
          title: title,
          code: NsfwReleaseCodeDetector.detect(title),
          coverUrl: nsfwResolveUrl(config.baseUrl, pendingLogo),
          durationSec: pendingDuration,
          tags: pendingGroup != null ? [pendingGroup] : const [],
          qualityBadge: nsfwExtractQualityBadge('$title $resolved'),
          streamUrl: resolved,
        ),
      );
      pendingTitle = null;
      pendingLogo = null;
      pendingGroup = null;
      pendingDuration = null;
    }
    return out;
  }

  List<NsfwVideoSummary> _parseRss(NsfwSourceConfig config, String body) {
    final itemRegex = RegExp(
      r'<item\b[^>]*>([\s\S]*?)</item>',
      caseSensitive: false,
    );
    final out = <NsfwVideoSummary>[];
    for (final match in itemRegex.allMatches(body)) {
      final block = match.group(1) ?? '';
      final url =
          nsfwExtractXmlAttr(block, 'enclosure', 'url') ??
          nsfwExtractXmlAttr(block, 'media:content', 'url');
      final resolved = nsfwResolveUrl(config.baseUrl, url);
      if (resolved == null) continue;
      final idx = out.length + 1;
      final title = nsfwExtractXmlTag(block, 'title') ?? 'RSS Item $idx';
      final thumb =
          nsfwExtractXmlAttr(block, 'media:thumbnail', 'url') ??
          nsfwExtractXmlAttr(block, 'itunes:image', 'href');
      final category = nsfwExtractXmlTag(block, 'category');
      final pubDate = nsfwExtractXmlTag(block, 'pubDate');
      out.add(
        NsfwVideoSummary(
          sourceId: config.id,
          itemId: 'rss_$idx',
          title: title,
          code: NsfwReleaseCodeDetector.detect(title),
          coverUrl: nsfwResolveUrl(config.baseUrl, thumb),
          releaseDate: nsfwExtractDate(pubDate),
          tags: category != null ? [category] : const [],
          qualityBadge: nsfwExtractQualityBadge('$title $resolved'),
          streamUrl: resolved,
        ),
      );
    }
    return out;
  }
}
