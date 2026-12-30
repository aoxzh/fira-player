// Stream quality metadata, transcodability detection, Rust loopback proxy
// re-negotiation, and atomic quality switch coordinator with rollback (Issue #9).
//
// Prefers explicit [PlaybackDeliveryContext] carried on [FiraPlaybackTarget] /
// [PlaybackSession] over legacy URI inference; falls back to Rust URI lookup
// ONLY when explicit delivery context is absent.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../bridge/fira_core_service.dart';
import 'player_cinema_drawers.dart';
import 'video_player_hud.dart';

/// Frozen `getSetting` query prefixes shared with Rust `fira-core` for Issue #9.
const String kPlaybackInfoQueryPrefix = '__fira_query__:playback:info:';
const String kPlaybackRenegotiateQueryPrefix =
    '__fira_query__:playback:renegotiate:';

/// Backend-reported stream playback metadata (transcodability, delivery method,
/// actual file version, and requested vs actual bitrate).
@immutable
class FiraPlaybackStreamInfo {
  const FiraPlaybackStreamInfo({
    required this.uri,
    required this.transcodable,
    required this.deliveryMode,
    this.sourceKind = '',
    this.container = '',
    this.versionLabel,
    this.sourceBitrateBps,
    this.requestedBitrateBps,
    this.actualBitrateBps,
    this.requestedMaxHeight,
    this.playSessionId,
    this.mediaSourceId,
    this.proxyCredentialToken,
    this.isLegacyUriInferred = false,
  });

  final String uri;
  final bool transcodable;

  /// `"direct_play"` | `"hls_transcode"` | `"local_file"` | `"proxy_stream"`.
  final String deliveryMode;
  final String sourceKind;
  final String container;
  final String? versionLabel;
  final int? sourceBitrateBps;
  final int? requestedBitrateBps;
  final int? actualBitrateBps;
  final int? requestedMaxHeight;
  final String? playSessionId;
  final String? mediaSourceId;
  final String? proxyCredentialToken;

  /// `true` when this metadata came from legacy URI-based inference rather than
  /// explicit session/delivery context.
  final bool isLegacyUriInferred;

  bool get isTranscoding => deliveryMode == 'hls_transcode';

  static int? _optInt(dynamic raw) {
    if (raw is int) return raw > 0 ? raw : null;
    if (raw is num) {
      final v = raw.round();
      return v > 0 ? v : null;
    }
    return null;
  }

  static String? _optStr(dynamic raw) {
    final s = raw?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  factory FiraPlaybackStreamInfo.fromJson(Map<String, dynamic> json) {
    return FiraPlaybackStreamInfo(
      uri: json['uri']?.toString().trim() ?? '',
      transcodable: json['transcodable'] == true || json['can_transcode'] == true,
      deliveryMode: _optStr(json['delivery_mode']) ?? 'proxy_stream',
      sourceKind: _optStr(json['source_kind']) ?? '',
      container: _optStr(json['container']) ?? '',
      versionLabel: _optStr(json['version_label']),
      sourceBitrateBps: _optInt(json['source_bitrate_bps']),
      requestedBitrateBps: _optInt(json['requested_bitrate_bps']),
      actualBitrateBps: _optInt(json['actual_bitrate_bps']),
      requestedMaxHeight: _optInt(json['requested_max_height']),
      playSessionId: _optStr(json['play_session_id']),
      mediaSourceId: _optStr(json['media_source_id']),
      proxyCredentialToken: _optStr(json['proxy_credential_token']),
      isLegacyUriInferred: json['is_legacy_uri_inferred'] == true,
    );
  }

  static FiraPlaybackStreamInfo? tryParseJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return FiraPlaybackStreamInfo.fromJson(decoded);
      }
      if (decoded is Map) {
        return FiraPlaybackStreamInfo.fromJson(
          decoded.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
    } catch (_) {}
    return null;
  }

