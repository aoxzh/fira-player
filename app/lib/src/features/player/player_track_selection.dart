// Smart audio/subtitle track auto-selection, pre-selected track resolution,
// active chapter lookup, episode detection, and rich track picker metadata helpers.

import 'package:media_kit/media_kit.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import 'player_cinema_drawers.dart';
import 'player_engine.dart';
import 'player_features.dart';

/// Language alias groups used for matching ISO 639-1/639-2 codes and track titles.
List<String> languageAliasesForCode(String code) {
  final c = code.trim().toLowerCase().replaceAll('_', '-');
  if (c == 'zh-hant' || c == 'zh-tw' || c == 'zh-hk' || c == 'cht' || c == 'tc') {
    return const ['zh-tw', 'zh-hk', 'zh-hant', 'cht', 'tc', 'traditional', '繁', '繁体', '繁體'];
  }
  if (c.startsWith('zh') || c == 'chi' || c == 'zho' || c == 'chs' || c == 'sc') {
    return const ['zh-cn', 'zh-hans', 'zh', 'chi', 'zho', 'chs', 'sc', 'cmn', '简', '简体', '简中', '中文', '国语', '國語'];
  }
  if (c.startsWith('en') || c == 'eng') {
    return const ['en', 'eng', 'english', 'en-us', 'en-gb'];
  }
  if (c.startsWith('ja') || c == 'jpn') {
    return const ['ja', 'jpn', 'japanese', '日语', '日語', '日本語'];
  }
  if (c.startsWith('ko') || c == 'kor') {
    return const ['ko', 'kor', 'korean', '韩语', '韓語', '한국어'];
  }
  if (c.startsWith('fr') || c == 'fra' || c == 'fre') {
    return const ['fr', 'fra', 'fre', 'french', 'français'];
  }
  if (c.startsWith('de') || c == 'deu' || c == 'ger') {
    return const ['de', 'deu', 'ger', 'german', 'deutsch'];
  }
  if (c.startsWith('es') || c == 'spa') {
    return const ['es', 'spa', 'spanish', 'español'];
  }
  return [c];
}

String _normalizeLocalePref(String? appLocale) {
  final l = (appLocale ?? '').trim().toLowerCase().replaceAll('_', '-');
  if (l.isEmpty) return 'zh';
  if (l.contains('hant') || l.endsWith('-tw') || l.endsWith('-hk')) return 'zh-hant';
  if (l.startsWith('zh')) return 'zh';
  if (l.startsWith('ja')) return 'ja';
  if (l.startsWith('ko')) return 'ko';
  if (l.startsWith('fr')) return 'fr';
  if (l.startsWith('de')) return 'de';
  if (l.startsWith('es')) return 'es';
  if (l.startsWith('en')) return 'en';
  return 'en';
}

/// Checks whether a track's language/title matches any alias in [aliases].
bool trackMatchesLanguage(String? language, String? title, List<String> aliases) {
  final lang = (language ?? '').trim().toLowerCase().replaceAll('_', '-');
  final ttl = (title ?? '').trim().toLowerCase();
  for (final a in aliases) {
    if (lang.isNotEmpty && (lang == a || lang.startsWith('$a-'))) return true;
    if (a.length >= 2 && ttl.isNotEmpty) {
      if (RegExp('(^|[\\s\\[\\(\\.\\-_/])${RegExp.escape(a)}([\\s\\]\\)\\.\\-_/]|\$)').hasMatch(ttl) ||
          (a.codeUnitAt(0) > 127 && ttl.contains(a))) {
        return true;
      }
    }
  }
  return false;
}

final RegExp _forcedHintRe = RegExp(
  r'(^|[\s\[\(\.\-_/])(forced|signs|songs|signs\s*&\s*songs)([\s\]\)\.\-_/]|$)|强制|強制|屏幕字',
  caseSensitive: false,
);

