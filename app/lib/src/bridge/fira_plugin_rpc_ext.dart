// Zero-FRB JSON RPC extensions for Plugin API 1.4 (Gallery, Settings, Process
// Grants, GLSL Shader Packs, Keychain NSFW Secrets) and Cinema Discovery Hub
// (TMDB Trending, Upcoming, Trailers with local library cross-match).

import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fira_core_service.dart';

const String kQueryPluginGalleryPrefix = '__fira_query__:plugin:gallery:';
const String kQueryPluginSettingsGetPrefix =
    '__fira_query__:plugin:settings:get:';
const String kQueryPluginShaderPacks = '__fira_query__:plugin:shader_packs:';
const String kQueryPluginNsfwSecretsGet =
    '__fira_query__:plugin:nsfw_secrets:get';

const String kCmdPluginSettingsSet = '__fira_cmd__:plugin:settings:set:';
const String kCmdPluginProcessGrant = '__fira_cmd__:plugin:process_grant:';
const String kCmdPluginShaderInstall = '__fira_cmd__:plugin:shader_install:';
const String kCmdPluginInstallBuiltin = '__fira_cmd__:plugin:install_builtin:';
const String kCmdPluginNsfwSecretsSet = '__fira_cmd__:plugin:nsfw_secrets:set';
const String kCmdResultPluginPrefix = '__fira_cmd_result__:plugin:';

const String kQueryDiscoverTrendingPrefix = '__fira_query__:discover:trending:';
const String kQueryDiscoverUpcomingPrefix = '__fira_query__:discover:upcoming:';
const String kQueryDiscoverVideosPrefix = '__fira_query__:discover:videos:';

/// Built-in first-party gallery entry returned by `__fira_query__:plugin:gallery:`.
@immutable
class FiraPluginGalleryItem {
  const FiraPluginGalleryItem({
    required this.id,
    required this.name,
    required this.version,
    required this.description,
    required this.runtime,
    required this.kinds,
    required this.capabilities,
    required this.domains,
    required this.processes,
    required this.desktopOnly,
    required this.appStoreSafe,
    required this.hasSettings,
    required this.author,
    this.homepage,
    required this.installed,
  });

  final String id;
  final String name;
  final String version;
  final String description;
  final String runtime;
  final List<String> kinds;
  final List<String> capabilities;
  final List<String> domains;
  final List<String> processes;
  final bool desktopOnly;
  final bool appStoreSafe;
  final bool hasSettings;
  final String author;
  final String? homepage;
  final bool installed;

  factory FiraPluginGalleryItem.fromJson(Map<String, dynamic> json) =>
      FiraPluginGalleryItem(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        version: json['version']?.toString() ?? '1.0.0',
        description: json['description']?.toString() ?? '',
        runtime: json['runtime']?.toString() ?? 'js',
        kinds: [
          for (final k in (json['kinds'] as List? ?? const [])) k.toString(),
        ],
        capabilities: [
          for (final c in (json['capabilities'] as List? ?? const []))
            c.toString(),
        ],
        domains: [
          for (final d in (json['domains'] as List? ?? const [])) d.toString(),
        ],
        processes: [
          for (final p in (json['processes'] as List? ?? const []))
            p.toString(),
        ],
        desktopOnly: json['desktopOnly'] == true,
        appStoreSafe: json['appStoreSafe'] == true,
        hasSettings: json['hasSettings'] == true,
        author: json['author']?.toString() ?? '',
        homepage: json['homepage']?.toString(),
        installed: json['installed'] == true,
      );
}

/// Single plugin setting field descriptor + current value (never contains plaintext secrets).
@immutable
class FiraPluginSettingField {
  const FiraPluginSettingField({
    required this.key,
    required this.type,
    required this.label,
    this.help,
    this.defaultValue,
    this.options = const [],
    this.value,
    this.hasSecret = false,
  });

  final String key;
  final String type; // string | password | boolean | select
  final String label;
  final String? help;
  final Object? defaultValue;
  final List<String> options;
  final Object? value;
  final bool hasSecret;

  bool get isPassword => type == 'password';

