// Immutable data models for IPTV Live TV channels, playlists, and XMLTV EPG.
// Clean-room MPL-2.0 — zero bundled streams or third-party channel URLs.

import 'package:flutter/foundation.dart' show immutable;

/// Single parsed IPTV channel entry.
@immutable
class IptvChannel {
  const IptvChannel({
    required this.id,
    required this.playlistId,
    required this.name,
    required this.streamUrl,
    this.tvgId = '',
    this.tvgName = '',
    this.tvgLogo = '',
    this.tvgChno = '',
    this.group = 'General',
    this.catchup = '',
    this.catchupSource = '',
    this.catchupDays = 0,
    this.httpHeaders = const {},
  });

  final String id;
  final String playlistId;
  final String name;
  final String streamUrl;
  final String tvgId;
  final String tvgName;
  final String tvgLogo;
  final String tvgChno;
  final String group;
  final String catchup;
  final String catchupSource;
  final int catchupDays;
  final Map<String, String> httpHeaders;

  String get epgKey =>
      tvgId.isNotEmpty ? tvgId : (tvgName.isNotEmpty ? tvgName : name);

  Map<String, dynamic> toJson() => {
    'id': id,
    'playlistId': playlistId,
    'name': name,
    'streamUrl': streamUrl,
    if (tvgId.isNotEmpty) 'tvgId': tvgId,
    if (tvgName.isNotEmpty) 'tvgName': tvgName,
    if (tvgLogo.isNotEmpty) 'tvgLogo': tvgLogo,
    if (tvgChno.isNotEmpty) 'tvgChno': tvgChno,
    'group': group,
    if (catchup.isNotEmpty) 'catchup': catchup,
    if (catchupSource.isNotEmpty) 'catchupSource': catchupSource,
    if (catchupDays > 0) 'catchupDays': catchupDays,
    if (httpHeaders.isNotEmpty) 'httpHeaders': httpHeaders,
  };

  factory IptvChannel.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['httpHeaders'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        headers[entry.key.toString()] = entry.value.toString();
      }
    }
    return IptvChannel(
      id: (json['id'] ?? '').toString(),
      playlistId: (json['playlistId'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      streamUrl: (json['streamUrl'] ?? '').toString(),
      tvgId: (json['tvgId'] ?? '').toString(),
      tvgName: (json['tvgName'] ?? '').toString(),
      tvgLogo: (json['tvgLogo'] ?? '').toString(),
      tvgChno: (json['tvgChno'] ?? '').toString(),
      group: (json['group'] ?? 'General').toString(),
      catchup: (json['catchup'] ?? '').toString(),
      catchupSource: (json['catchupSource'] ?? '').toString(),
      catchupDays: (json['catchupDays'] as num?)?.toInt() ?? 0,
      httpHeaders: headers,
    );
  }
}

/// User-imported IPTV playlist record.
@immutable
class IptvPlaylistRecord {
  const IptvPlaylistRecord({
    required this.id,
    required this.name,
    required this.channels,
    this.sourceUrl,
    this.epgUrl,
    required this.updatedAtMs,
  });

  final String id;
  final String name;
  final List<IptvChannel> channels;
  final String? sourceUrl;
  final String? epgUrl;
  final int updatedAtMs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (sourceUrl != null && sourceUrl!.isNotEmpty) 'sourceUrl': sourceUrl,
    if (epgUrl != null && epgUrl!.isNotEmpty) 'epgUrl': epgUrl,
    'updatedAtMs': updatedAtMs,
    'channels': [for (final c in channels) c.toJson()],
  };

  factory IptvPlaylistRecord.fromJson(Map<String, dynamic> json) {
    final rawList = json['channels'] as List? ?? const [];
    return IptvPlaylistRecord(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? 'Playlist').toString(),
      sourceUrl: json['sourceUrl']?.toString(),
      epgUrl: json['epgUrl']?.toString(),
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      channels: [
        for (final item in rawList)
          if (item is Map<String, dynamic>) IptvChannel.fromJson(item),
      ],
    );
  }
}

/// Result of parsing an M3U/M3U8 playlist text.
@immutable
class ParsedIptvM3u {
  const ParsedIptvM3u({required this.channels, this.discoveredEpgUrl});

  final List<IptvChannel> channels;
  final String? discoveredEpgUrl;
}

/// Logical IPTV channel grouping multiple stream lines that share the same
/// normalized channel name across one or more M3U playlists (GAP-09).
@immutable
class IptvGroupedChannel {
  const IptvGroupedChannel({
    required this.normalizedKey,
    required this.primary,
    required this.lines,
  });

  /// Canonical normalized grouping key for this logical channel.
  final String normalizedKey;