final RegExp _sdhHintRe = RegExp(
  r'(^|[\s\[\(\.\-_/])(sdh|cc|hoh|hearing\s*impaired|closed\s*captions?)([\s\]\)\.\-_/]|$)|听障|聽障',
  caseSensitive: false,
);

final RegExp _defaultHintRe = RegExp(
  r'(^|[\s\[\(\.\-_/])(default|main)([\s\]\)\.\-_/]|$)|默认|默認',
  caseSensitive: false,
);

bool isForcedTrackHint(String? title, [String? extra]) {
  final combined = '${title ?? ''} ${extra ?? ''}'.trim();
  return combined.isNotEmpty && _forcedHintRe.hasMatch(combined);
}

bool isSdhTrackHint(String? title, [String? extra]) {
  final combined = '${title ?? ''} ${extra ?? ''}'.trim();
  return combined.isNotEmpty && _sdhHintRe.hasMatch(combined);
}

bool isDefaultTrackHint(String? title) {
  final t = (title ?? '').trim();
  return t.isNotEmpty && _defaultHintRe.hasMatch(t);
}

/// Resolves pre-selected audio/subtitle tracks passed from Media Detail Page.
///
/// Indices map onto selectable tracks (excluding synthetic `auto`/`no` entries).
/// `initialSubtitleIndex == -1` explicitly selects [SubtitleTrack.no()].
({AudioTrack? audio, SubtitleTrack? subtitle}) resolveInitialTrackSelection({
  required Tracks tracks,
  int? initialAudioIndex,
  int? initialSubtitleIndex,
}) {
  final selectableAudio = tracks.audio
      .where((t) => t.id != 'auto' && t.id != 'no')
      .toList();
  final selectableSubs = tracks.subtitle
      .where((t) => t.id != 'auto' && t.id != 'no')
      .toList();

  AudioTrack? audio;
  if (initialAudioIndex != null &&
      initialAudioIndex >= 0 &&
      initialAudioIndex < selectableAudio.length) {
    audio = selectableAudio[initialAudioIndex];
  }

  SubtitleTrack? subtitle;
  if (initialSubtitleIndex == -1) {
    subtitle = SubtitleTrack.no();
  } else if (initialSubtitleIndex != null &&
      initialSubtitleIndex >= 0 &&
      initialSubtitleIndex < selectableSubs.length) {
    subtitle = selectableSubs[initialSubtitleIndex];
  }
  return (audio: audio, subtitle: subtitle);
}

List<String> _targetSubtitleAliases(
  FiraSubtitleLanguagePref pref, {
  String? appLocale,
}) {
  return switch (pref) {
    FiraSubtitleLanguagePref.off => const [],
    FiraSubtitleLanguagePref.auto => languageAliasesForCode(
        _normalizeLocalePref(appLocale),
      ),
    FiraSubtitleLanguagePref.zh => languageAliasesForCode('zh'),
    FiraSubtitleLanguagePref.zhHant => languageAliasesForCode('zh-hant'),
    FiraSubtitleLanguagePref.en => languageAliasesForCode('en'),
    FiraSubtitleLanguagePref.ja => languageAliasesForCode('ja'),
    FiraSubtitleLanguagePref.ko => languageAliasesForCode('ko'),
    FiraSubtitleLanguagePref.fr => languageAliasesForCode('fr'),
    FiraSubtitleLanguagePref.de => languageAliasesForCode('de'),
    FiraSubtitleLanguagePref.es => languageAliasesForCode('es'),
  };
}

List<String> _targetAudioAliases(
  FiraAudioLanguagePref pref, {
  String? appLocale,
}) {
  return switch (pref) {
    FiraAudioLanguagePref.original => const [],
    FiraAudioLanguagePref.auto => languageAliasesForCode(
        _normalizeLocalePref(appLocale),
      ),
    FiraAudioLanguagePref.zh => languageAliasesForCode('zh'),
    FiraAudioLanguagePref.zhHant => languageAliasesForCode('zh-hant'),
    FiraAudioLanguagePref.en => languageAliasesForCode('en'),
    FiraAudioLanguagePref.ja => languageAliasesForCode('ja'),
    FiraAudioLanguagePref.ko => languageAliasesForCode('ko'),
    FiraAudioLanguagePref.fr => languageAliasesForCode('fr'),
    FiraAudioLanguagePref.de => languageAliasesForCode('de'),
    FiraAudioLanguagePref.es => languageAliasesForCode('es'),
  };
}

