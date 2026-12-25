// Pluggable Peach-Mitao NSFW Source Adapters & Multi-Source Engine.
//
// Unified `NsfwSourceAdapter` contract + 4 adapters:
// 1. `MacCmsJsonAdapter` (`maccms_json`)
// 2. `PeachServerAdapter` (`peach_server`)
// 3. `CustomJsonFeedAdapter` (`custom_json`, exported from `nsfw_feed_adapters.dart`)
// 4. `DirectFeedAdapter` (`direct_feed`, exported from `nsfw_feed_adapters.dart`)
//
// Compliance invariant: ZERO bundled adult domains, URLs, or catalogs.

import 'dart:convert';

import 'nsfw_adapter_helpers.dart';
import 'nsfw_feed_adapters.dart';
import 'nsfw_http_client.dart';
import 'nsfw_iwara_adapter.dart';
import 'nsfw_online_models.dart';

export 'nsfw_feed_adapters.dart';
export 'nsfw_iwara_adapter.dart';

/// Unified interface implemented by every NSFW source adapter.
abstract class NsfwSourceAdapter {
  const NsfwSourceAdapter();

  Future<List<NsfwCategory>> fetchCategories(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  });

  Future<NsfwPageResult> fetchBrowsePage(
    NsfwSourceConfig config, {
    String? categoryId,
    int page = 1,
    NsfwSourceSecret? secret,
  });

  Future<NsfwPageResult> search(
    NsfwSourceConfig config, {
    required String query,
    int page = 1,
    NsfwSourceSecret? secret,
  });

  Future<NsfwVideoDetail> fetchDetail(
    NsfwSourceConfig config, {
    required String itemId,
    NsfwVideoSummary? summary,
    NsfwSourceSecret? secret,
  });

  Future<List<NsfwStreamOption>> resolveStreams(
    NsfwSourceConfig config,
    NsfwVideoDetail detail, {
    NsfwSourceSecret? secret,
  }) async => detail.streams;

  Future<NsfwEntityIndex> fetchEntityIndex(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async => const NsfwEntityIndex();

  Future<NsfwConnectionTestResult> testConnection(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final cats = await fetchCategories(config, secret: secret);
      final page = await fetchBrowsePage(config, page: 1, secret: secret);
      sw.stop();
      return NsfwConnectionTestResult(
        ok: true,
        latencyMs: sw.elapsedMilliseconds,
        categoryCount: cats.isNotEmpty ? cats.length : page.categories.length,
        sampleItemCount: page.items.length,
      );
    } on NsfwSourceFailure catch (f) {
      sw.stop();
      return NsfwConnectionTestResult(
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        failure: f,
        message: f.message,
      );
    } catch (e) {
      sw.stop();
      final f = NsfwHttpClient.classifyException(e);
      return NsfwConnectionTestResult(
        ok: false,
        latencyMs: sw.elapsedMilliseconds,
        failure: f,
        message: f.message,
      );
    }
  }
}

// ============================================================================
// 1. MacCMS v10 JSON VOD API Adapter (`maccms_json`)
// ============================================================================

class MacCmsJsonAdapter extends NsfwSourceAdapter {
  const MacCmsJsonAdapter(this.client);

  final NsfwHttpClient client;

  String _buildUrl(String baseUrl, Map<String, String> params) {
    final parsed = Uri.parse(baseUrl.trim());
    final merged = <String, String>{...parsed.queryParameters, ...params};
    return parsed.replace(queryParameters: merged).toString();
  }