  factory FiraPluginSettingField.fromJson(Map<String, dynamic> json) =>
      FiraPluginSettingField(
        key: json['key']?.toString() ?? '',
        type: json['type']?.toString() ?? 'string',
        label: json['label']?.toString() ?? '',
        help: json['help']?.toString(),
        defaultValue: json['default'],
        options: [
          for (final o in (json['options'] as List? ?? const [])) o.toString(),
        ],
        value: json['value'],
        hasSecret: json['hasSecret'] == true,
      );
}

/// Complete settings, permissions, and trust snapshot for a single installed plugin.
@immutable
class FiraPluginSettingsSnapshot {
  const FiraPluginSettingsSnapshot({
    required this.pluginId,
    required this.name,
    required this.version,
    required this.runtime,
    required this.trustLevel,
    required this.verified,
    required this.domains,
    required this.declaredProcesses,
    required this.grantedProcesses,
    required this.allowLoopback,
    required this.settings,
  });

  final String pluginId;
  final String name;
  final String version;
  final String runtime;
  final String trustLevel; // official | self_signed | unsigned
  final bool verified;
  final List<String> domains;
  final List<String> declaredProcesses;
  final List<String> grantedProcesses;
  final bool allowLoopback;
  final List<FiraPluginSettingField> settings;

  factory FiraPluginSettingsSnapshot.fromJson(Map<String, dynamic> json) =>
      FiraPluginSettingsSnapshot(
        pluginId: json['pluginId']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        version: json['version']?.toString() ?? '1.0.0',
        runtime: json['runtime']?.toString() ?? 'none',
        trustLevel: json['trustLevel']?.toString() ?? 'unsigned',
        verified: json['verified'] == true,
        domains: [
          for (final d in (json['domains'] as List? ?? const [])) d.toString(),
        ],
        declaredProcesses: [
          for (final p in (json['declaredProcesses'] as List? ?? const []))
            p.toString(),
        ],
        grantedProcesses: [
          for (final p in (json['grantedProcesses'] as List? ?? const []))
            p.toString(),
        ],
        allowLoopback: json['allowLoopback'] == true,
        settings: [
          for (final s in (json['settings'] as List? ?? const []))
            if (s is Map<String, dynamic>) FiraPluginSettingField.fromJson(s),
        ],
      );
}

/// Single installed `.glsl` file inside a Shader plugin pack.
@immutable
class FiraInstalledShaderFile {
  const FiraInstalledShaderFile({
    required this.name,
    required this.path,
    this.desc,
    this.hooks = const [],
    this.sizeBytes = 0,
  });

  final String name;
  final String path;
  final String? desc;
  final List<String> hooks;
  final int sizeBytes;

  factory FiraInstalledShaderFile.fromJson(Map<String, dynamic> json) =>
      FiraInstalledShaderFile(
        name: json['name']?.toString() ?? '',
        path: json['path']?.toString() ?? '',
        desc: json['desc']?.toString(),
        hooks: [
          for (final h in (json['hooks'] as List? ?? const [])) h.toString(),
        ],
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      );
}

/// Installed `PluginKind::Shader` pack metadata.
@immutable
class FiraInstalledShaderPack {
  const FiraInstalledShaderPack({
    required this.pluginId,
    required this.name,
    required this.version,
    required this.enabled,
    required this.files,
  });

  final String pluginId;
  final String name;
  final String version;
  final bool enabled;
  final List<FiraInstalledShaderFile> files;

  factory FiraInstalledShaderPack.fromJson(Map<String, dynamic> json) =>
      FiraInstalledShaderPack(
        pluginId: json['pluginId']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        version: json['version']?.toString() ?? '1.0.0',
        enabled: json['enabled'] == true,
        files: [
          for (final f in (json['files'] as List? ?? const []))
            if (f is Map<String, dynamic>) FiraInstalledShaderFile.fromJson(f),
        ],
      );
}

/// Cinema Discovery Hub card enriched with local SQLite library cross-match.
@immutable
class FiraDiscoverMediaCard {
  const FiraDiscoverMediaCard({
    required this.tmdbId,
    required this.mediaType,
    required this.title,
    this.originalTitle,
    this.year,
    this.releaseDate,
    this.overview,
    this.rating,
    this.posterUrl,
    this.backdropUrl,
    this.genreIds = const [],
    this.inLibraryItemId,
    this.inLibraryTitle,
  });

