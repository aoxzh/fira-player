// SPDX-License-Identifier: MPL-2.0
// Cross-backend stable track identity, structured backend track selection
// confirmation (`TrackSelectionResult`), and deterministic semantic weighted
// matching (index used strictly as last resort).

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'player_subtitle_lifecycle.dart';
import 'player_track_selection.dart';

/// Structured outcome status returned by playback backends (`Media3` / `libmpv`)
/// when attempting to apply an audio or subtitle track selection.
enum TrackSelectionStatus {
  selected('selected'),
  trackNotFound('track_not_found'),
  unsupported('unsupported'),
  backendRejected('backend_rejected');

  const TrackSelectionStatus(this.wireValue);

  final String wireValue;

  static TrackSelectionStatus? tryParse(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase().replaceAll('-', '_');
    return switch (norm) {
      'selected' => TrackSelectionStatus.selected,
      'track_not_found' || 'not_found' => TrackSelectionStatus.trackNotFound,
      'unsupported' => TrackSelectionStatus.unsupported,
      'backend_rejected' || 'rejected' || 'failed' =>
        TrackSelectionStatus.backendRejected,
      _ => null,
    };
  }
}

/// Structured result of an audio/subtitle track selection request.
///
/// Invariant: [isSelected] is `true` ONLY when [ok] is `true` AND
/// [status] is [TrackSelectionStatus.selected]. Callers MUST NOT mutate active
/// track UI state or persist user preferences unless [isSelected] is `true`.
@immutable
class TrackSelectionResult {
  const TrackSelectionResult({
    required this.ok,
    required this.status,
    this.trackId,
    this.requestedTrackId,
    this.reason,
    this.generation,
    this.triggeredKernelSwitch = false,
  });

  const TrackSelectionResult.selected({
    String? trackId,
    String? requestedTrackId,
    String? reason,
    int? generation,
    bool triggeredKernelSwitch = false,
  }) : this(
         ok: true,
         status: TrackSelectionStatus.selected,
         trackId: trackId,
         requestedTrackId: requestedTrackId,
         reason: reason,
         generation: generation,
         triggeredKernelSwitch: triggeredKernelSwitch,
       );

  const TrackSelectionResult.trackNotFound({
    String? trackId,
    String? requestedTrackId,
    String? reason,
    int? generation,
  }) : this(
         ok: false,
         status: TrackSelectionStatus.trackNotFound,
         trackId: trackId,
         requestedTrackId: requestedTrackId,
         reason: reason,
         generation: generation,
       );

  const TrackSelectionResult.unsupported({
    String? trackId,
    String? requestedTrackId,
    String? reason,
    int? generation,
    bool triggeredKernelSwitch = false,
  }) : this(
         ok: false,
         status: TrackSelectionStatus.unsupported,
         trackId: trackId,
         requestedTrackId: requestedTrackId,
         reason: reason,
         generation: generation,
         triggeredKernelSwitch: triggeredKernelSwitch,
       );

  const TrackSelectionResult.backendRejected({
    String? trackId,
    String? requestedTrackId,
    String? reason,
    int? generation,
  }) : this(
         ok: false,
         status: TrackSelectionStatus.backendRejected,
         trackId: trackId,
         requestedTrackId: requestedTrackId,
         reason: reason,
         generation: generation,
       );

  final bool ok;
  final TrackSelectionStatus status;
  final String? trackId;
  final String? requestedTrackId;
  final String? reason;
  final int? generation;

  /// `true` when selecting an ASS/SSA or PGS/VobSub subtitle on Media3 caused
  /// a live kernel switch to `libmpvTexture`.
  final bool triggeredKernelSwitch;

  bool get isSelected => ok && status == TrackSelectionStatus.selected;

