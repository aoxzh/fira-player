// Iwara-Compatible API Source Adapter (`iwara_api`) inspired by Moeary/IwaraTool.
//
// Capabilities:
// - Sort & feed filters: `date` (Latest), `trending`, `popularity`, `views`,
//   `likes`, plus authenticated `following` (`subscribed=true`) and `rating` / `tags`.
// - Video & creator search (`/search?type=videos|users`).
// - Multi-resolution stream resolution (`fileUrl` + RFC 3174 SHA-1 `X-Version`
//   signature with configurable salt overrides) ordered `Source` > `540p` > `360p`
//   plus separate `preview` streams, all validated through `NsfwSsrfGuard`.
// - Creator profiles (`/profile/<username>`), creator uploads (`/videos?user=<id>`),
//   paginated comments (`/video/<id>/comments`), and related videos (`/video/<id>/related`).
// - Optional credential sign-in (`/user/login` -> `/user/token`), refresh token
//   exchange, and authenticated `toggleLike` / `toggleFollow`.
//
// STRICT COMPLIANCE:
// - ZERO hardcoded adult site domains or URLs anywhere. All endpoints derive
//   strictly from the user-configured `NsfwSourceConfig.baseUrl`.
// - Explicit-call-only network access; tokens/refresh tokens stored strictly in
//   `NsfwSourceSecret` (`source_secrets.json`) and never exported.

import 'nsfw_adapter_helpers.dart';
import 'nsfw_http_client.dart';
import 'nsfw_iwara_models.dart';
import 'nsfw_online_models.dart';
import 'nsfw_source_adapters.dart' show NsfwSourceAdapter;

export 'nsfw_iwara_models.dart';

/// Pluggable Iwara-compatible API adapter (`iwara_api`).
class IwaraApiAdapter extends NsfwSourceAdapter {
  const IwaraApiAdapter(this.client);

  /// Default protocol `X-Version` signing salts (newest first, legacy fallback).
  /// Users can prepend custom salts via `fieldMap['x_version_salts']` or
  /// `customHeaders['X-Version-Salt']` without waiting for a release.
  static const List<String> defaultXVersionSalts = [
    'mSvL05GfEmeEmsEYfGCnVpEjYgTJraJN',
    '5nFp9kmbNnHdAFhaqMvt',
  ];

  static const int defaultPageLimit = 24;

  final NsfwHttpClient client;

  /// Computes `sha1("{fileId}_{expires}_{salt}")` as required by the file API.
  static String computeXVersion(String fileUrl, String salt) {
    final parsed = Uri.tryParse(fileUrl.trim());
    final path = parsed?.path ?? fileUrl;
    final match = RegExp(r'/file/([^?#]+)').firstMatch(path);
    final filename = match?.group(1) ?? '';
    final expires = parsed?.queryParameters['expires'] ?? '';
    return computeIwaraSha1Hex('${filename}_${expires}_$salt');
  }

  /// Resolves salts to try for [config] (user-configured overrides first).
  static List<String> resolveSalts(NsfwSourceConfig config) {
    final merged = <String>[];
    void addAllFrom(String? raw) {
      if (raw == null || raw.trim().isEmpty) return;
      for (final part in raw.replaceAll(';', ',').split(',')) {
        final s = part.trim();
        if (s.isNotEmpty && !merged.contains(s)) merged.add(s);
      }
    }

    addAllFrom(config.fieldMap['x_version_salts']);
    addAllFrom(config.customHeaders['X-Version-Salt']);
    for (final s in defaultXVersionSalts) {
      if (!merged.contains(s)) merged.add(s);
    }
    return merged;
  }

  String _endpoint(
    NsfwSourceConfig config,
    String path, [
    Map<String, String>? query,
  ]) {
    final base = config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base$path');
    if (query == null || query.isEmpty) return uri.toString();
    final filtered = <String, String>{
      for (final e in query.entries)
        if (e.value.trim().isNotEmpty) e.key: e.value.trim(),
    };
    return filtered.isEmpty
        ? uri.toString()
        : uri.replace(queryParameters: filtered).toString();
  }