/// Selects the best external sidecar subtitle according to [PlayerEngineSettings],
/// replacing hardcoded Chinese-only `.startsWith('zh')` selection.
FiraExternalSubtitle? selectPreferredExternalSubtitle(
  List<FiraExternalSubtitle> subs,
  PlayerEngineSettings settings, {
  String? appLocale,
}) {
  if (subs.isEmpty) return null;
  if (settings.preferredSubtitleLanguage == FiraSubtitleLanguagePref.off) {
    if (!settings.autoSelectForcedSubtitles) return null;
    final localeAliases = languageAliasesForCode(_normalizeLocalePref(appLocale));
    final forcedMatch = subs.where(
      (s) =>
          isForcedTrackHint(s.title) &&
          trackMatchesLanguage(s.language, s.title, localeAliases),
    );
    return forcedMatch.firstOrNull ??
        subs.where((s) => isForcedTrackHint(s.title)).firstOrNull;
  }

  final aliases = _targetSubtitleAliases(
    settings.preferredSubtitleLanguage,
    appLocale: appLocale,
  );
  int score(FiraExternalSubtitle s) {
    var sc = 0;
    if (trackMatchesLanguage(s.language, s.title, aliases)) sc += 100;
    final sdh = isSdhTrackHint(s.title);
    if (sdh) sc += settings.preferSdhSubtitles ? 25 : -15;
    final forced = isForcedTrackHint(s.title);
    if (forced) sc += settings.autoSelectForcedSubtitles ? 5 : -20;
    final fmt = s.format.toLowerCase();
    if (fmt == 'ass' || fmt == 'ssa') sc += 3;
    return sc;
  }

  final ranked = [...subs]..sort((a, b) => score(b).compareTo(score(a)));
  return ranked.first;
}

/// Selects the best embedded audio track based on [PlayerEngineSettings].
AudioTrack? selectAutoAudioTrack(
  List<AudioTrack> rawTracks,
  PlayerEngineSettings settings, {
  String? appLocale,
}) {
  final tracks = rawTracks.where((t) => t.id != 'auto' && t.id != 'no').toList();
  if (tracks.isEmpty) return null;
  if (settings.preferredAudioLanguage == FiraAudioLanguagePref.original) {
    return tracks.where((t) => isDefaultTrackHint(t.title)).firstOrNull ??
        tracks.first;
  }
  final aliases = _targetAudioAliases(
    settings.preferredAudioLanguage,
    appLocale: appLocale,
  );
  final matched = tracks.where(
    (t) => trackMatchesLanguage(t.language, t.title, aliases),
  );
  if (matched.isNotEmpty) {
    return matched.where((t) => isDefaultTrackHint(t.title)).firstOrNull ??
        matched.first;
  }
  return null;
}