  /// Parses structured MethodChannel / EventChannel `SelectionResult` maps
  /// emitted by Android Media3, with clean backward compatibility for legacy
  /// boolean responses. Never fabricates success from `null` or unknown shapes.
  factory TrackSelectionResult.fromChannelResponse(
    dynamic raw, {
    String? requestedTrackId,
    int? fallbackGeneration,
  }) {
    if (raw is Map) {
      final parsedStatus = TrackSelectionStatus.tryParse(
        raw['status']?.toString(),
      );
      final rawOk = raw['ok'];
      final effectiveStatus =
          parsedStatus ??
          (rawOk == true
              ? TrackSelectionStatus.selected
              : TrackSelectionStatus.backendRejected);
      final effectiveOk =
          effectiveStatus == TrackSelectionStatus.selected && rawOk != false;
      final parsedTrackId = raw['trackId']?.toString().trim();
      final parsedReqId = raw['requestedTrackId']?.toString().trim();
      final parsedReason = raw['reason']?.toString().trim();
      final parsedGen = (raw['generation'] as num?)?.toInt();
      return TrackSelectionResult(
        ok: effectiveOk,
        status: effectiveOk
            ? TrackSelectionStatus.selected
            : (effectiveStatus == TrackSelectionStatus.selected
                  ? TrackSelectionStatus.backendRejected
                  : effectiveStatus),
        trackId: (parsedTrackId != null && parsedTrackId.isNotEmpty)
            ? parsedTrackId
            : requestedTrackId,
        requestedTrackId: (parsedReqId != null && parsedReqId.isNotEmpty)
            ? parsedReqId
            : requestedTrackId,
        reason: (parsedReason != null && parsedReason.isNotEmpty)
            ? parsedReason
            : null,
        generation: parsedGen ?? fallbackGeneration,
      );
    }
    if (raw is bool) {
      return raw
          ? TrackSelectionResult.selected(
              trackId: requestedTrackId,
              requestedTrackId: requestedTrackId,
              reason: 'legacy_bool_ok',
              generation: fallbackGeneration,
            )
          : TrackSelectionResult.backendRejected(
              trackId: requestedTrackId,
              requestedTrackId: requestedTrackId,
              reason: 'legacy_bool_rejected',
              generation: fallbackGeneration,
            );
    }
    return TrackSelectionResult.backendRejected(
      trackId: requestedTrackId,
      requestedTrackId: requestedTrackId,
      reason: raw == null ? 'empty_channel_response' : 'malformed_response',
      generation: fallbackGeneration,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
    'ok': isSelected,
    'status': status.wireValue,
    'trackId': ?trackId,
    'requestedTrackId': ?requestedTrackId,
    'reason': ?reason,
    'generation': ?generation,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TrackSelectionResult &&
          other.ok == ok &&
          other.status == status &&
          other.trackId == trackId &&
          other.requestedTrackId == requestedTrackId &&
          other.reason == reason &&
          other.generation == generation &&
          other.triggeredKernelSwitch == triggeredKernelSwitch;

  @override
  int get hashCode => Object.hash(
    ok,
    status,
    trackId,
    requestedTrackId,
    reason,
    generation,
    triggeredKernelSwitch,
  );

  @override
  String toString() =>
      'TrackSelectionResult(ok: $ok, status: ${status.wireValue}, trackId: $trackId, reason: $reason, gen: $generation)';
}

enum TrackMediaKind { audio, subtitle, video }

/// Backend-agnostic track fingerprint used to restore user preferences and
/// transfer active tracks across kernel switches (`Media3` <-> `libmpv`) even
/// when track IDs or ordering change.
@immutable
class StableTrackIdentity {
  const StableTrackIdentity({
    required this.kind,
    this.backendTrackId,
    this.formatId,
    this.language,
    this.codec,
    this.mimeType,
    this.title,
    this.label,
    this.isForced = false,
    this.isDefault = false,
    this.channelLayout,
    this.channelCount,
    this.sampleRate,
    this.externalUri,
    this.fallbackIndex,
  });

  final TrackMediaKind kind;

  /// Backend-local ID (e.g. `"1"` on libmpv or `"a_0"` on Media3). Advisory only.
  final String? backendTrackId;

  /// Container/Media3 `Format.id` when available (excluding synthetic `a_N`/`s_N`).
  final String? formatId;
  final String? language;
  final String? codec;
  final String? mimeType;
  final String? title;
  final String? label;
  final bool isForced;
  final bool isDefault;
  final String? channelLayout;
  final int? channelCount;
  final int? sampleRate;
  final String? externalUri;

  /// 0-based selectable track index. Used strictly as a LAST RESORT when
  /// semantic attributes yield no positive match (or tie-break equal scores).
  final int? fallbackIndex;

  bool get isExplicitOff => backendTrackId == 'no';
  bool get isExternal => externalUri != null && externalUri!.trim().isNotEmpty;

  factory StableTrackIdentity.fromAudioTrack(
    AudioTrack track, {
    int? fallbackIndex,
    StableTrackIdentity? metadata,
  }) {
    final count =
        metadata?.channelCount ?? track.channelscount ?? track.audiochannels;
    final layout =
        metadata?.channelLayout ??
        canonicalizeChannelLayout(track.channels, count);
    final title = _cleanStr(track.title) ?? metadata?.title;
    final label = metadata?.label ?? title;
    return StableTrackIdentity(
      kind: TrackMediaKind.audio,
      backendTrackId: _cleanStr(track.id),
      formatId: metadata?.formatId,
      language: _cleanStr(track.language) ?? metadata?.language,
      codec: _cleanStr(track.codec) ?? metadata?.codec,
      mimeType: metadata?.mimeType,
      title: title,
      label: label,
      isForced: metadata?.isForced ?? isForcedTrackHint(title),
      isDefault: metadata?.isDefault ?? isDefaultTrackHint(title),
      channelLayout: layout,
      channelCount: count,
      sampleRate: metadata?.sampleRate ?? track.samplerate,
      fallbackIndex: fallbackIndex ?? metadata?.fallbackIndex,
    );
  }

  factory StableTrackIdentity.fromSubtitleTrack(
    SubtitleTrack track, {
    int? fallbackIndex,
    String? externalUriOverride,
    StableTrackIdentity? metadata,
  }) {
    final rawExt =
        _cleanStr(externalUriOverride) ??
        metadata?.externalUri ??
        (track.uri ? _cleanStr(track.id) : null);
    final title = _cleanStr(track.title) ?? metadata?.title;
    final label = metadata?.label ?? title;
    return StableTrackIdentity(
      kind: TrackMediaKind.subtitle,
      backendTrackId: _cleanStr(track.id),
      formatId: metadata?.formatId,
      language: _cleanStr(track.language) ?? metadata?.language,
      codec: _cleanStr(track.codec) ?? metadata?.codec,
      mimeType: metadata?.mimeType,
      title: title,
      label: label,
      isForced: metadata?.isForced ?? isForcedTrackHint(title),
      isDefault: metadata?.isDefault ?? isDefaultTrackHint(title),
      externalUri: rawExt,
      fallbackIndex: fallbackIndex ?? metadata?.fallbackIndex,
    );
  }

  /// Parses the rich native track map emitted by Android Media3 `tracks` events.
  factory StableTrackIdentity.fromNativeTrackMap(
    Map<dynamic, dynamic> raw, {
    required TrackMediaKind kind,
    int? fallbackIndex,
  }) {
    final count =
        (raw['channelCount'] as num?)?.toInt() ??
        (raw['channels'] as num?)?.toInt();
    final rawLayout = raw['channelLayout']?.toString() ??
        (raw['channels'] is String ? raw['channels'].toString() : null);
    final title = _cleanStr(raw['title']?.toString());
    final label = _cleanStr(raw['label']?.toString()) ?? title;
    final rawFormatId = _cleanStr(raw['formatId']?.toString());
    final extUri = _cleanStr((raw['externalUri'] ?? raw['uri'])?.toString());
    return StableTrackIdentity(
      kind: kind,
      backendTrackId: _cleanStr(raw['id']?.toString()),
      formatId: rawFormatId,
      language: _cleanStr(raw['language']?.toString()),
      codec: _cleanStr(raw['codec']?.toString()),
      mimeType: _cleanStr(raw['mimeType']?.toString()),
      title: title,
      label: label,
      isForced: raw['isForced'] == true || isForcedTrackHint(title, label),
      isDefault: raw['isDefault'] == true || isDefaultTrackHint(title ?? label),
      channelLayout: canonicalizeChannelLayout(rawLayout, count),
      channelCount: count,
      sampleRate: (raw['sampleRate'] as num?)?.toInt(),
      externalUri: extUri,
      fallbackIndex: fallbackIndex ?? (raw['trackIndex'] as num?)?.toInt(),
    );
  }

  /// Encodes hints aligned with Android Media3 MethodChannel `selectAudioTrack`,
  /// `selectSubtitleTrack`, and `open` (`initialAudioIdentity` / `initialSubtitleIdentity`).
  Map<String, Object?> toMethodChannelHintMap() => <String, Object?>{
    if (language != null && language!.isNotEmpty) 'language': language,
    if (codec != null && codec!.isNotEmpty) 'codec': codec,
    if (mimeType != null && mimeType!.isNotEmpty) 'mimeType': mimeType,
    if (title != null && title!.isNotEmpty) 'title': title,
    if (label != null && label!.isNotEmpty) 'label': label,
    'isForced': isForced,
    'isDefault': isDefault,
    if (channelCount != null && channelCount! > 0) 'channelCount': channelCount,
    if (sampleRate != null && sampleRate! > 0) 'sampleRate': sampleRate,
    if (externalUri != null && externalUri!.isNotEmpty)
      'externalUri': externalUri,
    if (fallbackIndex != null && fallbackIndex! >= 0)
      'fallbackIndex': fallbackIndex,
  };

  Map<String, dynamic> toJson() => <String, dynamic>{
    'kind': kind.name,
    'backendTrackId': ?backendTrackId,
    'formatId': ?formatId,
    'language': ?language,
    'codec': ?codec,
    'mimeType': ?mimeType,
    'title': ?title,
    'label': ?label,
    'isForced': isForced,
    'isDefault': isDefault,
    'channelLayout': ?channelLayout,
    'channelCount': ?channelCount,
    'sampleRate': ?sampleRate,
    'externalUri': ?externalUri,
    'fallbackIndex': ?fallbackIndex,
  };

  factory StableTrackIdentity.fromJson(Map<String, dynamic> json) {
    final kindRaw = (json['kind'] ?? 'audio').toString().trim().toLowerCase();
    final kind = TrackMediaKind.values.firstWhere(
      (k) => k.name == kindRaw,
      orElse: () => TrackMediaKind.audio,
    );
    return StableTrackIdentity(
      kind: kind,
      backendTrackId: _cleanStr(json['backendTrackId']?.toString()),
      formatId: _cleanStr(json['formatId']?.toString()),
      language: _cleanStr(json['language']?.toString()),
      codec: _cleanStr(json['codec']?.toString()),
      mimeType: _cleanStr(json['mimeType']?.toString()),
      title: _cleanStr(json['title']?.toString()),
      label: _cleanStr(json['label']?.toString()),
      isForced: json['isForced'] == true,
      isDefault: json['isDefault'] == true,
      channelLayout: _cleanStr(json['channelLayout']?.toString()),
      channelCount: (json['channelCount'] as num?)?.toInt(),
      sampleRate: (json['sampleRate'] as num?)?.toInt(),
      externalUri: _cleanStr(json['externalUri']?.toString()),
      fallbackIndex: (json['fallbackIndex'] as num?)?.toInt(),
    );
  }

  StableTrackIdentity copyWith({
    String? backendTrackId,
    String? formatId,
    String? language,
    String? codec,
    String? mimeType,
    String? title,
    String? label,
    bool? isForced,
    bool? isDefault,
    String? channelLayout,
    int? channelCount,
    int? sampleRate,
    String? externalUri,
    int? fallbackIndex,
  }) => StableTrackIdentity(
    kind: kind,
    backendTrackId: backendTrackId ?? this.backendTrackId,
    formatId: formatId ?? this.formatId,
    language: language ?? this.language,
    codec: codec ?? this.codec,
    mimeType: mimeType ?? this.mimeType,
    title: title ?? this.title,
    label: label ?? this.label,
    isForced: isForced ?? this.isForced,
    isDefault: isDefault ?? this.isDefault,
    channelLayout: channelLayout ?? this.channelLayout,
    channelCount: channelCount ?? this.channelCount,
    sampleRate: sampleRate ?? this.sampleRate,
    externalUri: externalUri ?? this.externalUri,
    fallbackIndex: fallbackIndex ?? this.fallbackIndex,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StableTrackIdentity &&
          other.kind == kind &&
          other.backendTrackId == backendTrackId &&
          other.formatId == formatId &&
          other.language == language &&
          other.codec == codec &&
          other.mimeType == mimeType &&
          other.title == title &&
          other.label == label &&
          other.isForced == isForced &&
          other.isDefault == isDefault &&
          other.channelLayout == channelLayout &&
          other.channelCount == channelCount &&
          other.sampleRate == sampleRate &&
          other.externalUri == externalUri &&
          other.fallbackIndex == fallbackIndex;

  @override
  int get hashCode => Object.hash(
    kind,
    backendTrackId,
    formatId,
    language,
    codec,
    mimeType,
    title,
    label,
    isForced,
    isDefault,
    channelLayout,
    channelCount,
    sampleRate,
    externalUri,
    fallbackIndex,
  );
}

/// Result of deterministic [StableTrackIdentity] matching.
@immutable
class StableTrackMatchResult<T> {
  const StableTrackMatchResult({
    required this.track,
    required this.identity,
    required this.score,
    required this.usedFallbackIndex,
    required this.candidateIndex,
  });

  final T track;
  final StableTrackIdentity identity;
  final int score;
  final bool usedFallbackIndex;
  final int candidateIndex;
}

String? _cleanStr(String? raw) {
  final s = raw?.trim();
  return (s == null || s.isEmpty) ? null : s;
}

String _canonicalizeLanguage(String? raw) {
  final norm = (raw ?? '').trim().toLowerCase().replaceAll('_', '-');
  if (norm.isEmpty || norm == 'und' || norm == 'unknown') return '';
  if (norm == 'zh-tw' ||
      norm == 'zh-hk' ||
      norm == 'zh-hant' ||
      norm == 'cht' ||
      norm == 'tc') {
    return 'zh-hant';
  }
  if (norm == 'zh-cn' ||
      norm == 'zh-hans' ||
      norm == 'zh' ||
      norm == 'chi' ||
      norm == 'zho' ||
      norm == 'chs' ||
      norm == 'sc' ||
      norm == 'cmn') {
    return 'zh-hans';
  }
  if (norm == 'eng' || norm.startsWith('en-')) return 'en';
  if (norm == 'jpn' || norm == 'jp' || norm.startsWith('ja-')) return 'ja';
  if (norm == 'kor' || norm.startsWith('ko-')) return 'ko';
  if (norm == 'fra' || norm == 'fre' || norm.startsWith('fr-')) return 'fr';
  if (norm == 'deu' || norm == 'ger' || norm.startsWith('de-')) return 'de';
  if (norm == 'spa' || norm.startsWith('es-')) return 'es';
  if (norm == 'ita' || norm.startsWith('it-')) return 'it';
  if (norm == 'rus' || norm.startsWith('ru-')) return 'ru';
  if (norm == 'por' || norm.startsWith('pt-')) return 'pt';
  return norm.split('-').first;
}

String _canonicalizeCodec(String? codec, String? mimeType) {
  final probe = '${codec ?? ''} ${mimeType ?? ''}'.trim().toLowerCase();
  if (probe.isEmpty) return '';
  if (probe.contains('truehd') || probe.contains('true-hd') || probe.contains('mlp')) {
    return 'truehd';
  }
  if (probe.contains('eac3') || probe.contains('ec-3') || probe.contains('dd+')) {
    return 'eac3';
  }
  if (probe.contains('ac3') || probe.contains('ac-3') || probe.contains('a52')) {
    return 'ac3';
  }
  if (probe.contains('dts-hd') || probe.contains('dts_hd') || probe.contains('dtshd')) {
    return 'dtshd';
  }
  if (probe.contains('dts')) return 'dts';
  if (probe.contains('flac')) return 'flac';
  if (probe.contains('opus')) return 'opus';
  if (probe.contains('aac') || probe.contains('mp4a')) return 'aac';
  if (probe.contains('pcm') || probe.contains('lpcm')) return 'pcm';
  if (probe.contains('vorbis')) return 'vorbis';
  if (probe.contains('mp3') || probe.contains('mpeg')) return 'mp3';
  if (probe.contains('ass') || probe.contains('ssa')) return 'ass';
  if (probe.contains('pgs') || probe.contains('hdmv_pgs') || probe.contains('sup')) {
    return 'pgs';
  }
  if (probe.contains('vobsub') || probe.contains('dvd_subtitle') || probe.contains('dvdsub')) {
    return 'vobsub';
  }
  if (probe.contains('webvtt') || probe.contains('vtt')) return 'vtt';
  if (probe.contains('subrip') || probe.contains('srt')) return 'srt';
  return probe.split(RegExp(r'[\s/]+')).last;
}

String? canonicalizeChannelLayout(String? rawLayout, int? channelCount) {
  final lower = (rawLayout ?? '').trim().toLowerCase();
  if (lower.contains('7.1')) return '7.1';
  if (lower.contains('5.1')) return '5.1';
  if (lower.contains('stereo') || lower.contains('2.0')) return '2.0';
  if (lower.contains('mono') || lower.contains('1.0')) return '1.0';
  if (channelCount != null && channelCount > 0) {
    return switch (channelCount) {
      8 => '7.1',
      6 => '5.1',
      2 => '2.0',
      1 => '1.0',
      _ => '${channelCount}ch',
    };
  }
  return lower.isEmpty ? null : lower;
}

String _normalizeExternalUriKey(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  if (isRemoteSubtitleUri(trimmed)) return trimmed.toLowerCase();
  return normalizeSubtitleLocalPath(trimmed).toLowerCase();
}

String _uriBasenameLower(String raw) {
  final clean = raw.trim().split('?').first.split('#').first;
  if (clean.isEmpty) return '';
  return clean.split(RegExp(r'[/\\]')).last.trim().toLowerCase();
}

bool _isSyntheticBackendId(String? id) {
  if (id == null || id.isEmpty) return true;
  return id == 'auto' ||
      id == 'no' ||
      RegExp(r'^[asv]_\d+$').hasMatch(id) ||
      RegExp(r'^\d+$').hasMatch(id);
}

/// Computes a deterministic semantic similarity score between [target] and
/// [candidate]. Never incorporates [StableTrackIdentity.fallbackIndex]; index
/// fallback is handled separately strictly as last resort.
int scoreStableTrackIdentity(
  StableTrackIdentity target,
  StableTrackIdentity candidate,
) {
  var score = 0;

  // 1. External subtitle URI match (highest priority).
  if (target.isExternal) {
    final targetKey = _normalizeExternalUriKey(target.externalUri!);
    final targetBase = _uriBasenameLower(target.externalUri!);
    final candExtKey = candidate.isExternal
        ? _normalizeExternalUriKey(candidate.externalUri!)
        : '';
    final candTitleLower = (candidate.title ?? candidate.label ?? '')
        .trim()
        .toLowerCase();
    if (candExtKey.isNotEmpty && candExtKey == targetKey) {
      score += 200;
    } else if (targetBase.isNotEmpty &&
        ((candExtKey.isNotEmpty &&
                _uriBasenameLower(candidate.externalUri!) == targetBase) ||
            candTitleLower == targetBase)) {
      score += 120;
    } else if (candidate.isExternal) {
      score -= 40;
    }
  } else if (candidate.isExternal) {
    score -= 25;
  }

  // 2. Language canonical matching.
  final targetLang = _canonicalizeLanguage(target.language);
  final candLang = _canonicalizeLanguage(candidate.language);
  if (targetLang.isNotEmpty && candLang.isNotEmpty) {
    if (targetLang == candLang) {
      score += 80;
    } else if (targetLang.split('-').first == candLang.split('-').first) {
      score += 45;
    } else {
      score -= 40;
    }
  }

  // 3. Codec / MIME family matching.
  final targetCodec = _canonicalizeCodec(target.codec, target.mimeType);
  final candCodec = _canonicalizeCodec(candidate.codec, candidate.mimeType);
  if (targetCodec.isNotEmpty && candCodec.isNotEmpty) {
    if (targetCodec == candCodec) {
      score += 50;
    } else {
      score -= 10;
    }
  }

  // 4. Title / label matching.
  final targetTitle = (target.title ?? target.label ?? '').trim().toLowerCase();
  final candTitle = (candidate.title ?? candidate.label ?? '')
      .trim()
      .toLowerCase();
  if (targetTitle.isNotEmpty && candTitle.isNotEmpty) {
    if (targetTitle == candTitle) {
      score += 60;
    } else if (candTitle.contains(targetTitle) ||
        targetTitle.contains(candTitle)) {
      score += 28;
    }
  }

  // 5. Forced / default flags (especially critical for Forced vs Full subs).
  if (target.isForced && candidate.isForced) {
    score += 35;
  } else if (target.isForced != candidate.isForced) {
    score -= 30;
  }
  if (target.isDefault && candidate.isDefault) {
    score += 12;
  }

  // 6. Audio channel layout / channel count matching.
  if (target.kind == TrackMediaKind.audio) {
    final targetLayout = canonicalizeChannelLayout(
      target.channelLayout,
      target.channelCount,
    );
    final candLayout = canonicalizeChannelLayout(
      candidate.channelLayout,
      candidate.channelCount,
    );
    if (targetLayout != null && candLayout != null) {
      if (targetLayout == candLayout) {
        score += 30;
      } else {
        score -= 8;
      }
    }
    if (target.sampleRate != null &&
        candidate.sampleRate != null &&
        target.sampleRate == candidate.sampleRate) {
      score += 6;
    }
  }

  // 7. Non-synthetic container format ID match.
  if (!_isSyntheticBackendId(target.formatId) &&
      target.formatId == candidate.formatId) {
    score += 40;
  }

  return score;
}

/// Deterministic weighted track matcher across heterogeneous backends.
///
/// Semantic identity (externalUri, language, codec, title, forced/default,
/// channelLayout/channelCount, formatId) ALWAYS takes precedence over index.
/// [StableTrackIdentity.fallbackIndex] is ONLY used as a last resort when no
/// candidate achieves a positive semantic score (or to break exact ties).
StableTrackMatchResult<T>? matchBestTrackByIdentity<T>({
  required List<T> candidates,
  required StableTrackIdentity target,
  required StableTrackIdentity Function(T track, int index) identityOf,
}) {
  if (candidates.isEmpty) return null;

  StableTrackMatchResult<T>? best;
  for (var i = 0; i < candidates.length; i++) {
    final track = candidates[i];
    final candIdentity = identityOf(track, i);
    final score = scoreStableTrackIdentity(target, candIdentity);
    if (score <= 0) continue;
    final isExactFallbackTieBreak =
        target.fallbackIndex != null && target.fallbackIndex == i;
    if (best == null ||
        score > best.score ||
        (score == best.score && isExactFallbackTieBreak)) {
      best = StableTrackMatchResult<T>(
        track: track,
        identity: candIdentity,
        score: score,
        usedFallbackIndex: false,
        candidateIndex: i,
      );
    }
  }
  if (best != null) return best;

  // Last resort ONLY: use fallbackIndex when semantic matching produced no positive hit.
  final fallback = target.fallbackIndex;
  if (fallback != null && fallback >= 0 && fallback < candidates.length) {
    final track = candidates[fallback];
    return StableTrackMatchResult<T>(
      track: track,
      identity: identityOf(track, fallback),
      score: 0,
      usedFallbackIndex: true,
      candidateIndex: fallback,
    );
  }
  return null;
}

/// Matches an [AudioTrack] from [candidates] against [target] using
/// [StableTrackIdentity] weighted semantic matching.
StableTrackMatchResult<AudioTrack>? matchStableAudioTrackResult(
  List<AudioTrack> candidates,
  StableTrackIdentity target, {
  Map<String, StableTrackIdentity>? candidateIdentities,
}) {
  final selectable = candidates
      .where((t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no')
      .toList(growable: false);
  return matchBestTrackByIdentity<AudioTrack>(
    candidates: selectable,
    target: target,
    identityOf: (track, index) => StableTrackIdentity.fromAudioTrack(
      track,
      fallbackIndex: index,
      metadata: candidateIdentities?[track.id],
    ),
  );
}

AudioTrack? matchStableAudioTrack(
  List<AudioTrack> candidates,
  StableTrackIdentity target, {
  Map<String, StableTrackIdentity>? candidateIdentities,
}) => matchStableAudioTrackResult(
  candidates,
  target,
  candidateIdentities: candidateIdentities,
)?.track;

/// Matches a [SubtitleTrack] from [candidates] against [target] using
/// [StableTrackIdentity] weighted semantic matching.
StableTrackMatchResult<SubtitleTrack>? matchStableSubtitleTrackResult(
  List<SubtitleTrack> candidates,
  StableTrackIdentity target, {
  Map<String, StableTrackIdentity>? candidateIdentities,
}) {
  if (target.isExplicitOff) {
    final off = SubtitleTrack.no();
    return StableTrackMatchResult<SubtitleTrack>(
      track: off,
      identity: StableTrackIdentity.fromSubtitleTrack(off),
      score: 1000,
      usedFallbackIndex: false,
      candidateIndex: -1,
    );
  }
  final selectable = candidates
      .where((t) => t.id.isNotEmpty && t.id != 'auto' && t.id != 'no')
      .toList(growable: false);
  return matchBestTrackByIdentity<SubtitleTrack>(
    candidates: selectable,
    target: target,
    identityOf: (track, index) => StableTrackIdentity.fromSubtitleTrack(
      track,
      fallbackIndex: index,
      metadata: candidateIdentities?[track.id],
    ),
  );
}

SubtitleTrack? matchStableSubtitleTrack(
  List<SubtitleTrack> candidates,
  StableTrackIdentity target, {
  Map<String, StableTrackIdentity>? candidateIdentities,
}) => matchStableSubtitleTrackResult(
  candidates,
  target,
  candidateIdentities: candidateIdentities,
)?.track;