  NsfwSourceSecret? _bearerSecret(NsfwSourceSecret? secret) {
    if (secret == null || secret.isEmpty) return null;
    if (secret.token == null || secret.token!.trim().isEmpty) return secret;
    return NsfwSourceSecret(
      sourceId: secret.sourceId,
      token: secret.token,
      refreshToken: secret.refreshToken,
      cookie: secret.cookie,
      apiKey: secret.apiKey,
      tokenHeaderName: 'Authorization',
    );
  }

  @override
  Future<List<NsfwCategory>> fetchCategories(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async => const [
    NsfwCategory(id: 'ecchi', name: 'Ecchi'),
    NsfwCategory(id: 'general', name: 'General'),
  ];

  @override
  Future<NsfwPageResult> fetchBrowsePage(
    NsfwSourceConfig config, {
    String? categoryId,
    int page = 1,
    NsfwSourceSecret? secret,
    NsfwIwaraSort sort = NsfwIwaraSort.date,
    NsfwIwaraRating rating = NsfwIwaraRating.all,
    List<String> tags = const [],
    String? userId,
    int limit = defaultPageLimit,
  }) async {
    final apiPage = (page - 1).clamp(0, 100000);
    final effectiveRating = switch (categoryId?.trim().toLowerCase()) {
      'ecchi' => NsfwIwaraRating.ecchi,
      'general' => NsfwIwaraRating.general,
      _ => rating,
    };
    final effectiveTags = <String>[
      ...tags.map((t) => t.trim()).where((t) => t.isNotEmpty),
      if (categoryId != null &&
          categoryId.trim().isNotEmpty &&
          categoryId.trim().toLowerCase() != 'ecchi' &&
          categoryId.trim().toLowerCase() != 'general')
        categoryId.trim(),
    ];

    if (sort == NsfwIwaraSort.following &&
        (secret == null || (secret.token?.trim().isEmpty ?? true))) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.authRequired,
        message: 'Sign in or configure a Bearer token to browse Following.',
      );
    }

    final query = <String, String>{
      'page': '$apiPage',
      'limit': '$limit',
      'sort': sort == NsfwIwaraSort.following ? 'date' : sort.wireValue,
      if (sort == NsfwIwaraSort.following) 'subscribed': 'true',
      if (effectiveRating != NsfwIwaraRating.all)
        'rating': effectiveRating.wireValue,
      if (effectiveTags.isNotEmpty) 'tags': effectiveTags.join(','),
      if (userId != null && userId.trim().isNotEmpty) 'user': userId.trim(),
    };