  /// Builds [FiraPlaybackStreamInfo] directly from an explicit
  /// [PlaybackDeliveryContext] without any URI-based guessing.
  factory FiraPlaybackStreamInfo.fromDeliveryContext(
    PlaybackDeliveryContext context, {
    required String uri,
    String? container,
    String? versionLabel,
  }) {
    final resolvedContainer =
        context.container.isNotEmpty ? context.container : (container ?? '');
    final resolvedVersion = context.versionLabel ??
        ((versionLabel?.trim().isNotEmpty ?? false) ? versionLabel!.trim() : null);
    return FiraPlaybackStreamInfo(
      uri: uri.trim().isNotEmpty ? uri.trim() : (context.proxyStreamUri ?? ''),
      transcodable: context.canTranscode,
      deliveryMode: context.deliveryMode,
      sourceKind: context.sourceKind,
      container: resolvedContainer,
      versionLabel: resolvedVersion,
      sourceBitrateBps: context.sourceBitrateBps,
      requestedBitrateBps: context.requestedBitrateBps,
      actualBitrateBps: context.actualBitrateBps,
      requestedMaxHeight: context.requestedMaxHeight,
      playSessionId: context.playSessionId,
      mediaSourceId: context.mediaSourceId,
      proxyCredentialToken: context.proxyCredentialToken,
      isLegacyUriInferred: context.isLegacyUriInferred,
    );
  }

  /// Builds [FiraPlaybackStreamInfo] from [target], preferring
  /// [FiraPlaybackTarget.deliveryContext] when present and falling back to
  /// legacy target metadata otherwise.
  factory FiraPlaybackStreamInfo.fromTarget(FiraPlaybackTarget target) {
    final ctx = target.deliveryContext;
    if (ctx != null) {
      return FiraPlaybackStreamInfo.fromDeliveryContext(
        ctx,
        uri: target.uri,
        container: target.container,
        versionLabel: target.title,
      );
    }
    return FiraPlaybackStreamInfo.fallbackForTarget(target);
  }

  factory FiraPlaybackStreamInfo.fallbackForTarget(FiraPlaybackTarget target) {
    final ctx = target.deliveryContext;
    if (ctx != null && ctx.isExplicit) {
      return FiraPlaybackStreamInfo.fromDeliveryContext(
        ctx,
        uri: target.uri,
        container: target.container,
        versionLabel: target.title,
      );
    }
    final mode = target.viaProxy ? 'proxy_stream' : 'local_file';
    return FiraPlaybackStreamInfo(
      uri: target.uri,
      transcodable: false,
      deliveryMode: mode,
      container: target.container,
      versionLabel: target.title.trim().isEmpty ? null : target.title.trim(),
      isLegacyUriInferred: true,
    );
  }

  /// Converts this stream info back into an explicit [PlaybackDeliveryContext].
  PlaybackDeliveryContext toDeliveryContext({
    bool? viaProxy,
    String? proxyCredentialToken,
    int? sourceId,
    String? remoteId,
  }) {
    final effectiveViaProxy =
        viaProxy ??
        (deliveryMode == 'proxy_stream' ||
            uri.trim().startsWith('http://127.0.0.1:'));
    return PlaybackDeliveryContext(
      deliveryMode: deliveryMode,
      sourceKind: sourceKind,
      playSessionId: playSessionId,
      mediaSourceId: mediaSourceId,
      sourceId: sourceId,
      remoteId: remoteId,
      canTranscode: transcodable,
      viaProxy: effectiveViaProxy,
      proxyCredentialToken:
          this.proxyCredentialToken ??
          proxyCredentialToken ??
          (effectiveViaProxy
              ? extractLoopbackProxyCredentialToken(uri)
              : null),
      proxyStreamUri: effectiveViaProxy ? uri : null,
      isLegacyUriInferred: isLegacyUriInferred,
      container: container,
      versionLabel: versionLabel,
      sourceBitrateBps: sourceBitrateBps,
      requestedBitrateBps: requestedBitrateBps,
      actualBitrateBps: actualBitrateBps,
      requestedMaxHeight: requestedMaxHeight,
    );
  }