  @override
  Future<List<NsfwCategory>> fetchCategories(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _buildUrl(config.baseUrl, {'ac': 'list', 'pg': '1'}),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    if (decoded is! Map) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'MacCMS response is not a JSON object.',
      );
    }
    return _parseCategories(decoded['class']);
  }

  @override
  Future<NsfwPageResult> fetchBrowsePage(
    NsfwSourceConfig config, {
    String? categoryId,
    int page = 1,
    NsfwSourceSecret? secret,
  }) async {
    final params = <String, String>{
      'ac': 'detail',
      'pg': '$page',
      if (categoryId != null && categoryId.trim().isNotEmpty)
        't': categoryId.trim(),
    };
    final decoded = await client.getJson(
      _buildUrl(config.baseUrl, params),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    return _parsePage(config, decoded, fallbackPage: page);
  }

  @override
  Future<NsfwPageResult> search(
    NsfwSourceConfig config, {
    required String query,
    int page = 1,
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _buildUrl(config.baseUrl, {
        'ac': 'detail',
        'wd': query.trim(),
        'pg': '$page',
      }),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    return _parsePage(config, decoded, fallbackPage: page);
  }

  @override
  Future<NsfwVideoDetail> fetchDetail(
    NsfwSourceConfig config, {
    required String itemId,
    NsfwVideoSummary? summary,
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _buildUrl(config.baseUrl, {'ac': 'detail', 'ids': itemId}),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    if (decoded is! Map || decoded['list'] is! List) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'MacCMS detail payload missing list array.',
      );
    }
    final list = (decoded['list'] as List).whereType<Map>().toList();
    if (list.isEmpty) {
      throw NsfwSourceFailure(
        code: NsfwSourceFailureCode.notFound,
        message: 'Item "$itemId" not found.',
      );
    }
    final raw = Map<String, dynamic>.from(list.first);
    final parsedSummary = _parseSummary(config, raw);
    final streams = parseMacCmsStreams(
      playFrom: (raw['vod_play_from'] ?? '').toString(),
      playUrl: (raw['vod_play_url'] ?? '').toString(),
      headers: nsfwBuildStreamHeaders(config),
    );
    return NsfwVideoDetail(
      summary: parsedSummary,
      streams: streams,
      description: nsfwStripHtml(
        (raw['vod_content'] ?? raw['vod_blurb'] ?? '').toString(),
      ),
      actors: parsedSummary.actors,
      tags: parsedSummary.tags,
      studio: parsedSummary.studio,
      series: parsedSummary.series,
      releaseDate: parsedSummary.releaseDate,
      durationSec: parsedSummary.durationSec,
    );
  }

  NsfwPageResult _parsePage(
    NsfwSourceConfig config,
    dynamic decoded, {
    required int fallbackPage,
  }) {
    if (decoded is! Map) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'MacCMS payload is not a JSON object.',
      );
    }
    final rawList = decoded['list'];
    final items = rawList is List
        ? rawList
              .whereType<Map>()
              .map((m) => _parseSummary(config, Map<String, dynamic>.from(m)))
              .toList(growable: false)
        : const <NsfwVideoSummary>[];
    final currentPage = nsfwParseInt(decoded['page']) ?? fallbackPage;
    final pageCount = nsfwParseInt(decoded['pagecount']) ?? currentPage;
    return NsfwPageResult(
      items: items,
      page: currentPage,
      hasMore: currentPage < pageCount,
      total: nsfwParseInt(decoded['total']),
      categories: _parseCategories(decoded['class']),
    );
  }

  List<NsfwCategory> _parseCategories(dynamic rawClass) {
    if (rawClass is! List) return const [];
    return [
      for (final entry in rawClass.whereType<Map>())
        if ((entry['type_id'] ?? entry['id'] ?? '').toString().trim().isNotEmpty &&
            (entry['type_name'] ?? entry['name'] ?? '').toString().trim().isNotEmpty)
          NsfwCategory(
            id: (entry['type_id'] ?? entry['id']).toString().trim(),
            name: (entry['type_name'] ?? entry['name']).toString().trim(),
          ),
    ];
  }

  NsfwVideoSummary _parseSummary(
    NsfwSourceConfig config,
    Map<String, dynamic> raw,
  ) {
    final id = (raw['vod_id'] ?? raw['id'] ?? '').toString().trim();
    final title = (raw['vod_name'] ?? raw['name'] ?? '').toString().trim();
    final pic = nsfwOptStr(raw['vod_pic']);
    final remarks = nsfwOptStr(raw['vod_remarks']);
    final tags = {
      ...nsfwSplitCsv(raw['vod_tag']),
      ...nsfwSplitCsv(raw['vod_class']),
      if (nsfwOptStr(raw['type_name']) != null) nsfwOptStr(raw['type_name'])!,
    }.toList(growable: false);
    final releaseDate =
        nsfwOptStr(raw['vod_pubdate']) ??
        nsfwOptStr(raw['vod_year']) ??
        nsfwExtractDate(nsfwOptStr(raw['vod_time']));
    return NsfwVideoSummary(
      sourceId: config.id,
      itemId: id.isEmpty ? '${title.hashCode}' : id,
      title: title.isEmpty ? id : title,
      code:
          nsfwOptStr(raw['vod_serial']) ??
          NsfwReleaseCodeDetector.detect(title),
      coverUrl: pic,
      posterUrl: pic,
      durationSec: nsfwParseDurationSec(raw['vod_duration']),
      releaseDate: releaseDate,
      actors: nsfwSplitCsv(raw['vod_actor']),
      tags: tags,
      studio: nsfwOptStr(raw['vod_director']) ?? nsfwOptStr(raw['vod_sub']),
      qualityBadge: nsfwExtractQualityBadge(remarks ?? title),
    );
  }

  static List<NsfwStreamOption> parseMacCmsStreams({
    required String playFrom,
    required String playUrl,
    Map<String, String> headers = const {},
  }) {
    if (playUrl.trim().isEmpty) return const [];
    final fromGroups = playFrom.split(r'$$$');
    final urlGroups = playUrl.split(r'$$$');
    final out = <NsfwStreamOption>[];
    final seenUrls = <String>{};

    for (var g = 0; g < urlGroups.length; g++) {
      final lineName = g < fromGroups.length && fromGroups[g].trim().isNotEmpty
          ? fromGroups[g].trim()
          : (urlGroups.length > 1 ? 'Line ${g + 1}' : null);
      final entries = urlGroups[g].split('#');
      for (var i = 0; i < entries.length; i++) {
        final rawEntry = entries[i].trim();
        if (rawEntry.isEmpty) continue;
        final dollar = rawEntry.indexOf(r'$');
        var label = dollar >= 0
            ? rawEntry.substring(0, dollar).trim()
            : (entries.length > 1 ? 'Stream ${i + 1}' : 'Direct');
        final url = dollar >= 0 ? rawEntry.substring(dollar + 1).trim() : rawEntry;
        final parsed = Uri.tryParse(url);
        if (parsed == null ||
            (parsed.scheme != 'http' && parsed.scheme != 'https')) {
          continue;
        }
        if (!seenUrls.add(url)) continue;
        final format = nsfwInferFormat(url, label);
        final height = nsfwInferHeight('$label $url');
        if (label.isEmpty) {
          label = height != null ? '${height}p' : format.toUpperCase();
        }
        out.add(
          NsfwStreamOption(
            label: label,
            url: url,
            height: height,
            format: format,
            headers: headers,
            lineName: lineName,
          ),
        );
      }
    }
    return out;
  }
}