  final int tmdbId;
  final String mediaType; // movie | tv
  final String title;
  final String? originalTitle;
  final int? year;
  final String? releaseDate;
  final String? overview;
  final double? rating;
  final String? posterUrl;
  final String? backdropUrl;
  final List<int> genreIds;
  final int? inLibraryItemId;
  final String? inLibraryTitle;

  bool get isInLibrary => inLibraryItemId != null && inLibraryItemId! > 0;
  String get watchlistKey => '$mediaType:$tmdbId';

  Map<String, dynamic> toJson() => {
    'tmdbId': tmdbId,
    'mediaType': mediaType,
    'title': title,
    if (originalTitle != null) 'originalTitle': originalTitle,
    if (year != null) 'year': year,
    if (releaseDate != null) 'releaseDate': releaseDate,
    if (overview != null) 'overview': overview,
    if (rating != null) 'rating': rating,
    if (posterUrl != null) 'posterUrl': posterUrl,
    if (backdropUrl != null) 'backdropUrl': backdropUrl,
    if (genreIds.isNotEmpty) 'genreIds': genreIds,
    if (inLibraryItemId != null) 'inLibraryItemId': inLibraryItemId,
    if (inLibraryTitle != null) 'inLibraryTitle': inLibraryTitle,
  };

  factory FiraDiscoverMediaCard.fromJson(Map<String, dynamic> json) =>
      FiraDiscoverMediaCard(
        tmdbId: (json['tmdbId'] as num?)?.toInt() ?? 0,
        mediaType: json['mediaType']?.toString() ?? 'movie',
        title: json['title']?.toString() ?? '',
        originalTitle: json['originalTitle']?.toString(),
        year: (json['year'] as num?)?.toInt(),
        releaseDate: json['releaseDate']?.toString(),
        overview: json['overview']?.toString(),
        rating: (json['rating'] as num?)?.toDouble(),
        posterUrl: json['posterUrl']?.toString(),
        backdropUrl: json['backdropUrl']?.toString(),
        genreIds: [
          for (final g in (json['genreIds'] as List? ?? const []))
            if (g is num) g.toInt(),
        ],
        inLibraryItemId: (json['inLibraryItemId'] as num?)?.toInt(),
        inLibraryTitle: json['inLibraryTitle']?.toString(),
      );
}

/// Envelope returned by `__fira_query__:discover:{trending,upcoming}:`.
@immutable
class FiraDiscoverFeedResponse {
  const FiraDiscoverFeedResponse({
    this.configured = false,
    this.items = const [],
    this.error,
  });

  final bool configured;
  final List<FiraDiscoverMediaCard> items;
  final String? error;

  factory FiraDiscoverFeedResponse.fromJson(Map<String, dynamic> json) =>
      FiraDiscoverFeedResponse(
        configured: json['configured'] == true,
        items: [
          for (final item in (json['items'] as List? ?? const []))
            if (item is Map<String, dynamic>)
              FiraDiscoverMediaCard.fromJson(item),
        ],
        error: json['error']?.toString(),
      );
}

/// Official TMDB trailer / teaser video item.
@immutable
class FiraDiscoverVideoItem {
  const FiraDiscoverVideoItem({
    required this.id,
    required this.key,
    required this.name,
    required this.site,
    required this.videoType,
    required this.official,
    this.publishedAt,
    this.url,
  });

  final String id;
  final String key;
  final String name;
  final String site;
  final String videoType;
  final bool official;
  final String? publishedAt;
  final String? url;

  factory FiraDiscoverVideoItem.fromJson(Map<String, dynamic> json) =>
      FiraDiscoverVideoItem(
        id: json['id']?.toString() ?? '',
        key: json['key']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        site: json['site']?.toString() ?? '',
        videoType: json['videoType']?.toString() ?? '',
        official: json['official'] == true,
        publishedAt: json['publishedAt']?.toString(),
        url: json['url']?.toString(),
      );
}

/// Envelope returned by `__fira_query__:discover:videos:`.
@immutable
class FiraDiscoverVideosResponse {
  const FiraDiscoverVideosResponse({
    this.configured = false,
    this.videos = const [],
    this.error,
  });

  final bool configured;
  final List<FiraDiscoverVideoItem> videos;
  final String? error;