  String deliveryModeLabel({required bool zh}) => switch (deliveryMode) {
    'hls_transcode' => zh ? 'HLS 转码播放' : 'HLS Transcode',
    'direct_play' => zh ? '直接播放' : 'Direct Play',
    'local_file' => zh ? '本地直通' : 'Local Direct',
    _ => zh ? '代理直通' : 'Direct Stream',
  };

  String deliveryModeTag() => switch (deliveryMode) {
    'hls_transcode' => 'HLS TRANSCODE',
    'direct_play' => 'DIRECT PLAY',
    'local_file' => 'LOCAL DIRECT',
    _ => 'RANGE PROXY',
  };

  /// Formats requested vs actual bitrate summary for Stats HUD / quality sheet.
  String? formatBitrateSummary({
    double? liveBitrateBps,
    PlayerQualityPreset? requestedPreset,
    required bool zh,
  }) {
    final reqBps =
        requestedBitrateBps ??
        (requestedPreset?.maxBitrateKbps != null
            ? requestedPreset!.maxBitrateKbps! * 1000
            : null);
    final actualBps = (liveBitrateBps != null && liveBitrateBps > 0)
        ? liveBitrateBps
        : (actualBitrateBps ?? sourceBitrateBps)?.toDouble();

    if (reqBps != null) {
      final reqStr = formatBitrateBps(reqBps.toDouble());
      if (actualBps != null && actualBps > 0) {
        final actStr = formatBitrateBps(actualBps);
        return zh ? '目标 $reqStr · 实际 $actStr' : 'Req $reqStr · Actual $actStr';
      }
      return zh ? '目标 $reqStr' : 'Req $reqStr';
    }
    if (actualBps != null && actualBps > 0) {
      final actStr = formatBitrateBps(actualBps);
      return zh ? '原画 · 实际 $actStr' : 'Original · $actStr';
    }
    return null;
  }
}

/// Returns the quality presets available for the active playback source.
/// Non-transcodable local or fixed-bitrate sources hide unavailable tiers.
List<PlayerQualityPreset> availableQualityPresetsForSource({
  required bool canTranscode,
}) {
  return canTranscode
      ? PlayerQualityPreset.values
      : const <PlayerQualityPreset>[PlayerQualityPreset.original];
}

/// Maps the current [PlayerQualityPreset] and an optional target bitrate ceiling
/// (e.g. from `StreamStallDowngradeGuard`) to the next lower transcode preset,
/// returning `null` if already at the lowest rung.
PlayerQualityPreset? suggestLowerQualityPreset(
  PlayerQualityPreset current, {
  int? suggestedBitrateKbps,
}) {
  if (current == PlayerQualityPreset.p480) return null;
  if (suggestedBitrateKbps != null && suggestedBitrateKbps > 0) {
    final lowerCandidates = PlayerQualityPreset.values.where(
      (p) =>
          p != PlayerQualityPreset.original &&
          p.index > current.index &&
          (p.maxBitrateKbps ?? 0) <= suggestedBitrateKbps,
    );
    if (lowerCandidates.isNotEmpty) {
      return lowerCandidates.first;
    }
  }
  return switch (current) {
    PlayerQualityPreset.original => PlayerQualityPreset.p1080,
    PlayerQualityPreset.p1080 => PlayerQualityPreset.p720,
    PlayerQualityPreset.p720 => PlayerQualityPreset.p480,
    PlayerQualityPreset.p480 => null,
  };
}

