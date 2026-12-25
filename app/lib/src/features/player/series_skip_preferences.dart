// GAP-01 Per-Series Custom Intro/Outro Skip Preferences & Segment Synthesis
// GAP-05 Per-Title / Per-Series Audio & Subtitle Track Memory
//
// Shared storage key contracts:
// - Per-series skip config: `'series_skip.<seriesId>'`
//   JSON: `{"introSec": 90, "outroSec": 90, "autoSkip": true, "autoNext": true}`
// - Per-series / per-title track memory: `'track_pref.<seriesOrItemKey>'`
//   JSON: `{"audioId": ..., "audioLang": ..., "audioTitle": ..., "subtitleId": ..., ...}`

import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;
import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import 'player_features.dart';
import 'player_track_selection.dart';

/// Per-series custom intro/outro skip durations & auto-next runtime config (GAP-01).
@immutable
class SeriesSkipPreference {
  const SeriesSkipPreference({
    this.introSec = 0,
    this.outroSec = 0,
    this.autoSkip = false,
    this.autoNext = true,
  });

  /// Custom intro length in seconds (`0` = disabled, `0..300`).
  final int introSec;

  /// Custom outro length in seconds (`0` = disabled, `0..300`).
  final int outroSec;

  /// Automatically skip custom/detected intro & outro segments after countdown.
  final bool autoSkip;

  /// Automatically advance to next episode when current episode finishes/outro ends.
  final bool autoNext;

  bool get hasCustomWindow => introSec > 0 || outroSec > 0;

  SeriesSkipPreference copyWith({
    int? introSec,
    int? outroSec,
    bool? autoSkip,
    bool? autoNext,
  }) => SeriesSkipPreference(
    introSec: (introSec ?? this.introSec).clamp(0, 300),
    outroSec: (outroSec ?? this.outroSec).clamp(0, 300),
    autoSkip: autoSkip ?? this.autoSkip,
    autoNext: autoNext ?? this.autoNext,
  );

  Map<String, dynamic> toJson() => {
    'introSec': introSec.clamp(0, 300),
    'outroSec': outroSec.clamp(0, 300),
    'autoSkip': autoSkip,
    'autoNext': autoNext,
  };

  factory SeriesSkipPreference.fromJson(Map<String, dynamic> json) =>
      SeriesSkipPreference(
        introSec: ((json['introSec'] as num?)?.round() ?? 0).clamp(0, 300),
        outroSec: ((json['outroSec'] as num?)?.round() ?? 0).clamp(0, 300),
        autoSkip: json['autoSkip'] == true,
        autoNext: json['autoNext'] is bool ? json['autoNext'] as bool : true,
      );

  /// Exact `FiraCoreService` setting key shared with `MediaDetailPage`.
  static String settingKeyForSeries(String seriesId) => 'series_skip.$seriesId';

  static Future<SeriesSkipPreference> load(
    FiraCoreService core,
    String? seriesId,
  ) async {
    final clean = (seriesId ?? '').trim();
    if (clean.isEmpty) return const SeriesSkipPreference();
    try {
      final raw = await core.getSetting(settingKeyForSeries(clean));
      if (raw == null || raw.trim().isEmpty) {
        return const SeriesSkipPreference();
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SeriesSkipPreference.fromJson(decoded);
      }
    } catch (_) {}
    return const SeriesSkipPreference();
  }

  Future<void> save(FiraCoreService core, String? seriesId) async {
    final clean = (seriesId ?? '').trim();
    if (clean.isEmpty) return;
    try {
      await core.setSetting(
        settingKeyForSeries(clean),
        jsonEncode(toJson()),
      );
    } catch (_) {}
  }

  @override
  bool operator ==(Object other) =>
      other is SeriesSkipPreference &&
      other.introSec == introSec &&
      other.outroSec == outroSec &&
      other.autoSkip == autoSkip &&
      other.autoNext == autoNext;

  @override
  int get hashCode => Object.hash(introSec, outroSec, autoSkip, autoNext);
}