  factory FiraDiscoverVideosResponse.fromJson(Map<String, dynamic> json) =>
      FiraDiscoverVideosResponse(
        configured: json['configured'] == true,
        videos: [
          for (final v in (json['videos'] as List? ?? const []))
            if (v is Map<String, dynamic>) FiraDiscoverVideoItem.fromJson(v),
        ],
        error: json['error']?.toString(),
      );
}

int _pluginRpcSeq = 0;

String _nextPluginRpcReqId() {
  _pluginRpcSeq++;
  return 'plg_${DateTime.now().microsecondsSinceEpoch}_$_pluginRpcSeq';
}

extension FiraPluginRpcExt on FiraCoreService {
  /// Lists curated opt-in first-party plugins for [channel] (`open_source` | `app_store`).
  Future<List<FiraPluginGalleryItem>> pluginGalleryForChannel(
    String channel,
  ) async {
    final raw = await getSetting('$kQueryPluginGalleryPrefix$channel');
    if (raw == null || raw.trim().isEmpty) return const [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [
      for (final item in decoded)
        if (item is Map<String, dynamic>) FiraPluginGalleryItem.fromJson(item),
    ];
  }

  /// Installs a first-party gallery plugin subject to [channel] compliance checks.
  Future<FiraPluginInfo> pluginInstallBuiltin(
    String pluginId, {
    required String channel,
  }) async {
    final reqId = _nextPluginRpcReqId();
    await setSetting(
      kCmdPluginInstallBuiltin,
      jsonEncode({
        'reqId': reqId,
        'pluginId': pluginId,
        'channel': channel,
      }),
    );
    final raw = await getSetting('$kCmdResultPluginPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) {
      throw StateError('Empty response installing builtin plugin $pluginId');
    }
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return FiraPluginInfo(
      id: map['id']?.toString() ?? pluginId,
      name: map['name']?.toString() ?? pluginId,
      version: map['version']?.toString() ?? '1.0.0',
      author: map['author']?.toString() ?? '',
      homepage: map['homepage']?.toString(),
      kinds: [
        for (final k in (map['kinds'] as List? ?? const [])) k.toString(),
      ],
      runtime: map['runtime']?.toString() ?? 'js',
      enabled: map['enabled'] == true,
      capabilities: [
        for (final c in (map['capabilities'] as List? ?? const []))
          c.toString(),
      ],
      domains: [
        for (final d in (map['domains'] as List? ?? const [])) d.toString(),
      ],
      verified: map['verified'] == true,
      installedAt: (map['installedAt'] as num?)?.toInt() ?? 0,
      loadError: map['loadError']?.toString(),
    );
  }

  /// Reads settings schema, current values (excluding password plaintext),
  /// trust level, and permissions for [pluginId].
  Future<FiraPluginSettingsSnapshot> pluginGetSettings(String pluginId) async {
    final raw = await getSetting('$kQueryPluginSettingsGetPrefix$pluginId');
    if (raw == null || raw.trim().isEmpty) {
      throw StateError('Plugin settings not found for $pluginId');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw StateError('Invalid plugin settings payload for $pluginId');
    }
    return FiraPluginSettingsSnapshot.fromJson(decoded);
  }

  /// Updates persisted plugin settings (password fields route to OS keychain).
  Future<FiraPluginSettingsSnapshot> pluginUpdateSettings(
    String pluginId,
    Map<String, Object?> values, {
    List<String> clearKeys = const [],
  }) async {
    final reqId = _nextPluginRpcReqId();
    await setSetting(
      kCmdPluginSettingsSet,
      jsonEncode({
        'reqId': reqId,
        'pluginId': pluginId,
        'values': values,
        'clearKeys': clearKeys,
      }),
    );
    final raw = await getSetting('$kCmdResultPluginPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) {
      return pluginGetSettings(pluginId);
    }
    return FiraPluginSettingsSnapshot.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
  }

  /// Grants or revokes a declared desktop external process (e.g. `yt-dlp`).
  Future<FiraPluginSettingsSnapshot> pluginSetProcessGrant(
    String pluginId, {
    required String program,
    required bool granted,
  }) async {
    final reqId = _nextPluginRpcReqId();
    await setSetting(
      kCmdPluginProcessGrant,
      jsonEncode({
        'reqId': reqId,
        'pluginId': pluginId,
        'program': program,
        'granted': granted,
      }),
    );
    final raw = await getSetting('$kCmdResultPluginPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) {
      return pluginGetSettings(pluginId);
    }
    return FiraPluginSettingsSnapshot.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
  }

  /// Lists all installed custom GLSL shader packs (`PluginKind::Shader`).
  Future<List<FiraInstalledShaderPack>> pluginListShaderPacks() async {
    final raw = await getSetting(kQueryPluginShaderPacks);
    if (raw == null || raw.trim().isEmpty) return const [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [
      for (final item in decoded)
        if (item is Map<String, dynamic>)
          FiraInstalledShaderPack.fromJson(item),
    ];
  }

  /// Installs a validated `.glsl` shader pack (`<= 512 KiB` per file).
  Future<FiraInstalledShaderPack> pluginInstallShaderPack({
    required String name,
    required List<({String name, String content})> files,
    String? id,
  }) async {
    final reqId = _nextPluginRpcReqId();
    await setSetting(
      kCmdPluginShaderInstall,
      jsonEncode({
        'reqId': reqId,
        if (id != null && id.trim().isNotEmpty) 'id': id.trim(),
        'name': name.trim(),
        'files': [
          for (final f in files) {'name': f.name, 'content': f.content},
        ],
      }),
    );
    final raw = await getSetting('$kCmdResultPluginPrefix$reqId');
    if (raw == null || raw.trim().isEmpty) {
      throw StateError('Empty response installing shader pack');
    }
    return FiraInstalledShaderPack.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
  }

  /// Reads encrypted NSFW online source secrets from Rust OS keychain.
  Future<String?> pluginReadNsfwOnlineSecrets() =>
      getSetting(kQueryPluginNsfwSecretsGet);

  /// Writes or clears NSFW online source secrets in Rust OS keychain.
  Future<void> pluginWriteNsfwOnlineSecrets(String jsonPayload) =>
      setSetting(kCmdPluginNsfwSecretsSet, jsonPayload);

  /// Queries TMDB Trending movies/TV with local library cross-match (strictly SFW).
  Future<FiraDiscoverFeedResponse> discoverTrending({
    String mediaType = 'all',
    String timeWindow = 'week',
    int page = 1,
    String? language,
  }) async {
    final payload = jsonEncode({
      'mediaType': mediaType,
      'timeWindow': timeWindow,
      'page': page,
      if (language != null && language.isNotEmpty) 'language': language,
    });
    final raw = await getSetting('$kQueryDiscoverTrendingPrefix$payload');
    if (raw == null || raw.trim().isEmpty) {
      return const FiraDiscoverFeedResponse();
    }
    return FiraDiscoverFeedResponse.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
  }

  /// Queries TMDB Upcoming movies with local library cross-match (strictly SFW).
  Future<FiraDiscoverFeedResponse> discoverUpcoming({
    int page = 1,
    String? language,
  }) async {
    final payload = jsonEncode({
      'page': page,
      if (language != null && language.isNotEmpty) 'language': language,
    });
    final raw = await getSetting('$kQueryDiscoverUpcomingPrefix$payload');
    if (raw == null || raw.trim().isEmpty) {
      return const FiraDiscoverFeedResponse();
    }
    return FiraDiscoverFeedResponse.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
  }

  /// Queries TMDB official trailers/clips for a movie or TV show.
  Future<FiraDiscoverVideosResponse> discoverVideos({
    required String mediaType,
    required int tmdbId,
    String? language,
  }) async {
    final payload = jsonEncode({
      'mediaType': mediaType,
      'tmdbId': tmdbId,
      if (language != null && language.isNotEmpty) 'language': language,
    });
    final raw = await getSetting('$kQueryDiscoverVideosPrefix$payload');
    if (raw == null || raw.trim().isEmpty) {
      return const FiraDiscoverVideosResponse();
    }
    return FiraDiscoverVideosResponse.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
  }
}

final pluginGalleryProvider =
    FutureProvider.family<List<FiraPluginGalleryItem>, String>((
      ref,
      channel,
    ) async {
      ref.watch(libraryRefreshTickProvider);
      return ref.read(firaCoreProvider).pluginGalleryForChannel(channel);
    });

final installedShaderPacksProvider =
    FutureProvider<List<FiraInstalledShaderPack>>((ref) async {
      ref.watch(libraryRefreshTickProvider);
      return ref.read(firaCoreProvider).pluginListShaderPacks();
    });