    final decoded = await client.getJson(
      _endpoint(config, '/videos', query),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: _bearerSecret(secret),
    );
    return NsfwIwaraParser.parseVideoPage(
      config,
      decoded,
      requestedPage: page,
      requestedLimit: limit,
    );
  }

  @override
  Future<NsfwPageResult> search(
    NsfwSourceConfig config, {
    required String query,
    int page = 1,
    NsfwSourceSecret? secret,
    String sort = 'relevance',
    int limit = defaultPageLimit,
  }) async {
    final apiPage = (page - 1).clamp(0, 100000);
    const allowedSorts = {'relevance', 'date', 'views', 'likes'};
    final safeSort = allowedSorts.contains(sort.toLowerCase())
        ? sort.toLowerCase()
        : 'relevance';
    final decoded = await client.getJson(
      _endpoint(config, '/search', {
        'type': 'videos',
        'query': query.trim(),
        'sort': safeSort,
        'page': '$apiPage',
        'limit': '$limit',
      }),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: _bearerSecret(secret),
    );
    return NsfwIwaraParser.parseVideoPage(
      config,
      decoded,
      requestedPage: page,
      requestedLimit: limit,
    );
  }

  /// Searches creators via `/search?type=users`.
  Future<List<NsfwCreatorProfile>> searchCreators(
    NsfwSourceConfig config, {
    required String query,
    int page = 1,
    NsfwSourceSecret? secret,
    int limit = 20,
  }) async {
    final apiPage = (page - 1).clamp(0, 100000);
    final decoded = await client.getJson(
      _endpoint(config, '/search', {
        'type': 'users',
        'query': query.trim(),
        'sort': 'relevance',
        'page': '$apiPage',
        'limit': '$limit',
      }),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: _bearerSecret(secret),
    );
    if (decoded is! Map || decoded['results'] is! List) return const [];
    return [
      for (final raw in (decoded['results'] as List).whereType<Map>())
        NsfwIwaraParser.parseCreatorUser(
          config,
          Map<String, dynamic>.from(raw),
        ),
    ];
  }

  @override
  Future<NsfwVideoDetail> fetchDetail(
    NsfwSourceConfig config, {
    required String itemId,
    NsfwVideoSummary? summary,
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _endpoint(config, '/video/${Uri.encodeComponent(itemId.trim())}'),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: _bearerSecret(secret),
    );
    if (decoded is! Map) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Iwara /video response is not a JSON object.',
      );
    }
    final raw = Map<String, dynamic>.from(decoded);
    final parsedSummary = NsfwIwaraParser.parseVideoSummary(
      config,
      raw,
      fallback: summary,
    );
    final fileUrl = NsfwIwaraParser.normalizeProtocolRelative(
      config.baseUrl,
      nsfwOptStr(raw['fileUrl'] ?? raw['file_url']),
    );
    final baseDetail = NsfwVideoDetail(
      summary: parsedSummary,
      description: nsfwOptStr(raw['body'] ?? raw['description']),
      webUrl: parsedSummary.webUrl,
      actors: parsedSummary.actors,
      tags: parsedSummary.tags,
      studio: parsedSummary.studio,
      releaseDate: parsedSummary.releaseDate,
      durationSec: parsedSummary.durationSec,
      fileUrl: fileUrl,
      creatorId: parsedSummary.creatorId,
      creatorUsername: parsedSummary.creatorUsername,
      creatorName: parsedSummary.creatorName,
      liked: raw['liked'] == true,
      likesCount: parsedSummary.likesCount,
      viewsCount: parsedSummary.viewsCount,
    );

    if (fileUrl == null || fileUrl.isEmpty) {
      return baseDetail;
    }

    final resolved = await _resolveAllStreamsFromFileUrl(
      config,
      fileUrl,
      secret: secret,
    );
    return NsfwVideoDetail(
      summary: parsedSummary,
      streams: resolved.streams,
      previewStreams: resolved.previews,
      description: baseDetail.description,
      webUrl: baseDetail.webUrl,
      actors: baseDetail.actors,
      tags: baseDetail.tags,
      studio: baseDetail.studio,
      releaseDate: baseDetail.releaseDate,
      durationSec: baseDetail.durationSec,
      fileUrl: fileUrl,
      creatorId: baseDetail.creatorId,
      creatorUsername: baseDetail.creatorUsername,
      creatorName: baseDetail.creatorName,
      liked: baseDetail.liked,
      likesCount: baseDetail.likesCount,
      viewsCount: baseDetail.viewsCount,
    );
  }

  @override
  Future<List<NsfwStreamOption>> resolveStreams(
    NsfwSourceConfig config,
    NsfwVideoDetail detail, {
    NsfwSourceSecret? secret,
  }) async {
    final fileUrl = detail.fileUrl?.trim();
    if (fileUrl == null || fileUrl.isEmpty) return detail.streams;
    final resolved = await _resolveAllStreamsFromFileUrl(
      config,
      fileUrl,
      secret: secret,
    );
    return resolved.streams;
  }

  Future<({List<NsfwStreamOption> streams, List<NsfwStreamOption> previews})>
  _resolveAllStreamsFromFileUrl(
    NsfwSourceConfig config,
    String fileUrl, {
    NsfwSourceSecret? secret,
  }) async {
    // Strictly guard the fileUrl before sending any X-Version request.
    NsfwSsrfGuard.parseAndValidate(fileUrl, allowLan: config.allowLan);

    final salts = resolveSalts(config);
    List<dynamic>? rawList;
    NsfwSourceFailure? lastFailure;

    for (final salt in salts) {
      final xVersion = computeXVersion(fileUrl, salt);
      try {
        final decoded = await client.getJson(
          fileUrl,
          allowLan: config.allowLan,
          customHeaders: {
            ...config.customHeaders,
            'X-Version': xVersion,
          },
          secret: _bearerSecret(secret),
        );
        if (decoded is List && decoded.isNotEmpty) {
          rawList = decoded;
          break;
        }
      } on NsfwSourceFailure catch (f) {
        lastFailure = f;
        if (f.code == NsfwSourceFailureCode.ssrfBlocked) rethrow;
      } catch (e) {
        lastFailure = NsfwHttpClient.classifyException(e);
      }
    }

    if (rawList == null) {
      if (lastFailure != null) throw lastFailure;
      return (
        streams: const <NsfwStreamOption>[],
        previews: const <NsfwStreamOption>[],
      );
    }

    final streamHeaders = nsfwBuildStreamHeaders(config);
    final mainStreams = <NsfwStreamOption>[];
    final previewStreams = <NsfwStreamOption>[];
    final seenUrls = <String>{};

    for (final entry in rawList.whereType<Map>()) {
      final rawName = (entry['name'] ?? '').toString().trim();
      if (rawName.isEmpty) continue;
      final src = entry['src'];
      String? candidateUrl;
      if (src is Map) {
        candidateUrl =
            nsfwOptStr(src['view']) ?? nsfwOptStr(src['download']);
      } else if (src is String) {
        candidateUrl = nsfwOptStr(src);
      }
      final normalized = NsfwIwaraParser.normalizeProtocolRelative(
        fileUrl,
        candidateUrl,
      );
      if (normalized == null || !seenUrls.add(normalized)) continue;

      // Validate every resolved stream URL through SSRF guard.
      try {
        NsfwSsrfGuard.parseAndValidate(normalized, allowLan: config.allowLan);
      } on NsfwSourceFailure {
        continue;
      }

      final lowerName = rawName.toLowerCase();
      final isPreview = lowerName == 'preview' || lowerName.contains('preview');
      final height = switch (lowerName) {
        'source' => 1080,
        '540' || '540p' => 540,
        '360' || '360p' => 360,
        _ => nsfwInferHeight(rawName),
      };
      final label = switch (lowerName) {
        'source' => 'Source',
        '540' => '540p',
        '360' => '360p',
        'preview' => 'Preview',
        _ => rawName,
      };
      final opt = NsfwStreamOption(
        label: label,
        url: normalized,
        height: height,
        format: nsfwInferFormat(
          normalized,
          (entry['type'] ?? '').toString(),
        ),
        headers: streamHeaders,
        isPreview: isPreview,
      );
      if (isPreview) {
        previewStreams.add(opt);
      } else {
        mainStreams.add(opt);
      }
    }

    int rank(NsfwStreamOption o) {
      final l = o.label.toLowerCase();
      if (l == 'source') return 0;
      if (l == '540p' || l == '540') return 1;
      if (l == '360p' || l == '360') return 2;
      return 3;
    }

    mainStreams.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return (b.height ?? 0).compareTo(a.height ?? 0);
    });

    return (
      streams: List<NsfwStreamOption>.unmodifiable(mainStreams),
      previews: List<NsfwStreamOption>.unmodifiable(previewStreams),
    );
  }

  /// Fetches a creator profile via `GET /profile/<username>`.
  Future<NsfwCreatorProfile> fetchCreatorProfile(
    NsfwSourceConfig config, {
    required String username,
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _endpoint(config, '/profile/${Uri.encodeComponent(username.trim())}'),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: _bearerSecret(secret),
    );
    if (decoded is! Map) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Iwara /profile response is not a JSON object.',
      );
    }
    final raw = Map<String, dynamic>.from(decoded);
    final userMap = raw['user'] is Map
        ? Map<String, dynamic>.from(raw['user'] as Map)
        : raw;
    final counts = raw['counts'] is Map
        ? Map<String, dynamic>.from(raw['counts'] as Map)
        : const <String, dynamic>{};

    final base = NsfwIwaraParser.parseCreatorUser(config, userMap);
    return NsfwCreatorProfile(
      userId: base.userId,
      username: base.username.isNotEmpty ? base.username : username.trim(),
      displayName: base.displayName.isNotEmpty
          ? base.displayName
          : username.trim(),
      avatarUrl: base.avatarUrl,
      headerUrl: NsfwIwaraParser.extractMediaUrl(config, raw['header']),
      bio: nsfwOptStr(raw['body'] ?? raw['bio']),
      followersCount:
          nsfwParseInt(
            raw['followersCount'] ??
                raw['followers'] ??
                counts['followers'] ??
                userMap['followersCount'],
          ) ??
          base.followersCount,
      followingCount:
          nsfwParseInt(
            raw['followingCount'] ??
                counts['following'] ??
                userMap['followingCount'],
          ) ??
          base.followingCount,
      videosCount:
          nsfwParseInt(
            raw['videosCount'] ??
                raw['numVideos'] ??
                counts['videos'] ??
                userMap['videosCount'],
          ) ??
          base.videosCount,
      following:
          raw['following'] == true ||
          userMap['following'] == true ||
          base.following,
      premium: base.premium,
    );
  }

  /// Fetches paginated uploads for [userId] via `GET /videos?user=<userId>`.
  Future<NsfwPageResult> fetchCreatorVideos(
    NsfwSourceConfig config, {
    required String userId,
    int page = 1,
    NsfwIwaraSort sort = NsfwIwaraSort.date,
    NsfwSourceSecret? secret,
  }) => fetchBrowsePage(
    config,
    userId: userId,
    page: page,
    sort: sort == NsfwIwaraSort.following ? NsfwIwaraSort.date : sort,
    secret: secret,
  );

  /// Fetches paginated comments via `GET /video/<videoId>/comments`.
  Future<NsfwCommentsPage> fetchComments(
    NsfwSourceConfig config, {
    required String videoId,
    int page = 1,
    int limit = 20,
    NsfwSourceSecret? secret,
  }) async {
    final apiPage = (page - 1).clamp(0, 100000);
    final decoded = await client.getJson(
      _endpoint(
        config,
        '/video/${Uri.encodeComponent(videoId.trim())}/comments',
        {'page': '$apiPage', 'limit': '$limit'},
      ),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: _bearerSecret(secret),
    );
    if (decoded is! Map) return NsfwCommentsPage(page: page);
    final rawResults = decoded['results'];
    final items = <NsfwVideoComment>[];
    if (rawResults is List) {
      for (final row in rawResults.whereType<Map>()) {
        final user = row['user'] is Map
            ? Map<String, dynamic>.from(row['user'] as Map)
            : const <String, dynamic>{};
        final body = (row['body'] ?? '').toString().trim();
        if (body.isEmpty) continue;
        final username = nsfwOptStr(user['username']);
        final display = nsfwOptStr(user['name']) ?? username ?? 'User';
        items.add(
          NsfwVideoComment(
            id: (row['id'] ?? '${items.length}').toString(),
            authorName: display,
            authorUsername: username,
            authorId: nsfwOptStr(user['id']),
            body: body,
            createdAt: nsfwExtractDate(nsfwOptStr(row['createdAt'])),
            numReplies: nsfwParseInt(row['numReplies']) ?? 0,
          ),
        );
      }
    }
    final total = nsfwParseInt(decoded['count']);
    final effectiveLimit = nsfwParseInt(decoded['limit']) ?? limit;
    final hasMore = total != null
        ? (apiPage + 1) * effectiveLimit < total
        : items.length >= effectiveLimit;
    return NsfwCommentsPage(
      comments: List<NsfwVideoComment>.unmodifiable(items),
      page: page,
      total: total,
      hasMore: hasMore,
    );
  }

  /// Fetches related videos via `GET /video/<videoId>/related`.
  Future<List<NsfwVideoSummary>> fetchRelatedVideos(
    NsfwSourceConfig config, {
    required String videoId,
    int limit = 12,
    NsfwSourceSecret? secret,
  }) async {
    final decoded = await client.getJson(
      _endpoint(
        config,
        '/video/${Uri.encodeComponent(videoId.trim())}/related',
        {'limit': '$limit'},
      ),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: _bearerSecret(secret),
    );
    final rawList = decoded is Map
        ? decoded['results']
        : (decoded is List ? decoded : null);
    if (rawList is! List) return const [];
    return rawList
        .whereType<Map>()
        .map(
          (m) => NsfwIwaraParser.parseVideoSummary(
            config,
            Map<String, dynamic>.from(m),
          ),
        )
        .toList(growable: false);
  }

  /// Authenticates via `POST /user/login` + `POST /user/token` and returns an
  /// [NsfwSourceSecret] suitable for persistence strictly in `source_secrets.json`.
  Future<NsfwSourceSecret> loginWithCredentials(
    NsfwSourceConfig config, {
    required String credential,
    required String password,
  }) async {
    final loginData = await client.postJson(
      _endpoint(config, '/user/login'),
      body: {'email': credential.trim(), 'password': password},
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
    );
    if (loginData is! Map) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Unexpected login response format.',
      );
    }
    final refreshToken = nsfwOptStr(loginData['token']);
    if (refreshToken == null) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.authRequired,
        message: 'Login response did not include a token.',
      );
    }
    final accessToken = await refreshAccessToken(
      config,
      refreshToken: refreshToken,
    );
    return NsfwSourceSecret(
      sourceId: config.id,
      token: accessToken,
      refreshToken: refreshToken,
      tokenHeaderName: 'Authorization',
    );
  }

  /// Exchanges a stored [refreshToken] for a fresh Bearer access token.
  Future<String> refreshAccessToken(
    NsfwSourceConfig config, {
    required String refreshToken,
  }) async {
    final data = await client.postJson(
      _endpoint(config, '/user/token'),
      allowLan: config.allowLan,
      customHeaders: config.customHeaders,
      secret: NsfwSourceSecret(
        sourceId: config.id,
        token: refreshToken,
        tokenHeaderName: 'Authorization',
      ),
    );
    final accessToken = data is Map ? nsfwOptStr(data['accessToken']) : null;
    if (accessToken == null) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.authRequired,
        message: 'Failed to exchange refresh token for accessToken.',
      );
    }
    return accessToken;
  }

  /// Likes (`POST`) or unlikes (`DELETE`) a video. Requires valid Bearer token.
  Future<bool> toggleLike(
    NsfwSourceConfig config, {
    required String videoId,
    required bool liked,
    NsfwSourceSecret? secret,
  }) async {
    final auth = _bearerSecret(secret);
    if (auth == null || (auth.token?.trim().isEmpty ?? true)) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.authRequired,
        message: 'Sign in required to like videos.',
      );
    }
    final url = _endpoint(
      config,
      '/video/${Uri.encodeComponent(videoId.trim())}/like',
    );
    if (liked) {
      await client.postJson(
        url,
        allowLan: config.allowLan,
        customHeaders: config.customHeaders,
        secret: auth,
      );
    } else {
      await client.delete(
        url,
        allowLan: config.allowLan,
        customHeaders: config.customHeaders,
        secret: auth,
      );
    }
    return liked;
  }

  /// Follows (`POST`) or unfollows (`DELETE`) a creator. Requires Bearer token.
  Future<bool> toggleFollow(
    NsfwSourceConfig config, {
    required String userId,
    required bool following,
    NsfwSourceSecret? secret,
  }) async {
    final auth = _bearerSecret(secret);
    if (auth == null || (auth.token?.trim().isEmpty ?? true)) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.authRequired,
        message: 'Sign in required to follow creators.',
      );
    }
    final url = _endpoint(
      config,
      '/user/${Uri.encodeComponent(userId.trim())}/followers',
    );
    if (following) {
      await client.postJson(
        url,
        allowLan: config.allowLan,
        customHeaders: config.customHeaders,
        secret: auth,
      );
    } else {
      await client.delete(
        url,
        allowLan: config.allowLan,
        customHeaders: config.customHeaders,
        secret: auth,
      );
    }
    return following;
  }

  @override
  Future<NsfwConnectionTestResult> testConnection(
    NsfwSourceConfig config, {
    NsfwSourceSecret? secret,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final page = await fetchBrowsePage(
        config,
        page: 1,
        limit: 12,
        secret: secret,
      );
      sw.stop();
      return NsfwConnectionTestResult(
        ok: true,
        latencyMs: sw.elapsedMilliseconds,
        categoryCount: 2,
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