/// Resolves the canonical `seriesId` string for `'series_skip.<seriesId>'`.
///
/// Prefers the series database ID (`parentId`) from the active [queue] item so
/// settings written from `MediaDetailPage` (`series_skip.<seriesId>`) match
/// seamlessly during episode playback.
String? resolveSeriesSkipKey({
  required FiraPlaybackTarget target,
  FiraPlaybackQueue? queue,
}) {
  if (queue != null && queue.items.isNotEmpty) {
    final safeIdx = queue.currentIndex.clamp(0, queue.items.length - 1);
    final current = queue.items[safeIdx];
    if (current.parentId != null && current.parentId! > 0) {
      return '${current.parentId}';
    }
    for (final item in queue.items) {
      if (item.parentId != null && item.parentId! > 0) {
        return '${item.parentId}';
      }
    }
  }
  final uid = target.itemUid.trim();
  final seriesMatch = RegExp(r'^series[:_/-](\d+)').firstMatch(uid);
  if (seriesMatch != null) return seriesMatch.group(1);
  if (target.itemId > 0) return '${target.itemId}';
  if (uid.isNotEmpty) return uid;
  return null;
}

/// Synthesizes custom per-series intro (`[0, introSec]`) and outro
/// (`[duration - outroSec, duration]`) skip windows whenever [existing]
/// (persisted or chapter-detected segments) does not already cover that kind.
List<FiraSkipSegment> synthesizeSeriesSkipSegments({
  required SeriesSkipPreference pref,
  required Duration totalDuration,
  List<FiraSkipSegment> existing = const [],
}) {
  if (!pref.hasCustomWindow) return List<FiraSkipSegment>.from(existing);

  final out = List<FiraSkipSegment>.from(existing);
  final hasIntro = out.any((s) => s.kind == FiraSkipSegmentKind.intro);
  final hasOutro = out.any((s) => s.kind == FiraSkipSegmentKind.outro);

  Duration introEnd = Duration.zero;
  if (!hasIntro && pref.introSec > 0) {
    var end = Duration(seconds: pref.introSec);
    if (totalDuration > Duration.zero) {
      final maxIntro = Duration(milliseconds: totalDuration.inMilliseconds ~/ 2);
      if (end > maxIntro) end = maxIntro;
    }
    if (end >= const Duration(seconds: 5)) {
      introEnd = end;
      out.add(
        FiraSkipSegment(
          kind: FiraSkipSegmentKind.intro,
          title: 'Intro (${end.inSeconds}s)',
          start: Duration.zero,
          end: end,
        ),
      );
    }
  } else if (hasIntro) {
    introEnd = out
        .firstWhere((s) => s.kind == FiraSkipSegmentKind.intro)
        .end;
  }

  if (!hasOutro &&
      pref.outroSec > 0 &&
      totalDuration > const Duration(seconds: 30)) {
    final outroSpan = Duration(seconds: pref.outroSec);
    final rawStart = totalDuration - outroSpan;
    final minAllowedStart = introEnd + const Duration(seconds: 10);
    if (rawStart > minAllowedStart && rawStart < totalDuration) {
      out.add(
        FiraSkipSegment(
          kind: FiraSkipSegmentKind.outro,
          title: 'Outro (${pref.outroSec}s)',
          start: rawStart,
          end: totalDuration,
        ),
      );
    }
  }

  return out;
}

/// Per-title / per-series remembered audio & subtitle track selection (GAP-05).
///
/// Persisted via `FiraCoreService.setSetting('track_pref.<seriesOrItemKey>', ...)`.
@immutable
class PlayerTrackMemory {
  const PlayerTrackMemory({
    this.audioId,
    this.audioLang,
    this.audioTitle,
    this.subtitleId,
    this.subtitleLang,
    this.subtitleTitle,
    this.audioDelaySec = 0.0,
    this.subDelaySec = 0.0,
  });

  final String? audioId;
  final String? audioLang;
  final String? audioTitle;
  final String? subtitleId;
  final String? subtitleLang;
  final String? subtitleTitle;
  final double audioDelaySec;
  final double subDelaySec;

  bool get hasAudioPref =>
      (audioId != null && audioId != 'auto' && audioId != 'no') ||
      (audioLang != null && audioLang!.trim().isNotEmpty) ||
      (audioTitle != null && audioTitle!.trim().isNotEmpty);

