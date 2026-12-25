// Data models, RFC 3174 SHA-1 digest, and JSON payload parsers for the
// Iwara-compatible API source adapter (`IwaraApiAdapter`).
//
// STRICT COMPLIANCE: ZERO hardcoded adult site domains or URLs.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'nsfw_adapter_helpers.dart';
import 'nsfw_online_models.dart';

/// Supported Iwara-compatible feed sort modes.
enum NsfwIwaraSort {
  date('date'),
  trending('trending'),
  popularity('popularity'),
  views('views'),
  likes('likes'),
  following('following');

  const NsfwIwaraSort(this.wireValue);

  final String wireValue;
}

/// Supported Iwara-compatible rating filters.
enum NsfwIwaraRating {
  all('all'),
  ecchi('ecchi'),
  general('general');

  const NsfwIwaraRating(this.wireValue);

  final String wireValue;
}

/// Creator profile metadata returned by `/profile/<username>`.
@immutable
class NsfwCreatorProfile {
  const NsfwCreatorProfile({
    required this.userId,
    required this.username,
    required this.displayName,
    this.avatarUrl,
    this.headerUrl,
    this.bio,
    this.followersCount = 0,
    this.followingCount = 0,
    this.videosCount = 0,
    this.following = false,
    this.premium = false,
  });

  final String userId;
  final String username;
  final String displayName;
  final String? avatarUrl;
  final String? headerUrl;
  final String? bio;
  final int followersCount;
  final int followingCount;
  final int videosCount;
  final bool following;
  final bool premium;

  NsfwCreatorProfile copyWith({
    bool? following,
    int? followersCount,
    int? videosCount,
  }) => NsfwCreatorProfile(
    userId: userId,
    username: username,
    displayName: displayName,
    avatarUrl: avatarUrl,
    headerUrl: headerUrl,
    bio: bio,
    followersCount: followersCount ?? this.followersCount,
    followingCount: followingCount,
    videosCount: videosCount ?? this.videosCount,
    following: following ?? this.following,
    premium: premium,
  );
}

/// Single comment entry returned by `/video/<id>/comments`.
@immutable
class NsfwVideoComment {
  const NsfwVideoComment({
    required this.id,
    required this.authorName,
    this.authorUsername,
    this.authorId,
    required this.body,
    this.createdAt,
    this.numReplies = 0,
  });

  final String id;
  final String authorName;
  final String? authorUsername;
  final String? authorId;
  final String body;
  final String? createdAt;
  final int numReplies;
}

/// Paginated comments page.
@immutable
class NsfwCommentsPage {
  const NsfwCommentsPage({
    this.comments = const [],
    this.page = 1,
    this.total,
    this.hasMore = false,
  });

  final List<NsfwVideoComment> comments;
  final int page;
  final int? total;
  final bool hasMore;
}

/// Pure-Dart RFC 3174 SHA-1 hex digest (lowercase 40-char hex), avoiding any
/// external crypto dependency for `X-Version` header calculation.
String computeIwaraSha1Hex(String input) {
  final bytes = utf8.encode(input);
  final bitLength = bytes.length * 8;
  final padZeroCount = (55 - (bytes.length % 64) + 64) % 64;
  final padded = Uint8List(bytes.length + 1 + padZeroCount + 8);
  padded.setRange(0, bytes.length, bytes);
  padded[bytes.length] = 0x80;
  final lenOffset = padded.length - 8;
  final view = ByteData.sublistView(padded);
  view.setUint32(lenOffset, (bitLength ~/ 0x100000000) & 0xffffffff, Endian.big);
  view.setUint32(lenOffset + 4, bitLength & 0xffffffff, Endian.big);

  var h0 = 0x67452301;
  var h1 = 0xefcdab89;
  var h2 = 0x98badcfe;
  var h3 = 0x10325476;
  var h4 = 0xc3d2e1f0;

  final w = Uint32List(80);
  int rotl(int x, int n) => ((x << n) | (x >>> (32 - n))) & 0xffffffff;

  for (var chunk = 0; chunk < padded.length; chunk += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = view.getUint32(chunk + i * 4, Endian.big);
    }
    for (var i = 16; i < 80; i++) {
      w[i] = rotl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    }
    var a = h0;
    var b = h1;
    var c = h2;
    var d = h3;
    var e = h4;

    for (var i = 0; i < 80; i++) {
      int f;
      int k;
      if (i < 20) {
        f = (b & c) | ((~b & 0xffffffff) & d);
        k = 0x5a827999;
      } else if (i < 40) {
        f = b ^ c ^ d;
        k = 0x6ed9eba1;
      } else if (i < 60) {
        f = (b & c) | (b & d) | (c & d);
        k = 0x8f1bbcdc;
      } else {
        f = b ^ c ^ d;
        k = 0xca62c1d6;
      }
      final temp = (rotl(a, 5) + f + e + k + w[i]) & 0xffffffff;
      e = d;
      d = c;
      c = rotl(b, 30);
      b = a;
      a = temp;
    }

    h0 = (h0 + a) & 0xffffffff;
    h1 = (h1 + b) & 0xffffffff;
    h2 = (h2 + c) & 0xffffffff;
    h3 = (h3 + d) & 0xffffffff;
    h4 = (h4 + e) & 0xffffffff;
  }

  String hex32(int v) => v.toRadixString(16).padLeft(8, '0');
  return '${hex32(h0)}${hex32(h1)}${hex32(h2)}${hex32(h3)}${hex32(h4)}';
}