// ============================================================================
// 2. Self-Hosted Peach-Mitao Server Adapter (`peach_server`)
// ============================================================================

class PeachServerAdapter extends NsfwSourceAdapter {
  const PeachServerAdapter(this.client);

  final NsfwHttpClient client;

  String _endpoint(
    NsfwSourceConfig config,
    String path, [
    Map<String, String>? query,
  ]) {
    final base = config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base$path');
    return (query == null || query.isEmpty)
        ? uri.toString()
        : uri.replace(queryParameters: query).toString();
  }

  @override
  Future<List<NsfwCategory>> fetchCategories(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _endpoint(config, '/api/facets'),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    if (decoded is! Map) return const [];
    final rawCats =
        decoded['categories'] ?? decoded['tags'] ?? decoded['genres'];
    if (rawCats is! List) return const [];
    final out = <NsfwCategory>[];
    for (final entry in rawCats) {
      if (entry is String && entry.trim().isNotEmpty) {
        out.add(NsfwCategory(id: entry.trim(), name: entry.trim()));
      } else if (entry is Map) {
        final name = (entry['name'] ?? entry['label'] ?? entry['id'] ?? '')
            .toString()
            .trim();
        final id = (entry['id'] ?? entry['slug'] ?? name).toString().trim();
        if (id.isNotEmpty && name.isNotEmpty) {
          out.add(
            NsfwCategory(
              id: id,
              name: name,
              count: nsfwParseInt(entry['count']),
            ),
          );
        }
      }
    }
    return out;
  }