/// Resolves stream metadata using explicit [deliveryContext] (or
/// [FiraPlaybackTarget.deliveryContext]) directly WITHOUT calling Rust URI
/// inference; falls back to [queryPlaybackStreamInfo] ONLY when explicit
/// delivery context is absent (legacy path).
Future<FiraPlaybackStreamInfo> resolvePlaybackStreamInfo({
  required FiraCoreService core,
  required FiraPlaybackTarget target,
  String? activeUri,
  PlaybackDeliveryContext? deliveryContext,
}) async {
  final effectiveUri = (activeUri?.trim().isNotEmpty ?? false)
      ? activeUri!.trim()
      : target.uri.trim();
  final explicit = deliveryContext ?? target.deliveryContext;
  if (explicit != null && explicit.isExplicit) {
    return FiraPlaybackStreamInfo.fromDeliveryContext(
      explicit,
      uri: effectiveUri,
      container: target.container,
      versionLabel: target.title,
    );
  }
  final queried = await queryPlaybackStreamInfo(core: core, uri: effectiveUri);
  return queried ?? FiraPlaybackStreamInfo.fallbackForTarget(target);
}

/// Queries Rust `fira-core` for transcodability and playback stream metadata
/// (legacy URI-based lookup fallback when explicit [PlaybackDeliveryContext] is absent).
Future<FiraPlaybackStreamInfo?> queryPlaybackStreamInfo({
  required FiraCoreService core,
  required String uri,
}) async {
  final cleanUri = uri.trim();
  if (cleanUri.isEmpty) return null;
  try {
    final raw = await core.getSetting('$kPlaybackInfoQueryPrefix$cleanUri');
    return FiraPlaybackStreamInfo.tryParseJsonString(raw);
  } catch (_) {
    return null;
  }
}

/// Re-negotiates a transcodable stream URI via Rust `fira-core` for [preset].
/// Passes explicit [deliveryContext] session identifiers when present and
/// preserves them on the returned [FiraPlaybackStreamInfo].
Future<FiraPlaybackStreamInfo?> renegotiatePlaybackQuality({
  required FiraCoreService core,
  required String uri,
  required PlayerQualityPreset preset,
  PlaybackDeliveryContext? deliveryContext,
}) async {
  final cleanUri = uri.trim();
  if (cleanUri.isEmpty) return null;
  final payload = jsonEncode(<String, Object?>{
    'uri': cleanUri,
    'max_bitrate_bps': preset.maxBitrateKbps != null
        ? preset.maxBitrateKbps! * 1000
        : null,
    'max_height': preset.maxHeight,
    if (deliveryContext != null && deliveryContext.isExplicit) ...<String, Object?>{
      'delivery_mode': deliveryContext.deliveryMode,
      if (deliveryContext.sourceKind.isNotEmpty)
        'source_kind': deliveryContext.sourceKind,
      'play_session_id': ?deliveryContext.playSessionId,
      'media_source_id': ?deliveryContext.mediaSourceId,
      'proxy_credential_token': ?deliveryContext.proxyCredentialToken,
    },
  });
  try {
    final raw = await core.getSetting(
      '$kPlaybackRenegotiateQueryPrefix$payload',
    );
    final parsed = FiraPlaybackStreamInfo.tryParseJsonString(raw);
    if (parsed == null || parsed.uri.isEmpty) return null;
    if (deliveryContext == null || !deliveryContext.isExplicit) {
      return parsed;
    }
    return FiraPlaybackStreamInfo(
      uri: parsed.uri,
      transcodable: parsed.transcodable || deliveryContext.canTranscode,
      deliveryMode: parsed.deliveryMode,
      sourceKind: parsed.sourceKind.isNotEmpty
          ? parsed.sourceKind
          : deliveryContext.sourceKind,
      container: parsed.container.isNotEmpty
          ? parsed.container
          : deliveryContext.container,
      versionLabel: parsed.versionLabel ?? deliveryContext.versionLabel,
      sourceBitrateBps:
          parsed.sourceBitrateBps ?? deliveryContext.sourceBitrateBps,
      requestedBitrateBps: parsed.requestedBitrateBps,
      actualBitrateBps: parsed.actualBitrateBps,
      requestedMaxHeight: parsed.requestedMaxHeight,
      playSessionId: parsed.playSessionId ?? deliveryContext.playSessionId,
      mediaSourceId: parsed.mediaSourceId ?? deliveryContext.mediaSourceId,
      proxyCredentialToken:
          parsed.proxyCredentialToken ?? deliveryContext.proxyCredentialToken,
      isLegacyUriInferred: false,
    );
  } catch (_) {
    return null;
  }
}