  bool get hasSubtitlePref =>
      subtitleId == 'no' ||
      (subtitleId != null && subtitleId != 'auto') ||
      (subtitleLang != null && subtitleLang!.trim().isNotEmpty) ||
      (subtitleTitle != null && subtitleTitle!.trim().isNotEmpty);

  Map<String, dynamic> toJson() => {
    'audioId': audioId,
    'audioLang': audioLang,
    'audioTitle': audioTitle,
    'subtitleId': subtitleId,
    'subtitleLang': subtitleLang,
    'subtitleTitle': subtitleTitle,
    'audioDelaySec': audioDelaySec,
    'subDelaySec': subDelaySec,
  };

  factory PlayerTrackMemory.fromJson(Map<String, dynamic> json) =>
      PlayerTrackMemory(
        audioId: json['audioId']?.toString(),
        audioLang: json['audioLang']?.toString(),
        audioTitle: json['audioTitle']?.toString(),
        subtitleId: json['subtitleId']?.toString(),
        subtitleLang: json['subtitleLang']?.toString(),
        subtitleTitle: json['subtitleTitle']?.toString(),
        audioDelaySec: (json['audioDelaySec'] is num)
            ? (json['audioDelaySec'] as num).toDouble()
            : 0.0,
        subDelaySec: (json['subDelaySec'] is num)
            ? (json['subDelaySec'] as num).toDouble()
            : 0.0,
      );

  static String settingKey(String seriesOrItemKey) =>
      'track_pref.$seriesOrItemKey';

  static Future<PlayerTrackMemory?> load(
    FiraCoreService core,
    String? seriesOrItemKey,
  ) async {
    final clean = (seriesOrItemKey ?? '').trim();
    if (clean.isEmpty) return null;
    try {
      final raw = await core.getSetting(settingKey(clean));
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return PlayerTrackMemory.fromJson(decoded);
      }
    } catch (_) {}
    return null;
  }

  Future<void> save(FiraCoreService core, String? seriesOrItemKey) async {
    final clean = (seriesOrItemKey ?? '').trim();
    if (clean.isEmpty) return;
    try {
      await core.setSetting(settingKey(clean), jsonEncode(toJson()));
    } catch (_) {}
  }
}

/// Resolves the canonical key for `'track_pref.<seriesOrItemKey>'`.
///
/// Episodes sharing a series `parentId` share `'series_<parentId>'` so track
/// selections automatically carry across episodes; standalone items fall back
/// to `target.itemUid` or `'item_<itemId>'`.
String? resolveTrackMemoryKey({
  required FiraPlaybackTarget target,
  FiraPlaybackQueue? queue,
}) {
  if (queue != null && queue.items.isNotEmpty) {
    final safeIdx = queue.currentIndex.clamp(0, queue.items.length - 1);
    final current = queue.items[safeIdx];
    if (current.parentId != null && current.parentId! > 0) {
      return 'series_${current.parentId}';
    }
    for (final item in queue.items) {
      if (item.parentId != null && item.parentId! > 0) {
        return 'series_${item.parentId}';
      }
    }
  }
  final uid = target.itemUid.trim();
  if (uid.isNotEmpty) return uid;
  if (target.itemId > 0) return 'item_${target.itemId}';
  return null;
}