  @override
  Future<NsfwPageResult> fetchBrowsePage(
    NsfwSourceConfig config, {
    String? categoryId,
    int page = 1,
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _endpoint(config, '/api/items', {
        'page': '$page',
        'limit': '24',
        if (categoryId != null && categoryId.trim().isNotEmpty)
          'category': categoryId.trim(),
      }),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    return _parseItemsPage(config, decoded, fallbackPage: page);
  }

  @override
  Future<NsfwPageResult> search(
    NsfwSourceConfig config, {
    required String query,
    int page = 1,
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _endpoint(config, '/api/items', {
        'q': query.trim(),
        'page': '$page',
        'limit': '24',
      }),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    return _parseItemsPage(config, decoded, fallbackPage: page);
  }

  @override
  Future<NsfwEntityIndex> fetchEntityIndex(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _endpoint(config, '/api/index'),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    if (decoded is! Map) return const NsfwEntityIndex();
    return NsfwEntityIndex(
      actors: _parseEntityCounts(decoded['actors'] ?? decoded['performers']),
      tags: _parseEntityCounts(decoded['tags'] ?? decoded['genres']),
      studios: _parseEntityCounts(decoded['studios'] ?? decoded['labels']),
      series: _parseEntityCounts(decoded['series']),
    );
  }

  @override
  Future<NsfwVideoDetail> fetchDetail(
    NsfwSourceConfig config, {
    required String itemId,
    NsfwVideoSummary? summary,
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _endpoint(config, '/api/item', {'id': itemId}),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: secret,
    );
    if (decoded is! Map) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Peach server /api/item response is not a JSON object.',
      );
    }
    final raw = decoded['item'] is Map
        ? Map<String, dynamic>.from(decoded['item'] as Map)
        : Map<String, dynamic>.from(decoded);
    final parsedSummary = _parseItem(config, raw);
    final authHeaders = <String, String>{
      ...nsfwBuildStreamHeaders(config),
      ...?secret?.buildCredentialHeaders(),
    };
    return NsfwVideoDetail(
      summary: parsedSummary,
      streams: _parseStreams(
        config,
        raw['streams'] ?? decoded['streams'],
        fallbackId: parsedSummary.itemId,
        headers: authHeaders,
        isPreview: false,
      ),
      previewStreams: _parseStreams(
        config,
        raw['previewStreams'] ??
            raw['previews'] ??
            raw['trailerUrl'] ??
            decoded['previewStreams'],
        fallbackId: null,
        headers: authHeaders,
        isPreview: true,
      ),
      sampleImages: _parseImageList(
        config,
        raw['sampleImages'] ?? raw['samples'] ?? raw['stills'],
      ),
      description: nsfwOptStr(
        raw['description'] ?? raw['overview'] ?? raw['plot'],
      ),
      webUrl: nsfwResolveUrl(
        config.baseUrl,
        nsfwOptStr(raw['webUrl'] ?? raw['url']),
      ),
      actors: parsedSummary.actors,
      tags: parsedSummary.tags,
      studio: parsedSummary.studio,
      series: parsedSummary.series,
      releaseDate: parsedSummary.releaseDate,
      durationSec: parsedSummary.durationSec,
    );
  }