/// Selects the best embedded subtitle track based on [PlayerEngineSettings]
/// (preferred language, Off, Auto Forced subtitles, and Prefer SDH/CC).
SubtitleTrack? selectAutoSubtitleTrack(
  List<SubtitleTrack> rawTracks,
  PlayerEngineSettings settings, {
  AudioTrack? activeAudio,
  String? appLocale,
}) {
  final tracks =
      rawTracks.where((t) => t.id != 'auto' && t.id != 'no').toList();

  if (settings.preferredSubtitleLanguage == FiraSubtitleLanguagePref.off) {
    if (settings.autoSelectForcedSubtitles && tracks.isNotEmpty) {
      final localeAliases =
          languageAliasesForCode(_normalizeLocalePref(appLocale));
      final forced = tracks
              .where(
                (t) =>
                    isForcedTrackHint(t.title) &&
                    trackMatchesLanguage(t.language, t.title, localeAliases),
              )
              .firstOrNull ??
          tracks.where((t) => isForcedTrackHint(t.title)).firstOrNull;
      if (forced != null) return forced;
    }
    return SubtitleTrack.no();
  }

  if (tracks.isEmpty) return null;
  final aliases = _targetSubtitleAliases(
    settings.preferredSubtitleLanguage,
    appLocale: appLocale,
  );

  // If active audio already matches the user's preferred subtitle language and
  // autoSelectForcedSubtitles is enabled, prefer a Forced subtitle track if present.
  final audioMatchesPreferred =
      activeAudio != null &&
      activeAudio.id != 'auto' &&
      activeAudio.id != 'no' &&
      trackMatchesLanguage(activeAudio.language, activeAudio.title, aliases);
  if (audioMatchesPreferred && settings.autoSelectForcedSubtitles) {
    final forced = tracks
        .where(
          (t) =>
              isForcedTrackHint(t.title) &&
              trackMatchesLanguage(t.language, t.title, aliases),
        )
        .firstOrNull;
    if (forced != null) return forced;
  }

  final langMatches = tracks
      .where((t) => trackMatchesLanguage(t.language, t.title, aliases))
      .toList();
  if (langMatches.isEmpty) return null;

  int score(SubtitleTrack t) {
    var sc = 0;
    if (isDefaultTrackHint(t.title)) sc += 10;
    final sdh = isSdhTrackHint(t.title);
    if (sdh) sc += settings.preferSdhSubtitles ? 30 : -20;
    final forced = isForcedTrackHint(t.title);
    if (forced && !audioMatchesPreferred) sc -= 15;
    final codec = (t.codec ?? '').toLowerCase();
    if (codec.contains('ass') || codec.contains('ssa')) sc += 5;
    return sc;
  }

  langMatches.sort((a, b) => score(b).compareTo(score(a)));
  return langMatches.first;
}

/// Returns the index of the currently active chapter for [position], or `-1`.
int resolveActiveChapterIndex(
  List<FiraPlayerChapter> chapters,
  Duration? position,
) {
  if (chapters.isEmpty || position == null) return -1;
  var active = -1;
  for (int i = 0; i < chapters.length; i++) {
    if (chapters[i].start <= position) {
      active = i;
    } else {
      break;
    }
  }
  return active;
}

final RegExp _episodeMarkerRe = RegExp(
  r'(^|[\s\.\-_\[\(])(S\d{1,2}\s*E\d{1,4}|E\d{1,4}|EP\s*\d{1,4}|Episode\s*\d+)([\s\.\-_\]\)]|$)|第\s*\d+\s*[集话話回]',
  caseSensitive: false,
);

/// Determines whether the `+85s OP` quick skip button should be shown.
/// Visible for TV/anime episodes (multi-item queue, anime routes, detected intro
/// segments, or episode-numbered titles/subtitles) and hidden for standalone movies.
bool shouldShowQuickSkipOpButton({
  required FiraPlaybackTarget target,
  FiraPlaybackQueue? queue,
  List<PlayerRouteOption> routes = const [],
  List<FiraSkipSegment> skipSegments = const [],
}) {
  if (queue != null && queue.items.length > 1) return true;
  if (routes.isNotEmpty) return true;
  if (skipSegments.any((s) => s.kind == FiraSkipSegmentKind.intro)) return true;
  final text = '${target.title} ${target.subtitle ?? ''}';
  return _episodeMarkerRe.hasMatch(text);
}