/// Matches a remembered audio track on resume or next episode:
/// 1) exact `id` + matching language (or exact `id` if language absent),
/// 2) matching `language` + `title`,
/// 3) matching `language` alias group (e.g. `jpn` <-> `ja`),
/// 4) exact `title` match.
AudioTrack? matchRememberedAudioTrack(
  List<AudioTrack> rawTracks,
  PlayerTrackMemory memory,
) {
  if (!memory.hasAudioPref) return null;
  final tracks = rawTracks.where((t) => t.id != 'auto' && t.id != 'no').toList();
  if (tracks.isEmpty) return null;

  final lang = memory.audioLang?.trim();
  final title = memory.audioTitle?.trim();
  final aliases = (lang != null && lang.isNotEmpty)
      ? languageAliasesForCode(lang)
      : const <String>[];

  // 1. Exact ID + matching language (or exact ID when no language recorded)
  if (memory.audioId != null) {
    final idMatch = tracks.where((t) => t.id == memory.audioId).firstOrNull;
    if (idMatch != null) {
      if (aliases.isEmpty ||
          trackMatchesLanguage(idMatch.language, idMatch.title, aliases)) {
        return idMatch;
      }
    }
  }

  // 2. Language + Title match (robust across episode track reordering)
  if (aliases.isNotEmpty && title != null && title.isNotEmpty) {
    final lowerTitle = title.toLowerCase();
    final exactLangTitle = tracks
        .where(
          (t) =>
              trackMatchesLanguage(t.language, t.title, aliases) &&
              (t.title ?? '').trim().toLowerCase() == lowerTitle,
        )
        .firstOrNull;
    if (exactLangTitle != null) return exactLangTitle;
  }

  // 3. Language alias match
  if (aliases.isNotEmpty) {
    final langMatch = tracks
        .where((t) => trackMatchesLanguage(t.language, t.title, aliases))
        .firstOrNull;
    if (langMatch != null) return langMatch;
  }

  // 4. Title-only fallback
  if (title != null && title.isNotEmpty) {
    final lowerTitle = title.toLowerCase();
    final titleMatch = tracks
        .where((t) => (t.title ?? '').trim().toLowerCase() == lowerTitle)
        .firstOrNull;
    if (titleMatch != null) return titleMatch;
  }

  // 5. Fallback to exact ID if present
  if (memory.audioId != null) {
    return tracks.where((t) => t.id == memory.audioId).firstOrNull;
  }
  return null;
}

/// Matches a remembered subtitle track on resume or next episode.
/// Explicitly returns [SubtitleTrack.no()] when user turned subtitles off.
SubtitleTrack? matchRememberedSubtitleTrack(
  List<SubtitleTrack> rawTracks,
  PlayerTrackMemory memory,
) {
  if (!memory.hasSubtitlePref) return null;
  if (memory.subtitleId == 'no') return SubtitleTrack.no();

  final tracks =
      rawTracks.where((t) => t.id != 'auto' && t.id != 'no').toList();
  if (tracks.isEmpty) return null;

  final lang = memory.subtitleLang?.trim();
  final title = memory.subtitleTitle?.trim();
  final aliases = (lang != null && lang.isNotEmpty)
      ? languageAliasesForCode(lang)
      : const <String>[];

  // 1. Exact ID + matching language
  if (memory.subtitleId != null) {
    final idMatch = tracks.where((t) => t.id == memory.subtitleId).firstOrNull;
    if (idMatch != null) {
      if (aliases.isEmpty ||
          trackMatchesLanguage(idMatch.language, idMatch.title, aliases)) {
        return idMatch;
      }
    }
  }

  // 2. Language + Title match
  if (aliases.isNotEmpty && title != null && title.isNotEmpty) {
    final lowerTitle = title.toLowerCase();
    final exactLangTitle = tracks
        .where(
          (t) =>
              trackMatchesLanguage(t.language, t.title, aliases) &&
              (t.title ?? '').trim().toLowerCase() == lowerTitle,
        )
        .firstOrNull;
    if (exactLangTitle != null) return exactLangTitle;
  }

  // 3. Language alias match (prefer non-SDH/non-forced unless title hinted)
  if (aliases.isNotEmpty) {
    final matches = tracks
        .where((t) => trackMatchesLanguage(t.language, t.title, aliases))
        .toList();
    if (matches.isNotEmpty) {
      final wantForced = isForcedTrackHint(title);
      final wantSdh = isSdhTrackHint(title);
      matches.sort((a, b) {
        int score(SubtitleTrack t) {
          var s = 0;
          if (isForcedTrackHint(t.title) == wantForced) s += 10;
          if (isSdhTrackHint(t.title) == wantSdh) s += 10;
          return s;
        }
        return score(b).compareTo(score(a));
      });
      return matches.first;
    }
  }

  // 4. Title-only match
  if (title != null && title.isNotEmpty) {
    final lowerTitle = title.toLowerCase();
    final titleMatch = tracks
        .where((t) => (t.title ?? '').trim().toLowerCase() == lowerTitle)
        .firstOrNull;
    if (titleMatch != null) return titleMatch;
  }

  // 5. Fallback to exact ID
  if (memory.subtitleId != null) {
    return tracks.where((t) => t.id == memory.subtitleId).firstOrNull;
  }
  return null;
}