  NsfwPageResult _parseItemsPage(
    NsfwSourceConfig config,
    dynamic decoded, {
    required int fallbackPage,
  }) {
    if (decoded is List) {
      return NsfwPageResult(
        items: decoded
            .whereType<Map>()
            .map((m) => _parseItem(config, Map<String, dynamic>.from(m)))
            .toList(growable: false),
        page: fallbackPage,
      );
    }
    if (decoded is! Map) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Peach server /api/items response must be a JSON object/array.',
      );
    }
    final rawItems = decoded['items'] ?? decoded['data'] ?? decoded['results'];
    final items = rawItems is List
        ? rawItems
              .whereType<Map>()
              .map((m) => _parseItem(config, Map<String, dynamic>.from(m)))
              .toList(growable: false)
        : const <NsfwVideoSummary>[];
    final page = nsfwParseInt(decoded['page']) ?? fallbackPage;
    final total = nsfwParseInt(decoded['total']);
    final hasMore = decoded['hasMore'] is bool
        ? decoded['hasMore'] as bool
        : (decoded['has_more'] is bool
              ? decoded['has_more'] as bool
              : (total != null ? page * 24 < total : false));
    return NsfwPageResult(
      items: items,
      page: page,
      hasMore: hasMore,
      total: total,
    );
  }

  NsfwVideoSummary _parseItem(
    NsfwSourceConfig config,
    Map<String, dynamic> raw,
  ) {
    final id = (raw['id'] ?? raw['itemId'] ?? raw['code'] ?? '')
        .toString()
        .trim();
    final title = (raw['title'] ?? raw['name'] ?? id).toString().trim();
    final cover = nsfwResolveUrl(
      config.baseUrl,
      nsfwOptStr(raw['coverUrl'] ?? raw['cover'] ?? raw['fanart']),
    );
    final poster = nsfwResolveUrl(
      config.baseUrl,
      nsfwOptStr(raw['posterUrl'] ?? raw['poster']),
    );
    return NsfwVideoSummary(
      sourceId: config.id,
      itemId: id.isEmpty ? '${title.hashCode}' : id,
      title: title,
      code:
          nsfwOptStr(raw['code'] ?? raw['releaseCode']) ??
          NsfwReleaseCodeDetector.detect(title),
      coverUrl: cover ?? poster,
      posterUrl: poster ?? cover,
      durationSec: nsfwParseDurationSec(raw['durationSec'] ?? raw['duration']),
      releaseDate: nsfwOptStr(raw['releaseDate'] ?? raw['date']),
      actors: nsfwParseStringList(raw['actors'] ?? raw['performers']),
      tags: nsfwParseStringList(raw['tags'] ?? raw['genres']),
      studio: nsfwOptStr(raw['studio'] ?? raw['label'] ?? raw['maker']),
      series: nsfwOptStr(raw['series']),
      qualityBadge: nsfwOptStr(raw['qualityBadge'] ?? raw['quality']),
      webUrl: nsfwResolveUrl(config.baseUrl, nsfwOptStr(raw['webUrl'])),
    );
  }

  List<NsfwStreamOption> _parseStreams(
    NsfwSourceConfig config,
    dynamic raw, {
    required String? fallbackId,
    required Map<String, String> headers,
    required bool isPreview,
  }) {
    final out = <NsfwStreamOption>[];
    if (raw is String && raw.trim().isNotEmpty) {
      final resolved = nsfwResolveUrl(config.baseUrl, raw.trim());
      if (resolved != null) {
        out.add(
          NsfwStreamOption(
            label: isPreview ? 'Trailer' : 'Direct',
            url: resolved,
            format: nsfwInferFormat(resolved, ''),
            height: nsfwInferHeight(resolved),
            headers: headers,
            isPreview: isPreview,
          ),
        );
      }
      return out;
    }
    if (raw is List) {
      for (var i = 0; i < raw.length; i++) {
        final item = raw[i];
        if (item is String && item.trim().isNotEmpty) {
          final resolved = nsfwResolveUrl(config.baseUrl, item.trim());
          if (resolved != null) {
            out.add(
              NsfwStreamOption(
                label: isPreview ? 'Trailer ${i + 1}' : 'Stream ${i + 1}',
                url: resolved,
                format: nsfwInferFormat(resolved, ''),
                height: nsfwInferHeight(resolved),
                headers: headers,
                isPreview: isPreview,
              ),
            );
          }
        } else if (item is Map) {
          final resolved = nsfwResolveUrl(
            config.baseUrl,
            nsfwOptStr(item['url'] ?? item['src'] ?? item['streamUrl']),
          );
          if (resolved == null) continue;
          final label =
              nsfwOptStr(item['label'] ?? item['quality'] ?? item['name']) ??
              (isPreview ? 'Trailer' : 'Source ${i + 1}');
          final extraHeaders = <String, String>{...headers};
          if (item['headers'] is Map) {
            for (final h in (item['headers'] as Map).entries) {
              extraHeaders[h.key.toString()] = h.value.toString();
            }
          }
          out.add(
            NsfwStreamOption(
              label: label,
              url: resolved,
              height:
                  nsfwParseInt(item['height']) ??
                  nsfwInferHeight('$label $resolved'),
              format:
                  nsfwOptStr(item['format']) ?? nsfwInferFormat(resolved, label),
              headers: extraHeaders,
              isPreview: item['isPreview'] == true || isPreview,
              lineName: nsfwOptStr(item['lineName'] ?? item['line']),
            ),
          );
        }
      }
    }
    if (out.isEmpty && !isPreview && fallbackId != null && fallbackId.isNotEmpty) {
      out.add(
        NsfwStreamOption(
          label: 'Direct Stream',
          url: _endpoint(config, '/stream', {'id': fallbackId}),
          format: 'mp4',
          headers: headers,
        ),
      );
    }
    return out;
  }

  List<NsfwEntityCount> _parseEntityCounts(dynamic raw) {
    if (raw is! List) return const [];
    final out = <NsfwEntityCount>[];
    for (final entry in raw) {
      if (entry is String && entry.trim().isNotEmpty) {
        out.add(NsfwEntityCount(name: entry.trim(), count: 1));
      } else if (entry is Map) {
        final name = (entry['name'] ?? entry['label'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        out.add(
          NsfwEntityCount(name: name, count: nsfwParseInt(entry['count']) ?? 1),
        );
      }
    }
    return out;
  }

  List<String> _parseImageList(NsfwSourceConfig config, dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .map((e) => nsfwResolveUrl(config.baseUrl, nsfwOptStr(e)))
        .whereType<String>()
        .toList(growable: false);
  }
}

// ============================================================================
// Multi-Source Engine & JSON Config Parser
// ============================================================================

class NsfwSourceSearchOutcome {
  const NsfwSourceSearchOutcome({
    required this.source,
    required this.latencyMs,
    this.items = const [],
    this.failure,
  });

  final NsfwSourceConfig source;
  final int latencyMs;
  final List<NsfwVideoSummary> items;
  final NsfwSourceFailure? failure;
}

class NsfwSourceEngine {
  NsfwSourceEngine(this.client)
    : _adapters = {
        NsfwSourceAdapterType.maccmsJson: MacCmsJsonAdapter(client),
        NsfwSourceAdapterType.peachServer: PeachServerAdapter(client),
        NsfwSourceAdapterType.customJson: CustomJsonFeedAdapter(client),
        NsfwSourceAdapterType.directFeed: DirectFeedAdapter(client),
        NsfwSourceAdapterType.iwaraApi: IwaraApiAdapter(client),
      };

  final NsfwHttpClient client;
  final Map<NsfwSourceAdapterType, NsfwSourceAdapter> _adapters;

  NsfwSourceAdapter adapterFor(NsfwSourceAdapterType type) => _adapters[type]!;

  IwaraApiAdapter get iwaraAdapter =>
      _adapters[NsfwSourceAdapterType.iwaraApi]! as IwaraApiAdapter;

  Future<List<NsfwCategory>> fetchCategories(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) => adapterFor(config.adapterType).fetchCategories(config, secret: secret);

  Future<NsfwPageResult> fetchBrowsePage(
    NsfwSourceConfig config, {
    String? categoryId,
    int page = 1,
    NsfwSourceSecret? secret,
  }) => adapterFor(config.adapterType).fetchBrowsePage(
    config,
    categoryId: categoryId,
    page: page,
    secret: secret,
  );

  Future<NsfwVideoDetail> fetchDetail(
    NsfwSourceConfig config, {
    required String itemId,
    NsfwVideoSummary? summary,
    NsfwSourceSecret? secret,
  }) => adapterFor(config.adapterType).fetchDetail(
    config,
    itemId: itemId,
    summary: summary,
    secret: secret,
  );

  Future<NsfwEntityIndex> fetchEntityIndex(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) => adapterFor(config.adapterType).fetchEntityIndex(config, secret: secret);

  Future<NsfwConnectionTestResult> testConnection(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) => adapterFor(config.adapterType).testConnection(config, secret: secret);

  Future<NsfwSourceSearchOutcome> searchOne(
    NsfwSourceConfig source, {
    required String query,
    NsfwSourceSecret? secret,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final res = await adapterFor(
        source.adapterType,
      ).search(source, query: query, page: 1, secret: secret);
      sw.stop();
      return NsfwSourceSearchOutcome(
        source: source,
        latencyMs: sw.elapsedMilliseconds,
        items: res.items,
      );
    } on NsfwSourceFailure catch (f) {
      sw.stop();
      return NsfwSourceSearchOutcome(
        source: source,
        latencyMs: sw.elapsedMilliseconds,
        failure: f,
      );
    } catch (e) {
      sw.stop();
      return NsfwSourceSearchOutcome(
        source: source,
        latencyMs: sw.elapsedMilliseconds,
        failure: NsfwHttpClient.classifyException(e),
      );
    }
  }

  Future<List<NsfwSourceSearchOutcome>> searchAll(
    List<NsfwSourceConfig> sources, {
    required String query,
    Map<String, NsfwSourceSecret> secrets = const {},
  }) => Future.wait([
    for (final src in sources.where((s) => s.enabled))
      searchOne(src, query: query, secret: secrets[src.id]),
  ]);
}

List<NsfwSourceConfig> parseNsfwSourcesJson(String rawJson) {
  final trimmed = rawJson.trim();
  if (trimmed.isEmpty) throw const FormatException('Empty source JSON.');
  final decoded = jsonDecode(trimmed);
  final List<dynamic> list;
  if (decoded is List) {
    list = decoded;
  } else if (decoded is Map<String, dynamic>) {
    list = decoded['sources'] is List ? decoded['sources'] as List : [decoded];
  } else {
    throw const FormatException('Expected JSON object or array.');
  }
  final out = <NsfwSourceConfig>[];
  for (final item in list) {
    if (item is! Map) continue;
    final cfg = NsfwSourceConfig.fromJson(Map<String, dynamic>.from(item));
    if (cfg.name.trim().isEmpty || cfg.baseUrl.trim().isEmpty) {
      throw const FormatException(
        'Source requires non-empty "name" and "baseUrl".',
      );
    }
    NsfwSsrfGuard.parseAndValidate(cfg.baseUrl, allowLan: cfg.allowLan);
    out.add(cfg);
  }
  if (out.isEmpty) {
    throw const FormatException('No valid NSFW sources found in JSON.');
  }
  return out;
}