/// Shared JSON payload parsers for Iwara-compatible API responses.
abstract final class NsfwIwaraParser {
  static NsfwPageResult parseVideoPage(
    NsfwSourceConfig config,
    dynamic decoded, {
    required int requestedPage,
    required int requestedLimit,
  }) {
    if (decoded is! Map) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Iwara listing response is not a JSON object.',
      );
    }
    final rawResults = decoded['results'];
    if (rawResults is! List) {
      throw const NsfwSourceFailure(
        code: NsfwSourceFailureCode.parseError,
        message: 'Iwara listing response missing results array.',
      );
    }
    final items = rawResults
        .whereType<Map>()
        .map((m) => parseVideoSummary(config, Map<String, dynamic>.from(m)))
        .toList(growable: false);
    final apiPage = nsfwParseInt(decoded['page']) ?? (requestedPage - 1);
    final effectiveLimit = nsfwParseInt(decoded['limit']) ?? requestedLimit;
    final rawCount = nsfwParseInt(decoded['count']);

    // Iwara commonly returns count == (page + 1) * limit + 1 as a hasMore sentinel.
    final isSentinel =
        rawCount != null &&
        items.length >= effectiveLimit &&
        rawCount == (apiPage + 1) * effectiveLimit + 1;
    final bool hasMore;
    if (items.isEmpty) {
      hasMore = false;
    } else if (isSentinel) {
      hasMore = true;
    } else if (rawCount != null) {
      hasMore = (apiPage + 1) * effectiveLimit < rawCount;
    } else {
      hasMore = items.length >= effectiveLimit;
    }

    return NsfwPageResult(
      items: items,
      page: apiPage + 1,
      hasMore: hasMore,
      total: isSentinel ? null : rawCount,
    );
  }

  static NsfwVideoSummary parseVideoSummary(
    NsfwSourceConfig config,
    Map<String, dynamic> raw, {
    NsfwVideoSummary? fallback,
  }) {
    final id = (raw['id'] ?? fallback?.itemId ?? '').toString().trim();
    final title = (raw['title'] ?? fallback?.title ?? id).toString().trim();
    final user = raw['user'] is Map
        ? Map<String, dynamic>.from(raw['user'] as Map)
        : const <String, dynamic>{};
    final file = raw['file'] is Map
        ? Map<String, dynamic>.from(raw['file'] as Map)
        : const <String, dynamic>{};
    final creatorId = nsfwOptStr(user['id']) ?? fallback?.creatorId;
    final creatorUsername =
        nsfwOptStr(user['username']) ?? fallback?.creatorUsername;
    final creatorName =
        nsfwOptStr(user['name']) ??
        creatorUsername ??
        fallback?.creatorName;

    final tags = <String>[];
    if (raw['tags'] is List) {
      for (final t in raw['tags'] as List) {
        if (t is String && t.trim().isNotEmpty) {
          tags.add(t.trim());
        } else if (t is Map) {
          final idVal = nsfwOptStr(t['id'] ?? t['name']);
          if (idVal != null) tags.add(idVal);
        }
      }
    }

    final cover =
        normalizeProtocolRelative(
          config.baseUrl,
          nsfwOptStr(
            raw['thumbnailUrl'] ??
                raw['coverUrl'] ??
                file['thumbnailUrl'] ??
                file['coverUrl'],
          ),
        ) ??
        _deriveFileThumbnailUrl(config, file, raw['thumbnail']) ??
        fallback?.coverUrl;

    final rating = nsfwOptStr(raw['rating']) ?? fallback?.rating;
    final duration =
        nsfwParseDurationSec(file['duration'] ?? raw['duration']) ??
        fallback?.durationSec;
    final likesCount =
        nsfwParseInt(raw['numLikes'] ?? raw['likes']) ?? fallback?.likesCount;
    final viewsCount =
        nsfwParseInt(raw['numViews'] ?? raw['views']) ?? fallback?.viewsCount;

    return NsfwVideoSummary(
      sourceId: config.id,
      itemId: id.isEmpty ? '${title.hashCode}' : id,
      title: title.isEmpty ? id : title,
      coverUrl: cover,
      posterUrl: cover,
      durationSec: duration,
      releaseDate:
          nsfwExtractDate(nsfwOptStr(raw['createdAt'])) ??
          fallback?.releaseDate,
      actors: [
        if (creatorName != null && creatorName.isNotEmpty) creatorName,
      ],
      tags: tags.isNotEmpty ? tags : (fallback?.tags ?? const []),
      qualityBadge: rating != null && rating.toLowerCase() == 'ecchi'
          ? 'ECCHI'
          : (fallback?.qualityBadge),
      creatorId: creatorId,
      creatorUsername: creatorUsername,
      creatorName: creatorName,
      rating: rating,
      likesCount: likesCount,
      viewsCount: viewsCount,
    );
  }

  static NsfwCreatorProfile parseCreatorUser(
    NsfwSourceConfig config,
    Map<String, dynamic> user,
  ) {
    final userId = (user['id'] ?? '').toString().trim();
    final username = (user['username'] ?? userId).toString().trim();
    final displayName = (user['name'] ?? username).toString().trim();
    return NsfwCreatorProfile(
      userId: userId,
      username: username,
      displayName: displayName,
      avatarUrl: extractMediaUrl(config, user['avatar']),
      following: user['following'] == true,
      premium: user['premium'] == true,
    );
  }

  static String? extractMediaUrl(NsfwSourceConfig config, dynamic media) {
    if (media is String) {
      return normalizeProtocolRelative(config.baseUrl, nsfwOptStr(media));
    }
    if (media is Map) {
      final direct = nsfwOptStr(media['url'] ?? media['src']);
      if (direct != null) {
        return normalizeProtocolRelative(config.baseUrl, direct);
      }
      final id = nsfwOptStr(media['id']);
      final name = nsfwOptStr(media['name']);
      if (id != null && name != null) {
        final mediaBase =
            nsfwOptStr(config.customHeaders['X-Media-Base']) ?? config.baseUrl;
        final base = mediaBase.replaceAll(RegExp(r'/+$'), '');
        return '$base/image/avatar/$id/$name';
      }
    }
    return null;
  }

  static String? _deriveFileThumbnailUrl(
    NsfwSourceConfig config,
    Map<String, dynamic> file,
    dynamic thumbIndexRaw,
  ) {
    final fileId = nsfwOptStr(file['id']);
    if (fileId == null) return null;
    final mediaBase = nsfwOptStr(config.customHeaders['X-Media-Base']);
    if (mediaBase == null) return null;
    final idx = (nsfwParseInt(thumbIndexRaw) ?? 0).clamp(0, 11);
    final padded = idx.toString().padLeft(2, '0');
    final base = mediaBase.replaceAll(RegExp(r'/+$'), '');
    return '$base/image/thumbnail/$fileId/thumbnail-$padded.jpg';
  }

  static String? normalizeProtocolRelative(String baseUrl, String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final trimmed = raw.trim();
    if (trimmed.startsWith('//')) {
      final base = Uri.tryParse(baseUrl.trim());
      final scheme = (base != null && base.scheme.isNotEmpty)
          ? base.scheme
          : 'https';
      return '$scheme:$trimmed';
    }
    return nsfwResolveUrl(baseUrl, trimmed);
  }
}