/// Outcome of a quality switch attempt; preserves previous state on rollback.
@immutable
class PlayerQualitySwitchResult {
  const PlayerQualitySwitchResult({
    required this.succeeded,
    required this.activePreset,
    required this.activeUri,
    required this.streamInfo,
    this.deliveryContext,
  });

  final bool succeeded;
  final PlayerQualityPreset activePreset;
  final String activeUri;
  final FiraPlaybackStreamInfo? streamInfo;
  final PlaybackDeliveryContext? deliveryContext;
}

/// Coordinates quality re-negotiation and stream reopen with atomic rollback:
/// active preset, URI, and [PlaybackDeliveryContext] are committed ONLY after
/// both re-negotiation and player open succeed, while preserving exact playback
/// position and play/pause state.
Future<PlayerQualitySwitchResult> executePlayerQualitySwitch({
  required PlayerQualityPreset currentPreset,
  required PlayerQualityPreset requestedPreset,
  required String currentUri,
  required FiraPlaybackStreamInfo? currentStreamInfo,
  PlaybackDeliveryContext? currentDeliveryContext,
  required Duration resumePosition,
  required bool shouldResumePlayback,
  required Future<FiraPlaybackStreamInfo?> Function(
    String uri,
    PlayerQualityPreset preset,
  )
  renegotiate,
  required Future<bool> Function({
    required String uri,
    required Duration startPosition,
    required bool autoPlay,
  })
  openStream,
}) async {
  if (requestedPreset == currentPreset) {
    return PlayerQualitySwitchResult(
      succeeded: true,
      activePreset: currentPreset,
      activeUri: currentUri,
      streamInfo: currentStreamInfo,
      deliveryContext: currentDeliveryContext,
    );
  }
  final canTranscode = currentDeliveryContext != null &&
          currentDeliveryContext.isExplicit
      ? currentDeliveryContext.canTranscode
      : (currentStreamInfo?.transcodable ?? false);
  if (!canTranscode && requestedPreset != PlayerQualityPreset.original) {
    return PlayerQualitySwitchResult(
      succeeded: false,
      activePreset: currentPreset,
      activeUri: currentUri,
      streamInfo: currentStreamInfo,
      deliveryContext: currentDeliveryContext,
    );
  }

  FiraPlaybackStreamInfo? negotiated;
  try {
    negotiated = await renegotiate(currentUri, requestedPreset);
  } catch (_) {
    negotiated = null;
  }
  if (negotiated == null || negotiated.uri.trim().isEmpty) {
    return PlayerQualitySwitchResult(
      succeeded: false,
      activePreset: currentPreset,
      activeUri: currentUri,
      streamInfo: currentStreamInfo,
      deliveryContext: currentDeliveryContext,
    );
  }

  var opened = false;
  try {
    opened = await openStream(
      uri: negotiated.uri,
      startPosition: resumePosition,
      autoPlay: shouldResumePlayback,
    );
  } catch (_) {
    opened = false;
  }

  if (!opened) {
    return PlayerQualitySwitchResult(
      succeeded: false,
      activePreset: currentPreset,
      activeUri: currentUri,
      streamInfo: currentStreamInfo,
      deliveryContext: currentDeliveryContext,
    );
  }

  final nextDelivery = negotiated.toDeliveryContext(
    viaProxy: currentDeliveryContext?.viaProxy,
    proxyCredentialToken: currentDeliveryContext?.proxyCredentialToken,
    sourceId: currentDeliveryContext?.sourceId,
    remoteId: currentDeliveryContext?.remoteId,
  );
  return PlayerQualitySwitchResult(
    succeeded: true,
    activePreset: requestedPreset,
    activeUri: negotiated.uri,
    streamInfo: negotiated,
    deliveryContext: nextDelivery,
  );
}