String _prettyCodec(String? rawCodec, [String? decoder]) {
  final combined = '${rawCodec ?? ''} ${decoder ?? ''}'.toLowerCase();
  if (combined.contains('atmos')) return 'Dolby Atmos';
  if (combined.contains('truehd')) return 'TrueHD';
  if (combined.contains('eac3') || combined.contains('ec-3') || combined.contains('dd+')) {
    return 'E-AC3';
  }
  if (combined.contains('ac3') || combined.contains('a52')) return 'AC3';
  if (combined.contains('dts-hd') || combined.contains('dts_hd')) return 'DTS-HD';
  if (combined.contains('dts')) return 'DTS';
  if (combined.contains('flac')) return 'FLAC';
  if (combined.contains('opus')) return 'Opus';
  if (combined.contains('aac')) return 'AAC';
  if (combined.contains('pcm')) return 'PCM';
  if (combined.contains('ass') || combined.contains('ssa')) return 'ASS';
  if (combined.contains('pgs') || combined.contains('hdmv_pgs')) return 'PGS';
  if (combined.contains('subrip') || combined.contains('srt')) return 'SRT';
  if (combined.contains('webvtt') || combined.contains('vtt')) return 'VTT';
  if (combined.contains('dvd_subtitle') || combined.contains('vobsub')) return 'VobSub';
  final clean = (rawCodec ?? '').trim();
  return clean.isEmpty ? '' : clean.toUpperCase();
}

String _prettyChannels(AudioTrack track) {
  final raw = (track.channels ?? '').trim();
  if (raw.isNotEmpty) {
    final lower = raw.toLowerCase();
    if (lower.contains('7.1')) return '7.1';
    if (lower.contains('5.1')) return '5.1';
    if (lower.contains('stereo') || lower == '2.0') return '2.0';
    if (lower.contains('mono') || lower == '1.0') return '1.0';
    return raw;
  }
  final count = track.channelscount ?? track.audiochannels;
  return switch (count) {
    8 => '7.1',
    6 => '5.1',
    2 => '2.0',
    1 => '1.0',
    null => '',
    _ => '${count}ch',
  };
}

/// Formats rich display title and metadata tags for an [AudioTrack].
({String title, List<String> tags}) describeAudioTrackForPicker(
  AudioTrack track, {
  AppLocalizations? l10n,
  bool zh = false,
}) {
  final rawTitle = track.title?.trim();
  final lang = track.language?.trim();
  final title = (rawTitle != null && rawTitle.isNotEmpty)
      ? rawTitle
      : (lang != null && lang.isNotEmpty)
      ? lang.toUpperCase()
      : 'Track ${track.id}';

  final defaultTag = l10n?.playerTrackDefault ?? (zh ? '默认' : 'Default');
  final tags = <String>[
    if (lang != null && lang.isNotEmpty) lang.toUpperCase(),
    if (_prettyCodec(track.codec, track.decoder) case final c when c.isNotEmpty) c,
    if (_prettyChannels(track) case final ch when ch.isNotEmpty) ch,
    if (isDefaultTrackHint(track.title)) defaultTag,
  ];
  return (title: title, tags: tags);
}

/// Formats rich display title and metadata tags for a [SubtitleTrack].
({String title, List<String> tags}) describeSubtitleTrackForPicker(
  SubtitleTrack track, {
  AppLocalizations? l10n,
  bool zh = false,
}) {
  final rawTitle = track.title?.trim();
  final lang = track.language?.trim();
  final title = (rawTitle != null && rawTitle.isNotEmpty)
      ? rawTitle
      : (lang != null && lang.isNotEmpty)
      ? lang.toUpperCase()
      : 'Subtitle ${track.id}';

  final forcedTag = l10n?.playerTrackForced ?? (zh ? '强制' : 'Forced');
  final defaultTag = l10n?.playerTrackDefault ?? (zh ? '默认' : 'Default');
  final tags = <String>[
    if (lang != null && lang.isNotEmpty) lang.toUpperCase(),
    if (_prettyCodec(track.codec, track.decoder) case final c when c.isNotEmpty) c,
    if (isForcedTrackHint(track.title)) forcedTag,
    if (isSdhTrackHint(track.title)) 'SDH',
    if (isDefaultTrackHint(track.title)) defaultTag,
  ];
  return (title: title, tags: tags);
}