  /// Primary representative channel (first encountered line).
  final IptvChannel primary;

  /// All distinct stream lines for this logical channel (`lines.first == primary`).
  final List<IptvChannel> lines;

  int get lineCount => lines.length;
  bool get hasMultipleLines => lines.length > 1;
}

/// Single XMLTV programme schedule slot.
@immutable
class IptvEpgProgram {
  const IptvEpgProgram({
    required this.channelId,
    required this.title,
    required this.start,
    required this.stop,
    this.description = '',
    this.category = '',
  });

  final String channelId;
  final String title;
  final DateTime start;
  final DateTime stop;
  final String description;
  final String category;

  double progressAt(DateTime now) {
    final totalMs = stop.millisecondsSinceEpoch - start.millisecondsSinceEpoch;
    if (totalMs <= 0) return 0;
    final elapsedMs = now.millisecondsSinceEpoch - start.millisecondsSinceEpoch;
    return (elapsedMs / totalMs).clamp(0.0, 1.0);
  }
}

/// Indexed XMLTV EPG schedule supporting fast now/next lookup.
@immutable
class IptvEpgSchedule {
  const IptvEpgSchedule({
    this.programsByChannel = const {},
    this.displayNameToChannelId = const {},
  });

  final Map<String, List<IptvEpgProgram>> programsByChannel;
  final Map<String, String> displayNameToChannelId;

  bool get isEmpty => programsByChannel.isEmpty;

  (IptvEpgProgram?, IptvEpgProgram?) nowAndNextForChannel(
    IptvChannel channel,
    DateTime now,
  ) {
    final keys = <String>[
      if (channel.tvgId.isNotEmpty) channel.tvgId,
      if (channel.tvgName.isNotEmpty) channel.tvgName,
      channel.name,
    ];
    for (final rawKey in keys) {
      final lower = rawKey.trim().toLowerCase();
      final mapped = displayNameToChannelId[lower] ?? rawKey.trim();
      final list = programsByChannel[mapped] ?? programsByChannel[lower];
      if (list != null && list.isNotEmpty) {
        return _lookupNowNext(list, now);
      }
    }
    return (null, null);
  }

  (IptvEpgProgram?, IptvEpgProgram?) nowAndNext(
    String channelId,
    DateTime now,
  ) {
    final key = channelId.trim();
    final list =
        programsByChannel[key] ??
        programsByChannel[key.toLowerCase()] ??
        programsByChannel[displayNameToChannelId[key.toLowerCase()] ?? ''];
    if (list == null || list.isEmpty) return (null, null);
    return _lookupNowNext(list, now);
  }

  (IptvEpgProgram?, IptvEpgProgram?) _lookupNowNext(
    List<IptvEpgProgram> list,
    DateTime now,
  ) {
    final nowUtc = now.toUtc();
    IptvEpgProgram? current;
    IptvEpgProgram? next;
    for (final prog in list) {
      if (!prog.start.isAfter(nowUtc) && prog.stop.isAfter(nowUtc)) {
        current = prog;
      } else if (prog.start.isAfter(nowUtc)) {
        next = prog;
        break;
      }
    }
    return (current, next);
  }
}

/// Complete IPTV hub state managed by Riverpod.
@immutable
class IptvState {
  const IptvState({
    this.playlists = const [],
    this.favoriteChannelIds = const {},
    this.epg = const IptvEpgSchedule(),
    this.isRefreshingEpg = false,
    this.epgError = '',
  });

  final List<IptvPlaylistRecord> playlists;
  final Set<String> favoriteChannelIds;
  final IptvEpgSchedule epg;
  final bool isRefreshingEpg;

  /// Last EPG refresh failure summary (empty when the last refresh succeeded).
  final String epgError;

  List<IptvChannel> get allChannels => [
    for (final p in playlists) ...p.channels,
  ];

  List<String> get groups {
    final set = <String>{};
    for (final ch in allChannels) {
      if (ch.group.trim().isNotEmpty) set.add(ch.group.trim());
    }
    return set.toList()..sort();
  }

  IptvState copyWith({
    List<IptvPlaylistRecord>? playlists,
    Set<String>? favoriteChannelIds,
    IptvEpgSchedule? epg,
    bool? isRefreshingEpg,
    String? epgError,
  }) => IptvState(
    playlists: playlists ?? this.playlists,
    favoriteChannelIds: favoriteChannelIds ?? this.favoriteChannelIds,
    epg: epg ?? this.epg,
    isRefreshingEpg: isRefreshingEpg ?? this.isRefreshingEpg,
    epgError: epgError ?? this.epgError,
  );
}
