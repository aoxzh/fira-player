// Data models for Official Modular Plugin: Video Podcasts & RSS/OPML Feeds
// (`dev.fira.plugin.official-podcasts`, default OFF, App Store safe, zero bundled feeds).

import 'package:flutter/foundation.dart' show immutable;

/// Single video or audio episode parsed from an RSS 2.0 / Atom / MediaRSS feed.
@immutable
class PodcastEpisode {
  const PodcastEpisode({
    required this.id,
    required this.feedId,
    required this.title,
    required this.mediaUrl,
    this.description = '',
    this.mimeType = '',
    this.durationSec = 0,
    this.publishedAtMs = 0,
    this.artworkUrl = '',
  });

  final String id;
  final String feedId;
  final String title;
  final String mediaUrl;
  final String description;
  final String mimeType;
  final int durationSec;
  final int publishedAtMs;
  final String artworkUrl;

  /// True when the enclosure MIME type or URL indicates video content.
  bool get isVideo {
    final mime = mimeType.toLowerCase();
    if (mime.startsWith('video/')) return true;
    if (mime.contains('mpegurl') || mime.contains('dash+xml')) return true;
    final lower = mediaUrl.toLowerCase();
    return lower.contains('.mp4') ||
        lower.contains('.mkv') ||
        lower.contains('.webm') ||
        lower.contains('.mov') ||
        lower.contains('.m4v') ||
        lower.contains('.m3u8');
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'feedId': feedId,
    'title': title,
    'mediaUrl': mediaUrl,
    'description': description,
    'mimeType': mimeType,
    'durationSec': durationSec,
    'publishedAtMs': publishedAtMs,
    'artworkUrl': artworkUrl,
  };

  factory PodcastEpisode.fromJson(Map<String, dynamic> json) => PodcastEpisode(
    id: json['id']?.toString() ?? '',
    feedId: json['feedId']?.toString() ?? '',
    title: json['title']?.toString() ?? '',
    mediaUrl: json['mediaUrl']?.toString() ?? '',
    description: json['description']?.toString() ?? '',
    mimeType: json['mimeType']?.toString() ?? '',
    durationSec: (json['durationSec'] as num?)?.toInt() ?? 0,
    publishedAtMs: (json['publishedAtMs'] as num?)?.toInt() ?? 0,
    artworkUrl: json['artworkUrl']?.toString() ?? '',
  );
}

/// Subscribed RSS 2.0 / Atom video or audio podcast feed.
@immutable
class PodcastFeed {
  const PodcastFeed({
    required this.id,
    required this.title,
    required this.feedUrl,
    this.description = '',
    this.siteUrl = '',
    this.artworkUrl = '',
    this.author = '',
    this.allowLan = false,
    this.episodes = const [],
    this.updatedAtMs = 0,
  });

  final String id;
  final String title;
  final String feedUrl;
  final String description;
  final String siteUrl;
  final String artworkUrl;
  final String author;
  final bool allowLan;
  final List<PodcastEpisode> episodes;
  final int updatedAtMs;

  PodcastFeed copyWith({
    String? title,
    String? description,
    String? siteUrl,
    String? artworkUrl,
    String? author,
    bool? allowLan,
    List<PodcastEpisode>? episodes,
    int? updatedAtMs,
  }) => PodcastFeed(
    id: id,
    title: title ?? this.title,
    feedUrl: feedUrl,
    description: description ?? this.description,
    siteUrl: siteUrl ?? this.siteUrl,
    artworkUrl: artworkUrl ?? this.artworkUrl,
    author: author ?? this.author,
    allowLan: allowLan ?? this.allowLan,
    episodes: episodes ?? this.episodes,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'feedUrl': feedUrl,
    'description': description,
    'siteUrl': siteUrl,
    'artworkUrl': artworkUrl,
    'author': author,
    'allowLan': allowLan,
    'episodes': [for (final ep in episodes) ep.toJson()],
    'updatedAtMs': updatedAtMs,
  };

  factory PodcastFeed.fromJson(Map<String, dynamic> json) => PodcastFeed(
    id: json['id']?.toString() ?? '',
    title: json['title']?.toString() ?? '',
    feedUrl: json['feedUrl']?.toString() ?? '',
    description: json['description']?.toString() ?? '',
    siteUrl: json['siteUrl']?.toString() ?? '',
    artworkUrl: json['artworkUrl']?.toString() ?? '',
    author: json['author']?.toString() ?? '',
    allowLan: json['allowLan'] == true,
    episodes: [
      for (final raw in (json['episodes'] as List? ?? const []))
        if (raw is Map<String, dynamic>) PodcastEpisode.fromJson(raw),
    ],
    updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
  );
}

/// Local playback resume progress for a podcast episode.
@immutable
class PodcastEpisodeProgress {
  const PodcastEpisodeProgress({
    required this.episodeId,
    this.positionMs = 0,
    this.durationMs = 0,
    this.completed = false,
    this.updatedAtMs = 0,
  });

  final String episodeId;
  final int positionMs;
  final int durationMs;
  final bool completed;
  final int updatedAtMs;

  double get fraction =>
      durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;

  Map<String, dynamic> toJson() => {
    'episodeId': episodeId,
    'positionMs': positionMs,
    'durationMs': durationMs,
    'completed': completed,
    'updatedAtMs': updatedAtMs,
  };

  factory PodcastEpisodeProgress.fromJson(Map<String, dynamic> json) =>
      PodcastEpisodeProgress(
        episodeId: json['episodeId']?.toString() ?? '',
        positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        completed: json['completed'] == true,
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      );
}

/// OPML outline entry extracted from an `.opml` / `.xml` subscription bundle.
@immutable
class OpmlSubscriptionEntry {
  const OpmlSubscriptionEntry({
    required this.title,
    required this.feedUrl,
    this.siteUrl = '',
  });

  final String title;
  final String feedUrl;
  final String siteUrl;
}

/// Full Riverpod state for the Podcasts & RSS/OPML Feeds hub.
@immutable
class PodcastHubState {
  const PodcastHubState({
    this.feeds = const [],
    this.progressByEpisodeId = const {},
    this.refreshingFeedIds = const {},
    this.hydrated = false,
    this.lastError = '',
  });

  final List<PodcastFeed> feeds;
  final Map<String, PodcastEpisodeProgress> progressByEpisodeId;
  final Set<String> refreshingFeedIds;
  final bool hydrated;
  final String lastError;

  PodcastHubState copyWith({
    List<PodcastFeed>? feeds,
    Map<String, PodcastEpisodeProgress>? progressByEpisodeId,
    Set<String>? refreshingFeedIds,
    bool? hydrated,
    String? lastError,
  }) => PodcastHubState(
    feeds: feeds ?? this.feeds,
    progressByEpisodeId: progressByEpisodeId ?? this.progressByEpisodeId,
    refreshingFeedIds: refreshingFeedIds ?? this.refreshingFeedIds,
    hydrated: hydrated ?? this.hydrated,
    lastError: lastError ?? this.lastError,
  );
}
